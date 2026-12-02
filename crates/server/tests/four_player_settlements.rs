//! Four-player settlement ownership and permission harness (D-033).
//!
//! Four real TCP clients authenticate as four provisioned accounts (Admin, two
//! Mayors, Viewer) against one authoritative listener. Two Mayors found
//! separate settlements; every cross-owner mutation is rejected, the Viewer is
//! held to list/at, and the Admin role is a ceiling but not an ownership
//! bypass (only `settlement_release` is Admin-specific).
//!
//! The scripted session is:
//!
//! 1. Four clients `auth_join`; ids are distinct and tokens are non-empty.
//! 2. `p1` and `p2` found settlements at `(0, 0)` and `(300, 0)`; each record
//!    names its owner id.
//! 3. `p1` renames, transfers, or sets tax on `p2`'s settlement; all are
//!    `settlement.forbidden`. The Viewer is refused `found_settlement` with
//!    `role.forbidden`.
//! 4. Admin renames `p1`'s settlement: still `settlement.forbidden`, proving
//!    the global role does not bypass ownership. Admin founds its own
//!    settlement and renames it successfully.
//! 5. `settlement_list` and `settlement_at` see both records; the list checksum
//!    only moves when an accepted mutation lands.
//!
//! Everything is response-driven and deterministic.

use std::fs;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

use townsmith_server::auth::accounts::{AccountRecord, AccountRole, AccountStore};
use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::protocol::{
    read_json_frame, write_json_frame, ClientCommand, ServerMessage, SettlementView,
    PROTOCOL_VERSION, SESSION_IO_TIMEOUT,
};
use townsmith_server::world::{codes as world_codes, ClientRole, ServerWorld};

const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
const PASSWORD: &str = "password123";

static NEXT: AtomicU64 = AtomicU64::new(1);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-four-settlements-{label}-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp dir");
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

struct Client {
    stream: TcpStream,
    player_id: u64,
}

impl Client {
    fn connect(address: SocketAddr) -> Self {
        let stream = TcpStream::connect(address).expect("connect");
        stream
            .set_read_timeout(Some(SESSION_IO_TIMEOUT))
            .expect("read timeout");
        stream
            .set_write_timeout(Some(SESSION_IO_TIMEOUT))
            .expect("write timeout");
        Self {
            stream,
            player_id: 0,
        }
    }

    fn send(&mut self, command: &ClientCommand) {
        write_json_frame(&mut self.stream, command).expect("write command");
    }

    fn recv(&mut self) -> ServerMessage {
        read_json_frame::<_, ServerMessage>(&mut self.stream).expect("read frame")
    }

    fn recv_skip_chat(&mut self) -> ServerMessage {
        loop {
            let message = self.recv();
            if !matches!(message, ServerMessage::ChatSent { .. }) {
                return message;
            }
        }
    }

    /// Authenticate and return the socket. The caller keeps the token only
    /// when a later resume is needed; this test never reconnects.
    fn join(address: SocketAddr, account: &str) -> Self {
        let mut client = Self::connect(address);
        client.send(&ClientCommand::AuthJoin {
            account: account.to_string(),
            credential: PASSWORD.to_string(),
        });
        match client.recv_skip_chat() {
            ServerMessage::AuthJoined { player_id, .. } => {
                client.player_id = player_id;
                client
            }
            other => panic!("{account} expected auth_joined, got {other:?}"),
        }
    }

    fn found(&mut self, name: &str, x: i32, z: i32) -> SettlementView {
        self.send(&ClientCommand::FoundSettlement {
            name: name.to_string(),
            x,
            z,
            radius_m: 64,
        });
        match self.recv_skip_chat() {
            ServerMessage::SettlementFound { settlement, .. } => settlement,
            other => panic!("{name} expected settlement_found, got {other:?}"),
        }
    }

    fn rename(&mut self, settlement: &SettlementView, name: &str) -> ServerMessage {
        self.send(&ClientCommand::SettlementRename {
            settlement_id: settlement.id,
            name: name.to_string(),
            expected_revision: settlement.membership_revision,
        });
        self.recv_skip_chat()
    }

    fn expect_reject(&mut self, command: ClientCommand, code: &'static str) {
        self.send(&command);
        match self.recv_skip_chat() {
            ServerMessage::Reject { code: actual, .. } => assert_eq!(actual, code),
            other => panic!("expected rejection {code}, got {other:?}"),
        }
    }

    fn list_checksum(&mut self) -> String {
        self.send(&ClientCommand::SettlementList {
            after_id: None,
            limit: None,
        });
        match self.recv_skip_chat() {
            ServerMessage::SettlementList {
                count,
                checksum,
                settlements,
                ..
            } => {
                assert_eq!(count, settlements.len());
                checksum
            }
            other => panic!("expected settlement_list, got {other:?}"),
        }
    }

    fn disconnect(&mut self) {
        self.send(&ClientCommand::Disconnect);
        assert!(matches!(self.recv_skip_chat(), ServerMessage::Goodbye));
    }
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("clock after epoch")
        .as_secs()
}

