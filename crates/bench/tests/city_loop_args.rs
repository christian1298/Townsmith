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

    for value in ["abc", "5", "4000"] {
        let (code, stderr) = run(&["--campaign-days", "--seconds-per-day", value]);
        assert_eq!(code, 2, "--seconds-per-day {value}");
        assert!(
            stderr.contains("--seconds-per-day"),
            "unexpected error: {stderr}"
        );
    }
}

#[test]
fn unknown_flags_and_trailing_positionals_are_rejected() {
    let cases: &[&[&str]] = &[&["--bogus"], &["--days", "1", "stray"]];
    for args in cases {
        let (code, stderr) = run(args);
        assert_eq!(code, 2, "{args:?}");
        assert!(stderr.contains("usage: city_loop"), "{args:?}: {stderr}");
    }
}
