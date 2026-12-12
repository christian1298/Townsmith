---
title: Dedicated Server Runbook
project: Townsmith
status: active
updated: 2026-12-12
tags:
  - townsmith
  - server
  - operations
  - soak
---

# 104 — Dedicated Server Runbook

> [!summary]
> How to run, monitor, back up, and soak a Townsmith dedicated server. The authoritative simulation runs on the server; clients are render/input front ends. For the protocol and roles see [[05 - Multiplayer]], and for release gates see [[101 - Phase 8 Release Readiness]].

## 1. Build and pre-flight

```bash
cargo build --release -p townsmith-server
cargo run --release -p townsmith-server -- --loopback-smoke
cargo run --release -p townsmith-server -- --resume-smoke
```

Before exposing a world:

- Confirm the binary version and `SERVER_PROTOCOL` match the client.
- Decide the content registry: base only, or one explicit `--content-registry` pack. A client missing the pack is rejected before placement.
- Decide save location and disk quota. Writes above **256 MiB** fail with `save.too_large` before `.tmp`/`.bak`; reads accept 512 MiB.
- Configure accounts/TLS only when remote players are expected; never ship the loopback/dev defaults to the internet.

## 1a. Build identity

`townsmith-server --version` prints one line and exits:

```text
SERVER_VERSION version=0.1.0 commit=a1d9a10 dirty=0 status=ok
```

The version is the workspace crate version, the commit is the surrounding
checkout's short SHA, and `dirty=1` means tracked or untracked edits exist. A
packaged binary with no checkout reports `commit=unknown dirty=0`.
`TOWNSMITH_VERSION`, `TOWNSMITH_COMMIT`, and `TOWNSMITH_DIRTY` override the
detection, which is how release builds stamp a clean identity. `--dry-run`
(`./scripts/package_build.sh --dry-run DIR`) writes the same values to
`version.json` next to each exported binary.

### Package manifest

Every export or dry-run directory also gets `manifest.json` beside
`version.json`:

- `version`, `commit`, `dirty`, `built_unix`, `target`, and `godot_version`
  identify the build. `target` is `linux`, `windows`, `all`, or `dryrun`.
- `files` is a path-sorted array of `{path, bytes, sha256}` for the exported
  artifact and any other top-level package files. The volatile `version.json`
  and `manifest.json` are excluded so two builds of the same tree hash the
  same artifacts.
- `license` is the text of `LICENSE` when present, otherwise the literal
  `"unset"`. License choice is tracked as Q-136 in [[09 - Open Questions]].

The dry-run path prints exactly one summary line:

```text
PACKAGE_MANIFEST status=ok version=0.1.0 commit=a1d9a10 target=dryrun files=0 license=unset
```

`scripts/smoke_package_manifest.sh` runs two dry-runs and compares the
manifests byte-for-byte apart from `built_unix`, then verifies path order,
byte counts, and sha256 values:

```text
PACKAGE_MANIFEST_SMOKE status=ok stable=1 sorted=1 sha=1
```

## 2. Start

```bash
./target/release/townsmith-server \
  --listen 47015 \
  --save /srv/townsmith/world.json \
  --blueprint-library /srv/townsmith/blueprints \
  --policies /srv/townsmith/policies.json
```

Optional, only when deliberately enabled:

```text
--accounts /srv/townsmith/accounts.json     # account/token auth
--bans /srv/townsmith/bans.json             # persistent account bans (requires --accounts)
--save-rotate 3                             # keep world.json.bak + .bak.1..3 (0..=10)
--tls-cert /srv/townsmith/cert.pem --tls-key /srv/townsmith/key.pem
--content-registry /srv/townsmith/content/manifest.json
--retain-locks                              # keep advisory locks across disconnect
```

Readiness is the `SERVER_LISTEN status=ok address=...` marker. Do not send clients until it appears.

## 2a. Process status

`townsmith-server --status` prints one operational snapshot and exits. It reads
the heartbeat file the listener writes; it never binds a socket, connects to a
running server, loads a world, locks anything, or writes a file.

