//! A supplied journal is closed exactly once when the listener returns.

use std::net::{Ipv4Addr, TcpListener};
use std::sync::{Arc, Mutex};

use townsmith_server::journal_cli::open_or_create;
use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::protocol::LOOPBACK_SEED;
use townsmith_server::world::ServerWorld;

fn temp_dir(name: &str) -> std::path::PathBuf {
    let path = std::env::temp_dir().join(format!(
        "townsmith-journal-listen-{}-{name}",
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&path);
    std::fs::create_dir_all(&path).expect("temp dir");
    path
}

#[test]
fn listener_closes_a_supplied_journal_once() {
    let dir = temp_dir("close");
    let opened = open_or_create(&dir, LOOPBACK_SEED, "base").expect("journal");
    let journal = Arc::new(Mutex::new(opened.runtime));
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let report = run_listen(
        listener,
        ServerWorld::new(LOOPBACK_SEED),
        ListenConfig {
            save_path: None,
            autosave_ticks: 0,
            shutdown_save: false,
            journal: Some(Arc::clone(&journal)),
            tls: None,
            journal_boundary_entries: 0,
        },
        Some(0),
    )
    .expect("run");
    assert_eq!(report.sessions, 0);
    assert!(journal.lock().expect("journal").is_closed());
    std::fs::remove_dir_all(&dir).expect("cleanup");
}
