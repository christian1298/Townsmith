---
title: Bug Hunt Findings
project: Townsmith
status: audit-report
updated: 2026-12-20
tags:
  - townsmith
  - audit
  - bug-hunt
  - tech-debt
---

# 109 — Bug Hunt Findings (2026-12-19)

> [!info] What this note is
> A read-only bug hunt and documentation pass at `master` **`07147c4a`** (Wave 92). No source fixes were made. Every finding below has a stable ID (`TOOL-`/`UI-`/`SRV-`/`CORE-`), severity, exact `file:line`, problem statement, trigger/evidence, and suggested fix/regression test. **25 confirmed findings** are recorded: **3 P1, 13 P2, 9 P3**, plus the reproduced startup/build-cache incident ([[#Startup incident]]) you reported.
>
> Prior audit reports live in [[95 - Code Audit Findings]] and [[78 - Code Audit Findings]]. Known deferred items from those reports are not repeated here unless a new concrete failure was found.

## Summary

| Area | Findings | P1 | P2 | P3 |
|---|---|---:|---:|---:|
| Tooling / startup (TOOL-01..04) | 4 | 0 | 2 | 2 |
| Godot client / UI (UI-01..07) | 7 | 1 | 5 | 1 |
| Server / bridge (SRV-01..07) | 7 | 2 | 3 | 2 |
| Core Rust crates (CORE-01..07) | 7 | 0 | 3 | 4 |
| **Total** | **25** | **3** | **13** | **9** |

## Fix session status (2026-12-20)

> [!success] All 25 confirmed findings fixed
> The read-only audit above is the historical record at `07147c4a`. The follow-up fix session landed every finding in five squash-merged PRs: **#1084** tooling (`c5fad826`, `TOOL-01..04`), **#1085** core Rust (`7e5bf2c8`, `CORE-01..07`), **#1086** Godot UI (`a953db46`, `UI-01..07`), **#1087** server (`6370048d`, `SRV-01/02/03/06/07`), and **#1088** bridge (`fc7bee71`, `SRV-04/05`). Each finding below is marked fixed with its regression evidence; no accepted ADR was changed.

| Finding | Status | PR / regression evidence |
|---|---|---|
| TOOL-01 | Fixed | #1084 — docs/103 target-cache recovery + `run.sh` failure hint; `scripts/smoke_repo_tooling.sh` |
| TOOL-02 | Fixed | #1084 — `build_godot_ext.sh` resolves `cargo metadata` target directory; self-test absolute/relative `CARGO_TARGET_DIR` + real build |
| TOOL-03 | Fixed | #1084 — temp copy + atomic `mv`; self-test proves old inode bytes remain readable and destination replaced |
| TOOL-04 | Fixed | #1084 — `collect_logs.sh` copies relative to session root; self-test asserts direct bundle paths |
| UI-01 | Fixed | #1086 — `Profile.delete_profile` unlinks nested symlinks; `smoke_profile_picker.sh` nested-symlink case |
| UI-02 | Fixed | #1086 — unavailable locale rejected and failed import restores exact file bytes; `smoke_settings_export_import.sh` |
| UI-03 | Fixed | #1086 — normalized regional pack resolution (`pt_BR`/`pt_br`); `smoke_language_pack.sh` |
| UI-04 | Fixed | #1086 — Show-me toasts use `base.ui.first_hour.next.show.*`; `smoke_first_hour.sh` EN/DE |
| UI-05 | Fixed | #1086 — locale refresh clears unrelated status; `smoke_settings_export_import.sh` |
| UI-06 | Fixed | #1086 — signed negative `net_contribution`; `smoke_district_budget.sh` checks=314 |
| UI-07 | Fixed | #1086 — structural `version` in version failure; `smoke_settings_export_import.sh` |
| SRV-01 | Fixed | #1087 — rollback transplants `account`/`auth_family`/`peer_ip`/`save_rotate`; world unit tests for preservation, ban eviction, logout revocation |
| SRV-02 | Fixed | #1087 — rollback preserves `content_read_only`/`runtime_content` and rejects read-only rollback; world + listener tests |
| SRV-03 | Fixed | #1087 — rollback requires `session_hello`; `journal_rollback_listen.rs` no-hello rejection test |
| SRV-04 | Fixed | #1088 — bridge `PedestrianUndoProvenance` generation + records invalidated on economy clear/load/path clear; Rust provenance test + `pedestrian_undo_smoke.tscn` checks=164 |
| SRV-05 | Fixed | #1088 — `ProductionInput.now_s` + live `condition_at` + `condition_factor` output/payload; core and bridge regression tests; `production_panel_smoke.tscn` checks=158 |
| SRV-06 | Fixed | #1087 — heartbeat reports `kind=read_only` for read-only content worlds; `status_identity.rs` listener test |
| SRV-07 | Fixed | #1087 — derived backup names over 255 bytes treated absent; `status.rs` max-length footprint test |
| CORE-01 | Fixed | #1085 — painted-zone tax multipliers apply zone rates; `core_city` regression test |
| CORE-02 | Fixed | #1085 — zero-day `WasteStore::advance` no-op; `core_city` empty/populated test |
| CORE-03 | Fixed | #1085 — zero/non-finite industry tick preserves supply/checksum; `core_city` regression test |
| CORE-04 | Fixed | #1085 — empty road graph yields `NoRoad`; `core_city` frontage test |
| CORE-05 | Fixed | #1085 — district budget report returns clamped `month_days`; `core_city` test for 0/1/366/1000 |
| CORE-06 | Fixed | #1085 — non-finite condition (including `-inf`) fails open; `core_city` derived-helper test |
| CORE-07 | Fixed | #1085 — complete-site requirement in planners + `ConstructionStore::validate`; `core_city` invalid complete-stamp test |

Fix-session verification: all five PRs passed 33/33 CI checks. Locally `./scripts/check.sh` passed on final `master`, including fmt, workspace Clippy/tests, locale/content schema, and tool self-tests; affected server tests/smokes (full `townsmith-server` suite, status identity, accept-missing-content, rollback listener) and Godot smokes (`pedestrian_undo_smoke.tscn` checks=164, `pedestrian_ui_smoke.tscn` checks=85, `pedestrian_overlay_smoke.tscn` checks=72, `production_panel_smoke.tscn` checks=158, plus UI profile/settings/language/first-hour/district-budget/menu/locale smokes) passed green. The human Q-101 M0 playtest remains the only open M0 acceptance blocker.

## Audit method and baseline

- Baseline: `master` at `07147c4a` (`feat: wave 92 integration train`), clean checkout.
- Three read-only audits covered: core Rust crates (`core_city`, `core_sim`, `core_voxel`, `core_world`, `core_blueprint`, `core_rooms`, `core_structure`), `crates/server` + `crates/godot_ext`, and the Godot GDScript client under `godot/`. The parent session independently reproduced/verified key findings and audited scripts/startup.
- Baseline gates on a fresh `CARGO_TARGET_DIR`: `cargo test --workspace` passed (all tests); locale, content schema, M0 list drift guard, and tool self-tests passed; `./run.sh --headless --quit-after 2` launched successfully after the target cache was repaired.
- No repository source files were modified by the audit; no probes are committed.

## Startup incident

`./run.sh` initially failed while rebuilding the debug GDExtension with `error[E0463]` missing crates / `SIGBUS` / `failed to map segment from shared object`. This was **not a source compile error**:

- `stat target/debug/deps/libzeroize_derive-eba9166313a2d986.so` returned `Invalid argument` (the ignored `target/` cache on the `ntfs3` `/media/Y` mount contained an invalid generated artifact after the earlier disk-full/interrupted-build history).
- A clean build into a fresh target directory (`CARGO_TARGET_DIR=/home/chris/ts-bughunt-target cargo build -p godot_ext`) succeeded in 33 s; a rebuilt main target also succeeded, and `./run.sh --headless --quit-after 2` then exited 0.
- Workaround/recovery: remove or move the `target/` directory (`rm -rf target`) and rerun `./run.sh`, or use a fresh target directory (but see **TOOL-02** below: `scripts/build_godot_ext.sh` does not honour `CARGO_TARGET_DIR`).
- [[103 - Troubleshooting and Support Bundles]] currently has no entry for a corrupted target cache or `cargo clean`; add one (see **TOOL-01**).

---

## Tooling / startup

### TOOL-01 — Corrupted `target/` cache produces a misleading `./run.sh` build failure (P2)

**Status: Fixed** (PR #1084; `scripts/smoke_repo_tooling.sh` + docs/103).

- **Where:** `scripts/build_godot_ext.sh` (invoked by `run.sh`); user-facing diagnosis missing from `docs/103 - Troubleshooting and Support Bundles.md` §4.
- **Problem:** When ignored build artifacts under `target/debug` are corrupted/invalid, `cargo build` fails with confusing missing-crate/`SIGBUS`/shared-object errors. `run.sh` does not detect or recover from a broken cache, and the troubleshooting guide only suggests rerunning `build_godot_ext.sh`, which repeats the same failure.
- **Evidence:** `stat target/debug/deps/libzeroize_derive-eba9166313a2d986.so` → `Invalid argument`; fresh target build succeeded; main target rebuild + `./run.sh --headless --quit-after 2` succeeded afterward.
- **Fix:** Document `rm -rf target` / `cargo clean` and a fresh `CARGO_TARGET_DIR` as the recovery path; optionally make `run.sh` detect a failed build and print the cache-recovery hint.
- **Regression/doc check:** Troubleshooting note includes the recovery command; a smoke script could assert the hint appears on a simulated build failure.

### TOOL-02 — `scripts/build_godot_ext.sh` ignores `CARGO_TARGET_DIR` (P2)

**Status: Fixed** (PR #1084; `scripts/smoke_repo_tooling.sh` (`CARGO_TARGET_DIR` absolute/relative) + real build).

- **Where:** `scripts/build_godot_ext.sh:7-16`.
- **Problem:** Cargo honours `CARGO_TARGET_DIR`, but the script always copies from `$ROOT/target/{debug,release}/libtownsmith_core.so`. If `CARGO_TARGET_DIR` is set, the newly built library lands elsewhere and the script either copies a **stale** root `target` library or fails with a missing-file error. This breaks the natural workaround for TOOL-01.
- **Trigger:** `CARGO_TARGET_DIR=/tmp/ts-target ./scripts/build_godot_ext.sh debug`; cargo builds in `/tmp/ts-target`, then line 16 copies `$ROOT/target/debug/libtownsmith_core.so`.
- **Fix:** Resolve the target directory from cargo metadata / `${CARGO_TARGET_DIR:-$ROOT/target}` (handling relative paths), and copy from that path; preferably use atomic replacement (see TOOL-03).
- **Regression test:** Shell self-test with `CARGO_TARGET_DIR` pointing at a temp directory and a fake `cargo`, asserting the copied source path is in that directory and a missing artifact fails cleanly.

### TOOL-03 — In-place GDExtension overwrite can crash a running Godot or concurrent smoke (P3)

**Status: Fixed** (PR #1084; `scripts/smoke_repo_tooling.sh` old-inode atomic replacement test).

- **Where:** `scripts/build_godot_ext.sh:15-16`; smoke scripts that unconditionally call `build_godot_ext.sh` (e.g. `scripts/smoke_district_panel.sh:25`).
- **Problem:** `cp "$SOURCE" "$ROOT/godot/bin/libtownsmith_core.so"` truncates and rewrites the destination in place. A running Godot process (or a parallel smoke shard) that has mapped the old shared library can receive `SIGBUS`/`SIGSEGV` or load a mixed binary. Rebuilding while the game is open is a normal user action.
- **Evidence:** Running four standalone smoke shards in parallel in one checkout (some scripts rebuild/copy the `.so`) crashed `smoke_time_rebind` (signal 11) and the second run of `smoke_sound_cues` (status 134); both passed when rerun sequentially. The `.so` mtime/size changed during the parallel run.
- **Fix:** Copy to a temp file in `godot/bin` and atomically `mv` over the destination; remove unconditional rebuilds where the library is already fresh, or lock the copy.
- **Regression test:** Build a fake `GODOT`/smoke harness that holds the `.so` open while `build_godot_ext.sh` runs and assert the old inode remains unchanged and the new destination is complete.

### TOOL-04 — `scripts/collect_logs.sh` nests playtest bundles under the absolute checkout path (P3)

**Status: Fixed** (PR #1084; `scripts/smoke_repo_tooling.sh` support-bundle path test).

- **Where:** `scripts/collect_logs.sh:80-87`.
- **Problem:** `cp --parents` is given absolute paths (`$latest` comes from a find on `$ROOT/...`), so GNU `cp --parents` reproduces the leading absolute path under the destination instead of the promised `playtest_sessions/<latest>/...` layout. `docs/103` §2 promises `playtest_sessions/**`.
- **Reproduced:** Running a copied script with a temp root and `playtest_sessions/20261219T000000Z/report.md` produced `out/playtest_sessions/tmp/<tmp>/playtest_sessions/20261219T000000Z/report.md`.
- **Fix:** `cd "$latest"` (or use relative source paths / a small copy loop) so the copied files land at `$OUT/$name/...`.
- **Regression test:** Add a shell self-test with a temp root/session directory asserting `find "$OUT/playtest_sessions" -name report.md` is directly under the session directory.

---

## Godot client / UI

### UI-01 — `Profile.delete_profile` follows nested symlinks and deletes external files (P1)

**Status: Fixed** (PR #1086; `smoke_profile_picker.sh` nested-symlink regression).

- **Where:** `godot/profile.gd:521` (`delete_profile`), `:539` (only top-level symlink check), `:560` (`_remove_profile_dir_recursive`), `:570-579`.
- **Problem:** `delete_profile` rejects the profile root itself being a symlink, but `_remove_profile_dir_recursive` recurses into any descendant where `DirAccess.current_is_dir()` is true without checking `is_link()`. A symlinked subdirectory inside a stored profile is traversed and files in its external target are deleted.
- **Evidence:** Temporary probe created `profiles/foo/linkout -> /tmp/.../victimdir/` with `important.txt`; `Profile.delete_profile("foo")` returned `removed` and deleted `victimdir/important.txt`.
- **Fix:** Check `dir.is_link(child)` (or `_is_symlink_path(child)`) for every entry before recursing/removing; unlink symlinks only, never traverse through them. Optionally reject profiles containing symlinks.
- **Regression test:** Profile with symlink to external directory containing a sentinel file; delete profile; assert sentinel and target directory remain, symlink/profile root removed.

### UI-02 — Failed settings import restores memory but leaves imported values persisted on disk (P2)

**Status: Fixed** (PR #1086; `smoke_settings_export_import.sh` unavailable-locale + rollback regression).

- **Where:** `godot/settings_profiles.gd:736-742` (`_check_language`), `godot/main_menu.gd:9440-9458` (confirm handler), `:9334` (`_menu_state_matches`).
- **Problem:** `_check_language` checks only syntax (`MenuSettings.sanitize_language(value) == value`), not whether the locale is built-in or installed. A document with a syntactically valid unsupported locale such as `fr` passes validation. Confirmation applies settings, saves them to disk, then `_menu_state_matches` fails because the locale resolves to `en`; the failure path restores only live values with `_apply_menu_settings_state(before)` and never rewrites the pre-import state to disk.
- **Evidence:** Probe with isolated `XDG_DATA_HOME`: after the failed import, status showed `Import save failed; settings restored.` and live volume/language were restored to `100`/`en`, while `MenuSettings.load_from(...)` on disk still returned `volume=33`, `language=fr`.
- **Fix:** Validate locale availability in `SettingsProfiles.validate_document`/`_check_language` (or before mutating), and on any apply/save failure restore and persist the exact pre-import state (or snapshot/rollback the file).
- **Regression test:** Import a sealed settings document with unsupported language; assert failure status and both live and on-disk state equal pre-import bytes. Add a direct validation test rejecting unavailable locales.

### UI-03 — Regional language-pack codes are never selected (P2)

**Status: Fixed** (PR #1086; `smoke_language_pack.sh` `pt_BR`/`pt_br` regression).

- **Where:** `godot/world_i18n.gd:8979-8990` (`set_locale`), `:9041-9048` (`available_locales`), `:9082-9088` (`_pack_for`), `:9303-9316` (`_resolve_locale`).
- **Problem:** Language packs can carry uppercase region codes such as `pt_BR`, and `available_locales()` exposes that exact code. `set_locale` lowercases the requested code to `pt_br` and checks it against `_pack_codes` (which stores `pt_BR`); `_resolve_locale` lowercases and checks only the language prefix `pt` against `_pack_codes`; `_pack_for` compares case-sensitively. Regional packs therefore never resolve.
- **Evidence:** Probe with pack `pt_BR.json`: `available=["en","de","pt_BR"]`, but both `set_locale("pt_BR")` and `set_locale("pt_br")` resolved to `en`; menu title stayed `Townsmith` instead of `Cidade Forja`.
- **Fix:** Normalize pack codes and requested codes consistently (e.g. lowercase comparison keys mapping to original pack entries), or preserve case while resolving exact/region/language fallback. Ensure `available_locales()`, `_pack_for`, and font selection agree.
- **Regression test:** Load a `pt_BR` test pack; assert `available_locales()` includes it and both `set_locale("pt_BR")` and `set_locale("pt_br")` return a locale whose `t("base.ui.menu.title")` is the pack string.

### UI-04 — Next-steps “Show me” toasts emit missing i18n keys (P2)

**Status: Fixed** (PR #1086; `smoke_first_hour.sh` EN/DE Show-me toast regression).

- **Where:** `godot/world_placement.gd:13252,13266,13274,13282,13288`; key tables `godot/world_i18n.gd:614-618` (EN), `:5064-5068` (DE).
- **Problem:** `_on_first_hour_show_me` asks for `base.ui.first_hour.show.services`, `.show.upgrade`, `.show.one_way`, `.show.terraform`, `.show.bus`. The tables only define `base.ui.first_hour.next.show.*`; `WorldI18n.t` returns `!key!` for missing keys, so players see raw placeholders in the toast.
- **Fix:** Use the existing `base.ui.first_hour.next.show.<id>` keys (or add matching aliases) consistently for all five branches.
- **Regression test:** Drive the next-page `show_me_requested` signal for every next-step ID in EN and DE; assert toast text contains no `!base.ui.` and equals the localized key.

### UI-05 — Changing locale overwrites unrelated settings status with `Could not save settings.` (P2)

**Status: Fixed** (PR #1086; `smoke_settings_export_import.sh` locale status regression).

- **Where:** `godot/main_menu.gd:5193-5194` (`_apply_locale`), shared `_settings_status` used by export/import/reset/keybind flows.
- **Problem:** Every locale refresh replaces any non-empty `_settings_status` with `base.ui.menu.settings.save_failed`, so a successful export/import/reset/keybind message becomes a false save-failure message merely because the language changed.
- **Fix:** Track the status's semantic kind/key or re-localize the existing status; never rewrite a success/other status to `save_failed`. At minimum clear status on locale change instead of fabricating a failure.
- **Regression test:** Set a successful status (e.g. imported/exported), switch EN↔DE, assert status is not `save_failed` and is either cleared or re-localized success.

### UI-06 — Negative district net contribution is displayed as positive (P2)

**Status: Fixed** (PR #1086; `smoke_district_budget.sh` negative/positive net-contribution regression).

- **Where:** `godot/district_budget_panel.gd:778-790` (`_signed_or_dash`), calls at `:600`, `:775`; coloring at `:583-591`.
- **Problem:** `_signed_or_dash(row, key, negative=false)` always applies `absf(amount)` and `_fmt_amount` adds `+`, but `net_contribution` is passed with `negative=false` for both row summary and detail. A negative net contribution renders as `+1,500` while row coloring still treats the original negative value as an expense.
- **Fix:** Preserve the sign for net contribution (only use `absf`/forced sign for genuine magnitude rows), and keep coloring/prefix consistent.
- **Regression test:** District row with negative `net_contribution`: assert row/detail strings contain `-` and not `+`; positive still shows `+`.

### UI-07 — Unsupported settings version message drops the actual version number (P3)

**Status: Fixed** (PR #1086; `smoke_settings_export_import.sh` version message regression).

- **Where:** `godot/settings_profiles.gd:442` (`_fail(CODE_VERSION, ...)`), `:749-756` (`_fail`), `:791-796` (`message_args`), `godot/main_menu.gd:9087-9091`; key `godot/world_i18n.gd:3885`.
- **Problem:** `_fail` stores the version only inside free-text `detail` and does not add a `"version"` field. `message_args` reads `result.get("version", "")`, so `Unsupported settings version {version}; expected {expected}.` renders an empty version (`Unsupported settings version ; expected 1.`).
- **Fix:** Return `"version"` structurally from the version failure (bounded/stringified) or parse it into `message_args`.
- **Regression test:** Validate a version-2 document; assert result includes version `2` and formatted message contains both `2` and expected `1`.

---

## Server / bridge

### SRV-01 — Journal rollback drops active session account, token family, peer IP, and `save_rotate` (P1)

**Status: Fixed** (PR #1087; world rollback preservation/ban/logout tests).

- **Where:** `crates/server/src/world.rs:2543-2593` (`apply_rollback_save`); defaults at `:1657,1666-1667,1681`; session fields at `:2527-2533,1853-1872`.
- **Problem:** `apply_rollback_save` rebuilds via `Self::restore(save)` and transplants many process fields but omits `account`, `auth_family`, `peer_ip`, and `save_rotate`, despite documenting that session/auth/token/process state survives.
- **Trigger/evidence:** Authenticated Admin connection (`hello=true`, account + token family + role Admin) applies `journal_rollback_apply`. Afterward role/hello survive but `account=None`, `auth_family=None`, `peer_ip=None`; the ban-eviction check (`world.rs:2719-2737`) no longer sees the account/IP, `Logout` (`world.rs:2979-2981`) cannot revoke the token family, and listener save rotation (`listen.rs:2595-2599`) silently reverts to single `.bak`.
- **Fix:** Transplant `account.clone()`, `auth_family`, `peer_ip`, and `save_rotate` (and audit the field list against `SessionState`/process configuration so future fields are not missed).
- **Regression test:** Listener with `--accounts`, `--bans`, `--save-rotate`, journal boundaries: authenticate Admin, rollback, assert all four fields survive; account/IP ban still rejects the session and logout revokes the family.

### SRV-02 — Journal rollback clears D-035 read-only content mode and drops runtime content (P1)

**Status: Fixed** (PR #1087; world and listener read-only rollback tests).

- **Where:** `crates/server/src/world.rs:1641-1642` (`restore` sets `content_read_only: false`, `runtime_content: None`), `:2553-2593` (not transplanted); read-only gate `:2816-2821`; listener rollback interception `listen.rs:956-964,1084-1090`.
- **Problem:** `apply_rollback_save` does not preserve `content_read_only` or process-only `runtime_content`; `handle_rollback` never checks the read-only flag. A rollback on a `--accept-missing-content` world can succeed (including through the startup boundary at `last_seq: 0`) and then `content_read_only` becomes false, so content-mutating commands pass the gate and saves no longer report `content_read_only`; live-pack worlds also lose `runtime_content`.
- **Fix:** Transplant `content_read_only` and `runtime_content`, and reject rollback preview/apply in a read-only world (or guarantee the flag survives and commands stay blocked).
- **Regression test:** Read-only world with captured boundary: assert rollback is rejected or preserves `content_read_only`/`runtime_content` and future saves still report read-only. Unit-test `apply_rollback_save` preserves both fields.

### SRV-03 — Rollback skips the session-hello check required by other Admin listener commands (P2)

**Status: Fixed** (PR #1087; `journal_rollback_listen.rs` no-hello rejection test).

- **Where:** `crates/server/src/listen.rs:1084-1090` (`handle_rollback`) vs `:1205-1217` (`kick`), `:1293-1305` (`ban`), `:1431-1443` (`ban_ip`), `:1554-1560` (`list_bans`); routing `:956-964`.
- **Problem:** `handle_rollback` checks only `world.session_role(connection_id) == Admin`, never `world.session_hello(connection_id)`. With `--role admin` (or any harness defaulting to Admin), a freshly opened unauthenticated connection can call `journal_rollback_preview` to read boundary metadata/checksums or `journal_rollback_apply` to roll back the world before hello/auth.
- **Fix:** Require `session_hello(connection_id)` (returning `auth.required`, matching the other Admin handlers) before role/preview/apply handling.
- **Regression test:** Listener with default Admin role and no hello: both rollback commands are rejected until `session_hello` is true.

### SRV-04 — Pedestrian undo refunds/debits whichever treasury is currently open (P2)

**Status: Fixed** (PR #1088; Rust provenance test + `pedestrian_undo_smoke.tscn` economy-clear regression).

- **Where:** `crates/godot_ext/src/lib.rs:21102-21186` (`undo_pedestrian_add_in_stores`), `:21194-21278` (`undo_pedestrian_remove_in_stores`), `:11526-11536` (`economy_clear`); entry points `:3674-3724,3736-3808`.
- **Problem:** Undo helpers verify only path-store checksums/id and `treasury.seed == seed`; they do not record or verify the treasury instance that paid/received the original charge. `economy_clear` clears economy/road-charge provenance but leaves pedestrian paths and shell undo entries alive.
- **Trigger/evidence:** Add path (cost `C`, capture before/after checksums), call `economy_clear()`, open a fresh treasury via `economy_borrow(seed, 1.0)`, then call `pedestrian_undo_add` with captured checksums. Path state matches, so the path is removed and full `C` is credited to the fresh treasury that never paid it; remove-undo sym­metrically debits the fresh treasury.
- **Fix:** Track a charge/treasury provenance record (as roads do) or invalidate pedestrian undo state on `economy_clear`; reject stale undo with a stable code when the treasury identity/generation differs.
- **Regression test:** Add path → clear economy → reopen treasury → undo add; assert no balance change/`stale_undo`. Add symmetric remove-undo coverage.

### SRV-05 — `production_state` reports stale stored condition and ignores condition output efficiency (P2)

**Status: Fixed** (PR #1088; `core_city`/`godot_ext` live-condition vs `industry_tick` regression + `production_panel_smoke.tscn`).

- **Where:** `crates/core_city/src/production.rs:431-434,461-466`; live industry path `crates/core_city/src/industry.rs:263-286`; bridge report `crates/godot_ext/src/lib.rs:11756-11786,11909-11991`.
- **Problem:** `production_overview` reports stored `placement.condition` instead of live `condition_at(completed_at_s, now_s)` and computes `output_per_day = output_per_worker_day * workers * power` without `condition_factor`. The live industry tick multiplies output by condition efficiency, so the dashboard disagrees with actual production and aging.
- **Trigger:** Completed building aged ~10 simulated years has live condition ≈0.8 and 85% output efficiency; `production_state` reports condition `1.0` and 100% output. Stored `condition=0.0` reports full output while tick produces 25%.
- **Fix:** Pass `now_s`/live conditions into `production_overview` (as `production_overview_report` already does for other condition views) and multiply output by `condition_factor`; report live condition and efficiency consistently.
- **Regression test:** Staffed powered industry site with pristine vs aged/worn placement: assert `production_state` condition equals live condition and `output_per_day` matches one-day `industry_tick` output within tolerance.

### SRV-06 — Heartbeat reports `content=live` for read-only missing/mismatched-pack worlds (P3)

**Status: Fixed** (PR #1087; `status_identity.rs` read-only heartbeat test).

- **Where:** `crates/server/src/listen.rs:352-371`; contract `crates/server/src/status.rs:658-678`; read-only setup `crates/server/src/main.rs:742-753,2533-2536`.
- **Problem:** Heartbeat derives `ContentStatus` solely from `world.content.as_ref()`, ignoring `content_read_only` and `runtime_content`. A world opened with `--accept-missing-content` keeps saved content identity for diagnostics but has `content_read_only=true` and no runtime content; heartbeat emits `kind="live"` with the saved pack, contradicting startup/read-only truth.
- **Fix:** Derive from `content_read_only`/`runtime_content` so read-only worlds report an explicit read-only/unavailable state (or `base`) rather than `live`.
- **Regression test:** Start a base-only listener with `--accept-missing-content` loading a content-bound save; assert heartbeat/status marker does not report `content=live` with the unserved pack.

### SRV-07 — `scan_save_footprint` accepts 255-byte names then falsely reports `partial`/`backup_unreadable` (P3)

**Status: Fixed** (PR #1087; `status.rs` max-length primary footprint test).

- **Where:** `crates/server/src/status.rs:333-334,533-535,595-615,459-471,626-642`.
- **Problem:** The name bound allows a 255-byte basename, but derived backup names append `.bak`/`.bak.N`, exceeding the 255-byte filesystem component limit. `symlink_metadata` on the non-existent derived path fails with `ENAMETOOLONG`, mapped to `Problem("unreadable")`, marking the whole footprint `partial` with `backup_unreadable` and a fake null backup row.
- **Trigger:** Create a regular primary file with a 255-byte basename on ext4 and scan it: primary succeeds, `.bak` probe fails as unreadable, status becomes `partial` with `backup_count=null`.
- **Fix:** Validate the longest derived backup component length up front (or treat `ENAMETOOLONG`/missing derived names as absent), reporting `path_too_long` only for the real name bound if appropriate.
- **Regression test:** Temp file with 255-byte basename scans as `ok` with no false backup error.

---

## Core Rust crates

### CORE-01 — Painted-zone tax weights ignore district per-zone tax rates (P2)

**Status: Fixed** (PR #1085; `zone.rs` painted-zone rate regression).

- **Where:** `crates/core_city/src/zone.rs:664-666`; contrast `crates/core_city/src/policy.rs:273-292` and `crates/core_city/src/policy_effect.rs:147-164`.
- **Problem:** `zone_tax_multipliers` reads raw `policy.tax_multiplier` instead of `resident_tax_multiplier()` / `business_tax_multiplier()`. Because `policy_tax_weights` prefers painted-zone weights over the building-weighted path (which does apply zone rates), any painted cell silently disables per-zone `zone_rates` for actual treasury income.
- **Trigger:** Policy `tax_multiplier=1.0`, `zone_rates.residential=150`, one painted residential cell → `zone_tax_multipliers` returns resident `1.0` instead of `1.5`; with no painted cells, `weighted_tax_multiplier` returns `1.5`. Same for commercial/industrial `150`.
- **Fix:** Apply the effective resident/business multiplier methods per zone kind inside `zone_tax_multipliers`.
- **Regression test:** Non-neutral zone-rate policy over painted resident/work cells returns `(1.5, 1.5)` and treasury income scales 1.5× neutral baseline.

### CORE-02 — `WasteStore::advance(..., 0.0)` mutates state and can erase building hygiene state (P2)

**Status: Fixed** (PR #1085; `waste.rs` zero-day no-op regression).

- **Where:** `crates/core_city/src/waste.rs:475-510`.
- **Problem:** No zero-day early return: even `days == 0.0` re-derives `self.buildings` from supplied consumers, dropping buildings absent from consumers and creating clean entries for new consumers. This changes `has_state()`, save bytes, and checksum on a zero-duration tick, unlike `HealthStore`/`LandValueStore`/`ServiceStore`, which no-op at zero.
- **Trigger:** Advance one day with one consumer, then `advance(&[], 0.0)` clears `buildings` and changes `checksum()`. Fresh store + `advance(&[home], 0.0)` makes `has_state() == true` and emits a waste save block.
- **Fix:** Return a deterministic no-op report/`Ok` immediately when `days == 0.0` without mutating buildings or stockpile (or document/enforce a separate refresh API).
- **Regression test:** Populated and empty stores: `advance(&consumers, 0.0)` leaves state and checksum identical.

### CORE-03 — Zero/non-finite industry tick resets cached `food_supply` (P2)

**Status: Fixed** (PR #1085; `industry.rs` zero/non-finite tick regression).

- **Where:** `crates/core_city/src/industry.rs:253-258,300-309`; bridge accepts `0.0..=3600`.
- **Problem:** `dt_s == 0.0` or non-finite clamps to `days=0`, but the method unconditionally recomputes `food_supply` from `demand=0` and current stockpile, overwriting the previous supply ratio and changing checksum on a zero-duration tick.
- **Trigger:** Partial-supply tick leaves `food_supply=0.25` and empty stockpile; subsequent `tick(0.0, ...)` sets `food_supply=0.0` and changes checksum, changing population behavior after a zero tick.
- **Fix:** Early-return an unchanged state (or preserve `food_supply`) for non-finite/zero `dt_s`.
- **Regression test:** After partial-supply tick, snapshot state/checksum; `tick(0.0, ...)` leaves both unchanged.

### CORE-04 — Road-access classifier contradicts empty-graph contract and labels frontage buildings `isolated_road` (P3)

**Status: Fixed** (PR #1085; `road_access.rs` empty-graph regression).

- **Where:** `crates/core_city/src/road_access.rs:131-133,176-186,292-309`.
- **Problem:** Contract says missing/empty graph means "no usable road" and all buildings `NoRoad`. With a non-empty `RoadStore` and `RoadGraph::default()`, `main_index` is `None`; every road counts as isolated and `classify_placement` returns `IsolatedRoad` for frontage buildings instead of `NoRoad`.
- **Trigger:** One valid road segment in store + placement touching its frontage corridor + empty graph → `isolated=1`, `isolated_roads=1`, building class `IsolatedRoad`; documented result is `NoRoad` with zero isolated counts.
- **Fix:** Treat an empty graph (no components) as no usable road early, or gate isolated classification on `main_index.is_some()`/non-empty graph.
- **Regression test:** `classify_road_access_with_empty_graph_marks_frontage_buildings_no_road`.

### CORE-05 — `DistrictBudgetReport.month_days` reports unclamped input while amounts use the clamped month (P3)

**Status: Fixed** (PR #1085; `district_budget.rs` clamped-month regression).

- **Where:** `crates/core_city/src/district_budget.rs:624-626,676-677,699`; contrast `crates/core_city/src/budget.rs:310-312`.
- **Problem:** `monthly_budget` clamps `month_days` to `1..=366`, but the report returns raw `rates.month_days`; callers scaling/displaying by `report.month_days` disagree with amounts actually computed.
- **Trigger:** `rates.month_days=0` reports `month_days=0` while amounts use 1 day; `1000` reports `1000` while amounts use 366 days.
- **Fix:** Return the clamped month in `DistrictBudgetReport` (or reject invalid input).
- **Regression test:** Assert clamped `month_days` for `0`, `1`, `366`, `1000`.

### CORE-06 — `clamp_condition` treats `-inf` as `0.0`, violating non-finite fail-open contract (P3)

**Status: Fixed** (PR #1085; `repair.rs` non-finite condition regression).

- **Where:** `crates/core_city/src/repair.rs:51-62,114-119,185-191`.
- **Problem:** Doc says non-finite condition reads as `FULL_CONDITION`, but code only handles `is_nan()`; `f32::NEG_INFINITY.clamp(0.0,1.0)` returns `0.0`. Thus `condition_factor(-inf)=0.25`, `weighted_condition_factor([(-inf,1)])=0.25`, `condition_warning_due(-inf)=true`, and `monthly_income_gain(..., -inf)` invents a positive repair gain. (`+inf` happens to clamp to 1.0.)
- **Fix:** Check `!condition.is_finite()` (not just `is_nan()`) and return `FULL_CONDITION`.
- **Regression test:** Assert `clamp_condition(-inf)==1.0`, `condition_factor(-inf)==1.0`, `weighted_condition_factor([(-inf,1)])==1.0`, `condition_warning_due(-inf)==false`.

### CORE-07 — `upgrade_plan_in` treats incomplete construction with `completed_at_s` as complete; validation accepts state (P3)

**Status: Fixed** (PR #1085; `upgrade.rs`/`construction.rs` complete-site validation regression).

- **Where:** `crates/core_city/src/upgrade.rs:493-504`; `crates/core_city/src/construction.rs:1171-1176`; bridge duplicate predicate `crates/godot_ext/src/lib.rs:21519`.
- **Problem:** `upgrade_plan_in` accepts `site.completed_at_s.is_some()` even when `site.is_complete()` is false, contradicting its doc ("site still under construction rejects"). `ConstructionStore::validate` does not reject `completed_at_s = Some(...)` on a non-complete phase, so loaded saves can carry the inconsistent state and pass upgrade planning.
- **Trigger:** Site `phase="foundation"`, `phase_progress=0.5`, `completed_at_s=0.0`: `from_json` accepts, `upgrade_plan_in` returns `ok: true` instead of `placement is not complete`.
- **Fix:** Require `site.is_complete()` in both upgrade planners (remove the `completed_at_s` OR), and validate that `completed_at_s` is only set on complete phases (or reject inconsistent saves).
- **Regression test:** Loading that JSON fails validation or rejects upgrade with `placement is not complete`; assert `ConstructionStore::validate` rejects `completed_at_s` on incomplete sites.

---

## How to use this document

- Fix in priority order: **P1 first (UI-01, SRV-01, SRV-02)**, then P2 clusters per area.
- Each fix should add the suggested deterministic regression test and update docs/ADRs if behavior changes.
- Strike findings here and record commit/PR evidence as the later fix session lands work, in the same style as [[95 - Code Audit Findings]].
- Related references: [[95 - Code Audit Findings]], [[103 - Troubleshooting and Support Bundles]], [[100 - Manual Test Checklist]], [[104 - Dedicated Server Runbook]], [[82 - Journal and Rollback]], [[84 - Content Registry Modes]].