| Option | Meaning |
|---|---|
| `--status` | Read the heartbeat and print the one-line marker |
| `--json` | Print the same fields as JSON plus `uptime`, `bytes`, `last_save_unix`, `save_path`, `updated_unix`, `pid`, `stale`, and `heartbeat_error` |
| `--status-file PATH` | Read (or, with `--listen`, write) this heartbeat instead of the default |
| `--save PATH` | Use `<PATH>.status.json` as the default heartbeat path |

```text
SERVER_STATUS status=ok version=0.1.0 commit=a1d9a10 tick=42 day=1 clients=2 agents=0 cohorts=0 population=3277 tps=0.4 save=world.json
```

- **Exit codes:** `0` means a fresh, complete snapshot; `1` means `partial`
  (missing, stale, corrupt, oversized, or an unknown field); `2` means a usage
  error. Unknown fields print `-` in text and `null` in JSON.
- **Heartbeat file:** the listener refreshes `<save>.status.json` (for example
  `world.json.status.json`) every second, or `--status-file PATH`. Without a
  save it writes `townsmith-server.status.json` in the system temp directory;
  two save-less listeners on one host share that name, so pass `--status-file`
  when that matters.
  Writes are atomic through `<file>.tmp` + rename, capped at 64 KiB, and never
  part of a save, the world checksum, or the protocol.
- **Freshness:** a heartbeat older than 10 seconds is stale. It still shows the
  last known counters, but the overall status becomes `partial`; a stopped
  server therefore stops reporting `ok` shortly after exit.
- **Honest gaps:** `agents` and `cohorts` are `0` because the served world has no
  per-agent or per-cohort layer yet; they are exact active counts, not
  estimates. `tps` is measured across the last heartbeat window (first sample
  `0.0`), never a configured target. `clients` counts hello-complete players.

The smoke starts a real listener, reads a fresh `ok`, validates the JSON shape,
stops the server, ages the heartbeat with `touch`, and checks the `partial` and
usage exits:

```bash
./scripts/smoke_server_status.sh
SERVER_STATUS_SMOKE status=ok ok=1 partial=1 json=1 stale=1
```

## 3. Monitor

| Signal | Where | Action |
|---|---|---|
| Tick advancing | server log / `server_status` | If stalled, capture logs and restart into the last good save |
| Live process snapshot | `townsmith-server --status [--json]` | `partial` or `-` means the heartbeat is missing/stale; check the process and `--status-file` |
| Checksum stable across save/load | `SOAK` / `SAVE_GOLDEN` markers | Drift is a release blocker |
| Save failures | `save.*` codes | Check disk, permissions, and the 256 MiB cap |
| Client rejections | server log | Content mismatch, auth, lock, or protocol version |
| Memory | `RSS` samples from the soak wrapper | Investigate unbounded growth over 24 h |
| Restarts | soak report | More than one per hour is a failure signal |

## 4. Backups

Saves are written atomically (`.tmp` → rename) with a `.bak` rotation. Back up the whole directory, not just `world.json`:

```bash
tar -czf /srv/townsmith/backups/world-$(date -u +%Y%m%dT%H%M%SZ).tar.gz \
  -C /srv/townsmith world.json world.json.bak blueprints/ policies.json
```

Test a restore into a scratch directory with `--resume-smoke` or a real client before trusting the backup. Rehearse the full quarantine-and-copy procedure with `./scripts/restore_drill.sh` (`RESTORE_DRILL status=ok …`) and read [[106 - Rollback Runbook]] §Rehearse the restore before relying on a chain. Keep at least one backup outside the host.

## 5. Four-player soak

The wrapper launches one server and four headless clients, samples RSS, and tolerates at most one server restart per hour:

```bash
./scripts/soak_24h.sh --hours 24 --out /srv/townsmith/soak
./scripts/soak_24h.sh --smoke          # ~30 s CI check
./scripts/smoke_soak_24h.sh
```

Expect:

```text
SOAK_24H status=ok rounds=2 ok=8 failed=0 restarts=0
SOAK_24H_SMOKE status=ok clients=4 server=ok report=<path>
```

The report (`soak_report.json` / `.md`) contains duration, rounds, client results, peak RSS, final checksum, and restart events. A real 24-hour run is still **external evidence**; the smoke only proves the harness.

## 5a. Rolling save backups

