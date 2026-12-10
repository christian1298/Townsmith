---
title: Phase 6 Exit Summary
project: Townsmith
status: active
updated: 2026-12-03
tags:
  - townsmith
  - multiplayer
  - roadmap
  - release
---

# 89 — Phase 6 Exit Summary

> [!abstract] What this note is
> Phase 6 — Multiplayer is **implementation-complete** at master `bf2b39d` (2026-12-02). This note records what shipped by area with PR numbers, the commands and markers that verify it, the final gate result, the external evidence still required, and the gaps accepted for the exit. It does not replace the dependency order in [[80 - Phase 6 Remaining Work]] or the ADRs in [[10 - Decisions]].

Related: [[05 - Multiplayer]], [[10 - Decisions]], [[79 - Voxel Edit Sync]], [[80 - Phase 6 Remaining Work]], [[82 - Journal and Rollback]], [[83 - Remote Transport and Authentication]], [[87 - Save Schema Freeze]], [[88 - Developer TLS Certificates]], [[90 - Network Jitter Benchmarks]].

## 1. Status

| Item | State |
|---|---|
| Implementation | **Complete.** All implementation slices in [[80 - Phase 6 Remaining Work]] §2 are Done except the D-041 ban/logout/kick remainder; the exit-scenario slice is external by design. |
| Automated verification | **Green.** Full gate exit 0, **2173 tests** in **77 test binaries**, plus the CI rollback and dev-TLS smokes. |
| Frozen at | Master `bf2b39d`, 2026-12-02. |
| External evidence | **Outstanding.** Q-101 playtest, one-hour four-player session, real WAN hardware, 1M/RTX 3060 render gate. |
| Developer panels | The voxel editor has an accessibility contract (#628, `VOXEL_EDITOR_A11Y checks=24`) but keeps English labels; it is a developer scene, not player-facing UI, so D-022's key-based rule applies to the player panels. |
| Accepted gaps | Voxel undo is add-only; auth bans/logout/kick are not implemented; the combined TLS+auth client shipped in #629; the voxel editor panel remains a developer scene with English labels. See §6. |

Phase 6 is exited on **implementation completeness and automated verification**, not on the four external evidence items. This is deliberate: none of them is an agent task, and treating them as code gaps would hide the real state. The gate that is green is the Rust/static gate; the Godot client smokes are deterministic but have not been re-run as part of the recorded gate log.

## 2. What shipped by area

### 2.1 Auth and TLS (D-041)

- Account store, roles, `auth_join`, hello gating, and 24 h rotating/revocable session tokens: #568 (modules), #572 (`--accounts` check and `--account-add`), #593 (auth frames), #594 (operator roles), #600 (join + token resume), with the authenticated client probe #605 and four-player account roles #606.
- TLS: rustls foundation #585, listener and `SERVER_TLS` #596, developer certificate tooling #614, pinned-CA client probe #615, the 3D world view over TLS #622, and the authenticated client over TLS #629 (`MP_CLIENT_TLS_AUTH`). See [[83 - Remote Transport and Authentication]] and [[88 - Developer TLS Certificates]].
- **Not in this slice:** bans (`auth.banned`), logout/kick, and a listener-level TLS matrix. The combined TLS+auth client shipped in #629 (`MP_CLIENT_TLS_AUTH`), adding no v1 frame.

### 2.2 Voxel edits, persistence, bridge, and editor (D-038)

- Pure edit model #468/#492, additive protocol types and bounds (`PLACEMENT_EDITS_PAGE_CAP`) #586, authoritative apply #587, save store #598/#602, interest-view revisions #599/#603, 3D client deltas #608, and the bridge call `edit_placement_voxels` #610.
- In-engine editor panel #620 and add-only undo #627. The editor drives only the bridge call, sends at most 512 edits per batch (under the 1,024 cap), and shows every protocol code verbatim.
- Undo removes the cells an add placed. It cannot restore a material an add replaced because the bridge has no voxel read API; this is recorded as a known gap in §6 and [[79 - Voxel Edit Sync]].
- Blueprint locks: advisory locks #349, leases #369/#496, retention #375/#380, player-scoped release #393, audited Admin force-unlock #385, and lease renewal on `hello`/`resume` #626.

### 2.3 Journal and rollback (D-040)

- Core record/chain #469/#495, crash-safe runtime #569, CLI open/check/close #574, live append of decided commands #587, snapshot maintenance and compaction #591, and bounded Admin rollback #604.
- Rollback restores one of at most 32 in-memory journal boundaries, with a checksum-matched preview, a two-step confirm, an audit entry, an epoch bump, and a resync snapshot. It never rewinds the journal or advances the tick.
- Deterministic `--rollback-smoke` #609 and CI wiring #617. The shipped contract is [[82 - Journal and Rollback]] §5; #623 synced the design note with the implemented boundary path.

### 2.4 Interest, chat, and placement clients

- Bounded interest views (#262/#266/#308), the 3D world client #293, and catalog-driven placement #306/#309/#318.
- Chat: bounded log #344, server push #389, passive 3D listener #394, unread HUD #398, panel badge #406, `chat_seq` watermark #411, resume catch-up #412, deterministic merge #413, reconnect presentation #612, and screen-reader semantics #508.
- Placement revisions in interest views and the client (#599/#603/#608); the TLS world view #622 keeps the same framing, phase machine, markers, and rendering.

### 2.5 Settlements and tax (D-033/D-039)

- Core model #319, server persistence #321, bridge read model #322, `build` enforcement #323, and the protocol commands #325–#330.
- Dashboard and connected shell: tax/claim/transfer/release/rename/invite/role/remove (#356/#382/#388/#392/#401/#407), read-only and production settlement screens (#333/#345/#424/#449), local and connected mutations (#454/#465), shared-core embedding #488, gamepad navigation #497, and four-player ownership isolation #616.
- D-039 tax composition: pure helper #366, read-only preview #414, persisted accrual #575, server collection #582, bridge collection #597, and the city-loop matrix #588.

### 2.6 Save freeze (D-043)

- D-043 is **Accepted** (2026-12-02) via #621. [[87 - Save Schema Freeze]] freezes the v1 server fields and the additive-change rules; the outer v2 content envelope stays a bridge/D-034 concern.
- `save_version_matrix.rs` #502 (8 tests) and `placement_edit_matrix.rs` #602 (7 tests) cover byte-identical v1 loads, fail-closed future versions, per-store rejection, and repeated load/save stability.
- No field changed relative to the proposal; journal boundaries and the rollback epoch stay process state, and placement edits stay in the save but out of the world checksum.

### 2.7 Benchmarks and CI

- Voxel-edit batch benchmark #613 and `net_jitter` WAN simulation #618 ([[90 - Network Jitter Benchmarks]]); benchmark-baseline refresh #625 recorded core, voxel-edit, and city-loop numbers at `1a03881` without changing any target.
- CI runs the rollback smoke and the dev-TLS self-test as explicit steps #617; the four-player auth/settlement scripts run as integration tests.
- The `Godot network smokes` CI job runs `smoke_mp_auth_client`, `smoke_mp_tls_client`, `smoke_mp_world_tls`, `smoke_mp_auth_tls`, `smoke_voxel_editor`, and `smoke_rollback` with per-step timeouts and an uploaded `godot-network-smoke-log` artifact.
- The `Content validation` CI job runs `townsmith-content check`/`list` against `content/mods` (requiring `CONTENT_CHECK status=ok`), the schema validator with `--self-test`, the 50-pack `content_loader` benchmark smoke, and the content CLI tests. It gates manifest, order, schema, and loader regressions without duplicating the Rust suite.
- The refreshed baselines found no regression against the committed city-loop baseline; the render baseline was not re-run.

## 3. Verification commands and pins

Run from the repository root. Godot rows need `GODOT=/path/to/godot`; the gate and server rows do not.

| Area | Command | Expected marker / pin |
|---|---|---|
| Full gate | `TMPDIR=/var/tmp ./scripts/check.sh` | exit 0; `2173` passed; 77 test-binary result blocks; fmt, clippy, locale, and content-schema clean |
| Rollback smoke | `cargo run -p townsmith-server -- --rollback-smoke` | `SERVER_ROLLBACK preview=1 checksum=1 wrong_checksum=1 apply=1 restore=1 audit=1 epoch=1 status=ok` |
| Rollback wrapper | `./scripts/smoke_rollback.sh` | `ROLLBACK_SMOKE status=ok preview=1 apply=1 restore=1 audit=1 epoch=1` |
| Dev TLS | `bash scripts/gen_dev_tls.sh --self-test` | `DEV_TLS_SELF_TEST status=ok` |
| TLS probe | `./scripts/smoke_mp_tls_client.sh` | `MP_TLS_CLIENT_SMOKE status=ok positive=1 negative=1`; positive `MP_TLS_CLIENT status=ok handshake=ok hello=ok ping=ok closed=1 frames_sent=3 frames_received=2 server_name=localhost`; negative `handshake=fail` |
| TLS world view | `./scripts/smoke_mp_world_tls.sh` | `MP_WORLD_TLS_SMOKE status=ok runs=2`; per run `MP_WORLD_TLS status=ok handshake=ok roads=6 buildings=4 truncated=false server_name=localhost` |
| World client | `./scripts/smoke_mp_world_client.sh` | `MP_WORLD_CLIENT_SMOKE status=ok runs=2 tick=6 population=3277 balance=100000 roads=6 buildings=4 checksum=<16 hex> road_checksum=48aff8a44b921666 building_checksum=a98d781faa5c1d5b zero_roads=0 zero_buildings=0` |
| Placement | `./scripts/smoke_mp_placement.sh` | `MP_PLACEMENT_SMOKE status=ok runs=2 id=1 placement_checksum=<16 hex> world_checksum=<16 hex> commands=11` |
| Chat | `./scripts/smoke_mp_chat.sh` | `MP_CHAT_SMOKE status=ok runs=2 entries=2 checksum=<16 hex> world_checksum=<16 hex> frames_sent=13 frames_received=14`; `MP_CHAT_RECONNECT_SMOKE status=ok runs=2 sessions=2 entries=1 last_seq=1 token_reused=true checksum=<16 hex> frames_sent=13 frames_received=15`; plus the push, unread, and badge lines |
| Chat catch-up | (inside the chat smoke) | `MP_CHAT_CATCHUP status=ok lines=1 unread=0` |
| Auth client | `./scripts/smoke_mp_auth_client.sh` | `MP_CLIENT_AUTH_SMOKE status=ok runs=2 accounts=1 token_rotated=true old_token=revoked`; per run `MP_CLIENT_AUTH status=ok account_id=local:<32 hex> player_id=<n> token_rotated=true auth_required=true old_token=revoked frames_sent=9 frames_received=10` |
| Four-player auth | `cargo test -p townsmith-server --test four_player_auth` | `four_accounts_hold_distinct_roles_over_one_listener ... ok` (1 passed) |
| Four-player settlements | `cargo test -p townsmith-server --test four_player_settlements` | `four_players_keep_settlement_ownership_isolated ... ok` (1 passed) |
| Voxel editor | `./scripts/smoke_voxel_editor.sh` | `VOXEL_EDITOR_SMOKE status=ok runs=2 revision=2 code=ok undone=1` |
| Voxel benchmark | `cargo run --release -p townsmith-bench --bin voxel_edits -- --smoke` | 1,024 edits, checksum `0xa1ed3507a4bd5678` (about 0.012 ms in the #625 record) |
| WAN simulation | `cargo run --release -p townsmith-bench --bin net_jitter -- --smoke` | `NET_JITTER mode=smoke latency_ms=1 jitter_ms=0 loss=0.000 completed=48 delivery_pct=100.00 p50_ms=2 p95_ms=2 p99_ms=2 retries=0 status=ok` |

The Godot rows are deterministic and run twice where noted, but they are not part of `scripts/check.sh`; they need the GDExtension build and a scene runtime. The gate result in §4 is the Rust/static gate only.

## 4. Final gate result

| Field | Value |
|---|---|
| Commit | gate at `75c7f44`; master `bf2b39d` adds docs #630 and Godot-only smokes #628/#629 |
| Date | 2026-12-02 |
| Command | `TMPDIR=/var/tmp ./scripts/check.sh` |
| Result | `GATE_EXIT=0` |
| Tests | `TOTAL_PASSED=2173`, 0 failed |
| Test binaries | **77** `test result:` blocks (unit, integration, and doc-test binaries) |
| Split | 2161 unit/integration + 12 doctests, including the `townsmith-bench` bin tests |
| Static gates | locale editor **111** / world **665** / content **34**; pseudo-locale `long=11`; content schema **4 files / 32 entries** |

The run was recorded locally; the log is not committed. The count replaces the earlier 2160 at `8c8568c`; the per-crate table in [[00 - Start Here]] predates #608–#627, so only its total row is current.

## 5. External evidence still required

| Item | What it needs | State |
|---|---|---|
| Q-101 30-minute human playtest | A human player and observer with the capture form (`playtest_capture.tscn`, #259) and the summarizer (`./scripts/check_playtest_report.sh`, #267); the verdict is human. | Not run |
| 1M / RTX 3060 render gate | Reference hardware and a recorded render run; `./scripts/check_metropolis_gate.py` evaluates it but does not create it. Local cohort/save/streaming evidence remains `insufficient`. | Not run |
| Real WAN hardware | Operator/reference-host jitter, loss, latency, bandwidth, and tick-time numbers; #618 is a deterministic simulation, not a socket measurement. | Not run |
| One-hour four-player session | Four humans for one hour with a mid-session disconnect and an edit-while-place moment; the bounded automated tape (#535/#494) and the ownership/auth integration tests are not a substitute. | Not run |

These four are tracked in [[80 - Phase 6 Remaining Work]] §6. None of them changes the shipped protocol or save format.

## 6. Known gaps and why they are acceptable

| Gap | Impact | Why acceptable for the exit |
|---|---|---|
| Voxel undo is add-only | Undoing an add removes the added cells; it cannot restore a material that the add replaced. | The bridge has no voxel read API. The editor shows the limitation, rejects stale revisions, and never claims a restore. Editing, persistence, replication, and undo of adds are all covered; material restore is additive follow-up work in [[79 - Voxel Edit Sync]]. |
| Auth bans, logout/kick are not implemented | A banned account cannot be refused with `auth.banned`, and a session cannot be revoked interactively beyond token rotation/revocation. | The server remains authoritative and fail-closed: operators can require auth with `--accounts`, plain `hello` is then rejected, tokens rotate and stale generations revoke the family, and there is no silent fallback out of auth mode. The remaining half is additive and documented in [[83 - Remote Transport and Authentication]]. |
| Combined TLS+auth client is separate | The shipped TLS world view and the auth client probe are separate paths; a single client doing both is still being added. | TLS transport and auth join are each verified independently over the real listener. Combining them adds no frame or save change, so it does not block the implementation exit. |
| Rollback targets only retained boundaries | Admin rollback is not arbitrary-point undo. | The boundary ring gives quarter-hour-ish recovery granularity at the default 100-entry interval, which is the documented contract for an admin recovery tool; per-voxel undo belongs to D-038, not D-040. See [[82 - Journal and Rollback]]. |
| Real WAN is simulated | `net_jitter` does not open a socket. | It gives a deterministic order-of-magnitude answer for timeouts and retries; real numbers remain an operator/reference-hardware item. |
| Offline lock retention does not extend a lease | A lock retained across a long disconnect can expire while the holder is away. | Retention is opt-in, expiry is lazy, and `hello`/`resume` renews live locks (#626); an expired lock is recoverable by re-locking or Admin force-unlock. |

No known gap leaves the server trusting client state, accepts a mismatched content pack, or changes the frozen save schema. The phase exit therefore rests on implementation completeness plus the green automated gate, with the four external items carried forward explicitly.

## 7. References

- [[05 - Multiplayer]] — protocol, interest, chat, placement, locks, and the shipped client paths.
- [[80 - Phase 6 Remaining Work]] — the dependency-ordered remainder and the acceptance checklist.
- [[82 - Journal and Rollback]] — journal v1, reconnect replay, and the Admin rollback contract.
- [[83 - Remote Transport and Authentication]] — TLS, accounts, tokens, and the ban/logout/kick remainder.
- [[87 - Save Schema Freeze]] — the accepted D-043 field freeze and change rules.
- [[79 - Voxel Edit Sync]] — D-038 model, wire contract, bridge call, and editor limits.
- [[90 - Network Jitter Benchmarks]] — the deterministic WAN simulation and its assumptions.

## Four-player soak wrapper (2026-12-10)

`scripts/soak_24h.sh --hours 24` starts one authoritative server and four
headless clients. Clients use the opt-in `MP_CLIENT --soak --hold-seconds N`
mode: they complete the normal handshake, then hold the connection with a ping
per second and print `MP_CLIENT_SOAK status=ok`. The wrapper samples server
RSS, restarts a crashed server at most once per hour, and writes
`soak_reports/<UTC>/soak_report.json` + `.md`. `--smoke` prints
`SOAK_24H_SMOKE status=ok clients=4 server=ok`; the real 24-hour run remains
external.
