---
title: Dedicated Server Runbook
project: Townsmith
status: active
updated: 2026-12-10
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
--tls-cert /srv/townsmith/cert.pem --tls-key /srv/townsmith/key.pem
--content-registry /srv/townsmith/content/manifest.json
--retain-locks                              # keep advisory locks across disconnect
```

Readiness is the `SERVER_LISTEN status=ok address=...` marker. Do not send clients until it appears.

## 3. Monitor

| Signal | Where | Action |
|---|---|---|
| Tick advancing | server log / `server_status` | If stalled, capture logs and restart into the last good save |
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

Test a restore into a scratch directory with `--resume-smoke` or a real client before trusting the backup. Keep at least one backup outside the host.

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

## 6. Incident procedure

1. Stop accepting new clients; keep the process for logs if it is safe.
2. Capture `scripts/collect_logs.sh` (see [[103 - Troubleshooting and Support Bundles]]) and the server log.
3. Note the last good backup, the crash time, and whether the save checksum drifted.
4. Restart from the backup; do not overwrite the failed save until it is copied aside.
5. File the incident with the bundle, route/step, and whether it reproduces on load.

## 7. Known gaps

- Auth bans/logout/kick are not complete; treat the current auth path as co-op-friendly, not hostile-internet hardened.
- The 24-hour four-player run has not been recorded on release hardware.
- No external crash reporter; logs and the support bundle are the current evidence path.
- Steam/transport packaging is covered by [[101 - Phase 8 Release Readiness]].

## 8. Related

- [[05 - Multiplayer]] — protocol, roles, time votes, authority.
- [[87 - Save Schema Freeze]] — save versions and compatibility rules.
- [[89 - Phase 6 Exit Summary]] — what the Phase 6 evidence proves.
- [[101 - Phase 8 Release Readiness]] — release gates.
- [[103 - Troubleshooting and Support Bundles]] — log capture.
