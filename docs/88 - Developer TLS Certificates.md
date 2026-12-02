---
title: Developer TLS Certificates
project: Townsmith
status: draft
updated: 2026-12-02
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
```

| Flag | Meaning |
|---|---|
| `--out DIR` | Output directory (default `./tls-dev`); created if missing |
| `--days N` | Lifetime in days, clamped to `1..=365` (default `30`) |
| `--force` | Overwrite existing `cert.pem`/`key.pem`; without it the script exits `1` |
| `--quiet` | Suppress the success line; errors still print to stderr |

It runs a single `openssl req -x509 -newkey ec` with curve `prime256v1`, `CN=localhost`, and `subjectAltName=DNS:localhost,IP:127.0.0.1`. `openssl` must be on `PATH`; the script exits `2` if it is missing or the arguments are invalid.

Success prints exactly one line, with absolute paths:

```text
DEV_TLS status=ok cert=/abs/path/cert.pem key=/abs/path/key.pem days=30 san=localhost,127.0.0.1
```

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

The self-test generates into a `mktemp -d` directory, checks the subject and `subjectAltName` with `openssl x509`, compares `openssl x509 -noout -pubkey` against `openssl pkey -pubout`, verifies the overwrite guard and the day clamp, removes the temporary directory, and requires only `openssl`. It writes no files outside the temporary directory and has no wall-clock-dependent output, so it is safe in CI.
