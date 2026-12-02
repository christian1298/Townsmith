//! Live journal append over the listener.

use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::sync::{Arc, Mutex};

use townsmith_server::journal_cli::open_or_create;
use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::protocol::{
    read_json_frame, write_json_frame, ClientCommand, ServerMessage, LOOPBACK_SEED,
    PROTOCOL_VERSION, SESSION_IO_TIMEOUT,
};
use townsmith_server::world::ServerWorld;

const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

fn temp_dir(name: &str) -> std::path::PathBuf {
    let path = std::env::temp_dir().join(format!(
        "townsmith-journal-append-{}-{name}",
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&path);
    std::fs::create_dir_all(&path).expect("temp dir");
    path
}

struct Client {
    stream: TcpStream,
}

impl Client {
    fn connect(address: SocketAddr) -> Self {
        let stream = TcpStream::connect(address).expect("connect");
        stream
            .set_read_timeout(Some(SESSION_IO_TIMEOUT))
            .expect("timeout");
        stream
            .set_write_timeout(Some(SESSION_IO_TIMEOUT))
            .expect("timeout");
        Self { stream }
    }

    fn send(&mut self, command: &ClientCommand) {
        write_json_frame(&mut self.stream, command).expect("write");
    }

    fn recv(&mut self) -> ServerMessage {
        read_json_frame::<_, ServerMessage>(&mut self.stream).expect("read")
    }

    fn recv_until(&mut self, wanted: &str) -> ServerMessage {
        loop {
            let message = self.recv();
            if message_type(&message) == wanted {
                return message;
            }
        }
    }
}

fn message_type(message: &ServerMessage) -> &'static str {
    match message {
        ServerMessage::Welcome { .. } => "welcome",
        ServerMessage::Snapshot { .. } => "snapshot",
        ServerMessage::Pong { .. } => "pong",
        ServerMessage::Reject { .. } => "reject",
        ServerMessage::Goodbye => "goodbye",
        _ => "other",
    }
}

fn hello(name: &str) -> ClientCommand {
    ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: CONTENT_HASH.to_string(),
        player_name: name.to_string(),
    }
}

#[test]
fn listener_appends_decided_commands_in_decision_order() {
    let dir = temp_dir("live");
    let opened = open_or_create(&dir, LOOPBACK_SEED, "base").expect("journal");
    let journal = Arc::new(Mutex::new(opened.runtime));
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("address");
    let handle = std::thread::spawn({
        let journal = Arc::clone(&journal);
        move || {
            run_listen(
                listener,
                ServerWorld::new(LOOPBACK_SEED),
                ListenConfig {
                    save_path: None,
                    autosave_ticks: 0,
                    shutdown_save: false,
                    journal: Some(journal),
                    tls: None,
                    journal_boundary_entries: 0,
                },
                Some(1),
            )
            .expect("run")
        }
    });

    let mut client = Client::connect(address);
    client.send(&hello("alice"));
    client.recv_until("welcome");

    client.send(&ClientCommand::Ping { nonce: 7 });
    client.recv_until("pong");

    client.send(&ClientCommand::BlueprintUnlock {
        hash: format!("blake3:{}", "ab".repeat(32)),
    });
    match client.recv_until("reject") {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "blueprint.lock_unknown"),
        other => panic!("expected reject, got {other:?}"),
    }

    client.send(&ClientCommand::Disconnect);
    client.recv_until("goodbye");
    drop(client);

    let report = handle.join().expect("join");
    assert_eq!(report.commands, 4);

    let guard = journal.lock().expect("journal");
    let entries = guard.entries();
    assert_eq!(entries.len(), 4);
    let tags: Vec<&str> = entries.iter().map(|entry| entry.tag.as_str()).collect();
    assert_eq!(tags, ["hello", "ping", "blueprint_unlock", "disconnect"]);
    assert!(entries[0].accepted && entries[1].accepted);
    assert!(!entries[2].accepted);
    assert_eq!(entries[2].result_code, "blueprint.lock_unknown");
    assert!(entries[3].accepted);
    assert_eq!(entries[0].player_id, 1);
    assert_eq!(entries[1].player_id, 1);
    assert_eq!(guard.replay_after(0), entries);
    let checksum = guard.checksum();
    drop(guard);

    let reopened = open_or_create(&dir, LOOPBACK_SEED, "base").expect("reopen");
    assert_eq!(reopened.runtime.checksum(), checksum);
    assert_eq!(reopened.runtime.len(), 4);
    assert_eq!(reopened.runtime.next_seq(), 5);
    std::fs::remove_dir_all(&dir).expect("cleanup");
}
