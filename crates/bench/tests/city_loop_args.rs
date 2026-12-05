//! Argument contract for the `city_loop` benchmark harness.

use std::process::Command;

fn run(args: &[&str]) -> (i32, String) {
    let output = Command::new(env!("CARGO_BIN_EXE_city_loop"))
        .args(args)
        .output()
        .expect("run city_loop");
    (
        output.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&output.stderr).into_owned(),
    )
}

#[test]
fn malformed_numeric_arguments_exit_two_with_usage() {
    for args in [
        ["--days", "abc"],
        ["--step", "abc"],
        ["--houses", "abc"],
        ["--workplaces", "abc"],
        ["--days", "0"],
        ["--step", "0"],
    ] {
        let (code, stderr) = run(&args);
        assert_eq!(code, 2, "{args:?}");
        assert!(stderr.contains("usage: city_loop"), "{args:?}: {stderr}");
    }
}
