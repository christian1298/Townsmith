---
title: Journal and Rollback
project: Townsmith
status: accepted
updated: 2026-12-20
tags:
  - townsmith
  - multiplayer
  - persistence
  - security
  - planning
---

# 82 — Journal and Rollback

> [!abstract] What this note is
> A design proposal for the Phase 6 **authoritative command journal** and **admin rollback** path. The pure record model, crash-safe runtime, CLI, live listener append, and bounded Admin boundary rollback are implemented; the reconnect-replay feed remains proposed. It does not change D-004, D-020, D-021, D-032, D-034, or D-038; it describes how those decisions can be observed and recovered without adding a second simulation state.

Related: [[05 - Multiplayer]], [[10 - Decisions]] D-040, [[09 - Open Questions]] Q-123/Q-124, [[12 - Technical Architecture]], [[42 - World Placement Bridge]], [[75 - Save Load Stress]], [[79 - Voxel Edit Sync]], [[80 - Phase 6 Remaining Work]], [[78 - Code Audit Findings]].

## 1. Problem

The server is authoritative (D-004) and deterministic (D-020). It already has two narrow recovery aids:

- A **256-entry, per-session, in-memory audit ring** exposed by the Admin `audit_log` command. It records `{tick, role, tag, code, accepted}` for the current connection, is lost on disconnect or restart, and is not persisted or replayable. It is a moderation/security view, not a world history.
- A **process-local 300-tick resume window**. A reconnect can resume the same session only inside the same server process; the token is seed-derived, not authentication, and nothing survives a restart.

Neither answers the Phase 6 questions:

| Need | Today | Gap |
|---|---|---|
| Reconnect/replay | Resume returns a fresh snapshot at the current tick | A client cannot catch up on accepted commands after its last tick, and cannot tell a bounded replay from a gap |
| Save reliability | Atomic `.tmp`/`.bak` save, no write-ahead record | A crash can lose accepted commands between saves, and there is no way to prove what was accepted |
| Admin rollback | Bounded boundary ring with preview/apply | In-memory boundaries every N sequences, checksum-matched apply, confirm gate, audit, client resync |
| Audit vs journal | Per-session ring, memory only | No world-scoped, ordered, tamper-evident record with stable sequence numbers |
| Support/diagnosis | Logs and the save checksum | No bounded evidence of which command produced a state change |

The journal is **not** a second simulation. It records decisions the server already made and the inputs needed to reproduce them; the save remains the source of world state.

> [!warning] Proposal status
> D-040 is **Accepted (2026-11-30)**. The runtime, CLI, live append, and the bounded Admin rollback (boundary ring, preview, apply, resync) are implemented. Rollback of a live city is an admin recovery tool, not player undo.

## 2. Design principles

1. **The server writes every entry.** Clients never supply journal records, sequence numbers, ticks, or checksums.
2. **Append-only and bounded.** Entries are never updated in place. Retention is bounded by both ticks and entries. Rotation deletes only segments that no retained snapshot or rollback floor needs.
3. **Order is `seq`, not `tick`.** A paused world accepts edits without advancing the tick (D-021), so several commands can share a tick. `seq` is the global acceptance order.
4. **Hash by default, payload by opt-in.** The default journal records a command checksum, not the command body. Raw payload capture is an explicit admin mode for replay.
5. **Fail closed on write.** If the journal cannot append, an accepted mutation is rejected and nothing changes. The journal is a gate, not a best-effort log.
6. **Boundaries are required for rollback.** The journal never replays from genesis. A rollback restores a validated in-memory boundary at or before the target sequence.
7. **One content/schema identity.** A snapshot and its journal range are usable only under the content identity and schema versions they recorded (D-034).
8. **Recovery is audited.** Reading payloads and applying a rollback are Admin actions and produce their own audit records.

## 3. Journal v1

### 3.1 Command entry

The canonical entry is deliberately small:

| Field | Type | Meaning |
|---|---|---|
| `seq` | `u64` | World-scoped monotonic sequence, starts at 1, never reused, including across rollback |
| `tick` | `u64` | Server tick when the command was decided |
| `player_id` | `u64` | Stable `PlayerId` from D-033; `0` for server/system actions |
| `role` | enum | Role at decision time: `viewer`, `mayor`, `admin`, `system` |
| `tag` | bounded string | Protocol command tag, e.g. `place_blueprint`; maximum 64 bytes |
| `command_checksum` | 64-hex | BLAKE3-256 of the canonical command bytes (or of the canonical no-payload form when body capture is off) |
| `accepted` | bool | Whether the command mutated state |
| `result_code` | bounded string | Stable code, e.g. `ok` or `role.forbidden`; maximum 64 bytes |

