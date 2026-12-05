---
title: Code Audit Findings
project: Townsmith
status: audit-report
updated: 2026-12-05
tags:
  - townsmith
  - audit
  - tech-debt
---

# 95 — Code Audit Findings (2026-12-05)

> [!info] What this note is
> The second full-codebase defect audit (2026-12-04 → 2026-12-05), performed for a **fix session**. Every finding has a stable area ID, severity (P0–P3), `file:line`, problem statement, evidence, suggested fix, and a regression-test suggestion. This is a working report, not a design doc; resolve it by fixing and striking findings, then retire the doc. It supersedes the open-ledger workflow of [[78 - Code Audit Findings]] — all 84 F-xxx findings there were fixed (PRs #235–#287 + follow-ups), and reviewers who re-checked prior-audit fixes this round found no regressions. Verbatim agent reports with full coverage notes live in the audit workspace (`townsmith-audit-reports/2026-12-05-{cs,auth,srv,ops1,gd2}.md`, sibling of the repo, not committed); this doc carries the complete finding text.

## Findings summary

| Area | Findings | P0 | P1 | P2 | P3 | Status |
|---|---|---|---|---|---|---|
| Content stack (CS) | CS-01..CS-08 | 0 | 1 | 3 | 4 | complete |
| Server auth/TLS (AUTH) | AUTH-01..AUTH-08 | 0 | 0 | 3 | 5 | complete |
| Server core (SRV) | SRV-01..SRV-05 | 0 | 0 | 1 | 4 | complete |
| Server persistence (PERS) | — | — | — | — | — | in progress |
| City simulation (CITY) | — | — | — | — | — | in progress |
| Godot bridge (BRIDGE) | — | — | — | — | — | in progress |
| GDScript client (GD) | GD-01..GD-05 (partial) | 0 | 0 | 3 | 2 | complete |
| GDScript remainder (GD2) | GD2-01..GD2-07 | 0 | 0 | 3 | 4 | complete |
| Bench harness (OPS3) | — | — | — | — | — | in progress |
| Scripts + CI (OPS1) | OPS1-01..OPS1-10 | 0 | 1 | 3 | 6 | complete |
| Docs integrity (OPS2) | OPS2-01..OPS2-06 | 0 | 0 | 3 | 3 | complete |
| Core blueprint (BP/LIB) | BP-01, LIB-01 | 0 | 0 | 0 | 2 | complete |
| **Total (confirmed)** | **51** | **0** | **2** | **19** | **30** | |

No P0 findings: nothing found allows data loss, corruption, or an auth bypass/RCE on the current surface. The two P1s are a fail-open content-validation gap (CS-01) and a benchmark gate that cannot fail (OPS1-01).

## Audit method

- Twelve parallel read-only deep reviews (subagents) covering: content stack, server auth/TLS, server core, save/journal, vote/fault smokes, city simulation (two halves), godot_ext bridge, GDScript client, bench harness, scripts+CI, docs integrity, and a parent-session pass over core_blueprint, the new campaign smoke script, and spot-verification of reported findings.
- The 2026-12-04 session was interrupted (PC reboot) and two agents had died of output-token limits; unfinished scopes were split and relaunched with strict output caps and step budgets. Every finding below was re-verified against the cited code by its reporting agent; the parent session additionally spot-verified both P1s (CS-01, OPS1-01) and several P2/P3s (OPS1-04, LIB-01, BP-01) by direct read.
- No agent ran cargo builds or tests. The parent ran the full gate at the audited HEAD (table below).
- Prior-audit (docs/78) fixes were re-verified present where reviewers looked — vote-cancel→Admin role special case, roster removal on disconnect, hello-attempts cap, resume rate-limit bypass list, `time_control` Admin-only, permission-check-before-idempotency ordering (SRV); F-036 terrain chunk-cells smoke (#549); save version matrix; F-029/F-030 seed guards. No regressions found.

## Gate results (HEAD `105b182`, 2026-12-05)

| Gate | Result |
|---|---|
| `cargo fmt --all --check` | clean (exit 0) |
| `cargo clippy --workspace --all-targets -- -D warnings` | clean (exit 0, zero warnings) |
| `cargo test --workspace` | **2313 passed, 0 failed** |
| Godot headless smokes | not run — no Godot binary in the audit environment (`GODOT` unset); CI godot-smoke job covers these on PRs |
| Prior snapshot comparison | 2282 passed on the 2026-12-04 tree; growth is tests added by #686–#688 and interim commits, no failures |

## Fix session status (2026-12-05)

> [!success] Fix session complete on branch `fix/audit-2026-12`
> Every confirmed finding below was re-verified on HEAD; each is either fixed on an isolated branch/worktree, reviewed by a separate agent, and merged into `fix/audit-2026-12`, or explicitly deferred in the table. The branch (which also merges `docs/audit-2026-12`) is a local-only integration branch; no branch was pushed. Godot is not installed in this environment, so GDScript smokes are CI-only; every Rust gate and Python/shell self-test listed below ran locally.

| Finding | Status | Evidence |
|---|---|---|
| CS-01, CS-02, CS-03 | **Fixed** | `3f29c24`, `f425f26`, `8cfe727`; prop→room reference pass, bounded reads, tests |
| CS-04 | **Fixed** | `7f7c8ed`; `--content-packs` now runs `validate_references` before bind, fail-closed CLI tests |
| CS-05, CS-06, CS-07, CS-08 | **Fixed** | `cb6a3e4`, `6bf9408`, `b1540b0`, `1c590d2`, `56c6244`; content-CLI guards and parity |
| AUTH-01, AUTH-04 | **Fixed** | `a23fce8`, `33bec06`; ban revokes token families/evicts live sessions; per-frame token sweep |
| AUTH-02 | **Fixed** | `a7b8cae`, `bff19dd`, `d46d29b`; per-name 5/60 s backoff (30 s→15 min) shared by known and unknown names, 16/IP + 256 global pre-auth caps, absolute 10 s deadline enforced across partial plaintext/TLS frames; per-IP attempt bucket tracked as Q-132 |
| AUTH-03 | **Deferred** | Strict TLS-exporter binding rejects every cross-connection `resume` (including `godot/mp_client.gd --reconnect --tls` and the new-connection resume in `tls_listen_matrix`); tracked as [[09 - Open Questions]] Q-131 with the contract options; not claimed fixed |
| AUTH-05, AUTH-06, AUTH-07 | **Fixed** | `4f00d84`, `c0b2e67`, `a433ddc`; shared 0600 policy for ban/TLS key, resume retained-window enforcement |
| AUTH-08 | **Fixed** | `f0f83c5`, `615e46d`, `70f7b18`, `bff19dd`; redacted `auth` counters in `server_status`, unknown-account and banned live/resume increments, additive wire compatibility, `auth_join` failure audit test |
| SRV-01, SRV-03, SRV-05 | **Fixed** | `75d2386`, `81e8c20`, `e9acfda`, plus roster follow-up `cbf9388`; duplicate guard, single vote drain, logout lock release |
| SRV-02 | **Fixed** | `ef0d332`; parked-session prune at connection switch, churn/expiry test |
| SRV-04 | **Deferred** | 250k placement/road `O(n)` scans need an indexed design and before/after benchmark; correctness unaffected |
| GD-01, GD-02, GD-03, GD-04, GD-05 | **Fixed** | `3850aa9`, `b9ece97`, `aa0798b`, `84689fc`, `cc1c46a`, `b652401`; locale/state/bridge/chat fixes |
| GD2-01, GD2-03, GD2-04, GD2-05, GD2-07 | **Fixed** | `e97744e`, `725d076`, `59e3dad`, `cf9e9e4`, `b9ece97`; campaign panel, reasons, smoke checks, encapsulation |
| GD2-02 | **Fixed** | `b5461e9`, `91f221f`; narrowed `--expect-fail` reasons to certificate/handshake rejection |
| GD2-06 | **Deferred** | Per-frame `get_meta` caching in `world_placement.gd`; no Godot runtime to verify or benchmark the refactor safely |
| OPS1-01, OPS1-02 | **Fixed** | `490ce87`, `a776136`, `5c6f09b`, `0bcce14`; exit-code contract, canonical/complete selection, shell/Python self-tests |
| OPS1-03, OPS1-04, OPS1-05, OPS1-07, OPS1-10 | **Fixed** | `f99df76`, `c7c013f`, `cb6b4dc`, `2226ad3`; CI self-tests, city-loop comparison, README/CI fixes |
| OPS1-06, OPS1-08, OPS1-09 | **Fixed** | `ff8381d`, `481c562`; shared GPU matcher, canonical artifact selection, exit propagation |
| OPS2-01..OPS2-06 | **Fixed** | `55511f5`, `7067b46`; docs index/map, ADR statuses, docs/78 reconciliation, template |
| BP-01, LIB-01 | **Fixed** | `eb83b64`, `04e17ae`; namespaced id grammar and `TooLarge` stored-file error |

Deferred findings remain open by design and are not silently marked fixed. AUTH-03 is the only security-relevant deferral; the shipped listener still issues unbound tokens until Q-131 chooses a reconnect-preserving binding or explicitly makes TLS resume re-authenticate.

Fix-session verification on `d46d29b`: `cargo fmt --all --check` and `cargo clippy --workspace --all-targets -- -D warnings` clean; `cargo test --workspace` **2354 passed, 0 failed** (2313 at the audited HEAD plus 41 new tests, including partial-frame deadline coverage over plaintext and TLS); `scripts/check.sh` green including all Python/shell self-tests and the locale/content schema gates; server `--loopback-smoke`, `--vote-smoke` (checksum unchanged `ec840a35bac5065a`), `--placement-smoke`, `--resume-smoke`, and `--save-load-smoke` all `status=ok`. Godot/GDScript smokes were not run locally because no Godot binary is installed; CI covers them.

## Wave 2 fix session (2026-12-05, second audit batch)

The second audit batch added 85 findings across eight reports (`bench`, `core-voxel`, `core-simcity`, `core-blueprint`, `ext`, `perf2`, `gd3`, `sec2`). All were triaged on `f2372b0`; none was a P0. Several reports were explicitly preliminary or verification notes, so the classification below distinguishes code changes from findings that were already fixed or did not reproduce.

**Outcome: 22 fixed, 4 already fixed, 12 not reproducible/clean, 47 deferred, 0 unexplained.** No finding is marked fixed without a code/test/commit trail.

| Area | Fixed | Already fixed | Not reproducible / clean | Deferred | Evidence |
|---|---:|---:|---:|---:|---|
| BENCH-01..07 | 4 | 1 | 1 | 1 | `771292a`, `d0af737`; BENCH-02 already fixed by CS-08; BENCH-06 bounds verified and pinned |
| CV-01..15 | 5 | 0 | 0 | 10 | `f7ef5ff`; absolute delta caps, height/range guards, non-finite bounds |
| SC-01..10 | 1 | 1 | 4 | 4 | `175d084`; SC-05 already fixed by `9bfb580` |
| CB-01..15 | 4 | 1 | 0 | 10 | `75d64b9`; CB-13 already fixed by LIB-01 (`04e17ae`) |
| EXT-01..07 | 3 | 0 | 1 | 3 | `89e87ca`; EXT-02/05 need FFI error plumbing, EXT-06 is a trust-boundary design item |
| PF-01..06 | 1 | 0 | 2 | 3 | `3a9093a`; PF-02/03 defer with SRV-04, PF-04 with GD2-06 |
| GD3-01..10 | 0 | 1 | 2 | 7 | GD3-07 already fixed by `725d076`; GD3-01/02/03 defer with GD2-06 |
| SEC2-01..15 | 4 | 0 | 2 | 9 | `82bd31d`, `9a39980`; SEC2-09/10 verified safe |

**Fixed:** BENCH-01, 03, 04, 05; CV-01, 02, 03, 04, 05; SC-01; CB-01, 02, 03, 05; EXT-01, 03, 04; PF-01; SEC2-01, 02, 03, 08.

**Already fixed before wave 2:** BENCH-02 (CS-08), SC-05 (`9bfb580`), CB-13 (LIB-01), GD3-07 (`725d076`).

**Not reproducible or clean:** BENCH-06 (index/format bounds already consistent; test pinned), SC-04 (population guard), SC-06 (validated footprint bounds), SC-07 (no population division), SC-10 (edit bounds already tested), GD3-04 (`_prepare_chat` connects once per branch), GD3-06 (all 318 `.get` calls supply defaults), PF-05 (ordered `BTreeMap`/`Vec` outputs), PF-06 (`PolicySpatialIndex` already used), EXT-07 (only the expected `ExtensionLibrary` unsafe impl), SEC2-09 (mismatch echoes already truncated), SEC2-10 (only the environment variable name is printed).

**Deferred:** BENCH-07 (fixture covers 3 of 6 document kinds); CV-06..CV-15 (saturating/overflow/streaming/duplicate-palette/NaN-noise design and 32-bit edge cases); SC-02, SC-03, SC-08, SC-09 (finite-time assumption, debug-only cap, zero-population design, info-only tax helper); CB-04, CB-06..CB-12, CB-14, CB-15 (temp counter, non-regular-file `Collision`, declared-only validation, structure/room/material/run/room-count limits); EXT-02, EXT-05, EXT-06 (multi-line FFI error plumbing, invariant expects, bridge trust boundary); PF-02, PF-03, PF-04 (indexed interest/placement scans and Godot `get_meta`); GD3-01, GD3-02, GD3-03, GD3-05, GD3-08, GD3-09, GD3-10 (Godot runtime, locale/accessibility pass, broad null/signal cleanup); SEC2-04, SEC2-05, SEC2-06, SEC2-07, SEC2-11, SEC2-12, SEC2-13, SEC2-14, SEC2-15 (GDScript containment, manifest case/containment, locale packs, uniform string caps, save recovery, dev-only smokes, sandbox design).

Wave-2 verification at integration code HEAD `d0af737`: `cargo fmt --all --check` and `cargo clippy --workspace --all-targets -- -D warnings` clean; `cargo test --workspace` **2391 passed, 0 failed**; `scripts/check.sh` green; server `--loopback-smoke`, `--vote-smoke`, `--placement-smoke`, `--resume-smoke`, and `--save-load-smoke` all `status=ok`. Godot/GDScript smokes remain CI-only.

## How to use this document

- Fix in priority order: **P1 first** (CS-01, OPS1-01), then P2 clusters per area; each area's findings are sized for focused PRs.
- Every fix gets a regression test (AGENTS.md rule). Where a fix touches an accepted ADR (D-021, D-034, D-040, D-041, D-045), update `docs/10 - Decisions.md` in the same PR; deviations need a new ADR.
- When a finding turns out to be intentional, strike it here with a one-line rationale instead of silently dropping it.
- Record fix-session PR numbers in a status table like docs/78's when the fix work lands.

---

## Content stack (CS)

Scope: `core_city` content_docs/content_loader/content_merge/content_registry(_faults)/resource_pack/pack/manifest/library/registry, `content_cli`, `content/` demo packs, schema scripts. Intent: docs/91/92/93/84/06. No P0.

### CS-01 — `validate_references` never checks `prop.allowed_rooms` (P1)

`crates/core_city/src/content_docs.rs:952-1016` (contrast `crates/core_city/src/registry.rs:362-371`)

`validate_references` iterates recipes (inputs/outputs materials), buildings (rooms + materials), and tech (requires/unlocks) — but has no prop loop, so a prop whose `allowed_rooms` names a room that exists in no merged document is accepted by `from_pack_dir`, `merge_content_documents`, and `RuntimeContent::build`, while the v1 registry rejects the identical input with `MissingRoom`. Fail-open validation gap; the doc comment at content_docs.rs:942 ("recipes, then buildings, then tech") confirms the omission is structural, not incidental. **Verified by parent read.**

Fix: add a prop→room pass to `validate_references` reusing `DocumentError::UnknownRoom`, keeping deterministic ID/field ordering.
Test: a pack prop with `allowed_rooms: ["ns:missing_room"]` must fail `validate_references` and `RuntimeContent::build` with `docs.unknown_room`, mirroring registry.rs:1108-1119.

### CS-02 — `resource_pack.json` read with no size cap (P2)

`crates/core_city/src/resource_pack.rs:506`

`load_pack` reads the manifest with a plain `fs::read` and never checks its length, unlike every sibling loader (`MAX_PACK_FILE_BYTES`, `MAX_CONTENT_DOC_BYTES`); a hostile pack can force an unbounded allocation at load time.

Fix: read through a capped reader (`File::open` + `take(LIMIT + 1)`, the pattern already at content_docs.rs:1323) or check `metadata.len()` first; add a size error variant.
Test: a `resource_pack.json` larger than the cap is rejected with a stable error code without buffering the full file.

### CS-03 — pack manifest size cap enforced only after full read (P2)

`crates/core_city/src/content_loader.rs:178-188`

`ContentPack::from_dir` calls `fs::read` on the manifest and compares `bytes.len()` to `MAX_PACK_FILE_BYTES` afterward, so a multi-GB `pack.json` is fully allocated before rejection.

Fix: use the capped-reader pattern so the limit bounds the read itself.
Test: an over-cap manifest returns `FileTooLarge` while the reader stops at cap+1 bytes.

### CS-04 — server `--content-packs` gate skips reference validation the CLI performs (P2)

`crates/server/src/main.rs:418-435` (`plan_content_packs`), contrast `crates/content_cli/src/main.rs:116`

`plan_content_packs` merges documents but never calls `validate_references`, so a pack with a recipe/building/tech reference to a nonexistent definition passes `--content-packs`/`--check-content-packs` with `status=ok` while `townsmith-content validate` rejects the same directory — despite the listen-mode comment claiming "a broken pack fails closed". The two gates disagree; CI and operators get different answers.

Fix: call `documents.content_documents().validate_references()` in `plan_content_packs` (fail closed with the `docs.*` code), or explicitly downgrade the comment/marker to state refs are unchecked.
Test: a pack whose recipe references an unknown material exits non-zero under both `--check-content-packs DIR` and `townsmith-content validate DIR`.

### CS-05 — stale `ContentConflict.kind` documentation (P3)

`crates/core_city/src/content_merge.rs:213`

The doc lists kind labels `mod`, `resource_pack`, `material`, `prop`, `room`, but the actual producers emit the six `DocumentKind` labels (material/prop/room/recipe/building/tech, content_merge.rs:374) and `mod`/`resource_pack` (content_merge.rs:309-316); `recipe`, `building`, `tech` are missing.

Fix: update the doc to enumerate both producers' actual label sets, or point at `DocumentKind::as_str`.
Test: a merge conflict on a recipe produces `ContentConflict.kind == "recipe"`.

### CS-06 — limits table omits two enforced constants (P3)

`crates/core_city/src/content_docs.rs:53-60` vs `:157`, `:160`

The module's "Limits and codes" table omits `MAX_NAME_KEY_BYTES = 96` and `MAX_TECH_COST = 100_000_000`, both actively enforced (content_docs.rs:612, :556).

Fix: add both rows, or add a doc-lint test asserting every `MAX_*` constant appears in the table.

### CS-07 — divergent `find_manifest` trust policy between pack.rs and content_loader.rs (P3)

`crates/core_city/src/pack.rs:375-386`, `:402` vs `crates/core_city/src/content_loader.rs:785-800`, `:818`

`pack.rs` accepts any entry type for `mod.json` (`symlink_metadata` → `Ok(_) => return`, no `is_file` check — a directory named `mod.json` is accepted and fails later at read time), while `content_loader.rs` requires a real file. Two loaders over the same layout make different acceptance decisions and surface different error classes.

Fix: enforce file-ness in `pack.rs` too (and decide symlink policy once), or document why they differ.
Test: a pack whose `mod.json` is a directory (and one that is a symlink) yields the same error classification from both loaders.

### CS-08 — CLI error prefix mislabels non-validate commands (P3)

`crates/content_cli/src/main.rs:221` (used at :113, :117, :160, :167)

`fail_code` always prints `CONTENT_VALIDATE status=error ...` regardless of the active command, so `resolve` failures are mislabeled; CI parsers keyed on the prefix are misled.

Fix: pass the command name into `fail_code` (or emit a command-neutral `CONTENT_CLI` prefix); keep `--json` authoritative.
Test: a `resolve` failure prints a prefix matching the invoked command.

CS clean areas: registry BTreeMap determinism + sorted checksums, runtime_content fail-closed build + base/merged ref validation, content_merge deterministic conflict detection, manifest path checks + cycle-depth caps, pack/resource_pack canonical-root and traversal checks, capped document reader, content_registry caps (256 entries / 1 MiB / 64-byte IDs), duplicate-namespace strictness is fail-closed by design.

## Server auth/TLS (AUTH)

Scope: `server/src/auth/{mod,accounts,token,bans}.rs`, `tls.rs`, listen/TLS wiring, world.rs auth paths, protocol frame limits; D-041/docs/83. **No P0/P1: no auth bypass or RCE found.** Argon2id parameters are OWASP-compliant (accounts.rs:804-806); hello gating, ban ordering, kick/logout revocation, account-file 0600, atomic bans save, non-loopback-requires-TLS, and the 1 MiB pre-allocation frame cap were all verified clean.

### AUTH-01 — ban does not evict live sessions or revoke live tokens (P2)

`crates/server/src/main.rs:1702`; `auth/mod.rs:109`; `auth/token.rs:449`

Applying a ban only stores the list: a banned account with a live authenticated session keeps playing until disconnect and its tokens stay valid; `revoke_account` has no caller outside its own test; enforcement happens only at the next auth_join/resume (world.rs:2364, 2822-2832). docs/83:135 promises eviction — and docs/83:422 later describes check-at-join-only, so the design doc contradicts itself; the security gap is real either way.

Fix: on ban application call `tokens.revoke_account(...)` and close live connections with `auth.banned` — or, if check-at-next-auth is intended v1 behavior, amend docs/83:135 and require an Admin kick for live eviction.
Test: extend `crates/server/tests/auth_ban_listen.rs`: join, ban, assert next command/token replay rejected and (per chosen semantics) connection closed.

### AUTH-02 — no per-account/IP auth budgets, login backoff, or pre-auth caps (P2)

`crates/server/src/world.rs:2333-2344`

docs/83:120-129 requires per-IP (10/min) and per-account (5/min) budgets, exponential backoff after 5 failures, and pre-auth connection caps (16/IP, 256 global); none exist — only a per-connection command bucket. An attacker opens N fresh connections and brute-forces one account at N×bucket rate; argon2 slows each guess but bounds nothing in aggregate. **Highest-value hardening before any non-loopback public listener.**

Fix: server-wide per-account failure counter with exponential backoff/lockout plus a bounded pre-auth connection registry (reject beyond cap with `auth.rate_limited`).
Test: 10 failed `auth_join` attempts for one account across connections, then assert lockout/backoff (or capped sockets).

### AUTH-03 — token TLS-channel binding plumbed but never used (P2)

`auth/mod.rs:192,202,208`; `auth/token.rs:341-344,545-546`; callers world.rs:2379,2811,2856

docs/83:107 requires tokens bound to the TLS exporter + client nonce, but the `AuthState` wrappers take no `bound_channel` argument, so every issued token carries `bound_channel: None` (test at token.rs:669 asserts this) and the binding check at token.rs:545-546 can never fire. A token leaked within the 24 h TTL is replayable from any other connection.

Fix: thread the TLS exporter value (RFC 9266) from `tls_session.rs` through `apply_frame`/world into `issue/authenticate/rotate`; fail closed on mismatch; the token.rs machinery (bind check, rotate carry-forward) already exists.
Test: listener-level resume of a token on a second TLS connection rejected; live-path claims carry `Some(channel)`.

### AUTH-04 — `sweep_expired` never called by the running server (P3)

`auth/token.rs:501`

Expired/revoked token records are only removed by `sweep_expired`, which has no caller outside its tests; a long-lived server accumulates one record per join/rotation forever (slow memory-growth DoS).

Fix: call `tokens.sweep_expired(clock_secs())` from the listener frame loop (next to `world.set_auth_now`, listen.rs:406) or on a tick boundary.
Test: issue tokens, advance the injected clock past TTL, drive one frame, assert store length dropped.

### AUTH-05 — ban file loaded without the 0600 check accounts enforce (P3)

`auth/bans.rs:142` (contrast `accounts.rs:496-502`)

`BanList::load` never checks the file mode; a world-readable bans file leaks who was banned and why. docs/83:418 additionally claims insecure files are rejected on the ban path — unmet.

Fix: reuse the `ensure_private_mode`-style check in `BanList::load`; correct docs/83:418 if rejection is not intended.
Test: chmod a bans file 0644, load, assert configured behavior.

### AUTH-06 — TLS private key mode never checked at startup (P3)

`crates/server/src/tls.rs:143`

docs/83:218 requires 0600 keys; `--tls-key` is read with no mode validation or warning. A world-readable key lets any local user impersonate/interpose the listener.

Fix: stat the key on load; reject or loudly warn when group/other-readable on Unix.
Test: a 0644 key PEM is rejected or flagged by `TlsConfig::from_paths`.

### AUTH-07 — auth resume ignores the disconnect grace window (P3, SMELL — docs ambiguous)

`world.rs:2792-2876` (compare dev path `:2727-2746`)

`apply_auth_resume` never consults `resume_window`/deadline (world.rs:2868 is its only reference), so a valid token resumes up to the 24 h TTL after disconnect, while the dev path rejects an expired window with `resume.expired`; docs/83:115-116 says resume requires the retained window. Bearer-token semantics may be intended — but decide and document.

Fix: enforce the window on auth resume too, or document in docs/83 that token TTL supersedes it.
Test: disconnect, advance past deadline, resume with token, assert chosen behavior.

### AUTH-08 — auth audit/metrics coverage mostly missing (P3)

`world.rs:1298,2394`; `listen.rs:357-372`; docs/83:140,239

Only successful join (`AUDIT_JOIN`) and kick (`AUDIT_KICK`) are audited, and only TLS handshake failures are counted; docs/83 wants ban/unban, auth failure, reuse-detection audit entries and the `auth_ok`/`auth_fail`/`resume_reuse_detected`/`banned_attempt`/`rate_limited` counters. Post-incident forensics cannot reconstruct bans or brute-force attempts.

Fix: add audit ring entries (code-only per docs/83:332) and emit the :239 counters, redacted.
Test: listener test asserting an audit entry after a rejected `auth_join` and after a ban is applied.

AUTH improvements: wire `sweep_expired` + counters into the same per-frame hook; per-account backoff + pre-auth caps (AUTH-02) before any public listener; thread TLS binding end-to-end (AUTH-03); reconcile docs/83's internal contradictions (:135 vs :422, :107, :418) or file the deltas as Q-items; centralize the 0600 file-mode policy behind one shared helper.

## Server core (SRV)

Scope: world.rs (lines 1–5690), protocol.rs validators + transport-only handle, listen.rs broadcast/session lifecycle, vote.rs. No P0/P1. Not re-audited this round: listen.rs accept loop/stress, placement.rs, main.rs, protocol_command_faults.rs, save.rs (PERS scope), world.rs test module.

### SRV-01 — AuthJoin lacks Hello's duplicate-session guard; roster and votes corrupt (P2)

`world.rs:2348-2401` (missing guard) vs `:2427-2432` (Hello guard), `:1645-1648` (unconditional removal)

`Hello` rejects a name already in `online`, but `AuthJoin` issues a fresh token family and inserts the name with no check, so two concurrent sessions per account are possible; when either disconnects, `remember_disconnect` removes the name unconditionally, orphaning the still-live session from the roster — vote quorum rejects it with `vote.unknown_player`, and `online_player_count`/`ServerStatus.online` undercount.

Fix: in `AuthJoin`/`apply_auth_resume`, reject when the account's display name already has a live session (mirror Hello), or make `remember_disconnect` skip removal when `other_session_for_player` reports another live session for the same player.
Test: authenticate two sessions as one account, disconnect the first, assert the second stays in `ServerStatus.online`/count and can still vote.

### SRV-02 — parked sessions never pruned on auth servers; locks suppressed (P3)

`world.rs:2721-2723`, `:2952-2955`, `:1529-1532`, `:1609-1615`

With auth enabled, `apply_resume` always routes to `apply_auth_resume`, so `adopt_parked_session` — the only removal path besides same-id reactivation, which monotonic connection ids make impossible (world.rs:1468-1472) — is unreachable: every disconnected auth connection leaves a `SessionState` forever, and a parked entry with an open resume window keeps `other_session_for_player` true, suppressing advisory-lock release on later disconnects.

Fix: prune parked entries with `!hello` and expired/absent `resume_window` in `activate_session`/`close_connection`, or remove the matching parked record in `apply_auth_resume` on success.
Test: with auth on, churn 100 connect/disconnect cycles; assert the parked table stays bounded and locks release on a subsequent lone disconnect.

### SRV-03 — `evaluate` calls `tick_vote()` twice; second call is a guaranteed no-op (P3, SMELL)

`world.rs:2275` and `:2346`

Nothing between the calls mutates vote state, so the second invocation is dead weight obscuring the drain contract; only `apply_time_vote`'s call (world.rs:2653) is load-bearing.

Fix: delete the call at world.rs:2346; keep the pre-match drain and the post-ballot drain.
Test: the time-vote loopback golden (vote.rs:1264, checksum `ec840a35bac5065a`) must stay byte-identical.

### SRV-04 — per-command O(n) scans will not scale to 250k placements (P3, SMELL)

`world.rs:3208-3213`, `:3752-3759`, `:4377-4405`, `:1963-1978`

Idempotency (`same_placement` over all placements), edit lookup (linear `find`), road conflict detection, and interest-view road filtering each scan the full collection per command; at D-017 scale every `place_blueprint`/`edit_placement_voxels`/`set_interest` costs O(n) under the rate limiter.

Fix: index placements by `(blueprint_hash, rotation_deg, centre_mm)` and roads by perpendicular coordinate or a spatial grid.
Test: extend the `placements` bench bin with a 250k-placement before/after op-budget comparison (AGENTS.md benchmark rules).

### SRV-05 — `Logout` never releases advisory blueprint locks (P3, SMELL)

`world.rs:2465-2484` vs `:2485-2493` + `:1638-1644`

`Logout` revokes the token family and closes the session but bypasses `remember_disconnect`, so blueprint locks survive until lease expiry even when `retain_locks_on_disconnect` is false — while `Disconnect` releases them.

Fix: call the lock-release portion of `remember_disconnect` (or `release_blueprint_locks` guarded by `other_session_for_player`) on Logout when `!retain_locks_on_disconnect`.
Test: AuthJoin → BlueprintLock → Logout; assert the lock table is empty afterwards.

SRV improvements: drain vote outcomes on the server tick loop, not only on command arrival (idle-expired votes stay unresolved; a passed pause stays unapplied); confirm step-while-paused semantics (`apply_time_control` calls `advance_unpaused(DAY_SECONDS)` directly, world.rs:2979-2981 — check intent vs docs/05 and D-021, UNVERIFIED); unify JSON strictness (`PlacementEditOp` uses `deny_unknown_fields`, protocol.rs:907, while command payloads decode leniently — UNVERIFIED); add a session-churn adversarial test corpus (double AuthJoin, parked pruning, lock release across Logout/Disconnect/EOF/writer-panic).

## GDScript client (GD) — partial coverage

Scope reviewed: mod_manager.gd, resource_packs.gd, resource_preview.gd, content_i18n.gd, content_mismatch_screen.gd + 7 scenes; mp_world_client.gd PARTIAL (lines 1218–2407, 3175–3534, 3675–4134). Remainder (world_placement.gd main play path, settlement screens, chat panel, main menu, panels, campaign panel, mp clients) is covered by the GD2 pass below.

### GD-01 — content-mismatch screen is English-only (P2)

`godot/content_mismatch_screen.gd:25-33,181-182,206-211`

The player-facing content-mismatch screen (server rejects hello with `content_hash.mismatch`) hardcodes English TITLE/INSTRUCTION_TEXT/SAFETY_TEXT/buttons; D-022 requires key-based EN+DE. Blocks MP entry for DE players.

Fix: move strings into `world_i18n` keys; extend the `check_locale.sh` floors to this panel.

### GD-02 — mod_manager calls `content_packs_json` without a `has_method` guard (P2)

`godot/mod_manager.gd:191-202,249`

`_load_from_bridge` calls `_core.content_packs_json(...)` unguarded; a stale `libtownsmith_core.so` (the F-082 risk class) crashes the panel in `_ready` instead of falling back to the fixture.

Fix: gate on `has_method`; test with a stub class lacking the method. A repo-wide `has_method` bridge-guard convention would prevent the whole class.

### GD-03 — mod_manager strings English-only with no recorded exemption (P3)

`godot/mod_manager.gd:46-48,145,868-914`

Self-documented "developer text for now", but D-022 has no recorded exemption for it.

Fix: key the strings, or record the exemption in docs/16.

### GD-04 — stale "nothing reads it" comment in content_i18n.gd (P3)

`godot/content_i18n.gd:8-9`

The header claim contradicts world_placement.gd:14 (preload) + smoke assertions.

Fix: update the comment.

### GD-05 — chat command silently dropped outside CHAT_ACTIVE (P2)

`godot/mp_world_client.gd:2382-2387`

`_on_chat_command` returns with no feedback when phase != CHAT_ACTIVE; the player's message vanishes with no UI indication during the lock flow.

Fix: local rejection marker mirroring `_settlement_reject_local`.

GD improvements: all audited .tscn are script-only Control roots (no node-path drift possible); `mp_world_client._handle_message` fails closed on unknown messages — extend that "never silently drop" property to chat; extend the locale gate to every new player-facing panel; mod_manager smoke is a good template; reconnect/catch-up flow is well-reasoned.

## GDScript remainder (GD2) — campaign panel, mp clients, menu, world placement (partial coverage)

Scope reviewed fully: campaign_panel.gd, campaign_panel_smoke.gd, mp_client.gd, mp_tls_client.gd, server_status_panel.gd, time_vote_panel.gd, menu_settings.gd, app_state.gd; partial: main_menu.gd (lines 830–944 + pattern greps) and world_placement.gd (lines 1–474, 2609–3808 spot reads, 5225–5319, get_meta/connect greps); fragments/greps only: settlement_screen.gd, chat_panel.gd, district_panel.gd. Prior-audit fixes F-035, F-038, and F-070 re-verified as fixed in current code; no regressions found in the audited regions. Every cited line below was independently re-verified by the parent session by direct read.

### GD2-01 — campaign panel row a11y names hardcode English prefixes (P2)

`godot/campaign_panel.gd:112`

Row accessibility names prefix the localized step title with hardcoded `"Done: "`/`"Next: "`/`"Pending: "` strings while every other player-facing string in the panel resolves through key-based `_t()` — a D-022 violation.

Fix: add `base.ui.campaign.a11y.done/next/pending` keys (EN+DE) to `world_i18n.gd` and compose the prefix via `_t()`.
Test: in `campaign_panel_smoke.gd`, after `set_locale("de")`, assert no row `accessibility_name` starts with an English prefix (requires the GD2-05 check fix).

### GD2-02 — TLS negative probe passes for TCP-level failures (P2)

`godot/mp_tls_client.gd:164-165,169-170,185-188,373-381`

Under `--expect-fail handshake`, TCP-level failures (connect refused/lost, CA load error) call `_finish_refused()`, which prints the same passing marker `MP_TLS_CLIENT status=ok handshake=fail` and discards its `_reason` — so the negative TLS assertion passes even when no server is listening at all, contradicting the in-code comment "keep the two distinct" (lines 162–163).

Fix: reserve the passing marker for genuine handshake rejections (fail on TCP-level errors even under `--expect-fail`), or include `reason=<...>` in the refused marker and assert on it in the smoke.
Test: extend `scripts/smoke_mp_tls_client.sh` with a `--expect-fail handshake` run against a closed port and require `status=fail` (or a distinguishing reason field).

### GD2-03 — `new_city_requested` not rolled back on failed scene change (P2)

`godot/main_menu.gd:861-874` vs `:854-859`, consumed at `godot/world_placement.gd:446-450`

`AppState.new_city_requested = true` is never rolled back when the following `change_scene_to_file` fails (only `push_error`), unlike the adjacent resume path which clears its flag on failure; a stale flag leaks into the next world load and wrongly shows the new-city campaign welcome modal (e.g. on a later Resume session).

Fix: mirror the resume rollback — on `change_scene_to_file` failure for the new_city branch, reset `AppState.new_city_requested = false` (or set the flag only after a successful scene change).
Test: menu-level smoke with a stubbed failing scene change asserts the flag is false afterwards; integration check that a subsequent resume load does not trigger the welcome modal.

### GD2-04 — `_step_title` computes an unused fallback (P3)

`godot/campaign_panel.gd:170-174`

`_step_title` computes a human-readable `fallback` from the step id but never uses it, so a missing or empty `base.content.tutorial.*` content entry degrades silently to whatever `ContentI18n.display` returns.

Fix: `var text := ContentI18n.display(key, locale); return text if not text.strip_edges().is_empty() else fallback`.
Test: smoke with a content locale missing a tutorial key asserts every row text stays non-empty and human-readable.

### GD2-05 — DE a11y smoke check is self-defeating (P3)

`godot/campaign_panel_smoke.gd:45`

The DE a11y check's `or i18n.locale() == "en"` clause passes even if the locale silently stays English, and it greps only the panel-level description for one phrase, so it cannot catch the hardcoded English row prefixes at campaign_panel.gd:112.

Fix: assert `i18n.locale() == "de"` as its own required check (no escape clause), and extend the content assertion to row `accessibility_name`s for English prefixes.
Test: temporarily break the DE table entry and confirm the smoke now fails instead of passing via the locale fallback.

### GD2-06 — per-frame `get_meta` churn remains in two hot paths (P3)

`godot/world_placement.gd:543,548` and `:1134-1159`

The per-frame `get_meta` churn F-070 eliminated for the industry spinner and heatmap ground remains: utility/service nodes re-read `base_y` via `get_meta` every frame, and each traffic car performs ~7 `get_meta` calls per frame in `_place_car`/`_update_traffic` (plus a `set_meta("t")` per car per frame).

Fix: snapshot per-node and per-car metadata into pooled typed arrays at spawn time (the `industry_animated` pattern) and read from the arrays in `_process`.
Test: `townsmith-bench --bin traffic` (or a meta-call counter assertion) with a timing/call-count gate on the 2,000-car scene.

### GD2-07 — probe reaches into a child scene's private member (P3)

`godot/mp_client.gd:1332`

The probe sets `_content_mismatch_screen._suppress_smoke = true` — an unchecked cross-scene contract that becomes a runtime invalid-index error if `content_mismatch_screen.gd` renames or removes the flag.

Fix: replace with a public API on the child scene (constructor argument or `configure(suppress_smoke)` method) so the coupling is explicit and rename-safe.
Test: content-mismatch smoke that instantiates the screen as a child and asserts the child does not run its own `--smoke` exit path.

GD2 improvements: `mp_client.gd`, `mp_tls_client.gd`, and `server_status_panel.gd` each reimplement the same length-prefixed JSON framing, deadline, and u32 helpers — a shared protocol helper would remove three copies of this bug surface; standardize a reason field on all `--expect-fail` markers (GD2-02 pattern) so future negative-assertion harnesses cannot pass for the wrong reason; move the punctuation separators at campaign_panel.gd:182-189 into locale keys for full DE conformance; `settlement_screen.gd` (5,126 lines), `chat_panel.gd` (2,112), and `district_panel.gd` (1,951) exceed a single audit pass — schedule a dedicated follow-up (mutation re-read flow; `_cursor_stack` bounds at settlement_screen.gd:1017-1031 look sound but were only fragment-reviewed).

## Scripts + CI (OPS1)

### OPS1-01 — bench_metropolis_gate.sh never propagates the gate result to its exit code (P1)

`scripts/bench_metropolis_gate.sh:260-355`

The Python heredoc computes `checks`/`gate_result` ("fps_targets_met" vs "not_met") but never exits non-zero on `not_met` (line 355 ends the block with no `sys.exit`), so the script exits 0 even when docs/68 frame thresholds are missed. **Verified by parent read.**

Fix: `raise SystemExit(0 if all_checks else 1)` inside the heredoc, keeping the JSON/marker for tooling.
Test: synthetic run JSON below threshold → exit 1; passing fixture → exit 0.

### OPS1-02 — mtime-based result selection lets an insufficient artifact shadow a complete one (P2)

`scripts/check_metropolis_gate.sh:33-40`

"Newest file" selection by `-nt` lets a freshly written partial/`status=insufficient` artifact shadow a complete gate result (assemble_gate_result.py:1924-1931 only warns).

Fix: prefer the canonical `${SCENE}.json` when present, otherwise select by parsed status/validity, or require an explicit path.
Test: fixture dir with a complete result plus a newer insufficient one; assert the complete one wins.

### OPS1-03 — no CI/check.sh wiring of the python tools' `--self-test` (P2)

`.github/workflows/ci.yml`; `scripts/check.sh`

compare_bench.py, check_metropolis_gate.py, assemble_gate_result.py, and summarize_playtest.py self-tests run nowhere in CI or the local gate, so tooling regressions surface only inside a real benchmark run.

Fix: add a CI step and a check.sh line running each `--self-test`.

### OPS1-04 — bench_city_loop.sh: global `failed` flag + missing-key tolerance (P2)

`scripts/bench_city_loop.sh:36-50`

One global `failed` flag makes every scenario's `CITY_LOOP … status=` line print `failed` after the first scenario fails, and `float(got.get(key, 0.0))` silently passes when a `close` key is missing from both baseline and candidate. **Verified by parent read.**

Fix: per-scenario status (reset `failed` each iteration; global only for the final exit); require the key in both dicts before comparing.
Test: two scenarios, first fails → line 1 `status=failed`, line 2 `status=ok`; a missing close key fails, not passes.

### OPS1-05 — ci.yml lacks a top-level `permissions:` block (P3)

`.github/workflows/ci.yml` (contrast phase0-benchmark.yml `permissions: contents: read`); default token scope is broader than needed.

Fix: add `permissions: contents: read` (plus whatever the job needs).

### OPS1-06 — `_aggregate_hardware` hides unknown matches behind "true" (P3)

`scripts/check_metropolis_gate.py:1208-1214`

Filters out `None` (unknown) matches and returns "true" when any remaining result is True.

Fix: return "unknown"/"partial" when any match is None and none is False.
Test: unit-test aggregation with `[True, None]`.

### OPS1-07 — bench_phase0.sh records git_dirty=False when git fails (P3)

`scripts/bench_phase0.sh:95` — `git_dirty = bool(command(...))` claims "clean" provenance from a failed probe.

Fix: capture the return status; mark provenance unknown on failure.

### OPS1-08 — `"late" in key` substring over-match in the gate assembler (P3)

`scripts/assemble_gate_result.py:615` — catches unrelated keys (e.g. "platform", "translate") as late-gate candidates.

Fix: whole-token match or explicit key equality.
Test: a "platform_..." route key is not collected.

### OPS1-09 — reference-rig detection diverges from the evaluator's GPU match (P3)

`scripts/bench_metropolis_gate.sh:273` (also bench_metropolis_voxel_gate.sh:495) — `"3060" in adapter` matches Ti/Laptop variants that check_metropolis_gate.py's `_gpu_match` rejects.

Fix: share one matching implementation (exact token, reject variants).
Test: "RTX 3060" → true; "RTX 3060 Ti" → false.

### OPS1-10 — GNU-only `timeout`/`sha256sum` in benchmark/smoke scripts (P3)

`scripts/bench_godot.sh`, `bench_metropolis_gate.sh`, `smoke_godot.sh`, `smoke_bench_screen.sh`, and others — absent on stock macOS; fails loudly, CI is ubuntu-latest, so portability-only. (`scripts/smoke_campaign_panel.sh:14` shares the `timeout 120s` class; reviewed clean otherwise by the parent session.)

Fix: if macOS dev support is intended, fall back to `gtimeout`/no-timeout with a warning, or document Linux-only in the script headers/README.

OPS1 improvements: wire all python `--self-test`s into check.sh and CI; give gate runners an explicit exit-code contract; select result files by priority rather than mtime; add shellcheck to CI for scripts/; add top-level `permissions:` (and consider `concurrency:`) to ci.yml.

## Docs integrity (OPS2)

### OPS2-01 — docs/00 document map omits 29 of 95 docs (P2)

`docs/00 - Start Here.md:241-305` — the table omits docs 41–65, 75, 80, 81, 94 (docs 50/51/81/94 appear in no index table); it jumps 40 (line 280) → 66 (line 281).

Fix: add the missing rows, or generate the table from the docs/ listing.

### OPS2-02 — AGENTS.md misstates D-003/D-006 as "proposed" (P2)

`AGENTS.md:39,42` — docs/10 records both **Accepted** (D-003 2026-11-19, D-006 2026-12-03); the stale "needs Phase 0 spike" note should go.

### OPS2-03 — docs/78 contradicts itself on D-039 (P2)

`docs/78:73` says D-039 "Proposed with Q-121/Q-122 open", contradicting docs/78:52, docs/10:59, docs/09:236,516 (Accepted 2026-11-30 / answered Option A); also refresh the D-035 "Proposed" mentions vs docs/10:55 (Accepted 2026-12-03).

### OPS2-04 — docs/53 stale open-question note (P3)

`docs/53 - Treasury and Taxes.md:20` — "Q-121/Q-122 remain open / D-039 not yet accepted" is stale.

### OPS2-05 — AGENTS.md workspace list omits `crates/content_cli` (P3)

The crate exists on disk and ships the `townsmith-content` CLI.

### OPS2-06 — docs/10 ADR sections out of order; stale template example (P3)

D-031 detail (:1279) precedes D-030 (:1321), D-029 (:1359); the template example at :2610 says "next ID (D-016)" — should point at the next unused ID.

OPS2 clean results: all 694 wikilink targets resolve; D-001–D-045 / Q-001–Q-132 / A-001–A-016 are each defined exactly once and all references resolve; all 95 docs have complete, well-formed frontmatter; every script/crate/res://scene/benchmarks path in AGENTS.md exists (except OPS2-05).
OPS2 improvements: a CI docs lint (wikilink resolver + frontmatter/ID validator + index-vs-files check); a standard `status` vocabulary; align docs/53's title with its filename.

## Core blueprint (BP/LIB) — parent review

### BP-01 — dependency IDs are not charset-validated (P3)

`crates/core_blueprint/src/dependencies.rs` (validate :95, validate_with :136, normalize :209)

Dependency IDs are only split at the first `:`; there is no charset enforcement, so a `.tsbp` depending on `Foo:bar` passes blueprint validation but can never resolve against server-validated lowercase active IDs (`core_city/registry.rs:853` `is_valid_id` = `^[a-z0-9_]+:[a-z0-9_./-]+$`; server `world.rs:1137` `set_active_content_ids` validates/sorts/dedups and rejects malformed ids with `content.invalid_registry`). Fail-closed, but the error surfaces late at resolve time instead of at package validation.

Fix: enforce the same `^[a-z0-9_]+:[a-z0-9_./-]+$` charset on dependency IDs in core_blueprint validation.
Test: an uppercase dependency ID is rejected at `validate()`.

### LIB-01 — `read_stored_file` reports `Collision` for an oversized stored file (P3)

`crates/core_blueprint/src/library.rs:847` (branch at `:860`)

When a stored file exceeds `MAX_PACKAGE_BYTES`, `read_stored_file` returns `BlueprintLibraryError::Collision` instead of an Io/TooLarge variant — misleading error semantics for what is a size/corruption condition. Defensive, low impact (the `TooLarge` returns at :789/:807 are the correct insert-path variants).

Fix: return `TooLarge` (or a dedicated corruption variant) from the stored-file read path.
Test: a stored file over the cap yields a size/corruption error, not `Collision`.

Blueprint library otherwise verified solid: content-addressed layout, atomic hard_link publish (never overwrites), symlink/PathEscape checks on resolve/list/insert, collision rejection, canonicalize checks.

---

## In progress (will be appended before this doc is finalized)

- **Persistence (PERS)** — save.rs, save_crash.rs, journal.rs, journal_cli.rs + save/version/1M matrices, load_smoke; vote.rs fault smokes, settlement/chat/player/vote/time_vote/reconnect/resume fault corpora. D-040/D-034, docs/82/75/87/70.
- **City simulation (CITY)** — construction, economy, population, services, settlement+tax, tax_composition, industry, trades, traffic, utilities, district, road, route_cache, named, movement, metrics, policy+effect, progression, research, advisor, tutorial, lot, placement+rule, voxel_edit. D-007/017/018/023/024/028/029/030/031/038/039. (Content files excluded — CS owns them.)
- **Godot bridge (BRIDGE)** — godot_ext lib.rs, content_identity.rs, content_registry_ui.rs, fault/matrix/compat modules; FFI panic risk, D-034 save-identity ordering (verify before stores/.tsbp), byte-identical plain-save guarantee, rollback/refund correctness.
- **Bench harness (OPS3)** — recently changed bins (#679 content build, #658/#662 merge, #641 loader scale, #618 WAN jitter, #613 voxel edit batch, #588 settlement tax matrix) plus gate-critical bins (city_loop, cohort_1m, metropolis, save_1m, streaming_scale, placements): determinism, gate correctness, resource realism, measurement validity, CLI hygiene.

## Cross-cutting improvements

1. **One shared capped-read helper** (open + `take(MAX+1)` + size check) for every manifest/document reader — eliminates the CS-02/CS-03 drift class (CS-02, CS-03).
2. **Exit-code contract for every gate runner**: 0 = targets met, non-zero = not met; encode pass/fail in the exit code, not only in JSON/markers (OPS1-01); wire all python `--self-test`s into check.sh and CI (OPS1-03); add shellcheck to CI (OPS1).
3. **Make the content gates agree**: `plan_content_packs` runs `validate_references` (or emits an explicit `refs=unchecked` marker) so `--content-packs` and `townsmith-content validate` give operators/CI one answer (CS-04); extend `validate_references` to `prop.allowed_rooms` with one negative test per reference edge (CS-01).
4. **Server hardening before any public listener**: per-account failure backoff + pre-auth socket caps (AUTH-02); thread TLS channel binding end-to-end (AUTH-03); wire `sweep_expired` + the docs/83:239 counters into the same per-frame hook (AUTH-04, AUTH-08).
5. **Session lifecycle correctness suite**: duplicate-session guard for AuthJoin (SRV-01), parked-session pruning (SRV-02), lock release on Logout (SRV-05), plus an adversarial churn corpus across Logout/Disconnect/EOF/writer-panic.
6. **Scale readiness**: index placements and roads for sublinear idempotency/conflict/interest queries at the 250k-placement target (SRV-04), with a before/after bench per AGENTS.md rules.
7. **File-mode policy**: centralize 0600 checks (accounts, bans, TLS key) behind one shared helper (AUTH-05, AUTH-06).
8. **Docs automation**: CI docs lint (wikilinks, frontmatter, ID uniqueness, index-vs-files) would have caught OPS2-01..06 mechanically; reconcile docs/83's internal contradictions or file them as Q-items (AUTH-01/03/05/08).
9. **Client bridge guards**: repo-wide `has_method` convention for optional bridge methods (GD-02); extend the locale gate to every player-facing panel (GD-01, GD-03, GD2-01); "never silently drop user input" for chat (GD-05); one shared length-prefixed-JSON framing helper for mp_client/mp_tls_client/server_status_panel (GD2); a mandatory reason field on all `--expect-fail` markers (GD2-02).

## Verified clean (checked, no finding)

- **format_version discipline is consistent and well-tested**: per-store constants (`SERVER_SAVE_FORMAT_VERSION`=1, ROAD/POPULATION/UTILITIES/NAMED in core_city, `CONTENT_IDENTITY_FORMAT_VERSION` bridge envelope, registry doc `format_version`, `PROTOCOL_VERSION`), each validated at load; `server/tests/save_version_matrix.rs` covers outer v2/v99 rejection, per-store 99 rejection across all stores, future-layer preservation, and v1 resave stability; `content_registry_startup.rs:506` rejects registry versions 0/2; `placement_edit_matrix.rs` rejects placement_edits versions 0/2.
- **Small core crates unchanged since the prior audit**: core_voxel/core_world/core_sim/core_structure/core_rooms saw only `0800d93 test(core_world): pin chunk-local delta edit order (#548)` (test-only) — not re-audited line-by-line this round.
- **core_blueprint** is otherwise solid (fail-closed dependency validation, atomic publish, path-escape checks) apart from BP-01/LIB-01.
- **D-045 live content is Accepted (2026-12-04) and implemented**: the server consults live content in world reads (#678), the bridge exposes live content reads (#680), and docs were reconciled (#681); Q-130 (pack adoption/switching) remains open, and D-036/D-037 (compat/migration) remain Proposed with no loader code (docs/09:2120 sequencing note).
- **Prior-audit fixes re-verified present, no regressions** (see Audit method).

## Coverage notes and deferred

- Godot headless smokes were not run (no Godot binary in the audit environment); CI's godot-smoke job covers them on PRs.
- GDScript coverage: the GD pass covered mod_manager/resource_packs/resource_preview/content_i18n/content_mismatch_screen + 7 scenes and mp_world_client partially; the GD2 pass covered campaign_panel(+smoke), mp_client, mp_tls_client, server_status_panel, time_vote_panel, menu_settings, app_state fully, main_menu and world_placement partially, settlement_screen/chat_panel/district_panel fragments only. Still uncovered: blueprint editor, voxel_editor, bench screens, terrain_streamer, city_renderer, interest_preview, playtest files, world_i18n tables.
- Server files not re-audited this round: listen.rs accept loop/stress modules, placement.rs, main.rs (beyond auth wiring + content-pack planning), protocol_command_faults.rs, world.rs test module (5691+). save.rs/journal.rs/vote.rs fault corpora are in the PERS pass.
- AUTH exclusions: whether a real `server_id` is provisioned per deployment vs a placeholder; the audit-entry half of token-reuse detection; auth test-file contents beyond docs/83 descriptions; smoke scripts read at doc level only.
- OPS3 (bench) and CITY/BRIDGE/PERS passes may add findings; this doc is finalized when they land.