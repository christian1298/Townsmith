---
title: Dedicated Server Runbook
project: Townsmith
status: active
updated: 2026-12-26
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
cargo run --release -p townsmith-server -- --move-smoke
# SERVER_MOVE status=ok placed=1 incomplete=1 moved=1 overlap=1 policy=1 funds=1 unauthorized=1 save=1 reload=1 checksum=<hex>
cargo run --release -p townsmith-server -- --batch-move-smoke
# SERVER_BATCH_MOVE status=ok placed=1 mixed=1 rollback=1 duplicate=1 limit=1 empty=1 incomplete=1 lock=1 policy=1 readonly=1 unauthorized=1 idempotent=1 save=1 reload=1 checksum=<16 hex>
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

`townsmith-server --version --json` (or `--json --version`) prints one
deterministic compact JSON line instead and exits `0`:

```text
{"status":"ok","version":"0.1.0","commit":"a1d9a10","dirty":false}
```

The key order is fixed (`status`, `version`, `commit`, `dirty`) and `dirty` is
a JSON boolean. Both forms use the same resolved identity, and no secret or
path is emitted. The version is the workspace crate version, the commit is the
surrounding checkout's short SHA, and `dirty=1` means tracked or untracked
edits exist. A packaged binary with no checkout reports `commit=unknown
dirty=0`. `TOWNSMITH_VERSION`, `TOWNSMITH_COMMIT`, and `TOWNSMITH_DIRTY`
override the detection, which is how release builds stamp a clean identity.
`--dry-run` (`./scripts/package_build.sh --dry-run DIR`) writes the same values
to `version.json` next to each exported binary.

Version mode is strict: only `--version` and one optional `--json` are accepted,
in any order. Duplicate `--version`/`--json`, `--version=VALUE`,
`--json=VALUE`, unknown flags, positionals, and extra or dangling values exit
`2` with `SERVER_VERSION status=error code=version.argument_invalid error=…`
on stderr (error detail bounded to 512 characters) and nothing on stdout. A
version invocation never binds a listener, loads a save, or writes a file;
`--help` keeps its existing precedence and usage output.

`scripts/version.sh` resolves the same fields for build and package scripts:

```bash
./scripts/version.sh
# version=0.1.0 commit=a1d9a10 dirty=0
./scripts/version.sh --json
# {"version":"0.1.0","commit":"a1d9a10","dirty":false}
```

The default text form is unchanged and remains the input for
`scripts/package_build.sh` and `scripts/build_godot_ext.sh`. `--json` emits one
compact JSON line with fixed key order (`version`, `commit`, `dirty`); `dirty`
is a JSON boolean. Both forms honor the environment overrides and the same
git/no-git fallback (`commit` is `"unknown"` and `dirty` is `false` without a
checkout). Only no arguments or a single `--json` are accepted: unknown
arguments, stray positionals, `--json=value`, and duplicate `--json` exit `2`
with a message on stderr and nothing on stdout. An invalid
`TOWNSMITH_DIRTY` (anything other than `0` or `1`) or a missing workspace
version also exits `2`. `scripts/smoke_version.sh` covers text and JSON output,
overrides, clean/dirty temp repositories, no-git fallback, and invalid
arguments.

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

### Package build JSON

`scripts/package_build.sh --json` prints one compact object on stdout
instead of the text markers; the build itself is unchanged:

```text
{"status":"ok","package":"townsmith","version":"0.1.0","commit":"a1d9a10","dirty":false,"mode":"export","target":"linux","presets":2,"templates":"yes","godot_version":"4.7.2.stable.official","artifacts":["build/linux/townsmith.x86_64"],"file_count":2,"total_bytes":95157216,"checksum":"sha256:..."}
```

- `mode` is `check`, `dryrun`, or `export`; `target` is `linux`, `windows`,
  `all`, or `dryrun` for a dry run.
- `artifacts` is the sorted list of repo-relative exported binaries (empty for
  check and dry-run). There are no timestamps or absolute paths.
- `file_count`, `total_bytes`, and `checksum` aggregate the `manifest.json`
  entries. `checksum` is the single-file sha256, otherwise the sha256 of the
  sorted `<target>/<path>:<sha256>` lines, or `null` with no files.
- Failures print `{"status":"error","code":"...","message":"..."}` on stdout
  and keep the text-mode exit code. Argument errors (duplicate flags or
  targets, `--json=VALUE`, unknown flags, extra positionals) exit `2` with a
  bounded stderr message and nothing on stdout.
- `--self-test` runs fixture builds in a temp directory (stub Godot and version
  source) and prints `PACKAGE_BUILD_JSON_SELFTEST cases=N status=ok`.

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
| `--json` | Print the same fields as JSON plus `uptime`, `bytes`, `last_save_unix`, `save_path`, `updated_unix`, `pid`, `pid_alive`, `tps_window_size`, `tps_samples`, `tps_avg`, `tps_min`, `tps_max`, `stale`, `heartbeat_error`, `save_footprint`, `content`, `auth`, `bans_configured`, and `tls_enabled`. |
| `--status-file PATH` | Read (or, with `--listen`, write) this heartbeat instead of the default |
| `--save PATH` | Use `<PATH>.status.json` as the default heartbeat path |