Each stored record adds a `chain` field:

- `chain = BLAKE3(prev_chain || canonical_entry_bytes)`, where `prev_chain` is the previous record's `chain` and the first record chains from the journal header checksum.
- The chain detects accidental corruption and naive edits. It is **not** a signature: an attacker with write access to the journal can rewrite the whole chain. The server remains the authority (D-004).

> [!note] Core model landed (proposed)
> The record model lives in `crates/core_city/src/journal.rs`; the crash-safe runtime is `crates/server/src/journal.rs`.
>
> - `JournalEntry { seq, tick, player_id, role, tag, command_checksum, accepted, result_code }`.
> - `Journal::new(epoch, max_entries)`, `append`, `replay_after`, `gap_after`, `truncate_after`, `retention_drop_through`, `validate_loaded`, `checksum`, `chain_hash`, `len`, `is_empty`, plus `epoch`/`entries`/`next_seq`/`max_entries` accessors.
> - `JournalError` with stable codes `journal.invalid_seq`, `journal.invalid_epoch`, `journal.chain_mismatch`, `journal.gap`, `journal.overflow`, and `journal.capacity`, each with `code()`, `Display`, and `std::error::Error`.
>
> Sequence is assigned from 1 by the journal; `0` on input means unassigned. The retained window trims the oldest entries above the cap and re-bases its chain; a high-water `next_seq` survives full retention so a committed sequence is never reused. `truncate_after` is an explicit tail-discard helper only.
>
> The chain uses four FNV-1a-64 lanes over the previous head plus canonical fields (32-byte `chain_hash`), and `checksum` folds that head with epoch and length into a `u64`. FNV is a dependency-free choice for corruption and naive-edit detection; it is not a signature. Retention re-bases the chain over the retained window; a fully drained window seeds from the epoch.
>
> Deliberate limits of the pure model: no protocol, save, GDExtension, or bridge wiring; no segments, disk I/O, snapshots, payload capture, replay feed, or rollback command. The later #569 runtime adds segments, disk I/O, and crash recovery, #574 adds the CLI open/check/close helpers, #587 appends decided commands over the listener, and #604 adds the bounded listener boundary rollback. The entry carries a 64-bit command fingerprint rather than the proposed 64-hex BLAKE3 value, and the 64-byte tag/result-code caps are documented (`MAX_JOURNAL_TAG_BYTES`, `MAX_JOURNAL_RESULT_CODE_BYTES`) but not enforced by the model. D-040 is **Accepted** (2026-11-30); Q-123 and Q-124 are answered Option A, and the §11 review trigger is satisfied for the write and rollback paths — only the §4 reconnect-replay feed remains unwired.

Rejected commands are journaled so the audit trail shows what the server refused and why. Replay applies **accepted** entries only; rejected entries affect no state.

The journal also writes control records, which are not command entries:

| Control record | Purpose |
|---|---|
| `header` | Journal id, world seed, schema version, content identity, first tick, creation time |
| `snapshot` | Snapshot tick, save checksum, content identity, last included `seq` |
| `rollback_intent` | Target `(tick, seq)`, admin id, dry-run checksum, previous epoch |
| `rollback_applied` | Target, new epoch, post-rollback save checksum |
| `rotate` / `close` | Segment boundary and clean-shutdown marker |

A rollback does not erase entries. It increments the in-memory epoch, audits the operation, and leaves the journal append-only for audit and chain continuity; v1 does not append a rollback marker.

### 3.2 Payload policy

Default mode, `payload = hash`:

- The journal stores only `command_checksum`, never the raw command body.
- Chat text, personal text, tokens, and credentials are never captured, even in payload mode.
- Rollback never needs raw payloads: it restores a listener boundary, so hash mode is sufficient.

Admin mode, `payload = capture` (reserved flag `--journal-payloads`):

- The journal stores a canonical, bounded payload for replay. Proposed cap: 4 KiB per entry and an explicit total disk budget.
- Payloads are readable only by Admin, are excluded from `audit_log` and ordinary logs, and are never sent to clients.
- The mode is off by default; enabling it is an operator decision recorded in the journal header.
- A per-tag denylist always excludes `chat`, `hello`, `resume`, and any future authentication command from body capture.

### 3.3 Storage and retention

- Records are length-prefixed or line-delimited canonical JSON in rotated segments, with a small header per segment. Exact encoding is an implementation choice; the bytes must be canonical and deterministic.
- Retention is bounded by **both** a maximum entry count and a maximum tick age. Proposed starting points, pending Q-123: 100,000 entries and 7 in-game days, whichever is smaller.
- A segment is deletable only when a retained snapshot exists at or after its last entry and no rollback floor still references it.
- The in-memory index is bounded: `seq`, segment offset, and chain head only. Full payloads are not kept in memory.
- The journal is local to the server process and its save directory. It is not uploaded, fetched, or shared between servers.

