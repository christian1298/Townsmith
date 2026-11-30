//! Additive lock-policy fields on `server_status`.

use townsmith_server::protocol::{
    codes, ClientCommand, ServerMessage, Session, LOOPBACK_SEED, PROTOCOL_VERSION,
};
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

#[test]
fn transport_session_rejects_status_without_moving_tick_or_checksum() {
    let mut session = Session::new(LOOPBACK_SEED);
    let hello = ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: CONTENT_HASH.to_string(),
        player_name: "lock-policy-transport".to_string(),
    };
    assert!(matches!(
        session.handle(hello.clone()).as_slice(),
        [ServerMessage::Welcome { .. }]
    ));

    let tick = session.tick();
    let checksum = session.checksum();
    assert_eq!(tick, 0, "hello does not advance the transport tick");

    match session.handle(ClientCommand::ServerStatus).as_slice() {
        [ServerMessage::Reject { code, .. }] => assert_eq!(code, codes::STATUS_UNAVAILABLE),
        other => panic!("expected a status.unavailable reject, got {other:?}"),
    }
    assert_eq!(
        session.tick(),
        tick,
        "a rejected status must not advance the tick"
    );
    assert_eq!(
        session.checksum(),
        checksum,
        "a rejected status must not move the checksum"
    );

    // A twin session that never asks for status ends in the same transport
    // state: the additive lock-policy fields live on the authoritative
    // `server_status` reply, not in transport tick/checksum bookkeeping.
    let mut twin = Session::new(LOOPBACK_SEED);
    assert!(matches!(
        twin.handle(hello).as_slice(),
        [ServerMessage::Welcome { .. }]
    ));
    assert_eq!(twin.tick(), session.tick());
    assert_eq!(twin.checksum(), session.checksum());

    // The ordinary tick/checksum path is not wedged by the rejection: one
    // accepted command advances the tick exactly once and moves the checksum.
    match session
        .handle(ClientCommand::SetTax {
            resident_rate: 10,
            business_rate: 10,
        })
        .as_slice()
    {
        [ServerMessage::Snapshot {
            tick: snapshot_tick,
            ..
        }] => {
            assert_eq!(*snapshot_tick, tick + 1);
        }
        other => panic!("expected one snapshot, got {other:?}"),
    }
    assert_eq!(session.tick(), tick + 1);
    assert_ne!(session.checksum(), checksum);
}