```text
SERVER_STATUS status=ok version=0.1.0 commit=a1d9a10 tick=42 day=1 clients=2 agents=0 cohorts=0 population=3277 tps=0.4 save=world.json pid=12345 pid_alive=true tps_window_size=12 tps_samples=5 tps_avg=0.420 tps_min=0.310 tps_max=0.520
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
- **PID liveness:** `pid` is the server process recorded in the heartbeat;
  `pid_alive` is checked at read time against `/proc/<pid>` on Linux
  (`true` when that process entry exists, `false` for zero/a missing process,
  `-`/`null` when the platform or procfs cannot answer safely). It reports
  only that a process exists, not that it is the original server (PID reuse
  is not ruled out), and an absent PID alone does not turn a fresh heartbeat
  stale. The liveness result is never self-reported in the heartbeat file.
- **Bounded TPS trend (2026-12-29):** the listener keeps a fixed 12-sample ring
  (one sample per heartbeat interval, capacity `tps_window_size=12`).
  `tps_samples` is the filled count; `tps_avg`, `tps_min`, and `tps_max` are
  derived from those samples rounded to three decimals, and are `-`/`null`
  until the first measured interval (`tps_samples=0`) rather than fabricated.
  `tps` keeps its existing last-window meaning. Memory is bounded and the
  heartbeat format version stays additive-compatible: old heartbeats without
  trend fields load as an empty window. A rolled-back tick count saturates to
  a zero-rate sample instead of underflowing.

The smoke starts a real listener, reads a fresh `ok`, validates the JSON shape,
stops the server, ages the heartbeat with `touch`, and checks the `partial` and
usage exits:

```bash
./scripts/smoke_server_status.sh
SERVER_STATUS_SMOKE status=ok ok=1 partial=1 json=1 stale=1
```

The smoke's fresh-status check also validates `pid` against the live server
process, `pid_alive=true`, the bounded `tps_window_size=12`, and that empty
trend samples keep `tps_avg`/`tps_min`/`tps_max` null. Unit tests in
`crates/server/src/status.rs` and `crates/server/tests/status_cli.rs` cover
PID liveness (current/alive, zero, missing, and unsupported fallback
semantics), ring wrap/count/min/max/average rounding, backwards ticks, legacy
heartbeat parsing, and additive JSON/marker output.

`./scripts/smoke_journal_summary.sh` covers the read-only `--journal-summary --journal-dir DIR [--json]` mode end to end (`JOURNAL_SUMMARY_SMOKE status=ok …`), including failure codes, JSON/human determinism, read-only files, and the unchanged `--journal-check` JSON and marker forms.

`townsmith-server --journal-check --journal-dir DIR [--json]` is the validate-only journal check. It never creates, repairs, closes, rewrites, or rotates `DIR/world.journal` (it checks a scratch copy), never binds a listener, and exits `0` on success. Without `--json` it prints the historical line `SERVER_JOURNAL status=ok entries=N next_seq=N` byte-for-byte; with `--json` stdout carries one deterministic single-line object with stable key order:

```bash
townsmith-server --journal-check --journal-dir /srv/townsmith --json
# {"status":"ok","path":"/srv/townsmith/world.journal","entries":2,"next_seq":3,"bytes":231,"recovery":"journal.unclosed"}
```

Keys are `status`, `path`, `entries`, `next_seq`, `bytes`, and `recovery` (`journal.unclosed`, `journal.truncated`, `journal.snapshot_fallback`, or `journal.clean`); `entries`/`next_seq`/`bytes` describe the validated prefix. Missing or corrupt journals exit `2` with the stderr marker `SERVER_JOURNAL status=error code=<stable> error=<msg>`; with `--json` stdout also carries `{"status":"error","code":"<stable>","error":"<msg>"}` whose `error` is bounded to 512 characters (longer details end in `...`), while missing directories stay missing and corrupt bytes stay untouched. Journal-check flags are strict and order-independent: only `--journal-check`, one `--journal-dir DIR`, and at most one `--json` are accepted; `--flag=VALUE` spellings, duplicate `--json`, unknown flags (including `--listen`), and positionals exit `2` with `journal.argument_invalid` (and one JSON error object on stdout when an exact `--json` was supplied). Usage without `--journal-dir` is `journal.dir_required`. To check then serve, run the validate-only invocation first, then start the listener with its own flags; `--journal-check` always takes precedence over modes it no longer accepts.

**Save-storage footprint (2026-12-31).** `--status` computes an additive
read-only `save_footprint` from the heartbeat's recorded `save_path`, using
metadata-only lookups (never opening or rewriting save contents) for the
primary, `<save>.bak`, and `.bak.1`–`.bak.10` rotations. It is bounded to 12
sorted `files[]` rows and reports `status` (`ok|partial|unset|unavailable`),
`reason`, `primary_bytes`, `backup_count`, `backup_bytes`, `total_bytes`, and
per-file `role/name/path/bytes/error`; missing or unreadable values stay
`null`, and a missing primary is `partial`/`primary_missing` rather than a fake
zero. A valid 255-byte primary basename still scans `ok`: derived `.bak`/`.bak.N`
candidates that would exceed the 255-byte component limit are treated as absent
rather than unreadable. Human output appends `save_footprint=… save_primary_bytes=… save_backup_count=… save_backup_bytes=… save_total_bytes=… save_footprint_reason=… save_footprint_files=…`; existing heartbeat fields, exit codes and stale/partial behavior are unchanged.

**Content and auth identity (2026-12-19).** The listener records privacy-safe
identity from its in-memory world and process configuration only: `content`
(`{"kind":"base"|"live"|"read_only","pack":…,"version":…,"checksum":…}`), `auth`
(`--accounts` enabled), `bans_configured` (`--bans` installed), and
`tls_enabled` (`--tls-cert`/`--tls-key`). A base-only world reports
`kind=base` with null pack/version/checksum; a live pack reports the exact
`SERVER_CONTENT_LIVE` pack id, version, and `blake3:<hex>` checksum. A D-035
read-only world reports `kind=read_only` with its retained saved identity for
diagnostics only; it is never reported as served `live` content. No save
file is loaded, no secret or account fact is printed, and `--status` never
writes. Human output appends
`content=… content_pack=… content_version=… content_checksum=… auth=… bans_configured=… tls_enabled=…`
(unknown `-`, booleans `true|false|-`). Legacy heartbeats without these fields
still load as explicit `null`/unknown; heartbeat format version stays `1` and
existing fields, exit codes, and stale/partial behavior are unchanged.
`./scripts/smoke_server_status_identity.sh` covers live content, auth/bans,
legacy null handling, and JSON shape (`SERVER_STATUS_IDENTITY_SMOKE …`).

## 3. Monitor

| Signal | Where | Action |
|---|---|---|
| Tick advancing | server log / `server_status` | If stalled, capture logs and restart into the last good save |
| Live process snapshot | `townsmith-server --status [--json]` | `partial` or `-` means the heartbeat is missing/stale; check the process and `--status-file` |
| Journal summary (read-only) | `townsmith-server --journal-summary --journal-dir DIR [--json]` | Exit `0` prints `SERVER_JOURNAL_SUMMARY status=ok …` (or one stable-key JSON object); exit `2` prints a stderr `status=error code=journal.*` marker. Never creates, repairs, closes, rewrites, or rotates the journal; missing/malformed/truncated/future-version/oversized fail closed (`journal.missing`, `journal.header_incomplete`, `journal.header_invalid`, `journal.unsupported_version`, `journal.truncated`, `journal.checksum_mismatch`, `journal.file_too_large`, …). See [[82 - Journal and Rollback]] |
| Journal check (validate-only) | `townsmith-server --journal-check --journal-dir DIR [--json]` | Exit `0` prints `SERVER_JOURNAL status=ok entries=N next_seq=N` (or one stable-key JSON object `{status,path,entries,next_seq,bytes,recovery}`); exit `2` prints a stderr `status=error code=journal.*` marker and, with `--json`, a bounded stdout `{status:"error",code,error}` object (error max 512 chars). Strict flags reject `=`, duplicate `--json`, unknown flags, and positionals; never creates, repairs, or closes journal files. See [[82 - Journal and Rollback]] |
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
./scripts/soak_24h.sh --smoke --json   # one compact JSON object on stdout
./scripts/smoke_soak_24h.sh
```

