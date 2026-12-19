//! Deterministic served IP-ban smoke (D-041).
//!
//! One world, one real loopback listener, and four sequential clients: an
//! Admin, a Mayor victim, a refused reconnect, and a post-unban reconnect.
//! The smoke proves the whole served path:
//!
//! - a non-admin `ban_ip` is rejected with `role.forbidden` (`deny`)
//! - an Admin `ban_ip` normalizes the address, persists it, and reports the
//!   expiry (`ip`)
//! - the live victim is evicted on its next command (`evict`)
//! - a fresh join from the banned address is refused (`reject`)
//! - `list_bans` shows the IP record with its expiry (`list`)
//! - `unban_ip` removes it and the original account joins again (`unban`)
//!
//! It uses a temporary `0600` ban file, no fixed absolute path, and no sleeps:
//! every client read is a blocking frame read with the normal session I/O
//! timeout.

use std::fs;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::auth::accounts::{AccountRecord, AccountRole, AccountStore};
use crate::auth::bans::BanList;
use crate::listen::{run_listen, ListenConfig};
use crate::protocol::{
    read_json_frame, write_json_frame, ClientCommand, ServerMessage, SESSION_IO_TIMEOUT,
};
use crate::world::{ClientRole, ServerWorld};

/// Password for both smoke accounts; never leaves this harness.
const SMOKE_PASSWORD: &str = "password123";

/// Loopback address every smoke client shares.
const SMOKE_IP: &str = "127.0.0.1";

/// The address form the Admin submits; it must normalize to [`SMOKE_IP`].
const SMOKE_MAPPED_IP: &str = "::ffff:127.0.0.1";

static TEMP_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Outcome of [`run_bans_smoke`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BansSmokeReport {
    /// The Admin joined and the Mayor joined.
    pub admin: bool,
    /// The IP ban was normalized, persisted, and reported with an expiry.
    pub ip: bool,
    /// The live victim was evicted on its next command.
    pub evict: bool,
    /// A fresh join from the banned address was refused.
    pub reject: bool,
    /// `list_bans` reported the IP record.
    pub list: bool,
    /// `unban_ip` removed the record and the account could join again.
    pub unban: bool,
    /// A non-admin `ban_ip` got the permission-denied code.
    pub deny: bool,
}

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Result<Self, String> {
        let unique = TEMP_COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-bans-smoke-{label}-{}-{unique}",
            std::process::id()
        ));
        fs::create_dir_all(&path).map_err(|error| error.to_string())?;
        Ok(Self(path))
    }

    fn bans_path(&self) -> PathBuf {
        self.0.join("bans.json")
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |elapsed| elapsed.as_secs())
}

struct Client {
    stream: TcpStream,
}

impl Client {
    fn connect(address: SocketAddr) -> Result<Self, String> {
        let stream = TcpStream::connect(address).map_err(|error| error.to_string())?;
        stream
            .set_read_timeout(Some(SESSION_IO_TIMEOUT))
            .map_err(|error| error.to_string())?;
        stream
            .set_write_timeout(Some(SESSION_IO_TIMEOUT))
            .map_err(|error| error.to_string())?;
        Ok(Self { stream })
    }

    fn send(&mut self, command: &ClientCommand) -> Result<(), String> {
        write_json_frame(&mut self.stream, command).map_err(|error| error.to_string())
    }

    fn recv(&mut self) -> Result<ServerMessage, String> {
        read_json_frame::<_, ServerMessage>(&mut self.stream).map_err(|error| error.to_string())
    }

    fn join(&mut self, account: &str) -> Result<ServerMessage, String> {
        self.send(&ClientCommand::AuthJoin {
            account: account.to_string(),
            credential: SMOKE_PASSWORD.to_string(),
        })?;
        self.recv()
    }
}

fn account_store(now: u64) -> Result<AccountStore, String> {
    let mut store =
        AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#).map_err(|e| e.to_string())?;
    let admin =
        AccountRecord::provision_with_role("alice", SMOKE_PASSWORD, AccountRole::Admin, now)
            .map_err(|error| error.to_string())?;
    let mayor = AccountRecord::provision_with_role("bob", SMOKE_PASSWORD, AccountRole::Mayor, now)
        .map_err(|error| error.to_string())?;
    store.insert(admin).map_err(|error| error.to_string())?;
    store.insert(mayor).map_err(|error| error.to_string())?;
    Ok(store)
}

fn listen_config() -> ListenConfig {
    ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: None,
        journal_boundary_entries: 0,
    }
}

fn rejection_code(message: &ServerMessage) -> Option<&str> {
    match message {
        ServerMessage::Reject { code, .. } => Some(code.as_str()),
        _ => None,
    }
}

