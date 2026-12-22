---
title: Developer TLS Certificates
project: Townsmith
status: draft
updated: 2026-12-22
tags:
  - townsmith
  - server
  - security
  - tooling
---

# 88 — Developer TLS Certificates

> [!abstract] What this is
> `scripts/gen_dev_tls.sh` generates a throwaway ECDSA P-256 certificate/key pair for the rustls listener (`--tls-cert`/`--tls-key`). It is a local development convenience, not a CA and not a deployment step. Related: [[83 - Remote Transport and Authentication]].

## 1. Command

```bash
./scripts/gen_dev_tls.sh                              # ./tls-dev, 30 days
./scripts/gen_dev_tls.sh --out /tmp/tls --days 7      # custom directory and lifetime
./scripts/gen_dev_tls.sh --out ./tls-dev --force      # overwrite an existing pair
./scripts/gen_dev_tls.sh --quiet                      # no DEV_TLS line
./scripts/gen_dev_tls.sh --json                       # one compact JSON object
```

| Flag | Meaning |
|---|---|
| `--out DIR` | Output directory (default `./tls-dev`); created if missing |
| `--days N` | Lifetime in days, clamped to `1..=365` (default `30`) |
| `--force` | Overwrite existing `cert.pem`/`key.pem`; without it the script exits `1` |
| `--quiet` | Suppress the success line; errors still print to stderr (JSON still prints with `--json`) |
| `--json` | Print one compact JSON object instead of the `DEV_TLS` success line |

It runs a single `openssl req -x509 -newkey ec` with curve `prime256v1`, `CN=localhost`, and `subjectAltName=DNS:localhost,IP:127.0.0.1`. `openssl` must be on `PATH`; the script exits `2` if it is missing or the arguments are invalid.

Success prints exactly one line, with absolute paths:

```text
DEV_TLS status=ok cert=/abs/path/cert.pem key=/abs/path/key.pem days=30 san=localhost,127.0.0.1
```

### JSON output

With `--json` the same run prints exactly one compact object on stdout instead, with no timestamps, key material, or absolute paths:

```json
{"status":"ok","out":"tls-dev","cert":"cert.pem","key":"key.pem","days":30,"san":"localhost,127.0.0.1"}
```

`out` is the output directory base name; `cert` and `key` are the generated file names inside it. A failure prints one bounded error object on stdout, keeps a short diagnostic on stderr, and keeps the text-mode exit code:

```json
{"status":"error","code":"exists","message":"cert.pem key.pem already exists in tls-dev (use --force to overwrite)"}
```

`code` is one of `invalid_arguments` (exit `2`), `openssl_missing` (exit `2`), `out_dir`, `exists`, `openssl_failed`, or `chmod_failed` (exit `1`). Arguments are strict: duplicate flags, `--json=VALUE`, unknown flags, and stray positionals exit `2` with a bounded stderr message (plus the error object when `--json` was requested).

## 2. Output files and modes

| File | Mode | Contents |
|---|---|---|
| `cert.pem` | `0644` | Self-signed leaf certificate (PEM) |
| `key.pem` | `0600` | ECDSA P-256 private key (PEM, unencrypted) |

The private key is never written to a save, blueprint, mod, or log. Filesystems that do not store POSIX modes (NTFS/FAT mounts, some overlays) report `0777`; the script still calls `chmod 600` and the self-test skips the mode assertion there rather than failing a valid pair.

## 3. Server invocation

```bash
townsmith-server --listen PORT \
  --tls-cert tls-dev/cert.pem \
  --tls-key  tls-dev/key.pem
```

Both paths or neither: supplying only one is a config error. On startup a loaded pair prints before `SERVER_LISTEN`:

```text
SERVER_TLS status=ok alpn=townsmith/1
```

A non-loopback bind without TLS is rejected with `tls.required`. See [[83 - Remote Transport and Authentication]] for the transport contract, codes, and the requirement that a server never generates a certificate silently.

## 4. Development-only warning

> [!warning] Not for production
> The certificate is **self-signed and is not a CA**. No client trusts it by default, there is no revocation, no OCSP, no chain, and the key is unencrypted on disk. It exists so a local client can complete a rustls handshake. Do not use it for a public or friend-hosted listener, do not ship it, and do not commit `tls-dev/`. The 30-day default is deliberate: regenerate rather than archive a pair.

## 5. Self-test

```bash
./scripts/gen_dev_tls.sh --self-test
DEV_TLS_SELF_TEST status=ok
```

The self-test generates into a `mktemp -d` directory, checks the subject and `subjectAltName` with `openssl x509`, compares `openssl x509 -noout -pubkey` against `openssl pkey -pubout`, verifies the overwrite guard and the day clamp, removes the temporary directory, and requires only `openssl`. It also exercises the JSON success object, a deterministic `--force` rerun, the existing-pair error, and the strict-argument rejections (duplicate flags, `--json=VALUE`, unknown flags, stray positionals); those checks are silent on success so the text marker stays byte-identical. It writes no files outside the temporary directory and has no wall-clock-dependent output, so it is safe in CI.


## 6. Listener TLS matrix (2026-12-03)

`crates/server/tests/tls_listen_matrix.rs` proves the server-side TLS path end to end over one real `run_listen` listener with `ListenConfig.tls` set: a `rcgen` self-signed pair, a pinned-CA rustls client, ALPN `townsmith/1`, plain `hello` rejected with `auth.required`, `auth_join` over TLS, an empty `interest_view`, a `place_blueprint`, and a disconnect-resume that rotates the token before a `ping`/`pong`. A raw plaintext probe against the same port fails the handshake, is counted in `tls_handshake_failures`, and leaves the tick and world checksum unchanged. Two independent runs are compared field by field with tokens and `expires_at` normalised out.

The test also pinned a real defect: the TLS session loop broke on `step.closed` before draining the outbound queue, so a client never received the final `goodbye` (the plaintext path has a separate writer thread that flushes it). `crates/server/src/listen/tls_session.rs` now drains the queue once more before leaving a closed session.