Expect:

```text
SOAK_24H status=ok rounds=2 ok=8 failed=0 restarts=0
SOAK_24H_SMOKE status=ok clients=4 server=ok report=<path>
```

The report (`soak_report.json` / `.md`) contains duration, rounds, client results, peak RSS, final checksum, and restart events. A real 24-hour run is still **external evidence**; the smoke only proves the harness.

`--json` suppresses both text markers and prints exactly one compact object with sorted keys on stdout (no timestamps or paths); the report files are still written:

```json
{"clients_failed":0,"clients_ok":8,"final_checksum":"ff5d366332d89543","hours":0.0084,"peak_rss_mb":13.8,"rounds":2,"server_restarts":0,"status":"ok"}
```

The keys mirror `soak_report.json`. `status` is `failed` when any client failed, exactly like the text marker, and the exit status does not change. A runtime failure prints a bounded `{"status":"error","code":"<code>","message":"<bounded text>"}` object plus the bounded stderr diagnostic. Argument errors exit 2; unknown flags, duplicate flags, `--json=VALUE`, and stray positionals are rejected.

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

### Verify a save or the whole chain before restoring

| Command | Role | Effect |
|---|---|---|
| `--verify-save PATH` | single file | Reads the named file **directly** (no `.bak` fallback), runs every loader check, recomputes the world checksum, and writes nothing. |
| `--verify-save PATH --json` | single file | Same report as one deterministic single-line JSON object: `status`, `version`, `content`, `placements`, `roads`, `citizens`, `buildings`, `tick`, `checksum`, and `bytes`. |
| `--verify-all --save PATH` | primary + chain | Inventories the primary, `.bak`, and `.bak.1`…`.bak.10` that exist, prints a SHA-256 and verify status per file, and classifies the chain. |
| `--verify-all --save PATH --json` | primary + chain | Same report as one JSON object: `status`, `files`, `verified`, `unverified`, `primary`, `newest`, `checksum`, and a newest-first `chain` array. |

```bash
./townsmith-server --verify-save /srv/townsmith/world.json.bak.1
./townsmith-server --verify-save /srv/townsmith/world.json.bak.1 --json
./townsmith-server --verify-all --save /srv/townsmith/world.json
```

`--verify-save` prints:

```text
SERVER_VERIFY status=ok version=1 content=base placements=0 roads=0 citizens=3277 buildings=131 tick=0 checksum=<hex> bytes=576
```