#[test]
fn four_players_keep_settlement_ownership_isolated() {
    let dir = TempDir::new("ownership");
    let store_path = dir.path().join("accounts.json");
    let now = now_secs();

    let mut store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#).expect("store");
    for (name, role) in [
        ("alice", AccountRole::Admin),
        ("bravo", AccountRole::Mayor),
        ("carol", AccountRole::Mayor),
        ("dave", AccountRole::Viewer),
    ] {
        store
            .insert(AccountRecord::provision_with_role(name, PASSWORD, role, now).expect("record"))
            .expect("insert");
    }
    store.write(&store_path).expect("write account store");

    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(AccountStore::load(&store_path).expect("load store"), now);

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    let config = ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: None,
        journal_boundary_entries: 0,
    };
    let server = thread::spawn(move || run_listen(listener, world, config, Some(5)));

    let mut alice = Client::join(address, "alice");
    let mut bravo = Client::join(address, "bravo");
    let mut carol = Client::join(address, "carol");
    let mut dave = Client::join(address, "dave");

    let mut ids = vec![
        alice.player_id,
        bravo.player_id,
        carol.player_id,
        dave.player_id,
    ];
    ids.sort_unstable();
    ids.dedup();
    assert_eq!(ids.len(), 4, "player ids must be distinct");

    // Two Mayors found separate settlements.
    let first = bravo.found("Harbour", 0, 0);
    let second = carol.found("Ridge", 300, 0);
    assert_ne!(first.id, second.id);
    assert_eq!(first.owner_id, Some(bravo.player_id));
    assert_eq!(second.owner_id, Some(carol.player_id));

    let baseline = dave.list_checksum();

    // Cross-owner mutations are refused for Mayors.
    assert!(matches!(
        bravo.rename(&second, "Stolen"),
        ServerMessage::Reject { code, .. } if code == world_codes::SETTLEMENT_FORBIDDEN
    ));
    bravo.expect_reject(
        ClientCommand::SettlementTransfer {
            settlement_id: second.id,
            player_id: dave.player_id,
            expected_revision: second.membership_revision,
        },
        world_codes::SETTLEMENT_FORBIDDEN,
    );
    bravo.expect_reject(
        ClientCommand::SettlementSetTax {
            settlement_id: second.id,
            rate: 5,
        },
        world_codes::SETTLEMENT_FORBIDDEN,
    );

    // The global role is a ceiling, not an ownership bypass.
    assert!(matches!(
        alice.rename(&first, "Admin edit"),
        ServerMessage::Reject { code, .. } if code == world_codes::SETTLEMENT_FORBIDDEN
    ));

    // The Viewer cannot found or tax anything.
    dave.expect_reject(
        ClientCommand::FoundSettlement {
            name: "Viewer".to_string(),
            x: 600,
            z: 0,
            radius_m: 16,
        },
        world_codes::FORBIDDEN,
    );
    dave.expect_reject(
        ClientCommand::SettlementSetTax {
            settlement_id: first.id,
            rate: 1,
        },
        world_codes::FORBIDDEN,
    );

    // Rejections leave the store unchanged.
    assert_eq!(dave.list_checksum(), baseline);

    // An owner mutation is accepted and moves the checksum.
    match bravo.rename(&first, "Harbour Point") {
        ServerMessage::SettlementUpdated { settlement, .. } => {
            assert_eq!(settlement.name, "Harbour Point");
            assert_eq!(settlement.owner_id, Some(bravo.player_id));
        }
        other => panic!("expected settlement_updated, got {other:?}"),
    }
    let moved = dave.list_checksum();
    assert_ne!(moved, baseline);

    // Admin may found and rename its own settlement.
    let admin_owned = alice.found("Crown", 600, 0);
    assert_eq!(admin_owned.owner_id, Some(alice.player_id));
    assert!(matches!(
        alice.rename(&admin_owned, "Crown Port"),
        ServerMessage::SettlementUpdated { .. }
    ));

    // Read-only reach: list and at see every record; a far cell is empty.
    bravo.send(&ClientCommand::SettlementList {
        after_id: None,
        limit: None,
    });
    match bravo.recv_skip_chat() {
        ServerMessage::SettlementList {
            count, settlements, ..
        } => {
            assert_eq!(count, 3);
            assert_eq!(settlements.len(), 3);
        }
        other => panic!("expected settlement_list, got {other:?}"),
    }
    dave.send(&ClientCommand::SettlementAt { x: 300, z: 0 });
    match dave.recv_skip_chat() {
        ServerMessage::SettlementAt {
            found: true,
            settlement: Some(found),
            ..
        } => assert_eq!(found.id, second.id),
        other => panic!("expected settlement_at hit, got {other:?}"),
    }
    dave.send(&ClientCommand::SettlementAt { x: 5000, z: 5000 });
    match dave.recv_skip_chat() {
        ServerMessage::SettlementAt {
            found: false,
            settlement: None,
            ..
        } => {}
        other => panic!("expected settlement_at miss, got {other:?}"),
    }

    // Plain hello stays closed while accounts are enabled.
    let mut intruder = Client::connect(address);
    intruder.send(&ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: CONTENT_HASH.to_string(),
        player_name: "intruder".to_string(),
    });
    match intruder.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => {
            assert_eq!(code, townsmith_server::auth::codes::AUTH_REQUIRED)
        }
        other => panic!("expected auth requirement, got {other:?}"),
    }
    intruder.disconnect();

    alice.disconnect();
    bravo.disconnect();
    carol.disconnect();
    dave.disconnect();
    server.join().expect("server thread").expect("listen");
}
