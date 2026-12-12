---
title: Rollback Runbook
updated: 2026-12-12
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
```

The smoke runs six stub cases: inventory-only, JSON, invalid current,
missing current, missing server, and a clean chain.