An invalid file prints `SERVER_VERIFY status=error path=… code=save.* error=…`
and exits 1; with `--json`, stdout carries one bounded error object
`{status:"error", path, code, error}` (detail capped at 512 characters) while
the human marker stays on stderr. Unusable arguments (`--verify-save` with no
PATH, duplicate flag, `--verify-save=PATH`, or an unexpected argument) exit 2
with `code=verify_save.usage` (JSON error on stdout when `--json` was
requested). Because saves do not store a checksum field, the printed checksum
is recomputed from the restored state: compare it with the checksum the server
logged when that save was written. Verification also accepts any file in the
rotation chain (same format) and stops before any listener is opened.

### Inspect a save without serving

```bash
./townsmith-server --stats --save /srv/townsmith/world.json
./townsmith-server --stats --save /srv/townsmith/world.json --json
```

`--stats` loads the named save read-only (no `.bak` fallback, no listener, no
rotation, no writes) and prints one line:

```text
SERVER_STATS status=ok version=1 content=base bytes=2102 buildings=131 roads=0 placements=1 population=3277 districts=0 checksum=70a7cee6ef0af6ee
```

`--json` prints the same fields as an object. A missing or corrupt save prints
`SERVER_STATS status=error path=… code=save.* error=…` and exits 1; omitting
`--save` exits 2 with `code=save.path_missing`. `districts` is always 0 today
because the save format does not persist district state. Use `--verify-save`
when the question is "is this file restorable?" and `--stats` when it is "what
is in it?".

To check a save's recorded live pack identity against the packs on disk before
starting a live-pack server:

```bash
townsmith-content save inspect /srv/townsmith/world.json \
  --content-dir /srv/townsmith/content/mods --json
```

`--content-dir` accepts one pack directory or a pack directory container and
prints `SAVE_CONTENT status=ok|missing|mismatch reason=… code=… dir=…
saved_pack_id=… saved_version=… saved_checksum=… resolved_pack_id=…
resolved_version=… resolved_checksum=… detail=…`; `--json` adds a
`content_check` object. Exit `0` means the identities match (or both are
base-only), `1` means `missing`/`mismatch` after printing the report, and `2`
means an option usage error. The command is read-only: it never rewrites the
save, downloads packs, or executes anything. See [[93 - Live Content and Save Identity]]
for the reasons and test coverage.

`--verify-all` uses the same discovery rule as
`scripts/rollback_check.sh` and `--save-rotate`: only files that exist, newest
first, in the order `world.json`, `world.json.bak`, `world.json.bak.1` …
`world.json.bak.10`. Numbered files outside the 10-generation window are
ignored. It prints one `SERVER_VERIFY_ALL_FILE` line per file, then exactly one
marker:

```text
SERVER_VERIFY_ALL status=degraded files=4 primary=error newest=world.json.bak checksum=<sha256>
```

With `--json` there are no marker lines on stdout; the command prints one
compact JSON object in stable key order, so repeated runs over an unchanged
directory are byte-identical:

```json
{"status":"ok","files":3,"verified":3,"unverified":0,"primary":"ok","newest":"world.json","checksum":"<sha256>","chain":[{"generation":0,"role":"primary","path":"world.json","bytes":2102,"sha256":"<sha256>","verify":"ok"}]}
```

`chain` is the file array in discovery (newest-first) order, with one object per
existing file carrying `generation`, `role`, `path`, `bytes`, `sha256`, and
`verify` (`ok` or the stable `save.*` error code). Failed entries also carry a
bounded `error` message (at most 512 characters); successful entries omit it.
`files` is the total count, and `verified`/`unverified` split it by `verify`.
`newest`/`checksum` are `-` when nothing verifies.

- `status=ok` — the primary verifies; exit 0.
- `status=degraded` — the primary does not verify, but a backup does; exit 1.
- `status=failed` — nothing verifies; exit 2.
- Usage errors print `SERVER_VERIFY_ALL status=error code=verify_all.usage …` on
  stderr and exit 3. With `--json`, stdout also carries one structured error
  object: `{"status":"error","code":"verify_all.usage","error":"<bounded detail>"}`.

`checksum` is the SHA-256 of `newest`, the newest verified file; `newest=-` and
`checksum=-` when nothing verifies. The report is read-only: it never writes,
renames, or deletes a file, and it exits before any listener or autosave. The
file cap (`MAX_SAVE_BYTES`) applies unchanged: an oversized file is reported as
an unverified entry (`verify=save.invalid_json`, `sha256=-`) without buffering
its contents.

### Activation set in the save

A world where a placed package declared dependencies carries one optional
top-level `activation` object: the dependency-first package ids, content
hashes, and contributed definitions. A base-only world omits the field, so old
saves and base-only saves stay byte-identical. The field is authoritative:
do not edit or delete it by hand.

On restart, configure the **same** `--blueprint-library` that produced the
save. If a recorded package (or one of its definitions) is missing, startup
fails closed with code `activate.missing` and names the missing id; the
placement is not re-charged and no definition is silently dropped. Restore the
package into the library, or restore a backup from before its removal.

## 5b. Moderation commands

With `--accounts` and `--bans PATH` installed, an **Admin** session can moderate
over the protocol; nothing is accepted from a client-supplied role.

