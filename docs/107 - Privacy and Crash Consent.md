---
title: Privacy and Crash Consent
project: Townsmith
status: active
updated: 2026-12-12
tags:
  - townsmith
  - privacy
  - crash
  - release
---

# 107 — Privacy and Crash Consent

> [!summary]
> Townsmith captures crash and support evidence **locally only**. There is no telemetry, no analytics, and no crash upload in this build. The player chooses `off`, `ask` (default), or `always`; `off` makes the crash wrapper write nothing. This note records what is collected, where it lives, what is never collected, how to delete it, and the store-submission checklist.

## 1. Consent model

The setting lives in the same `user://settings.cfg` file as the other options:

```ini
[privacy]
crash_reports="ask"
```

| Value | Local capture | Default | What the player sees |
|---|---|---|---|
| `off` | **Never** | — | The crash wrapper runs the game but writes no log or report and prints `CRASH_CONSENT skipped=1 reason=off`. |
| `ask` | On failure | **Yes** | A local report may be written; the consent copy is shown in **Settings → Crash reports** and repeated in every report. Nothing is uploaded. |
| `always` | On failure | — | A local report may be written without the prompt. Nothing is uploaded. |

Unknown, missing, or wrong-type values sanitize to `ask`; a broken settings file never turns capture on silently beyond the default. The menu (`godot/menu_settings.gd` + `godot/privacy_consent.gd`) and the shell wrapper (`scripts/crash_report.sh` + `scripts/privacy_consent.sh`) read the same three tokens and the same `off` predicate.

> [!important] No upload path
> This slice adds consent and local gating only. It does **not** add telemetry, analytics, crash-dump upload, or a network sender. The UI copy says so, and `PrivacyConsent.upload_enabled()` is deliberately `false`. A future upload feature needs its own opt-in, store disclosure, and a change to this document.

## 2. What is collected locally

The crash wrapper writes only after a non-zero exit or a signal:

| File | Contents |
|---|---|
| `report.md` | Timestamp, exit code/signal, build commit/branch/dirty state, Godot binary/version, host string, the command, the consent mode, a local-only warning, and the last 40 log lines. |
| `godot.log` | Full stdout/stderr of the wrapped run. |
| `environment.txt` | `collected_at`, `report_kind`, exit code/signal, host, cwd, git commit/branch/dirty, Godot version, command, user-data paths, `crash_reports`, and the save directory name. |

A clean run writes only `crash_reports/logs/godot_<UTC>.log`. On the first `ask` capture the wrapper also writes `crash_reports/CONSENT.txt` with the same local-only copy shown in Settings. The support bundle (`scripts/collect_logs.sh`) separately writes environment data, the settings file, a save-slot inventory (names, sizes, SHA-256 checksums), the latest playtest markdown/log, and any explicitly passed logs. Save JSON is copied only with `--include-saves`, which writes `PRIVACY.txt`.

## 3. Where it is stored

Reports stay inside the checkout that launched the wrapper:

```text
crash_reports/logs/godot_<UTC>.log
crash_reports/crash_<UTC>/report.md
crash_reports/crash_<UTC>/godot.log
crash_reports/crash_<UTC>/environment.txt
crash_reports/CONSENT.txt              # first ask-mode capture only
log_bundles/<UTC>.tar.gz
```

`crash_reports/` is gitignored. Override the report root with `TOWNSMITH_CRASH_DIR=/path`. Player settings and saves live in the Godot user directory, not the checkout:

```text
~/.local/share/godot/app_userdata/Townsmith Phase 0/settings.cfg
~/.local/share/godot/app_userdata/Townsmith Phase 0/world_placement/
```

`TOWNSMITH_USER_DIR` overrides that path for portable installs and tests.

## 4. What is never collected

- No automatic network request, telemetry, analytics, advertising ID, or crash upload.
- No save JSON, settlement names, blueprint contents, chat text, or player names.
- No account credentials or session tokens.
- No screenshots, voxel data, or world checksums in the crash report.
- No IP address, geolocation, or hardware serial.

Logs can still contain paths, window titles, and error text produced by the game or driver. That is why the wrapper repeats the local-only warning and asks the player to review a report before attaching it to a bug report. Platform crash reporters and store SDKs are a separate decision; none ship in this slice.

## 5. Deleting reports

Delete the local directories at any time:

```bash
rm -rf crash_reports log_bundles
```

To erase the consent choice as well, delete the relevant key or the whole settings file in the Godot user directory. Removing `[privacy] crash_reports` returns the setting to `ask`:

```bash
# Inspect first; this removes every local setting for this user.
rm -f "$HOME/.local/share/godot/app_userdata/Townsmith Phase 0/settings.cfg"
```

Reports are plain files, so the player can also delete a single `crash_reports/crash_<UTC>/` directory. Nothing needs to be revoked on a server because nothing was uploaded.

## 6. Store-submission checklist

| Item | State in this slice | Remaining work |
|---|---|---|
| In-game consent setting | **Ready** — `off` / `ask` / `always`, default `ask` | — |
| Localized UI copy | **Ready** — EN and DE strings; `./scripts/check_locale.sh` | Final store-page wording, reviewed by a human |
| Explicit "no upload" statement | **Ready** — Settings consent paragraph and report warning | Keep it true if a platform crash reporter is added |
| Delete instructions | **Ready** — this document | Link them from the store privacy policy |
| Privacy policy URL | **External** | Publish the policy and add the URL to every store listing |
| Data safety / privacy questionnaire | **External** | Declare "no data collected" unless a future upload path changes it |
| Platform crash reporting (Steam, Epic, console) | **External** | Decide opt-in, disclosure, retention, and deletion before enabling |
| Localized store copy | **External** | Human translation of the policy and store text; the in-game consent copy is already EN/DE |
| Age rating / content forms | **External** | Complete the store forms; the game collects no personal data today |
| Support-bundle guidance | **Ready** — [[103 - Troubleshooting and Support Bundles]] | Train support staff to review logs before sharing |

## 7. Testing

```bash
GODOT=/path/to/godot ./scripts/smoke_privacy_consent.sh
./scripts/smoke_crash_report.sh
./scripts/check_locale.sh
```

The privacy smoke prints exactly:

```text
PRIVACY_CONSENT status=ok default=ask off=1 ask=1 always=1 persist=1 capture=1
```

It asserts the missing key defaults to `ask`, each value round-trips through `settings.cfg`, an invalid value falls back to `ask`, and `off` suppresses capture through the same shell predicate `crash_report.sh` sources. The wrapper smoke also covers the `off` marker and the `ask` capture path. CI runs the privacy smoke with the other settings contracts.

## 8. Related

- [[101 - Phase 8 Release Readiness]] — release matrix and the external store/upload gaps.
- [[102 - Settings and Accessibility]] — the settings schema and file location.
- [[103 - Troubleshooting and Support Bundles]] — support bundles and the crash wrapper workflow.
- [[100 - Manual Test Checklist]] — Route F includes the crash-report consent check.
- [[97 - M0 Release Note]] — what M0 ships and the remaining deferred items.
