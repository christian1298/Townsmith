---
title: Voxel Edit Sync
project: Townsmith
status: accepted
updated: 2026-12-25
tags:
  - townsmith
  - multiplayer
  - voxel
  - blueprint
  - design
---

# Voxel Edit Sync

> [!abstract] Accepted design
> This document specifies the Phase 6 authoritative voxel-edit path for **placed blueprints**. D-038 is **Accepted** (2026-11-30) and Q-119/Q-120 are answered (Option A each); the wire, save, server, bridge, and editor wiring are implemented (see §3 Authoritative model, §4 Wire contract, §7 Persistence, Bridge call, and In-engine voxel editor panel), with add-only undo as the remaining editor limit. It defines a bounded edit batch, optimistic revision checks, a placement-scoped lock, interest replication, save representation, and a deterministic test plan. Arbitrary terrain editing, destruction physics, rollback/history, and upload/fetch stay out of scope.

Related: [[05 - Multiplayer]] §6, [[10 - Decisions]] D-026/D-032/D-033/D-038, [[12 - Technical Architecture]], [[28 - Blueprint Package]], [[35 - Editor Undo Redo]], [[42 - World Placement Bridge]], [[48 - Settlement Boundaries]], [[78 - Code Audit Findings]].

## 1. Why now

The game already has the pieces around the edit:

- D-026 makes workshop/creative authoring first and permissioned live editing later.
- D-032 makes `place_blueprint` server-authoritative; a placed building is a stable record with a content-addressed package hash.
- D-033 supplies stable player ids, settlement membership, and the `build` permission.
- D-034/D-035 pin content identity and define a read-only mode when a pack is missing.
- D-036/D-037 (proposed) make pack compatibility and content-ID migrations explicit.
- The server already has a bounded interest viewport, a per-session rate bucket, an audit ring, and advisory package locks.

What is missing is the authority for **changing the voxels of an existing placed building** while another player is looking at it, saving it, or editing the same blueprint. D-032 explicitly lists live-city voxel editing as out of scope; this proposal is the follow-on.

## 2. Scope

### In scope for v1

- Edit the volume of one **placed building instance** selected by `placement_id`.
- Add, remove, and replace solid voxels at integer local coordinates.
- A bounded batch (at most **1,024 edits** per command) with explicit `expected_revision`.
- Server-side validation of identity, role, settlement `build` permission, lock ownership, revision, bounds, materials, duplicate positions, and batch size.
- Incremental replication through the interest view, with a bounded per-building edit log.
- Optional save persistence as per-placement deltas, not full volumes.
- Deterministic conflict behavior: reject a stale edit, never merge silently.
- Undo/redo owned by the editing player; history stays local and bounded.

### Out of scope

- Destruction physics, structural collapse, debris, or fire/water simulation (D-008).
- Arbitrary terrain sculpting; terrain edit deltas have their own path.
- Live permission changes beyond the existing D-033 bits (D-026).
- Package upload/fetch, Workshop publishing, or mod auto-download.
- Server rollback/history, branching, or a full version-control UI.
- Cross-blueprint copy/paste, multi-building selection, or mass edits.
- CRDTs, OT, or automatic merge. The design is deliberately last-writer-loses.
- Editing a package in the shared library (that is a separate workshop concern).

## 3. Authoritative model

Each accepted placement gets an editable instance record:

```text
PlacedBlueprintEdit {
  placement_id: u64,
  blueprint_hash: "blake3:<64 hex>",
  base_revision: u32,          // package/library revision at placement time
  edit_revision: u32,          // starts at 0; +1 per accepted batch
  edits: Vec<VoxelEdit>,       // compact deltas in application order
  checksum: u64,               // FNV-1a over id/revision/hash/deltas
}

VoxelEdit {
  pos: [u16; 3],               // local voxel coordinate inside the package volume
  material: u16,               // 0 = empty/remove; otherwise a registry material
}
```

The server owns the authoritative volume. In v1 it may materialize the package volume lazily on the first edit and keep only the delta log plus a small cache; a full volume is never sent to clients. The placement record's `blueprint_hash` stays the immutable identity of the source package, so a save can always explain which base the deltas apply to.

The edit log is append-only for the life of the placement. Compaction (rewriting repeated edits to the same cell) is a storage optimization, not a semantic one; if added it must produce the same effective volume and checksum.