| Command | Fields | Effect |
|---|---|---|
| `logout` | — | Ends the caller's session and revokes every generation of its token; `resume` then fails with `resume.revoked`. |
| `kick` | `player_id`, optional `reason` | Disconnects that player, revokes their token family, and answers `kick_report`. |
| `ban` | `account_id` (`local:<id>`), optional `reason` (1–200 chars) | Writes the ban to the ban file **first** with `created_by` set to the caller's server-known account id (or stable `admin` fallback), then installs it. A client-supplied `created_by` field is ignored. The live session is evicted on its next command and a fresh join is refused with `auth.banned`. Answers `ban_report`. |
| `unban` | `account_id` | Removes the entry, persists, and lets the account join again. A revoked token stays revoked until a fresh login. |
| `ban_ip` | `ip` (IPv4/IPv6 literal), optional `reason` (1–200 chars), optional `duration` (`30m`, `24h`, `7d`, `never`) | Normalizes the address (IPv4-mapped IPv6 collapses, whitespace trimmed), writes the IP ban to the ban file **first** with `created_by` set to the caller's server-known account id (or stable `admin` fallback), then installs it. The live session from that address is evicted on its next command and a fresh `auth_join`/`resume` is refused with `auth.banned`. Answers `ip_ban_report`. A malformed address is `ban.ip_invalid` with no state change; a malformed duration is `ban.duration_invalid`. |
| `unban_ip` | `ip` | Removes the normalized IP entry, persists, and lets that address join again. Answers `ip_ban_report`. An absent address is a `changed=false` no-op. |
| `list_bans` | — | Returns one bounded page (50 records) of installed identity **and** IP bans. Identity bans come first (ascending account id), then IP bans (ascending normalized-address text); every record has `reason`, `created_at`, `expires_at` (absent means permanent), and optional `created_by` (the acting admin account id, `cli`, or `admin`; absent for legacy records). Expired entries are pruned before the reply, and `truncated` says more records exist than fit. Never journaled. |
| `--ban-list [PATH] [--json]` | CLI, no listener | Validates the ban file exactly like startup. Without `--json`, prints one `BAN account=… created_at=…[ created_by=…] reason="…" expires=<unix\|never>` line per identity ban, one `BAN_IP ip=… created_at=…[ created_by=…] reason="…" expires=<unix\|never>` line per exact-host IP ban, one `BAN_CIDR cidr=… created_at=…[ created_by=…] reason="…" expires=<unix\|never>` line per CIDR range, then `SERVER_BANS status=ok bans=N ip_bans=M file=PATH`. With `--json`, prints one deterministic JSON object instead (see below). Expired entries are omitted in both forms. A missing file prints `bans=0 file=missing` (or `missing: true`) and exits 0; a corrupt or insecure file exits 2. `PATH` may be omitted when `--bans PATH` is given. Does not need `--accounts`. |
| `--ban-add ACCOUNT_ID --bans PATH [--json]` | CLI, no listener | Appends one identity ban (optional `--reason TEXT`; `--ban-reason` remains as the legacy spelling) and, without `--json`, prints `SERVER_BAN_ADD status=ok account=… bans=N path=…` and exits 0. With `--json`, prints one deterministic object: `{"status":"ok","account_id":"…","expires_at":null,"bans":N,"path":"…"}` (`expires_at` is `null` when permanent). |
| `--ban-remove ACCOUNT_ID --bans PATH [--json]` | CLI, no listener | Removes one identity ban and prints `SERVER_BAN_REMOVE status=ok removed=0\|1 bans=N`. Removing an absent ban is a no-op with exit 0 and never rewrites the file. With `--json`, prints `{"status":"ok","account_id":"…","removed":true|false,"bans":N,"path":"…"}`. |
| `--ban-ip ADDR\|CIDR --bans PATH [--json]` | CLI, no listener | Appends one exact-host or range IP ban with the same `--reason` and `--for` options and, without `--json`, prints `SERVER_BAN_IP status=ok ip=… expires=<unix\|never> ip_bans=N path=…` and exits 0. Bare addresses are stored as host routes (`/32`/`/128`); `192.0.2.0/24` and `2001:db8::/32` are accepted. IPv4-mapped IPv6 (`::ffff:1.2.3.4`, `::ffff:192.0.2.0/120`) and surrounding whitespace normalize to IPv4; an invalid address exits 2 with `ban.ip_invalid`, and a malformed prefix exits 2 with `ban.cidr_invalid`. With `--json`, prints `{"status":"ok","kind":"ip"|"cidr","address":"…","expires_at":null|UNIX,"ip_bans":N,"path":"…"}`. |
| `--ban-remove-ip ADDR\|CIDR --bans PATH [--json]` | CLI, no listener | Removes one exact IP/host-route or range key after the same normalization, prints `SERVER_BAN_IP_REMOVE status=ok removed=0\|1 ip_bans=N`, and exits 0. Removal is exact-key only: removing `192.0.2.5` leaves `192.0.2.0/24`, and removing the range leaves exact hosts inside it. An absent key is a no-op that never rewrites the file. With `--json`, prints `{"status":"ok","kind":"ip"|"cidr","address":"…","removed":true|false,"ip_bans":N,"path":"…"}`. |

Expiry/flag rules:

- `--for` accepts `30m`, `24h`, `7d`, or `never` (case-insensitive `never`, whole units only, non-zero). Without it a ban is permanent. Served `ban_ip` accepts the same string in its `duration` field; the parser is shared with the CLI.
- `--ban-minutes N` (1–525600) remains as the legacy equivalent; `--for` and `--ban-minutes` are mutually exclusive, as are `--reason` and `--ban-reason`.
- Expired entries no longer block and are dropped when the file is loaded with the server clock and pruned again on every write. A legacy file with no expiry, no `ip_bans` key, and no `created_by` field re-saves byte-identically.
- `created_by` attribution: served `ban`/`ban_ip` persist the authenticated admin account id (or `admin` fallback); `--ban-add`/`--ban-ip` persist `cli`. A present value is trimmed, must be 1–128 printable ASCII characters without whitespace, and an empty/invalid/oversized value is rejected without rewriting the file. Legacy records without the field stay valid and omit it on rewrite; a manually supplied valid value is preserved.

