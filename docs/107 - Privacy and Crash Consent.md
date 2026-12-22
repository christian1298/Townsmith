---
title: Privacy and Crash Consent
project: Townsmith
status: active
updated: 2026-12-22
tags:
  - townsmith
  - privacy
  - crash
  - release
---

# 107 — Privacy and Crash Consent

> [!summary]
> Townsmith captures crash and support evidence **locally only**. There is no telemetry, no analytics, and no crash upload in this build. The player chooses `off`, `ask` (default), or `always`; `off` makes the crash wrapper write nothing. A player-initiated **Report a problem** bundle is separate: Off still allows it, but excludes the save and logs (§8). This note records what is collected, where it lives, what is never collected, how to delete it, and the store-submission checklist.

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

The manual pause-menu bundle is stored under the user data directory, not the
checkout:

```text
~/.local/share/godot/app_userdata/Townsmith Phase 0/reports/<UTC>/
```

`TOWNSMITH_REPORT_DIR` overrides that root (§8).

## 4. What is never collected

- No automatic network request, telemetry, analytics, advertising ID, or crash upload.
- No save JSON, settlement names, blueprint contents, chat text, or player names **in the automatic crash report**.
- No account credentials or session tokens.
- No screenshots, voxel data, or world checksums in the crash report. The manual pause-menu bundle may include one optional screenshot and, with consent, the save/logs (§8).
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

### 7.1 Consent predicate CLI

`scripts/privacy_consent.sh` is the shared shell predicate behind `crash_report.sh`. `--json` prints exactly one compact object on stdout:

```bash
./scripts/privacy_consent.sh --mode [settings.cfg] --json
./scripts/privacy_consent.sh --capture [settings.cfg] --json
# {"status":"ok","mode":"ask","capture":true}
```

`--mode --json` exits 0. `--capture --json` keeps the capture exit status (0 when allowed, 1 when `off`) and reports it as `capture`; `status` describes the query, not the consent decision. The optional settings path is never echoed, so the object is deterministic and has no absolute paths or timestamps.

Bad arguments exit 2 with a bounded stderr diagnostic. When an exact `--json` (or a malformed `--json=VALUE`) was supplied, stdout also gets one bounded error object:

```json
{"status":"error","code":"invalid_arguments","message":"duplicate argument: --json"}
```

Duplicate flags, `--json=VALUE`, `--mode=VALUE`, `--capture=VALUE`, unknown flags, a second settings path, and a settings path without `--mode`/`--capture` are rejected. Without `--json`, the `off|ask|always` text output and the `--capture` exit status are unchanged; `--help`/`-h` still prints the text usage and exits 0.

## 8. Manual bug-report bundle (player-initiated)

The pause menu's **Report a problem** action is a *manual* bundle. It is not a
crash capture: the player starts it, reviews what will be included, and chooses
**Write bundle**. It writes one local folder and reveals the absolute path in
the pause status line. It never uploads, and it does not change the crash
wrapper's behaviour.

### 8.1 Contents

```text
user://reports/<YYYYMMDDTHHMMSSZ>/
  manifest.json      version/commit, platform, locale, profile, tick/day,
                     the consent mode, a redacted settings snapshot, and a
                     per-file contents decision
  log.txt            redacted tail of the most recent log (consent-gated)
  save.json          read-only copy of the current save (consent-gated)
  save-note.txt      "the city was not saved" note (consent-gated, unsaved)
  screenshot.png     the current frame (optional, never consent-gated)
```

The manifest records decisions, not magic: `contents.save.reason` is
`consent_off`, `consent_declined`, `unsaved`, or `too_large`; `contents.log`
reports `included` or a reason. The settings snapshot drops whole
`server`/`auth`/`account`/`network`/`credentials` sections, skips keys that look
like tokens or passwords, and redacts every remaining string.

### 8.2 Consent matrix

| `[privacy] crash_reports` | Manual bundle | Save | Logs | Prompt |
|---|---|---|---|---|
| `off` | **Allowed** | Excluded | Excluded | None; the dialog says so. |
| `ask` | Allowed | Only if the per-bundle checkbox is on (default off) | Same | One checkbox in the confirmation dialog. |
| `always` | Allowed | Included | Included | None; the dialog says so. |

The **Ask** checkbox is the single prompt for that bundle. It is not persisted
and does not change the crash-wrapper setting. The **Off** case deliberately
still produces a bundle: the player asked for it, and the manifest alone is
useful without leaking the city or logs.

### 8.3 Bounds, atomicity, reproducibility

- **Save bound:** a save larger than 64 MiB is never copied. The manifest
  records `reason: too_large`, the byte count, and the limit; the confirmation
  preview says `save (too large; noted instead)`.
- **Log bound:** at most the last 200 lines and 64 KiB.
- **Atomic:** files are written into a sibling `<name>.partial` directory and
  renamed into place only after `manifest.json` is flushed. Any failure removes
  the partial tree, so a failed report never leaves a half-bundle.
- **Reproducible:** for an unchanged world, two bundles have byte-identical
  `manifest.json` apart from `timestamp` (and therefore the folder name). Key
  order is sorted; paths, PNG byte sizes, and upload state are not recorded.
- **Read-only save copy:** on POSIX the copied `save.json` is `0444`; Windows
  uses the platform's copy permissions.

### 8.4 Redaction rules

- The home directory, the checkout root, and the Godot user-data directory are
  replaced with `<home>` (longest prefix first).
- `/home/<user>`, `/Users/<user>`, and `C:\Users\<user>` fragments are replaced
  even when they do not match this machine's home.
- `password`, `passwd`, `secret`, `token`, `api_key`, `access_key`,
  `private_key`, `authorization`, `credential`, `session_id`, and `cookie`
  values become `<redacted>`; `Bearer` tokens and URL userinfo are redacted too.
- The manifest contains no absolute paths at all. The UI path reveal is the
  only place an absolute folder is shown, and it is not written into a bundle.

### 8.5 Storage and deletion

The default root is `user://reports`, which resolves under the platform user
data directory (see §3). `TOWNSMITH_REPORT_DIR=/path` overrides the root for a
portable install or a support session. Delete individual
`reports/<timestamp>/` folders, or the whole root, at any time:

```bash
rm -rf "$HOME/.local/share/godot/app_userdata/Townsmith Phase 0/reports"
```

Nothing needs to be revoked because nothing was uploaded. The bundle is not an
archive and is not added to `log_bundles/`; attach the folder (or its files) to
a bug report yourself after reviewing it.

### 8.6 Testing

```bash
GODOT=/path/to/godot ./scripts/smoke_bug_bundle.sh
```

The smoke prints exactly (the check count grows with the script):

```text
BUG_BUNDLE status=ok checks=<n> write=1 manifest=1 redact=1 consent=1 bounds=1 pad=1 stable=1
```

It asserts the expected files, secret/home redaction, Off excluding save and
logs, the 64 MiB note, Ask's one-time choice, pad reachability through the real
pause modal, EN/DE relabelling, byte-stable manifests apart from the timestamp,
and partial-directory cleanup on a forced failure.

## 9. Related

- [[101 - Phase 8 Release Readiness]] — release matrix and the external store/upload gaps.
- [[102 - Settings and Accessibility]] — the settings schema and file location.
- [[103 - Troubleshooting and Support Bundles]] — support bundles and the crash wrapper workflow.
- [[100 - Manual Test Checklist]] — Routes E/F include the crash-consent and manual-bundle checks.
- [[97 - M0 Release Note]] — what M0 ships and the remaining deferred items.