`--save-rotate N` (0..=10) controls the backup chain beside the primary save:

```text
world.json          primary, always what a restart loads
world.json.bak      newest previous generation
world.json.bak.1    one older
world.json.bak.N    up to N
```

- Absent flag → the historical single `.bak`.
- `0` → no backup file at all (the atomic `.tmp` + rename still protects the write).
- The new primary is made durable **before** the chain shifts, so a crash during rotation cannot lose the new save. A rotation failure prints `SERVER_SAVE_ROTATE status=error keep=<n> files=<n> error=<…>` but never fails the save.
- Successful saves print `SERVER_SAVE_ROTATE status=ok keep=<n> files=<n>` after the usual `SERVER_SAVE` line.
- Loading never reads a numbered backup: recovery is an operator action, not automatic.
- Budget disk: up to 11 files × the 256 MiB save cap (≈2.75 GiB worst case).

### Verify a backup before restoring

```bash
./townsmith-server --verify-save /srv/townsmith/world.json.bak.1
```

`--verify-save` reads the named file **directly** (no `.bak` fallback), runs
every loader check, recomputes the world checksum, and writes nothing. It
prints:

```text
SERVER_VERIFY status=ok version=1 content=base placements=0 roads=0 citizens=3277 buildings=131 tick=0 checksum=<hex> bytes=576
```

An invalid file prints `SERVER_VERIFY status=error path=… code=save.* error=…`
and exits 1. Because saves do not store a checksum field, the printed checksum
is recomputed from the restored state: compare it with the checksum the server
logged when that save was written. Verification also accepts any file in the
rotation chain (same format) and stops before any listener is opened.

## 5b. Moderation commands

With `--accounts` and `--bans PATH` installed, an **Admin** session can moderate
over the protocol; nothing is accepted from a client-supplied role.

| Command | Fields | Effect |
|---|---|---|
| `logout` | — | Ends the caller's session and revokes every generation of its token; `resume` then fails with `resume.revoked`. |
| `kick` | `player_id`, optional `reason` | Disconnects that player, revokes their token family, and answers `kick_report`. |
| `ban` | `account_id` (`local:<id>`), optional `reason` (1–200 chars) | Writes the ban to the ban file **first**, then installs it. The live session is evicted on its next command and a fresh join is refused with `auth.banned`. Answers `ban_report`. |
| `unban` | `account_id` | Removes the entry, persists, and lets the account join again. A revoked token stays revoked until a fresh login. |
| `--ban-list [PATH]` | CLI, no listener | Validates the ban file exactly like startup and prints one `BAN account=… created_at=… reason="…" expires=<unix\|never>` line per identity ban, one `BAN_IP ip=… created_at=… reason="…" expires=<unix\|never>` line per IP ban, then `SERVER_BANS status=ok bans=N ip_bans=M file=PATH`. Expired entries are omitted. A missing file prints `bans=0 file=missing` and exits 0; a corrupt or insecure file exits 2. `PATH` may be omitted when `--bans PATH` is given. Does not need `--accounts`. |
| `--ban-add ACCOUNT_ID` | CLI, no listener | Appends one identity ban to `--bans PATH` (optional `--reason TEXT`; `--ban-reason` remains as the legacy spelling), prints `SERVER_BAN_ADD status=ok account=… bans=N path=…`, and exits 0. |
| `--ban-remove ACCOUNT_ID` | CLI, no listener | Removes one identity ban from `--bans PATH` and prints `SERVER_BAN_REMOVE status=ok removed=0\|1 bans=N`. Removing an absent ban is a no-op with exit 0 and never rewrites the file. |
| `--ban-ip ADDR` | CLI, no listener | Appends one IP ban with the same `--reason` and `--for` options, prints `SERVER_BAN_IP status=ok ip=… expires=<unix\|never> ip_bans=N path=…`, and exits 0. IPv4-mapped IPv6 (`::ffff:1.2.3.4`) and surrounding whitespace normalize to the IPv4 key; an invalid address exits 2 with `ban.ip_invalid`. |
| `--ban-remove-ip ADDR` | CLI, no listener | Removes one IP ban after the same normalization, prints `SERVER_BAN_IP_REMOVE status=ok removed=0\|1 ip_bans=N`, and exits 0. An absent address is a no-op that never rewrites the file. |