Offline ban-list JSON (`--ban-list [PATH] --json` or `--ban-list --bans PATH --json`) is additive to the text view and writes exactly one line with stable keys: `{"status":"ok","file":"/path/bans.json","missing":false,"counts":{"identity":1,"ip_exact":1,"ip_cidr":1},"identity_bans":[{"account_id":"local:…","reason":"…","created_at":0,"expires_at":null,"created_by":"cli"}],"ip_bans":[{"kind":"ip","address":"203.0.113.7","reason":"…","created_at":0,"expires_at":1796003600,"created_by":"cli"},{"kind":"cidr","address":"192.0.2.0/24","reason":"…","created_at":0,"expires_at":null}]}`.
`identity_bans` is in ascending account-id order and `ip_bans` is in canonical-network order (the exact text-list order, with `kind` `ip` for a bare host address and `cidr` for a range). `counts` has `identity`, `ip_exact`, and `ip_cidr`; `ip_bans` total is `ip_exact + ip_cidr`. `expires_at` is always present and `null` for a permanent ban; optional `created_by` is omitted when the record has no actor. A missing file prints the same object with `"missing":true` and the three counts at `0` plus empty arrays, creates nothing, and exits 0. Newlines and quotes in reasons are JSON-escaped by the serializer. Argument handling is strict: `--ban-list=PATH`, `--bans=PATH`, `--json=VALUE`, repeated `--ban-list`/`--bans`/`--json`, `--ban-list PATH` combined with `--bans PATH`, and unknown arguments exit 2 with `SERVER_BANS status=error code=account.argument_invalid`; with `--json`, stdout also carries `{"status":"error","code":"…","error":"…"}` with the error text bounded to 512 characters. The same stderr marker and stdout error object (code `ban.file_insecure` for a group/other-readable file, or the parse code for malformed JSON) apply to corrupt/insecure files, exiting 2. No hash, password, or secret is ever emitted.

Offline ban-mutation JSON (`--ban-add`, `--ban-remove`, `--ban-ip`, `--ban-remove-ip` with `--json`) is additive to the four text markers and never changes text output or exit codes. With `--json`, success prints exactly one compact deterministic line on stdout with no human marker and exits 0: `--ban-add` → `{"status":"ok","account_id":"local:…","expires_at":null|UNIX,"bans":N,"path":"…"}`; `--ban-remove` → `{"status":"ok","account_id":"local:…","removed":true|false,"bans":N,"path":"…"}`; `--ban-ip` → `{"status":"ok","kind":"ip"|"cidr","address":"<normalized host or CIDR>","expires_at":null|UNIX,"ip_bans":N,"path":"…"}`; `--ban-remove-ip` → `{"status":"ok","kind":"ip"|"cidr","address":"<normalized host or CIDR>","removed":true|false,"ip_bans":N,"path":"…"}`. `expires_at` is `null` for a permanent ban; `kind` and normalized `address` match the ban-list JSON naming (a bare host has no `/prefix`, a range includes it); `created_by` remains `cli` in the file but is not emitted. Removing an absent record yields `removed:false`, never rewrites the file, and removing from a missing file never creates it. `--json` is accepted in any flag position alongside `--bans PATH`, `--reason`/`--ban-reason`, and `--for`/`--ban-minutes`; argument handling is strict and rejects `--ban-*=VALUE`/`--bans=VALUE`/`--json=VALUE`, duplicate or combined mode flags, duplicate `--bans`/`--json`/option flags, unknown flags, and missing or dangling values before any read or write, exiting 2 with the command's `SERVER_BAN_ADD`/`SERVER_BAN_REMOVE`/`SERVER_BAN_IP`/`SERVER_BAN_IP_REMOVE status=error code=account.argument_invalid` stderr marker. When `--json` is requested, every usage, validation, corrupt/insecure-file, duplicate, or write failure also prints one bounded stdout error object `{"status":"error","code":"…","error":"…"}` (error text capped at 512 characters, JSON-escaped, newlines/control characters included) on the same line as the stderr marker; text mode keeps stdout empty on errors. Invalid ids keep `account.id_invalid`, invalid addresses/prefixes keep `ban.ip_invalid`/`ban.cidr_invalid`, insecure files keep `ban.file_insecure`, and the failed command never rewrites or creates the target file.

CIDR range syntax and limits:

- `--ban-ip` and `--ban-remove-ip` accept a bare address or `address/prefix`: `192.0.2.0/24`, `2001:db8::/32`. A bare address is a host route internally, so exact and range records use one matching path.
- The host bits after the prefix must be zero (`192.0.2.5/24` is rejected). The mask length must fit the family (`/32` v4, `/128` v6), and the range may be no wider than `/8` for IPv4 or `/16` for IPv6.
- A malformed prefix is rejected at the CLI and when the ban file is loaded, with `ban.cidr_invalid`; a non-address is `ban.ip_invalid`. The failed command does not rewrite the file.
- Overlaps are allowed. A peer is denied when any active record contains it, independent of insertion order, with the same generic `auth.banned` as an exact ban; the response never says which record matched.
- Exact and range keys are independent for removal: removing an exact host does not remove a covering range, and removing a range does not remove exact hosts inside it. Remove each key explicitly.

