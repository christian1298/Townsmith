//! Additive lock-policy fields on `server_status`.

use townsmith_server::protocol::{ClientCommand, ServerMessage, LOOPBACK_SEED, PROTOCOL_VERSION};
use townsmith_server::world::ServerWorld;

const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

fn status(world: &mut ServerWorld) -> ServerMessage {
    let hello = ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: CONTENT_HASH.to_string(),
        player_name: "lock-policy".to_string(),
    };
    let _ = world.apply(&hello);
    world.apply(&ClientCommand::ServerStatus)
}

fn fields(message: &ServerMessage) -> (u64, bool, String) {
    match message {
        ServerMessage::ServerStatus {
            lock_lease_ticks,
            retain_locks,
            checksum,
            ..
        } => (*lock_lease_ticks, *retain_locks, checksum.clone()),
        other => panic!("expected server_status, got {other:?}"),
    }
}

#[test]
fn old_payload_defaults_to_the_documented_policy() {
    let old = r#"{"type":"server_status","tick":7,"population":1200,"balance":250000,"roads":3,"buildings":2,"settlements":1,"placements":2,"online":1,"chat_seq":4,"locks":0,"checksum":"0123456789abcdef"}"#;
    let message: ServerMessage = serde_json::from_str(old).expect("old status");
    let (lease, retain, _) = fields(&message);
    assert_eq!(lease, 300);
    assert!(!retain);
}

#[test]
fn new_payload_always_encodes_both_fields() {
    let mut world = ServerWorld::new(LOOPBACK_SEED);
    let message = status(&mut world);
    let value = serde_json::to_value(&message).expect("json");
    assert_eq!(value["lock_lease_ticks"], 300);
    assert_eq!(value["retain_locks"], false);
    let text = serde_json::to_string(&message).expect("text");
    let decoded: ServerMessage = serde_json::from_str(&text).expect("round trip");
    assert_eq!(fields(&decoded), fields(&message));
}

#[test]
fn status_reflects_the_world_policy_without_moving_the_checksum() {
    let mut world = ServerWorld::new(LOOPBACK_SEED);
    let before = world.checksum();
    world.set_lock_lease_ticks(0);
    world.set_retain_locks_on_disconnect(true);
    let (lease, retain, checksum) = fields(&status(&mut world));
    assert_eq!(lease, 1, "clamped low");
    assert!(retain);
    assert_eq!(checksum, before);
    assert_eq!(world.checksum(), before);

    world.set_lock_lease_ticks(9_999);
    let (lease, _, _) = fields(&status(&mut world));
    assert_eq!(lease, 3_600, "clamped high");
    world.set_lock_lease_ticks(1_200);
    let (lease, _, _) = fields(&status(&mut world));
    assert_eq!(lease, 1_200);
    assert_eq!(world.checksum(), before);
}