### 3.4 Write ordering

```mermaid
flowchart LR
  C[Client command] --> V[Validate on scratch copy]
  V -->|reject| JR[Append rejected entry]
  V -->|accept| JA[Append accepted entry + chain]
  JA --> CM[Commit state]
  JR --> R[Response]
  CM --> R
  CM --> S[Periodic snapshot]
```

- Validation runs before any mutation, matching the existing scratch-copy pattern used by placement and the D-038 edit design.
- For an accepted command, the entry is appended and flushed before the state commit and before the response.
- An append failure (`journal.unavailable`, `journal.disk_full`) rejects the command and changes nothing. The server may enter an explicit read-only/degraded mode only with an Admin opt-in; it never silently continues without a journal.
- For a rejected command, the entry is appended before the rejection response. An append failure turns the rejection into `journal.unavailable`.

### 3.5 Snapshots

- A snapshot is a normal `ServerSave`-shaped file written with the existing atomic `.tmp`/`.bak` path. No new `ServerSave` field is required.
- A sidecar manifest records `{tick, last_seq, save_checksum, schema_version, content_identity, journal_id}` and is written atomically with the snapshot.
- Proposed cadence: every 1,000 accepted entries and on clean shutdown. Cadence is Q-123.
- Snapshots are periodic and bounded; the journal does not keep an unbounded snapshot history. The shipped rollback path (§5) restores an in-memory boundary and does not read a snapshot file; the snapshot+replay variant would need the newest snapshot at or before the target.

## 4. Reconnect and replay

The journal gives a reconnect a bounded command-level catch-up feed. It does not replace the resume token, extend the 300-tick window, or make a session survive a restart.

| Situation | Behavior |
|---|---|
| `last_tick == current tick` | No replay; the normal resumed `welcome` and snapshot are enough |
| `last_tick < current tick` and within the retained journal and resume window | Replay accepted entries with `seq` after the client's acknowledged `seq` (or `tick > last_tick` when the client has no `seq`), bounded by an entry cap |
| `last_tick` older than the journal floor or the resume window | `journal.replay_gap`; the client must take a full snapshot resync, not a partial replay |
| `last_tick > current tick` | `journal.tick_ahead`; the client is from a different save or server and must re-hello |
| Session window expired | Resume is refused as today; a fresh `hello` starts a new session and receives a snapshot |
| Server restarted | Resume tokens are gone; the journal may replay for an Admin/rollback path, but it does not resurrect a player session |

Details:

- **Which entries?** All accepted entries after the client's acknowledged position, filtered to the client's interest view where the command has a spatial result. The feed is bounded by an entry cap and a byte cap; exceeding either falls back to a snapshot.
- **What is replayed?** Recorded metadata and results, not a re-execution on the server. The server does not run the command again for a reconnect. The client applies the returned deltas or asks for a snapshot.
- **Gap detection.** `seq` must increase by exactly one across retained records. A missing or duplicate `seq`, a tick that goes backwards, or a chain mismatch stops replay with a stable code. The server never skips a gap.
- **Acknowledgment.** The client may report the last `seq` it applied on `resume`; if it cannot, the server uses `last_tick` and treats equal-tick ambiguity conservatively (resend the tick, not a partial range).
- **No persistence promise.** The resume path remains process-local and unauthenticated (F-039). The journal is not authentication and does not carry a resume token.

## 5. Rollback

Rollback restores the world to a state captured at a **journal boundary**. It is an **Admin-only recovery operation**, not player undo. It never replays the journal and never deletes entries.

### 5.1 Boundaries

The listener keeps a bounded, in-memory ring of whole-world boundaries:

- one boundary at journal sequence 0 when the listener starts;
- one every `N` appended sequences, where `N` is `journal_boundary_entries` (`--journal-boundaries`, default 100 when a journal is served, `0` disables the ring);
- at most 32 boundaries; the oldest is evicted first.

A boundary stores a validated `ServerSave`, its tick, and its journal sequence. It is a full save document, so the ring is process state: it is not written to disk, and a restart reseeds it from the loaded world. Capturing holds the world lock for one `to_save()`; under concurrent sessions the captured state may be at-or-after its sequence label.

A rollback target is therefore an **existing boundary at or before `through_seq`**, not an arbitrary point. Quarter-hour granularity is acceptable for an admin recovery tool; a finer target needs a smaller `N`.

### 5.2 Preview

`journal_rollback_preview { through_seq }` returns:

- the selected boundary's `boundary_tick` and `boundary_last_seq`;
- `discarded_entries`, the exact number of journal entries after the boundary;
- `discarded_tags`, a deduplicated first-seen sample capped at 8;
- a deterministic `checksum` over the boundary save;
- the current in-memory `epoch`.

The query is read-only: it does not advance the tick, restore a save, write the journal, or change the world checksum. A server without an enabled ring answers `journal.unavailable`; a sequence below the retained floor answers `journal.boundary_missing`. Both preview and apply require a hello-complete session (`auth.required` before role checks) and an Admin role; a D-035 read-only content world rejects both with `content_read_only` before reading the boundary ring.

### 5.3 Apply

`journal_rollback_apply { through_seq, expected_checksum, confirm }` is a two-step operation:

1. The caller has completed `hello` and is Admin. Otherwise `auth.required` or `role.forbidden`.
2. `expected_checksum` equals the preview checksum. Otherwise `journal.checksum_mismatch`.
3. More than one player is online requires `confirm: true`. Otherwise `journal.confirm_required`.
4. The world is not read-only content mode, and the boundary save's content identity matches the live world. Otherwise `content_read_only` or `journal.content_mismatch`.
5. The boundary is restored into a scratch world, its checksum verified, and only then swapped in. The live world is never left half-rolled-back; a failed validation keeps the pre-rollback world and answers `journal.rollback_failed`.
6. Sessions (including account, auth family, and peer IP), rates, audit rings, locks, libraries, chat, vote, auth, save rotation, read-only content mode, runtime content, and the in-memory rollback epoch are transplanted; the epoch increments.
7. The operation is audited as `journal_rollback_apply` with result code `journal.rollback_applied`.
8. Every hello-complete connection receives a fresh snapshot at the rollback tick. The journal itself is untouched: entries stay for audit, and the next append keeps the monotonic sequence.

The command is intercepted by the listener before the world evaluator, is never journaled as a world command, and never advances the tick.

### 5.4 What rollback does not do

- It does not rewrite the journal backwards, delete entries, or reuse `seq`.
- It does not undo a rejected command (there is nothing to undo).
- It does not restore deleted content packs or apply D-037 migrations.
- It does not roll back a single voxel edit; voxel edits are D-038's revisioned deltas, and a rollback restores the whole world boundary.
- It does not run while the world is paused differently from normal: pause stops simulation, not the rollback operation or the editing commands around it.
- It does not persist the boundary ring or the epoch across a restart in v1.

## 6. Failure modes

| Condition | Stable code | Behavior |
|---|---|---|
| Malformed record | `journal.malformed` | Stop at the first bad record; keep the validated prefix; require a snapshot or explicit tail quarantine before replay. Boundary rollback reads no journal records. |
| Chain/checksum mismatch | `journal.checksum_mismatch` | Treat as corruption/tamper; refuse the reconnect replay feed. Boundary rollback is unaffected because it restores a validated in-memory save, not a journal replay. |
| Missing or duplicate `seq`, backward tick | `journal.gap` / `journal.sequence_conflict` | No replay past the gap; full snapshot resync |
| No boundary ring, or removal below the retained floor | `journal.unavailable` / `journal.boundary_missing` | Reject; no mutation |
| Preview checksum does not match the boundary | `journal.checksum_mismatch` | Reject; re-preview |
| More than one player online and `confirm` is absent | `journal.confirm_required` | Reject; resend with confirmation |
| Content identity differs from the live world | `journal.content_mismatch` | Reject; no restore |
| Boundary restore fails validation | `journal.rollback_failed` | Reject; pre-rollback world kept |
| Player removed from the registry | `journal.player_removed` | Attribution is retained and the player is never recreated; the preview warns; the replay feed fails closed if an effect needs the live record |
| Journal append/write failure | `journal.unavailable` / `journal.disk_full` | Reject the command and mutate nothing; enter explicit degraded mode only by Admin opt-in |

## 7. Security and limits

- **Authority:** the server decides and writes; clients cannot submit journal entries, replay commands, choose a target, or supply a checksum. A rollback is Admin-only and never a client command.
- **Validation:** every command is validated before append and commit; replay never re-authorizes a historical command into a new decision.
- **Bounded resources:** entry count, tick age, segment size, payload size, total disk, in-memory index, and replay count all have caps. Retention never deletes the only copy a retained snapshot needs.
- **Rate limits:** journal writes inherit the existing per-session command bucket and add a global append budget; payload reads are Admin-only and rate-limited.
- **Privacy:** no chat or personal text by default or in payload mode; `player_id` is a save-local pseudonym, not an account or IP. Payload mode is never enabled by a client.
- **Integrity, not authenticity:** the chain catches corruption and naive edits; it does not replace file permissions, backups, or server authority. Checksums are not secrets.
- **Degraded mode:** if the journal is unavailable, the default is fail closed. A read-only or best-effort mode must be explicit, Admin-enabled, visible in snapshots/status, and audited.