Rules and limits:

- All commands require a completed `auth_join`; `kick`/`ban`/`unban`/`ban_ip`/`unban_ip`/`list_bans` additionally require the `admin` role. A non-admin gets `role.forbidden` before any address or duration validation, so there is no validation oracle.
- `ban`/`ban_ip`/`unban`/`unban_ip`/`list_bans` without `--bans`, or on a server without `--accounts`, is rejected with `ban.file_required`.
- The ban file is process configuration, not save data: it is never part of the
  world checksum and never travels in a save. It is written through `.tmp` +
  atomic rename at mode `0600`; a corrupt or group-readable file fails closed at
  startup.
- The offline CLI modes are operator tooling: each runs before any load or
  bind and exits 0 (success or no-op) or 2 (parse/validation failure). They need
  no `--accounts` and never print a hash or secret.
- **A running server holds the ban list in memory.** An out-of-band `--ban-list`/
  `--ban-add`/`--ban-remove`/`--ban-ip`/`--ban-remove-ip` edit is not seen by a
  live process until it restarts; served `ban`/`unban`/`ban_ip`/`unban_ip` is
  the live path. Stop the server, or expect to restart it, when you use the CLI.
- **IP bans are checked before credentials.** An unexpired `ip_bans` entry
  rejects `auth_join` and `resume` from that address with `auth.banned`, and a
  live session from the address is evicted on its next non-exit command.
  Identity bans remain checked only after a password or token verifies.
  `list_bans` reports both kinds; `ban_ip`/`unban_ip` are the served management
  path and use the same file and atomic write as the offline CLI.
- Removing a line from the file by hand works only after a restart; prefer
  `unban`/`unban_ip`. The served list is one 50-record page, identity first
  then IP; a busy ban file needs the offline `--ban-list` for the full set.

`./scripts/smoke_served_bans.sh` drives the whole served path over real loopback
TCP in one process (Admin, victim, refused reconnect, post-unban reconnect) and
prints `SERVED_BANS status=ok admin=1 ip=1 evict=1 reject=1 list=1 unban=1 deny=1`.
It writes only a temporary ban file and needs no accounts file on disk.
  `--ban-add`/`--ban-remove` edit is not seen by a live process until it
  restarts; served `ban`/`unban` is the live path. Stop the server, or expect to
  restart it, when you use the CLI.
- **IP bans are checked before credentials.** An unexpired exact-host or CIDR
  `ip_bans` record rejects `auth_join` and `resume` from a covered address with
  `auth.banned`, and a live session from the address is evicted on its next
  non-exit command. Identity bans remain checked only after a password or token
  verifies. The served `list_bans` and `ban` commands still cover identity bans
  only; manage IP bans with the offline CLI and restart the process.
- Removing a line from the file by hand works only after a restart; prefer
  `unban` or the offline CLI.

### Reconnect stress

`crates/server/tests/four_client_reconnect.rs` covers the session boundary in one deterministic test: four clients join, all four disconnect and resume inside the grace window, every resume rotates the token, a second resume rotation is stable, a superseded token replay revokes the family, a client past the 300-tick grace window is refused (`resume.expired` or `resume.unknown`), and a fresh join still succeeds. It injects the auth clock and advances ticks with commands, so it never sleeps.

```bash
./scripts/smoke_reconnect_stress.sh          # 3 runs, ~50 s
RECONNECT_STRESS clients=4 rounds=3 status=ok
```

The repetitions catch ordering leaks rather than timing. Two limits are deliberate: the grace window is tick-based, and idle peers may be closed by outbound-queue backpressure during a long tick advance (the test treats that as expected and only pins "no resurrection" plus "a fresh join succeeds").

## 5c. Wave 91 server additions (2026-12-31)

- **Missing-content read-only load (`--accept-missing-content`).** Pass this opt-in flag to load a content-bound save whose recorded live pack is missing or mismatched from the configured pack. The server retains the recorded identity, resolves no mismatched runtime content, prints `SERVER_CONTENT_READ_ONLY status=ok mode=read_only content_read_only=true reason=missing|mismatch pack=<id> version=<v> checksum=<blake3:…>`, and refuses every save or mutating command with stable code `content_read_only`; journal rollback preview/apply also return `content_read_only`, and the heartbeat reports `kind=read_only` with the retained saved identity. Strict loads remain fail-closed (`save.content_missing`/`save.content_mismatch`/`save.content_identity_missing`), base-only saves stay byte-identical, and no pack is downloaded, installed, remapped or substituted. The exact content-dependent simulation freeze list remains Q-129.
- **Offline save comparison.** `townsmith-content save diff <save-a> <save-b> [--json]` compares two existing saves read-only without writing either file. Text prints `SAVE_DIFF status=ok changed=<0|1> …` with bounded `SAVE_DIFF_STORE` and `SAVE_DIFF_CHANGE` details; JSON includes deterministic `a`, `b`, changed flags, all eight store summaries and a bounded `changes[]` list (64 entries, paths capped at 256 chars). Inputs are capped at 512 MiB; malformed/missing inputs fail with stable `save.*` codes and exit 1, usage exits 2, and a successful comparison with differences still exits 0.
- **Per-IP failed-attempt budget.** Failed TLS handshakes, rejected pre-auth `hello`/`auth_join`/`resume` and pre-auth deadline expiries are charged per canonical peer IP (IPv4-mapped IPv6 collapses to IPv4) at 10 failures per 60 s window with a 4,096-entry bounded map. Exhaustion rejects new connections or the next pre-auth frame with `auth.rate_limited`; successful auth, `not_hello` probes and already-authenticated sessions are unaffected, and existing 16/IP + 256-global pre-auth caps and per-name cooldown stay unchanged. Details and tests are in [[83 - Remote Transport and Authentication]] and D-054.