> [!note] Core model, protocol, server apply path, and save store landed
> `core_city::voxel_edit` implements the pure §3 model (#468, hardened by #492). D-038 is **Accepted** (2026-11-30) and Q-119/Q-120 are answered Option A each; #586 adds the protocol types and bounds, #587 wires the authoritative apply path and placement lock, #598 persists the per-placement log with a parallel `revisions` vector, #599 exposes `placement_revision` in interest views, and #602 covers the save matrix. The GDExtension bridge call landed on 2026-12-02 (below); the Godot editor UI (selection, local delta cache, undo) remains.
>
> - `VoxelEdit { pos: [u16; 3], material: u16 }`; material `0` removes, `65535` is reserved and rejected.
> - `PlacedBlueprintEdit { placement_id, blueprint_hash, base_revision, edit_revision, edits }`, with `new`, `delta_count`, `is_empty`, `checksum`, `delta_at`, `effective_voxel`, `apply_batch`, and `validate_loaded`.
> - `validate_batch(edits, volume_bounds)` enforces 1–1,024 edits, exclusive bounds (`pos[i] < bounds[i]`), non-reserved materials, and no in-batch duplicate positions.
> - `apply_batch(expected_revision, edits, volume_bounds)` requires an exact revision match, appends in supplied order, and increments the revision once, saturating at `u32::MAX`. A rejection mutates nothing.
> - `checksum()` is FNV-1a over placement id, hash, `base_revision`, `edit_revision`, and the ordered delta log; `effective_voxel` applies deltas in order with the last accepted edit winning.
> - Stable codes: `edit.empty_batch`, `edit.too_many`, `edit.stale_revision`, `edit.invalid_position`, `edit.invalid_material`, `edit.duplicate_position`, `edit.overflow`, plus `edit.invalid_hash` and `edit.invalid_revision` for load-time shape checks.
> - `MAX_EDIT_LOG` (262,144 edits) is a storage guard for the pure model, not a wire limit. Registry membership, placement existence, hash equality, and structure checks stay with the future server layer (§4).
> - Current coverage: 31 unit tests pin the happy path, stale **and** future revision rejection, exact batch/log cap boundaries, zero and maximum coordinates, the rejection-without-mutation matrix, order-sensitive checksum, construction-path checksum equality, apply-then-revert effective volume, clone/equality, and load shape. `validate_loaded` rejects a non-empty log whose revision is `0`. Q-119 (exact-revision optimistic concurrency) and Q-120 (300-tick lease, release on disconnect, Admin force-release, no silent reclaim) are answered; the server apply path and save store are wired, and the bridge call shipped on 2026-12-02 and the editor panel now calls it; undo remains.


## 4. Wire contract (additive protocol v1; apply path and save store implemented)

### Commands

```text
edit_placement_voxels {
  placement_id: u64,
  expected_revision: u32,
  edits: [
    { pos: [u16, u16, u16], material: u16 }
  ]
}

placement_edits {
  placement_id: u64,
  after_revision: u32
}
```

### Responses

```text
placement_edits_applied {
  tick: u64,
  placement_id: u64,
  revision: u32,
  edit_count: u32,
  placement_checksum: String,   // 16 hex
  world_checksum: String        // 16 hex
}

placement_edits {
  tick: u64,
  placement_id: u64,
  revision: u32,
  checksum: String,
  edits: [ { revision, pos, material } ],
  truncated: bool
}
```

`placement_edits` returns at most **4,096** entries after `after_revision`; `truncated` tells the client to request again. The interest view carries the edit revision on each placement-backed `BuildingView` as `placement_revision` (0 when no batch has been accepted, and for synthetic fixtures). A client compares that per-building revision with its local cache and fetches only the missing slice. No push/broadcast is required in v1; the existing interest refresh is the synchronization point. A later push channel can reuse the same revision/checksum.

### Validation order

1. hello/resume and stable player identity;
2. global role (Mayor or Admin) and D-033 `build` at the placement centre;
3. placement exists, is not demolished, and belongs to a known package;
4. lock ownership (see §5);
5. `expected_revision == edit_revision`;
6. batch size 1–1,024 and total payload within the frame cap;
7. every coordinate inside the package volume and every material known;
8. no duplicate positions in one batch;
9. rate bucket;
10. structure/critical-support check after the batch is applied in a scratch copy; reject if the result is invalid.

Only after all checks pass does the server append the batch, increment `edit_revision`, refresh checksums, record the audit entry, and return the result. A rejection mutates nothing.

## 5. Locks and concurrency

The current advisory `blueprint_lock` is keyed by **package hash** and is process-local. Package-level locking is right for library/workshop editing, but two placed instances of the same package must be editable independently. The proposal is:

- **v1 live edit lock:** `placement_id` + holder `player_id`, with `acquired_tick` and a short lease. The existing package lock stays for package authoring.
- A player must hold the placement lock to send `edit_placement_voxels`; Admin may force-release.
- Locks are in-memory and released on disconnect. A lock expires after a fixed number of ticks (300, Q-120 answered) without a refresh; `refresh` is implicit on an accepted edit or an explicit `lock` command.
- A stale `expected_revision` is rejected with `blueprint.revision_stale`; the client reloads and re-applies its local intent.
- No automatic merge. If two players edit different voxels, the second one still needs the current revision; the design prefers a visible reject over a silent CRDT merge.
- Undo is local to the editor's session. The server sees an undo as another edit batch, so it is subject to the same lock/revision rules. Undo history remains capped at 500 operations ([[35 - Editor Undo Redo]]).

Q-119 and Q-120 are answered (Option A each): conflict UX is a visible `blueprint.revision_stale` reject, and the 300-tick lease is released on disconnect with no silent reclaim on reconnect.

## 6. Replication and rendering

- The client keeps the last known `edit_revision` and checksum per visible placement.
- On interest refresh, a changed revision triggers `placement_edits { after_revision }`.
- The client applies deltas to its local voxel mesh and rebuilds only the affected chunk(s); a full volume reload is the fallback when `truncated` is true.
- The server never sends the full package volume in the interest view.
- A joining client starts from the package volume plus the retained edit log slice. If the log has been compacted or truncated, the server sends the effective volume for that placement (bounded by the package cap) instead of the history.
- The 3D client's existing BoxMesh placement render is a placeholder; this proposal does not require the final mesher, but the test harness can validate deltas numerically before rendering exists.

## 7. Persistence

`ServerSave` gets one optional additive field:

```text
placement_edits: [
  {
    placement_id,
    blueprint_hash,
    edit_revision,
    checksum,
    edits: [ { pos, material } ]
  }
]
```

- Absent or empty means "no edits" and keeps the existing save bytes/checksum unchanged.
- A save with edits writes the field once; older servers reject it as unsupported only if the format version changes, so v1 should keep the outer save version and use `#[serde(default)]` for compatibility, matching the D-032 placement pattern.
- Load validates that each `placement_id` exists, the package hash matches the placement, revisions are contiguous from zero, and every coordinate/material is valid. A mismatch rejects the save with a stable `save.invalid_placement_edits` code; it never applies a partial log.
- On load, the server rebuilds the effective volume from the package plus the retained log. A missing package is governed by D-034/D-035: strict load fails closed, read-only inspection retains the edits as opaque data.
- Compaction may rewrite the log, but the persisted checksum is over the effective delta sequence and must remain stable across a save/load roundtrip.

## 8. Failure codes

| Code | Meaning |
|---|---|
| `blueprint.edit_unknown` | No editable placement with that id. |
| `blueprint.edit_forbidden` | Global role or settlement `build` denies the edit. |
| `blueprint.edit_locked` | Another player holds the placement edit lock. |
| `blueprint.edit_lock_required` | The caller does not hold the lock. |
| `blueprint.revision_stale` | `expected_revision` is not current. |
| `blueprint.edit_batch_empty` | No edits supplied. |
| `blueprint.edit_batch_too_large` | More than 1,024 edits or over the payload cap. |
| `blueprint.edit_out_of_bounds` | A coordinate is outside the package volume. |
| `blueprint.edit_material_unknown` | Material id is not in the active registry. |
| `blueprint.edit_duplicate_position` | The batch edits the same cell twice. |
| `blueprint.edit_structure_invalid` | The resulting structure fails the structure check. |
| `blueprint.edit_unavailable` | Transport-only session or no authoritative executor. |
| `save.invalid_placement_edits` | Persisted edit state failed validation. |

All codes are stable API; messages are human-readable and not parsed.

## 9. Security and limits

- The server trusts no client dimensions, materials, or revision. Every coordinate and material is validated against the package and the live registry.
- Batch cap 1,024 edits; frame cap remains 1 MiB. A 1,000-edit batch is roughly 8–16 KB, matching the [[05 - Multiplayer]] estimate.
- A `placement_edits` response pages at most **4,096** deltas (`PLACEMENT_EDITS_PAGE_CAP`), distinct from the 1,024 request batch cap. Wire checksums are the core `u64` rendered as 16 lowercase hex via `placement_edit_checksum_hex`.
- Per-session rate limiting reuses the existing token bucket; a lock prevents one player from monopolizing a building.
- Audit entries record the command, actor, placement id, revision, and code; no player names in the wire audit.
- A structure check runs on a scratch copy; a batch that would make the building unsupported is rejected rather than partially applied.
- A read-only content mode (D-035) rejects edits and every bridge world/simulation mutator with `content_read_only`; it cannot mutate a world whose pack is missing.
- No client-supplied package hash is accepted for the base volume; the placement record is authoritative.

## 10. Test plan

### Unit

- add/remove/replace one voxel; material zero means empty;
- coordinate bounds, duplicate positions, batch size, unknown material;
- revision increments once per accepted batch and never on a rejection;
- checksum stability over edit order and save/load;
- structure scratch-copy rejection leaves the original unchanged.

### Integration

- two connections: lock contention, holder edits, other player rejected, Admin force-release;
- stale revision after another edit, then reload-and-retry;
- disconnect releases the lock; reconnect does not silently restore it;
- settlement `build` denial and wilderness success;
- interest view revision bump, delta fetch, truncation, and full-volume fallback;
- transport-only session rejects with `blueprint.edit_unavailable`.

### Save/load

- empty edits omit the field and keep the existing checksum;
- roundtrip preserves revision, checksum, and effective volume;
- missing placement/package/wrong hash/contiguous-revision violation rejects with `save.invalid_placement_edits`;
- D-035 read-only load retains edits without applying them.

### Performance

- 1,000 edits in one batch under 1 ms of validation on the benchmark host;
- 2,000 active agents unaffected (no per-agent edit work);
- interest view stays within its 64-road/64-building caps with revision entries;
- save/load of 10k edited placements stays within the existing save budget or gets a documented exception.

## 11. Rollout

1. ✅ Land this ADR as **Accepted** and answer Q-119/Q-120 (Option A each, 2026-11-30).
2. ✅ Implement the pure core edit log and validation in `core_city`/`core_blueprint` with no protocol (#468/#492).
3. ✅ Land the protocol types and bounds (#586) and the placement-scoped lock apply path (#587).
4. ✅ Persist the log per placement, including per-delta batch revisions, and cover the save matrix (#598/#602).
5. ✅ Publish the per-building `placement_revision` in interest views (#599) and surface it in the 3D client (#603); an incremental delta cache remains.
6. ✅ Add the add-only editor undo path (removal batches stay non-undoable until a bridge read API can restore the previous material).

The feature is incomplete until it survives save/load, a second player, and a reconnect, per the Phase 6 definition of done.

## 12. Resolved and remaining questions

- **Q-119 (answered Option A):** exact-revision optimistic concurrency; a stale batch is rejected with `blueprint.revision_stale` and the client reloads. No CRDT and no silent last-writer-wins.
- **Q-120 (answered Option A):** a 300-tick lease refreshed by accepted edits, released on disconnect, Admin force-release; reconnect does not silently reclaim.
- Compaction threshold and whether the persisted log is capped by bytes or entries.
- Whether structural invalidity should reject the batch or allow a "damaged" state.
- Whether the edit log belongs in `ServerSave` or a sidecar per-placement file.


## In-memory world slice (2026-12-01)

The authoritative server now keeps a process-local `placement_edits` log per placement: `PlacementEditLog` records the core `PlacedBlueprintEdit` plus one revision per retained delta so `placement_edits` can page by `after_revision`. Edits require the existing package-hash advisory lock (v0; no placement-scoped lease yet), an exact `expected_revision`, and bounds derived as `ceil(bounds_m / 0.1)` clamped to `u16`. Success advances the tick; rejection and reads never mutate. The log persists as an optional `placement_edits` save array (per-delta revisions included); it remains excluded from the world checksum.


## Bridge call (2026-12-02)

`TownsmithCore.edit_placement_voxels(placement_id: String, edits_json: String) -> String` exposes the D-038 batch to the single-player/developer bridge without a `townsmith-server` dependency. `placement_id` is decimal; `edits_json` is a JSON array of `{"pos":[x,y,z],"material":n}`. The call keeps a bridge-local `BTreeMap<u64, PlacedBlueprintEdit>` (process state, never serialized and never part of a checksum), applies the same pure-model `apply_batch` semantics as the server, and derives bounds as `ceil(bounds_m / 0.1)` clamped to `u16`. The expected revision is the log's own current revision because the bridge has no competing writer.

Success returns `{"ok":true,"placement_id":<id>,"revision":<new>,"checksum":"<16 hex>","edit_count":<n>}`. Rejections return `{"ok":false,"error_code":"<code>","error":"<message>"}` with the shared protocol strings: `blueprint.edit_unknown`, `blueprint.edit_batch_empty`, `blueprint.edit_batch_too_large`, `blueprint.edit_out_of_bounds`, `blueprint.edit_material_unknown`, `blueprint.edit_duplicate_position`, `blueprint.revision_stale`, plus `invalid_json` for a malformed array or id and `content_read_only` for a D-034 read-only world. The D-035 bridge-wide read-only freeze rejects this call and every other world/simulation mutator with `content_read_only` without touching logs or undo stacks. Logs are pruned by `world_clear_placements`, `world_remove_placement`, and a successful `world_load`, so a stale id can never alias a new placement. The standalone editor panel provides selection, apply, and add-only undo; restoring a replaced material needs a bridge read API and stays out of scope.


## In-engine voxel editor panel (2026-12-02)

`godot/voxel_editor.tscn` (with `voxel_editor.gd`) is a standalone developer scene, outside the world scene and the dashboard. It owns one `TownsmithCore` instance and drives only `edit_placement_voxels`:

- placement id and revision readout, with the placement bounds and hash read from `world_placements`;
- material, metre-space X/Y/Z (0.1 m steps) and a 1–8 cube size, converted to local cell indices;
- add/remove mode (remove sends `material: 0`) and one bounded batch per press (at most 512 edits, under the 1,024 cap);
- every returned code shown verbatim, including `blueprint.edit_unknown`, `blueprint.edit_out_of_bounds`, `blueprint.edit_material_unknown`, `blueprint.edit_duplicate_position`, and `blueprint.revision_stale`.

Undo is deliberately **add-only** in v1. The panel keeps a bounded history (8 entries) of accepted add batches per placement with each batch's cells and before/after revision. "Undo last add" sends the inverse as a single bounded removal batch (`material: 0`) for the same cells at the current bridge revision, then pops the entry and shows the undone batch revision plus `undone=1` (one batch; the smoke's batch has two cells) and the new log revision. The bridge has no voxel read API, so the material a cell held before the add is not recoverable and a removal cannot be restored; Undo is disabled when no add is recorded, when the last accepted batch was a removal (including the undo removal itself), or when the current revision is not the recorded batch's next revision (an external batch). Rejections use the same verbatim codes (`blueprint.revision_stale`, `blueprint.edit_out_of_bounds`, …), and a rejected undo changes neither the log nor the history. A later accepted add records a fresh undoable entry.

`--smoke` proves the call path deterministically: it rejects a missing placement with `blueprint.edit_unknown`, places a fixture house through `world_place_blueprint`, applies one 1-voxel add (revision 1), applies a second two-cell add (revision 2), verifies the Undo button is enabled, then undoes that add as a two-cell removal batch (bridge log revision 3, `undone=1`), verifies the delta count, and verifies the button is disabled afterwards. It prints exactly `VOXEL_EDITOR_SMOKE status=ok revision=2 code=ok undone=1`, where `revision=2` is the undone add batch's revision (the removal itself is a new accepted batch, log revision 3). `scripts/smoke_voxel_editor.sh` runs the scene twice headlessly, requires one marker per run, pins that marker, diffs the marker files, and prints `VOXEL_EDITOR_SMOKE status=ok runs=2 revision=2 code=ok undone=1`. The bridge log stays process-local: the panel never saves, renders, or connects to a server.

## Two-client edit-while-place (2026-12-03)

`crates/server/tests/concurrent_edit_place.rs` runs two real loopback clients over `run_listen` and pins the interleaved guarantees. A placement locked by one session rejects the other session's edit with `blueprint.edit_locked` and an unchanged checksum; the lock is keyed by **package hash** (v0, no placement-scoped lease), so two instances of the same package share one lock while each keeps its own edit log and revision. Interleaved edits on two different packages advance independently (`0→2` and `2→4`), and the interest view plus `placement_edits` page expose the same revisions and deltas. A never-placed id returns `blueprint.edit_unknown`, and an `expected_revision` one behind returns `blueprint.revision_stale`; both leave the tick and checksum untouched. There is no server demolish command yet, so removal cannot be exercised over the wire; the unknown-id case covers the same rejection branch. Two identical runs produce the same scenario outcome and final checksum.


### Accessibility

Every control in the panel carries a screen-reader name and a description bounded to 160 characters. Descriptions are regenerated from the visible text after each update, so a revision, bounds, log, or status readout never drifts from what is shown and no `!key!` localization fallback is exposed. The revision and bounds readouts and the bridge log are polite live regions; the status line is assertive. `--smoke` runs the audit after its state checks and prints exactly `VOXEL_EDITOR_A11Y status=ok checks=24`: all controls labelled, descriptions bounded, Apply enabled and Undo disabled after the undo, the status line assertive, the log polite, and the revision readout showing the accepted batch. `scripts/smoke_voxel_editor.sh` requires that marker exactly once, pins `checks=24`, and still diffs every `VOXEL_EDITOR*` line between the two runs.
