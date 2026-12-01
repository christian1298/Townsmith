//! D-041 auth-join frame validation.

use serde_json::json;

use crate::protocol::{
    decode_client_command, ClientCommand, ServerMessage, MAX_AUTH_ACCOUNT_CHARS,
    MAX_AUTH_CREDENTIAL_CHARS,
};
use crate::world::{ClientRole, ServerWorld};

fn decode(value: serde_json::Value) -> Result<ClientCommand, crate::protocol::Rejection> {
    decode_client_command(&serde_json::to_vec(&value).expect("json"))
}

#[test]
fn auth_join_round_trips_and_reports_its_tag() {
    let command = ClientCommand::AuthJoin {
        account: "operator".to_string(),
        credential: "secret".to_string(),
    };
    assert_eq!(command.tag(), "auth_join");
    let decoded = decode(json!({
        "type": "auth_join",
        "account": "operator",
        "credential": "secret"
    }))
    .expect("decode");
    assert_eq!(decoded, command);
}

#[test]
fn auth_join_rejects_a_client_role_field() {
    let rejection = decode(json!({
        "type": "auth_join",
        "account": "operator",
        "credential": "secret",
        "role": "admin"
    }))
    .expect_err("role must be rejected");
    assert_eq!(rejection.code, "command.invalid_fields");
    assert!(!rejection.message.contains("secret"));
}

#[test]
fn auth_join_unknown_tag_behavior_is_unchanged() {
    let rejection = decode(json!({"type": "auth_join_unknown"})).expect_err("unknown");
    assert_eq!(rejection.code, "command.unknown_tag");
}

#[test]
fn auth_join_is_a_viewer_command() {
    assert_eq!(ClientRole::required_role("auth_join"), ClientRole::Viewer);
}

#[test]
fn auth_join_bounds_are_enforced() {
    let long_account = "a".repeat(MAX_AUTH_ACCOUNT_CHARS + 1);
    let rejection = decode(json!({
        "type": "auth_join",
        "account": long_account,
        "credential": "secret"
    }))
    .expect_err("long account");
    assert_eq!(rejection.code, "auth.invalid");

    let long_credential = "c".repeat(MAX_AUTH_CREDENTIAL_CHARS + 1);
    let rejection = decode(json!({
        "type": "auth_join",
        "account": "operator",
        "credential": long_credential
    }))
    .expect_err("long credential");
    assert_eq!(rejection.code, "auth.invalid");
    assert!(!rejection.message.contains(&"c".repeat(32)));
}

#[test]
fn auth_joined_message_round_trips() {
    let message = ServerMessage::AuthJoined {
        account_id: "local:abc".to_string(),
        player_id: 7,
        session_token: "token".to_string(),
        expires_at: 1_800_000_000,
    };
    let text = serde_json::to_string(&message).expect("json");
    let decoded: ServerMessage = serde_json::from_str(&text).expect("decode");
    assert_eq!(decoded, message);
}

#[test]
fn auth_join_is_rejected_without_moving_world_state() {
    let mut world = ServerWorld::new(crate::protocol::LOOPBACK_SEED);
    let before_tick = world.tick;
    let before_checksum = world.checksum();
    let reply = world.apply(&ClientCommand::AuthJoin {
        account: "operator".to_string(),
        credential: "secret".to_string(),
    });
    match reply {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.required"),
        other => panic!("expected reject, got {other:?}"),
    }
    assert_eq!(world.tick, before_tick);
    assert_eq!(world.checksum(), before_checksum);
}