### Offline account management (2026-12-20)

Account changes are operator actions on the 0600 account file; the running server holds its loaded store in memory, so stop the server (or restart it) after an offline edit.

```bash
townsmith-server --account-add "Display Name" --accounts /srv/townsmith/accounts.json
townsmith-server --account-add "Display Name" --accounts /srv/townsmith/accounts.json --role viewer
TOWNSMITH_ACCOUNT_PASSWORD=... townsmith-server --account-add "Display Name" \
  --accounts /srv/townsmith/accounts.json --role admin --json
townsmith-server --account-list --accounts /srv/townsmith/accounts.json
townsmith-server --account-list --accounts /srv/townsmith/accounts.json --json
townsmith-server --account-remove "Display Name" --accounts /srv/townsmith/accounts.json
townsmith-server --account-set-role "Display Name" admin --accounts /srv/townsmith/accounts.json --json
```

- Output is hash-free and secret-free. Add prints `SERVER_ACCOUNT_ADD`, list is sorted by account id (`SERVER_ACCOUNT_LIST`), remove prints `SERVER_ACCOUNT_REMOVE`, set-role prints `SERVER_ACCOUNT_ROLE`; `--json` is machine-readable on add/list/remove/set-role and strict flags reject `--flag=value`, unknown/duplicate flags, and missing `--accounts`.
- `--account-add NAME --accounts PATH [--role viewer|mayor|admin] [--json]` reads the password from `TOWNSMITH_ACCOUNT_PASSWORD` (or `--account-password-env VAR`), defaults to `mayor` when `--role` is omitted, and serializes omitted/`mayor` without a `role` field while `viewer`/`admin` persist as lowercase JSON visible to list, set-role, and startup `SERVER_ACCOUNTS` role counts. With `--json` (in any flag position), success prints one deterministic compact single-line object in stable key order: `{"status":"ok","account_id":"local:…","name":"…","role":"viewer|mayor|admin","accounts":N,"path":"…"}`; `role` is the logical role (`mayor` for the default role-omitted record) and no password, hash, salt, or other secret is included. Within `--account-add` mode, `--role` is parsed strictly; invalid/uppercase/padded roles exit 2 with `account.role_invalid`, malformed add flags exit 2 with `account.argument_invalid`, missing `--accounts` is `account.path_required`, and missing password is `account.password_missing`; serving's existing `--role ROLE` option is unchanged when `--account-add` is absent, and `--json` belongs only to the mode that typed it. `--json=VALUE` and duplicate `--json` exit 2 with `account.argument_invalid`; a valid `--json` failure also prints one bounded stdout error object `{"status":"error","code":"…","error":"…"}` (error text capped at 512 characters, JSON-escaped) alongside the `SERVER_ACCOUNT_ADD` stderr marker and exit 2, while `--json=VALUE` emits no error object. Rejected arguments never touch the account file.
- Remove and role changes validate the whole account file exactly like startup and fail closed on missing, corrupt, insecure, duplicate, or bad-hash/role files. Names are matched case-insensitively after trimming; of course use the exact display name in scripts. Remove/role rewrites are atomic `0600` (`.tmp` + rename), preserve all other records and hashes, and set-role is a byte-identical `changed=0` no-op when the role is unchanged. `account.not_found`/`account.ambiguous` refuse without writing.
- These commands bind no listener and load no world. A malformed invocation exits 2 with the requested mode marker and stable code.

## 6. Incident procedure

1. Stop accepting new clients; keep the process for logs if it is safe.
2. Capture `scripts/collect_logs.sh` (see [[103 - Troubleshooting and Support Bundles]]) and the server log.
3. Note the last good backup, the crash time, and whether the save checksum drifted.
4. Restart from the backup; do not overwrite the failed save until it is copied aside.
5. File the incident with the bundle, route/step, and whether it reproduces on load.

## 7. Known gaps

- Logout, kick, persisted account bans, expiring bans, exact and CIDR IP bans,
  served `ban_ip`/`unban_ip`/`list_bans`, `created_by` attribution, and the
  offline CLI, per-IP failed-attempt budget, and local read-only
  content-mismatch screen are implemented; treat the auth path as
  co-op-friendly rather than hostile-internet hardened. The 24-hour soak and
  public-scale proxy/deployment tuning remain open.
- The 24-hour four-player run has not been recorded on release hardware.
- No external crash reporter; logs and the support bundle are the current evidence path.
- Steam/transport packaging is covered by [[101 - Phase 8 Release Readiness]].

## 8. Related

- [[05 - Multiplayer]] — protocol, roles, time votes, authority.
- [[87 - Save Schema Freeze]] — save versions and compatibility rules.
- [[89 - Phase 6 Exit Summary]] — what the Phase 6 evidence proves.
- [[101 - Phase 8 Release Readiness]] — release gates.
- [[103 - Troubleshooting and Support Bundles]] — log capture.