Expiry/flag rules:

- `--for` accepts `30m`, `24h`, `7d`, or `never` (case-insensitive `never`, whole units only, non-zero). Without it a ban is permanent.
- `--ban-minutes N` (1–525600) remains as the legacy equivalent; `--for` and `--ban-minutes` are mutually exclusive, as are `--reason` and `--ban-reason`.
- Expired entries no longer block and are dropped when the file is loaded with the server clock and pruned again on every write. A legacy file with no expiry and no `ip_bans` key re-saves byte-identically.

Rules and limits:

- All four require a completed `auth_join`; `kick`/`ban`/`unban` additionally require the `admin` role.
- `ban` without `--bans`, or on a server without `--accounts`, is rejected with `ban.file_required`.
- The ban file is process configuration, not save data: it is never part of the
  world checksum and never travels in a save. It is written through `.tmp` +
  atomic rename at mode `0600`; a corrupt or group-readable file fails closed at
  startup.
- The three CLI modes are offline operator tooling: each runs before any load or
  bind and exits 0 (success or no-op) or 2 (parse/validation failure). They need
  no `--accounts` and never print a hash or secret.
- **A running server holds the ban list in memory.** An out-of-band `--ban-list`/
  `--ban-add`/`--ban-remove` edit is not seen by a live process until it
  restarts; served `ban`/`unban` is the live path. Stop the server, or expect to
  restart it, when you use the CLI.
- **IP bans are checked before credentials.** An unexpired `ip_bans` entry
  rejects `auth_join` and `resume` from that address with `auth.banned`, and a
  live session from the address is evicted on its next non-exit command.
  Identity bans remain checked only after a password or token verifies. The
  served `list_bans` and `ban` commands still cover identity bans only; manage
  IP bans with the offline CLI and restart the process.
- `created_by` and CIDR/network bans are not implemented. Removing a line from
  the file by hand works only after a restart; prefer `unban`.

### Reconnect stress

`crates/server/tests/four_client_reconnect.rs` covers the session boundary in one deterministic test: four clients join, all four disconnect and resume inside the grace window, every resume rotates the token, a second resume rotation is stable, a superseded token replay revokes the family, a client past the 300-tick grace window is refused (`resume.expired` or `resume.unknown`), and a fresh join still succeeds. It injects the auth clock and advances ticks with commands, so it never sleeps.

```bash
./scripts/smoke_reconnect_stress.sh          # 3 runs, ~50 s
RECONNECT_STRESS clients=4 rounds=3 status=ok
```

The repetitions catch ordering leaks rather than timing. Two limits are deliberate: the grace window is tick-based, and idle peers may be closed by outbound-queue backpressure during a long tick advance (the test treats that as expected and only pins "no resurrection" plus "a fresh join succeeds").

## 6. Incident procedure

1. Stop accepting new clients; keep the process for logs if it is safe.
2. Capture `scripts/collect_logs.sh` (see [[103 - Troubleshooting and Support Bundles]]) and the server log.
3. Note the last good backup, the crash time, and whether the save checksum drifted.
4. Restart from the backup; do not overwrite the failed save until it is copied aside.
5. File the incident with the bundle, route/step, and whether it reproduces on load.

## 7. Known gaps

- Logout, kick, persisted account bans, expiring bans, single-address IP bans,
  and a raw `list_bans` command are implemented. CIDR/network bans,
  `created_by`, and a served IP-ban command are not; treat the auth path as
  co-op-friendly rather than hostile-internet hardened.
- The 24-hour four-player run has not been recorded on release hardware.
- No external crash reporter; logs and the support bundle are the current evidence path.
- Steam/transport packaging is covered by [[101 - Phase 8 Release Readiness]].

## 8. Related

- [[05 - Multiplayer]] — protocol, roles, time votes, authority.
- [[87 - Save Schema Freeze]] — save versions and compatibility rules.
- [[89 - Phase 6 Exit Summary]] — what the Phase 6 evidence proves.
- [[101 - Phase 8 Release Readiness]] — release gates.
- [[103 - Troubleshooting and Support Bundles]] — log capture.
