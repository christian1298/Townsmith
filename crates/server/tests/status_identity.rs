//! Listener-level identity reporting in the status heartbeat.
//!
//! The listener samples the served world and its process configuration, never
//! a save file or account secret. `max_sessions = Some(0)` writes one
//! immediate heartbeat and returns, so these tests use no sleeps or sockets
//! beyond an ephemeral loopback bind.

use std::fs;
use std::net::{Ipv4Addr, TcpListener};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use townsmith_server::auth::accounts::AccountStore;
use townsmith_server::auth::bans::BanList;
use townsmith_server::listen::{run_listen_with_heartbeat, ListenConfig};
use townsmith_server::save::ContentIdentity;
use townsmith_server::status::{ContentStatus, Heartbeat, HeartbeatConfig};
use townsmith_server::tls::TlsConfig;
use townsmith_server::world::{ClientRole, ServerWorld};

const PACK_CHECKSUM: &str =
    "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0";

static NEXT: AtomicU64 = AtomicU64::new(1);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-status-identity-{label}-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp dir");
        Self(path)
    }

    fn file(&self, name: &str) -> PathBuf {
        self.0.join(name)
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
        .expect("clock after epoch")
        .as_secs()
}

fn run_once(world: ServerWorld, config: ListenConfig, path: &Path) {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind ephemeral port");
    let heartbeat = HeartbeatConfig {
        path: path.to_path_buf(),
        version: "9.9.9".to_string(),
        commit: "abc1234".to_string(),
    };
    run_listen_with_heartbeat(listener, world, config, Some(0), Some(heartbeat))
        .expect("listen run");
}

fn base_config() -> ListenConfig {
    ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: None,
        journal_boundary_entries: 0,
    }
}

#[test]
fn listener_reports_base_content_and_disabled_auth_without_identity_fields() {
    let dir = TempDir::new("base");
    let path = dir.file("status.json");
    run_once(
        ServerWorld::with_role(
            townsmith_server::protocol::LOOPBACK_SEED,
            ClientRole::Viewer,
        ),
        base_config(),
        &path,
    );
    let heartbeat = Heartbeat::read(&path).expect("heartbeat written");
    assert_eq!(
        heartbeat.content,
        Some(ContentStatus {
            kind: Some("base".to_string()),
            pack: None,
            version: None,
            checksum: None,
        })
    );
    assert_eq!(heartbeat.auth, Some(false));
    assert_eq!(heartbeat.bans_configured, Some(false));
    assert_eq!(heartbeat.tls_enabled, Some(false));
}

#[test]
fn listener_reports_read_only_content_without_claiming_live() {
    let dir = TempDir::new("read-only");
    let path = dir.file("status.json");
    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.content = Some(ContentIdentity {
        pack_id: "copper:age".to_string(),
        pack_version: "0.1.0".to_string(),
        documents_checksum: PACK_CHECKSUM.to_string(),
    });
    world.set_content_read_only(true);

    run_once(world, base_config(), &path);
    let heartbeat = Heartbeat::read(&path).expect("heartbeat written");
    assert_eq!(
        heartbeat.content,
        Some(ContentStatus {
            kind: Some("read_only".to_string()),
            pack: Some("copper:age".to_string()),
            version: Some("0.1.0".to_string()),
            checksum: Some(PACK_CHECKSUM.to_string()),
        })
    );
}

#[test]
fn listener_reports_live_content_auth_bans_and_tls_identity() {
    let dir = TempDir::new("live");
    let path = dir.file("status.json");
    let now = now_secs();
    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.content = Some(ContentIdentity {
        pack_id: "copper:age".to_string(),
        pack_version: "0.1.0".to_string(),
        documents_checksum: PACK_CHECKSUM.to_string(),
    });
    let store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#)
        .expect("empty account store parses");
    world.enable_auth(store, now);
    world
        .auth_mut()
        .expect("auth enabled")
        .set_bans(BanList::parse(r#"{"format_version":1,"bans":[]}"#).expect("empty ban list"));
    let certified =
        rcgen::generate_simple_self_signed(vec!["localhost".to_string()]).expect("certificate");
    let cert_pem = certified.cert.pem();
    let key_pem = certified.signing_key.serialize_pem();
    let tls = TlsConfig::from_pem(cert_pem.as_bytes(), key_pem.as_bytes()).expect("tls config");
    let mut config = base_config();
    config.tls = Some(tls);

    run_once(world, config, &path);
    let heartbeat = Heartbeat::read(&path).expect("heartbeat written");
    assert_eq!(
        heartbeat.content,
        Some(ContentStatus {
            kind: Some("live".to_string()),
            pack: Some("copper:age".to_string()),
            version: Some("0.1.0".to_string()),
            checksum: Some(PACK_CHECKSUM.to_string()),
        })
    );
    assert_eq!(heartbeat.auth, Some(true));
    assert_eq!(heartbeat.bans_configured, Some(true));
    assert_eq!(heartbeat.tls_enabled, Some(true));
    assert!(
        !dir.file("status.json.tmp").exists(),
        "atomic temp file removed"
    );
}