/// Run the served ban smoke. See the module docs for the covered path.
pub fn run_bans_smoke() -> Result<BansSmokeReport, String> {
    let dir = TempDir::new("run")?;
    let now = now_secs();
    let store = account_store(now)?;
    let bans = BanList::load_or_default_at(&dir.bans_path(), now)
        .map_err(|error| format!("load ban file: {error}"))?;

    let mut world = ServerWorld::with_role(crate::protocol::LOOPBACK_SEED, ClientRole::Viewer);
    world.enable_auth(store, now);
    world
        .auth_mut()
        .expect("auth is enabled above")
        .set_bans(bans);

    let listener =
        TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).map_err(|error| error.to_string())?;
    let address = listener.local_addr().map_err(|error| error.to_string())?;
    // admin, victim, refused reconnect, post-unban reconnect
    let server = thread::spawn(move || run_listen(listener, world, listen_config(), Some(4)));

    let result = drive_smoke(address, &dir.bans_path(), now);
    // On a drive error, do not join: the listener may still be waiting for a
    // connection the failed script never made, and the binary exits with a
    // marker instead of hanging CI.
    let report = result?;
    let server_result = server
        .join()
        .map_err(|_| "bans smoke listener thread panicked".to_string())?;
    server_result.map_err(|error| error.to_string())?;
    Ok(report)
}

fn drive_smoke(address: SocketAddr, bans_path: &Path, now: u64) -> Result<BansSmokeReport, String> {
    let mut admin = Client::connect(address)?;
    let admin_account_id = match admin.join("alice")? {
        ServerMessage::AuthJoined { account_id, .. } => account_id,
        other => return Err(format!("admin auth_join was rejected: {other:?}")),
    };
    let mut victim = Client::connect(address)?;
    let victim_player_id = match victim.join("bob")? {
        ServerMessage::AuthJoined { player_id, .. } => player_id,
        other => return Err(format!("victim auth_join was rejected: {other:?}")),
    };
    // A non-admin cannot ban an address.
    victim.send(&ClientCommand::BanIp {
        ip: SMOKE_IP.to_string(),
        reason: None,
        duration: None,
    })?;
    let deny = rejection_code(&victim.recv()?) == Some("role.forbidden");
    if bans_path.exists() {
        return Err("a denied ban_ip wrote the ban file".to_string());
    }

    // The Admin bans the shared loopback address in mapped form with a 30m
    // lifetime.
    admin.send(&ClientCommand::BanIp {
        ip: SMOKE_MAPPED_IP.to_string(),
        reason: Some("served ban smoke".to_string()),
        duration: Some("30m".to_string()),
    })?;
    let expires_at = match admin.recv()? {
        ServerMessage::IpBanReport {
            ip,
            banned,
            changed,
            ip_bans,
            expires_at,
        } if ip == SMOKE_IP && banned && changed && ip_bans == 1 => expires_at,
        other => return Err(format!("unexpected ban_ip report: {other:?}")),
    };
    let recorded = BanList::load_at(bans_path, now).map_err(|error| error.to_string())?;
    let ip = recorded.ip_len() == 1
        && recorded.contains_ip(SMOKE_MAPPED_IP)
        && recorded
            .record_for_ip(SMOKE_IP)
            .and_then(|record| record.created_by.as_deref())
            == Some(admin_account_id.as_str())
        && expires_at.is_some_and(|expires| expires > now);

    // The live victim is evicted on its next command.
    victim.send(&ClientCommand::Ping { nonce: 11 })?;
    let evict = rejection_code(&victim.recv()?) == Some("auth.banned");

    // A fresh join from the banned address is refused before credentials.
    let mut refused = Client::connect(address)?;
    let reject = rejection_code(&refused.join("bob")?) == Some("auth.banned");
    drop(refused);

    // The Admin (also on loopback) can still use the listener-intercepted
    // list/unban path, and the list shows the IP half.
    admin.send(&ClientCommand::ListBans)?;
    let listed_expiry = match admin.recv()? {
        ServerMessage::BanListReport {
            ip_bans,
            ip_count,
            truncated,
            ..
        } if !truncated && ip_count == 1 && ip_bans.len() == 1 => {
            let entry = &ip_bans[0];
            if entry.ip == SMOKE_IP
                && entry.reason == "served ban smoke"
                && entry.expires_at == expires_at
                && entry.created_by.as_deref() == Some(admin_account_id.as_str())
            {
                entry.expires_at
            } else {
                None
            }
        }
        _ => None,
    };
    let list = listed_expiry.is_some();

    admin.send(&ClientCommand::UnbanIp {
        ip: SMOKE_MAPPED_IP.to_string(),
    })?;
    let unban = matches!(
        admin.recv()?,
        ServerMessage::IpBanReport {
            ip,
            banned: false,
            changed: true,
            ip_bans: 0,
            ..
        } if ip == SMOKE_IP
    );
    let cleared = BanList::load_at(bans_path, now)
        .map(|list| list.ip_len() == 0)
        .unwrap_or(false);

    // Lifting the ban lets the same account join again.
    let mut allowed = Client::connect(address)?;
    let restored = match allowed.join("bob")? {
        ServerMessage::AuthJoined { player_id, .. } => player_id == victim_player_id,
        _ => false,
    };

    drop(admin);
    drop(victim);
    drop(allowed);

    Ok(BansSmokeReport {
        admin: true,
        ip,
        evict,
        reject,
        list,
        unban: unban && cleared && restored,
        deny,
    })
}