## 8. Non-goals

- Full version control, branching timelines, or a replayable history UI.
- Per-voxel or per-building undo; D-038 defines bounded, revisioned voxel edits and explicitly excludes rollback/history.
- Client-side prediction rollback or netcode reconciliation.
- Upload, fetch, Workshop, or cross-server journal transfer.
- A second simulation state, an event-sourced replacement for `ServerSave`, or a general database/WAL.
- Rewriting old saves to a different schema or content version.
- Capturing chat, credentials, tokens, or arbitrary mod payloads.
- Making the journal a multiplayer authentication or anti-cheat boundary.

## 9. Test plan

### Unit

- Append increments `seq` monotonically; a duplicate or skipped `seq` is rejected.
- Chain verification over an empty journal, one entry, many entries, and a truncated tail.
- Retention by entry count and tick age; a segment is retained while a snapshot/rollback floor needs it.
- Malformed record, wrong length, unknown control record, and unknown field version fail with the documented code.
- Payload mode off writes no body; payload mode on writes a bounded canonical body; the denylist excludes chat/auth tags.
- Target resolution with paused equal-tick entries uses `seq`, not file order.
- Epoch reporting reflects each rollback; an already-rolled-back world can still select a newer retained boundary.

### Current coverage — pure model (2026-11-27)

`core_city::journal` now has **30 unit tests** (`cargo test -p core_city journal`), all deterministic with fixed fixtures and no wall clock. They cover:

- sequence assignment plus duplicate, backward, gapped, and overflowing appends, each leaving the journal unchanged on failure;
- load validation for duplicate/backward/zero/exhausted sequence edges, gaps, capacity, high-water drift, zero epoch, and tampered chain heads;
- entry-cap behavior at exactly the cap and above it, zero/one capacity, and tick retention at inclusive boundaries with the high-water sequence preserved;
- truncation at every retained boundary, including a cut below the retained floor (the helper clears and restarts at 1, which is why it is not a committed operation);
- chain detection for each canonical field (`seq`, `tick`, `player_id`, `role`, `tag`, `command_checksum`, `accepted`, `result_code`), the epoch header, every stored chain byte, and each retained entry;
- re-based chain verification after a trim and its binding to the epoch;
- serde roundtrip and a partial-tail truncation with stale metadata (refused) versus a repaired prefix (accepted);
- replay, gap, and validation idempotence, empty-journal helper no-ops, checksum stability across clones and independence from `max_entries`, and the documented non-enforcement of the 64-byte tag/result caps (the chain still covers bytes past the cap).

