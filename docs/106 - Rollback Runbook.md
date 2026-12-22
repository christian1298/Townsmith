---
title: Rollback Runbook
updated: 2026-12-22
tags: [ops, saves, release]
---

# 106 — Rollback Runbook

What to do when the live world save is corrupt or a release regresses save
loading. The chain, atomic write, and `.bak` rules live in
[[87 - Save Schema Freeze]]; server operations live in
[[104 - Dedicated Server Runbook]].

> [!warning] Restore is a deliberate operator action.
> The server never loads a numbered backup automatically. Only `world.json` is
> loaded; `.bak` and `.bak.1..N` are restore candidates you choose.

## 1. Inventory the chain

```bash
./scripts/rollback_check.sh --save /srv/townsmith/world.json
```

The check prints one `ROLLBACK_CHECK_FILE` line per existing file (role, size,
UTC mtime, verify result) and a final marker:

```text
ROLLBACK_CHECK status=ok current=invalid verified=3 newest=world.json.bak size=48213
```

- `current=ok` — the primary verifies; nothing to do.
- `current=missing` — no primary; pick a backup.
- `current=invalid` — the primary fails `--verify-save`; roll back.

`--backups N` widens or narrows the numbered scan (1–10, default 10).
`--inventory-only` skips verification when no server binary is available.
`--json` emits the same inventory for tooling.

For a self-contained, machine-readable verdict without the shell script, run
the server's own chain report against the same files:

```bash
./townsmith-server --verify-all --save /srv/townsmith/world.json
```

`SERVER_VERIFY_ALL status=degraded files=4 primary=error newest=world.json.bak
checksum=<sha256>` means the primary is bad but `.bak` verifies. Exit `0` is
`ok`, `1` is `degraded`, `2` is `failed`, and `3` is a usage error. `--json`
adds the per-file SHA-256/verify array. It uses this section's exact discovery
rule and never writes; see [[104 - Dedicated Server Runbook]] §5a.

The script resolves the server binary from `TOWNSMITH_SERVER`, then
`target/release/townsmith-server`, then `target/debug/townsmith-server`.
Verification without a binary exits `2` with
`ROLLBACK_CHECK status=error reason=server_missing`.

## 2. Choose the newest verified backup

`newest=` names the most recent file that passed verification, in the
server's own order: `world.json.bak`, then `.bak.1` upward. Prefer it. If it is
also invalid, walk down the list; stop at the newest one that verifies.

## 3. Quarantine, then copy

Never rename or delete the bad primary in place — keep it for diagnosis.

```bash
cd /srv/townsmith
mv world.json world.json.corrupt-$(date -u +%Y%m%dT%H%M%SZ)
cp -p world.json.bak world.json.tmp
mv world.json.tmp world.json
```

Copy rather than rename the backup so it stays available if the restore is
wrong. The `.tmp` + `mv` keeps the replacement atomic for the running server.

## 4. Re-verify

```bash
./scripts/rollback_check.sh --save /srv/townsmith/world.json
```

Expect `current=ok`. Then start the server per [[104 - Dedicated Server Runbook]]
and confirm clients can join and the expected tick/checksum appears in the log.

## 5. Announce

Tell players which backup was restored and what may be lost (the window
between that backup and the corruption). Record the incident date, the chosen
file, and the reason the primary failed.

## Rehearse the restore

Rehearse sections 3–4 before you need them:

```bash
./scripts/restore_drill.sh [WORKDIR]
```

The drill builds the server binary if it is missing, writes five deterministic
saves through the real listen path with `--save-rotate 4` (one road per
session), proves the chain order by checksum, truncates the primary and
confirms `--verify-save` refuses it, then performs the documented restore
twice: first from the newest `.bak`, then from the next-older `.bak.1`. It
prints one marker:

```text
RESTORE_DRILL status=ok steps=7 backups=4 corrupt=1 restore=1 verify=1 checksum=…
```

Every external command is echoed as `RESTORE_DRILL_CMD …` so a human can repeat
it, and the quarantine is kept as `world.json.corrupt` (then `.corrupt.1`) for
diagnosis. Work happens in a unique subdirectory of `WORKDIR` (or `$TMPDIR`),
never in the repository; the workspace is removed on success, kept on failure,
and `--keep` retains it deliberately. No external network, display, fixed
sleeps, or production paths are involved.

Distinct failure exits:

| Exit | Meaning |
|---|---|
| 3 | No backup exists beside the primary (`code=missing_backup`) |
| 4 | A backup exists but does not verify (`code=unreadable_backup`) |
| 5 | Every candidate exists and none verifies (`code=corrupt_chain`) |

`./scripts/restore_drill.sh --self-test` exercises the happy path and all three
failure exits with a stub verifier (`RESTORE_DRILL_SELFTEST status=ok cases=4`)
plus the JSON success/error objects and strict flags
(`RESTORE_DRILL_JSON_SELFTEST cases=<n> status=ok`).

### JSON output

`--json` replaces the text markers on stdout with exactly one compact JSON
object (the `RESTORE_DRILL_CMD` echoes stay on stderr):

```json
{"status":"ok","steps":[{"step":1,"name":"binary","status":"pass"}],"saves":[{"index":0,"path":"world.json","checksum":"…"}],"backups":[{"index":0,"path":"world.json.bak","checksum":"…"}],"restores":[{"attempt":1,"backup":"world.json.bak","checksum":"…","verify":"pass","load":"pass"}],"corrupt_refusals":2,"checksum":"…","verdict":"ok"}
```

Save and backup paths are base names relative to the drill workspace, the
checksums are the ones the drill already compares, and nothing is timestamped.
A failed drill keeps its exit status and prints one bounded object instead:

```json
{"status":"error","code":"missing_backup","message":"no backup found beside ./world.json"}
```

The message rewrites the repository, drill, temp, and home roots to `.`, hides
any remaining absolute path as `<path>`, and is capped at 240 characters.
Strict arguments reject duplicate flags, `--json=VALUE`, unknown flags, and
extra positionals with exit 2.

The drill proves the atomic `.tmp` + rename write, rotation order, the server's
refusal of a corrupt primary, the copy-aside restore, and that an older
generation still loads. It does not prove a staging host's disk health,
permissions, service-stop/start window, or off-host backup copy.

## Do not

- Do not edit `world.json` by hand to "fix" a checksum.
- Do not load a numbered backup by pointing `--save` at it and then let the
  server rotate over the chain.
- Do not delete `.corrupt` files before the cause is understood.
- Do not restore an older backup without first confirming the release still
  loads it (`--verify-save`).

## Verification

```bash
./scripts/smoke_rollback_check.sh   # ROLLBACK_CHECK_SMOKE status=ok
./scripts/smoke_restore_drill.sh    # RESTORE_DRILL_SMOKE status=ok
```

The rollback smoke runs six stub cases: inventory-only, JSON, invalid current,
missing current, missing server, and a clean chain. The restore smoke runs the
four-case self-test plus a real five-save chain and asserts the final
`RESTORE_DRILL status=ok …` marker shape and workspace cleanup.