Historical snapshot (2026-11-27): at the time none of the writer, segments, malformed-record quarantine, payload capture/denylist, replay feed, snapshots, rollback commands/floors, protocol/save/GDExtension wiring, or the 100k-entry benchmark existed, and the note recorded Q-123/Q-124 as **Open** with D-040 **Proposed**. Current status: D-040 is **Accepted** (2026-11-30), Q-123 and Q-124 are answered **Option A** (see [[09 - Open Questions]]), and the runtime (#569), CLI (#574), live append (#587), and bounded boundary rollback (#604) shipped after this snapshot.

### Integration

Boundary rollback (shipped, §5):

- `journal_rollback_preview` is Admin-only, mutates nothing, and is deterministic; `journal_rollback_apply` requires the preview checksum and, with more than one player online, `confirm`.
- A matching apply restores the selected boundary exactly: the post-apply tick, road count, and checksum equal the boundary and preview values, with no journal replay.
- Content mismatch, a disabled ring, a target below the retained boundary, and a missing `confirm` fail with the documented codes and leave the live world untouched.
- The journal stays append-only and the sequence stays monotonic across a rollback; the in-memory epoch increments.
- Save/load after a rollback round-trips the restored world checksum. The boundary ring and epoch are process state: a restart reseeds the ring and does not persist the epoch.
- Every hello-complete client receives a post-rollback snapshot; no client keeps pre-rollback optimistic state.

Reconnect replay (proposal, §4):

- Reconnect after N accepted commands replays only the suffix; a gap forces snapshot resync; an expired window refuses resume.
- A restart invalidates the resume token and does not resurrect a session from the journal.
- The snapshot+replay rollback variant is not the shipped path: an interrupted `rollback_intent`/save rename only matters if that variant is built; the boundary path writes no rollback marker.

### Deterministic and golden

- A fixed seed and command script produce byte-identical entries, chain, preview checksum, and rollback result across runs.
- Golden fixtures for a valid journal header, a truncated tail, a chain break, and a rollback manifest.
- No wall clock, network, or sleep in unit tests; loopback only for reconnect.

### Benchmark

- Append and verify **100,000 entries**; report p50/p99 append latency, bytes per entry, and memory index size.
- Replay **1,000 ticks** from a snapshot after a 100,000-entry journal; report replay time and peak memory.
- Compare payload `hash` and `capture` modes; the default must fit the Phase 6 tick budget.
- Three-run median, fixed seed, committed JSON only when the proposal is accepted.

## 10. Open questions

| ID | Question |
|---|---|
| Q-123 | What are the default retention (entries and ticks), payload capture policy, and snapshot cadence? |
| Q-124 | Who may authorize a rollback, and does it require a second Admin or a player quorum? |

Historical note (2026-11-27): both were **Open** at that snapshot, and the table is kept as history. Current status (2026-11-30): both are answered **Option A** in [[09 - Open Questions]] — Q-123 hash-only by default, 100,000 entries / 7 in-game days with a snapshot every 1,000 accepted entries and Admin-only opt-in payload capture; Q-124 single Admin, audited, always with the two-step preview/apply, plus the `confirm` gate when more than one player is online.

## 11. Review trigger

**Satisfied for write and rollback (2026-12-02).** D-040 was accepted (2026-11-30) before the first journal write and the first rollback command; the crash-safe runtime (#569), CLI (#574), live append (#587), and bounded Admin rollback (#604) have since shipped, and `--rollback-smoke` plus `scripts/smoke_rollback.sh` pin the path. The first protocol replay field is still future work and belongs to the separate reconnect-replay proposal in §4, not to rollback. Revisit when payload capture or retention exceeds the save/disk budget, when a content or schema migration makes a snapshot or boundary unusable, or when a rollback is requested on a live multiplayer server. If D-038 changes the edit stream shape, confirm the journal still records one bounded entry per edit batch before accepting.


## Implemented runtime (2026-11-30)

`crates/server/src/journal.rs` adds a standalone crash-safe runtime over the pure journal model: length-prefixed hash-only records, append+fsync, truncated-tail prefix recovery, snapshot fallback, idempotent replay, 100k / 7-day retention, snapshot every 1,000 accepted entries, and atomic compaction. At that point, listener, protocol, and rollback wiring remained follow-ups.

`crates/server/src/journal_cli.rs` adds the operator surface for that runtime:

- `open_or_create(dir, seed, content_identity)` opens `world.journal` in a `--journal-dir` path, creating the directory and journal with a deterministic header when absent: derived journal id, epoch 1, `first_tick` 0, `created_at` 0, and the supplied seed and content identity.
- The stable markers `SERVER_JOURNAL status=ok entries=N next_seq=N` and `SERVER_JOURNAL status=error code=<stable> error=<msg>`.
- `check(dir)` for `--journal-check`: validates without creating, repairing, or closing the stored file (it opens a scratch copy, so a truncated tail or snapshot fallback is reported, not applied). `JournalCheck::json()` emits the deterministic single-line JSON report used by `--journal-check --json`.
- `close(&mut runtime)` writes the clean-shutdown marker once and is idempotent.

`main.rs` parses the journal flags and hands the runtime to `run_listen` (see the CLI wiring section below). D-040 is **Accepted**.


`ListenConfig::journal` accepts an optional shared `JournalRuntime`; `run_listen` closes it exactly once with the clean-shutdown marker on normal return and in the shutdown-save handler. Every decoded command is appended after the world mutex is released; `crates/server/tests/journal_listen.rs` pins close-on-return and `crates/server/tests/journal_append.rs` pins the live append.

## CLI wiring (2026-12-01)

`townsmith-server` now exposes the operator flags over that runtime. All are opt-in process configuration: nothing is saved, nothing is uploaded, and every decoded command is recorded when a journal is supplied, so D-040 is **Accepted**.

| Flag | Mode | Effect |
|---|---|---|
| `--journal-dir DIR` | `--listen` | Opens `DIR/world.journal`, creating the directory and journal when absent. |
| `--journal-check` | validate-only | Validates `--journal-dir/world.journal [--json]` without creating, repairing, or closing it; strict flags reject `=`, duplicates, unknown flags, and positionals. |
| `--journal-summary` | read-only summary | Reads `--journal-dir/world.journal [--json]` without creating, repairing, closing, rewriting, or rotating it; fails closed on missing/malformed/truncated/future-version/oversized journals. |
| `--journal-boundaries N` | `--listen` | Captures a rollback boundary every `N` journal sequences; default 100 with a journal, `0` disables the ring (§5.1, 2026-12-02). |

### Startup order

For `--listen`, the journal is opened **after** the save/world load, the content registry, and the placement configuration, and **before** `TcpListener::bind`. A rejected journal therefore exits 2 with no socket, no `SERVER_LISTEN` line, and no save. A journal open never changes an existing startup line; without `--journal-dir` the output is byte-identical to a run before this wiring.

`--journal-dir` is strict: `--journal-dir=VALUE` and a dangling flag are `journal.argument_invalid`, not a silently ignored value. Four stable codes cover the CLI layer:

| Code | Meaning |
|---|---|
| `journal.dir_required` | A journal mode was requested without a `--journal-dir` value. |
| `journal.argument_invalid` | `--journal-dir=VALUE`, a trailing flag with no value, duplicate `--journal-check`/`--journal-dir`/`--json`, or an unknown flag/positional in `--journal-check` mode. |
| `journal.missing` | `--journal-check` found no `world.journal` in the directory. |
| `journal.created` | `open_or_create` created the journal on this run. |

Runtime rejections keep their own codes (`journal.header_incomplete`, `journal.checksum_mismatch`, `journal.snapshot_mismatch`, `journal.io`, …).

### Markers

```text
SERVER_JOURNAL status=ok action=open path=<DIR>/world.journal entries=N next_seq=N created=0|1 recovery=journal.<code>
SERVER_JOURNAL status=ok entries=N next_seq=N
SERVER_JOURNAL status=error code=<stable> error=<msg>
```

- The `action=open` line is printed by `--listen` when the journal is opened, before `SERVER_LISTEN`. `created=1` only when this run created the file; `recovery=` is the runtime's open outcome (`journal.created`, `journal.clean`, `journal.unclosed`, `journal.truncated`, `journal.snapshot_fallback`).
- The bare `status=ok entries=… next_seq=…` line is printed by `--journal-check` and exits 0. It reports the validated prefix, so a truncated tail shows the retained entries rather than the on-disk tail.
- `--journal-check` opens a scratch copy, so the stored journal and its snapshot sidecar are byte-identical before and after the check, including when it reports `journal.checksum_mismatch`.
- Errors always go to stderr as one line and exit 2. A `--journal-check` failure creates no file, so a missing directory stays missing.
- `--listen ... --once` closes the journal once with the clean-shutdown marker before the process exits, and a later `--journal-check` on that directory reports `entries=0 next_seq=1`.

`--journal-check` is dispatched before `--listen`, like `--check-content-registry`, so a validation invocation never serves. Its flags are strict and order-independent: only `--journal-check`, `--journal-dir DIR` (once), and `--json` (once) are accepted; `--journal-check=VALUE`, `--journal-dir=VALUE`, `--json=VALUE`, duplicates, unknown flags (including `--listen`), and positionals exit 2 with `journal.argument_invalid` before any journal path is inspected. `crates/server/tests/journal_cli.rs` pins the marker cases above plus the JSON, strict-flag, missing/corrupt, bounded-error, and unchanged-text checks against the real binary.

### Journal check JSON (2026-12-20)

`--journal-check --journal-dir DIR --json` is the machine-readable form of the same validate-only mode; it never creates, repairs, closes, rewrites, or rotates the stored journal or its snapshot sidecar. Success exits 0 and prints only one deterministic single-line JSON object with stable key order `{"status":"ok","path":"<DIR>/world.journal","entries":N,"next_seq":N,"bytes":N,"recovery":"journal.<code>"}`. `entries` and `next_seq` are the validated prefix the runtime would retain, `bytes` is that prefix length, and `recovery` is the runtime's open outcome (`journal.unclosed`, `journal.truncated`, `journal.snapshot_fallback`, or `journal.clean`). Without `--json` the historical `SERVER_JOURNAL status=ok entries=N next_seq=N` line is unchanged.

With `--json`, a usage or validation failure still prints the historical `SERVER_JOURNAL status=error code=<stable> error=<msg>` marker on stderr, exits 2, and additionally prints one stdout object `{"status":"error","code":"<stable>","error":"<msg>"}`. `error` is bounded to 512 characters; a longer detail is truncated and ends with `...`. A failure also never creates a file, so a missing directory stays missing. Example:

```bash
townsmith-server --journal-check --journal-dir /srv/townsmith
# SERVER_JOURNAL status=ok entries=2 next_seq=3

townsmith-server --journal-check --journal-dir /srv/townsmith --json
# {"status":"ok","path":"/srv/townsmith/world.journal","entries":2,"next_seq":3,"bytes":231,"recovery":"journal.unclosed"}

townsmith-server --journal-check --journal-dir /srv/missing --json
# stderr: SERVER_JOURNAL status=error code=journal.missing error=journal.missing: /srv/missing/world.journal
# stdout: {"status":"error","code":"journal.missing","error":"journal.missing: /srv/missing/world.journal"}
```

### Read-only summary (2026-12-19)

`--journal-summary --journal-dir DIR [--json]` runs before `--listen` and inspects the stored journal without creating, repairing, closing, rewriting, or rotating it; it also validates a present `.snapshot` sidecar read-only. Success exits `0`: the default output is one deterministic line `SERVER_JOURNAL_SUMMARY status=ok path=… bytes=… journal_id=… epoch=… world_seed=… schema_version=… content_identity=… first_tick=… created_at_unix=… payload_mode=… max_entries=… retention_days=… entries=… first_seq=… last_seq=… accepted=… rejected=… last_entry_seq=… last_entry_tick=… last_entry_kind=… last_record_kind=… floor_seq=… next_seq=… dropped=… checksum=<16 hex> recovery=journal.clean|journal.unclosed closed=0|1`; `--json` prints only one compact stable-key JSON object with the same fields (`retention_days` and absent floors/entries are `null`, never fabricated zeros; `checksum` is a 16-hex string; `closed` is a boolean). `last_entry_kind` is `accepted`/`rejected`, `last_record_kind` is the final stored record kind, and `floor_seq` is `null` unless a retention record is stored. `entries` and `accepted`/`rejected` count retained entries; `dropped` counts assigned sequences no longer retained (retention floor or entry cap).

Missing/malformed/truncated/future-version/oversized/invalid reports fail closed on stderr as one `SERVER_JOURNAL_SUMMARY status=error code=<stable> error=…` line and exit `2` (stdout stays empty, including with `--json`), matching `--journal-check` usage/exit conventions: `journal.missing`, `journal.dir_required`, `journal.argument_invalid`, `journal.header_incomplete`, `journal.header_invalid`, `journal.unsupported_version`, `journal.truncated`, `journal.corrupt`, `journal.checksum_mismatch`, `journal.record_length`, `journal.malformed_entry`, `journal.file_too_large`, `journal.invalid_snapshot`, and `journal.snapshot_mismatch`. Unlike `--journal-check`, a truncated tail or snapshot fallback is never accepted as a valid summary. `scripts/smoke_journal_summary.sh` pins the human/JSON output, the failure codes, read-only bytes/mtimes/directory entries, and the unchanged `--journal-check` output.


## Live append (2026-12-01)

When `ListenConfig.journal` is supplied, the listener appends one hash-only `JournalEntry` for every decoded command after the world mutex is released and before responses are queued. Each entry records the post-`evaluate` tick, player id and role (so `hello` records the assigned id), protocol tag, canonical command checksum, accepted flag, and stable result code. Decode failures are not commands and are not journaled. Rejections are recorded with their stable result code. Sequence order follows world-mutex decision order, not socket arrival order. An append failure prints `SERVER_JOURNAL status=error action=append code=<code>` and never changes the decision, response, session, or save. `disconnect` is journaled; `hello` does not advance the tick. `crates/server/tests/journal_append.rs` pins hello/ping/rejected unlock/disconnect order, replay equality, and close/reopen.


## Snapshot maintenance (2026-12-01)

When an append reports `snapshot_due`, the listener runs retention → snapshot → atomic compaction in one maintenance pass. A world younger than the retention window keeps its tick-0 entries; the cutoff is applied only once the clock passes the window. The close marker adds `snapshots=N compactions=N`; `--journal-check`, open, and error markers are unchanged.


## Rollback smoke (2026-12-02)

`townsmith-server --rollback-smoke` drives the D-040 Admin rollback over one ephemeral loopback listener with a journal and `journal_boundary_entries = 1`. It accepts hello, three roads, previews the retained boundary through sequence 2 (asserting the preview leaves tick and checksum unchanged), rejects an apply with a deliberately wrong checksum, applies the matching checksum, delivers the resync snapshot, and verifies the restored tick/road count, the `journal.rollback_applied` audit entry, and epoch 1. It prints exactly one line:

```text
SERVER_ROLLBACK preview=1 checksum=1 wrong_checksum=1 apply=1 restore=1 audit=1 epoch=1 status=ok
```

`scripts/smoke_rollback.sh` wraps the flag, requires exactly one matching marker and no `SERVER_ROLLBACK status=error` line, and prints `ROLLBACK_SMOKE status=ok preview=1 apply=1 restore=1 audit=1 epoch=1`. The driver is deterministic: an ephemeral port, a temp directory named from the process id and a process-local counter, response-driven pacing, and no wall clock. `SERVER_JOURNAL ... action=close` is expected alongside the marker.
