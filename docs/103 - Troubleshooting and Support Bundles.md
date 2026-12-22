---
title: Troubleshooting and Support Bundles
project: Townsmith
status: active
updated: 2026-12-22
tags:
  - townsmith
  - support
  - logs
  - qa
---

# 103 — Troubleshooting and Support Bundles

> [!summary]
> How to capture enough local evidence for a useful bug report without leaking save contents. Use `scripts/collect_logs.sh`, attach the bundle, and include the route step from [[100 - Manual Test Checklist]].

## 1. Before collecting

1. Reproduce the issue once with the current build; note the route step (for example `D-12`) and the in-game time.
2. Keep the terminal output if the game was started from a shell.
3. Do **not** attach a save unless the bug involves loading, lost work, or corruption. Saves can contain player names and settlement names.

## 2. Collect a bundle

```bash
./scripts/collect_logs.sh                 # log_bundles/<UTC>.tar.gz
./scripts/collect_logs.sh /tmp/my-bug     # explicit directory, still archived
./scripts/collect_logs.sh /tmp/my-bug --no-archive
./scripts/collect_logs.sh --log /path/to/godot.log
./scripts/collect_logs.sh --include-saves # opt-in, warns in PRIVACY.txt
./scripts/collect_logs.sh /tmp/my-bug --no-archive --json # one JSON summary line
```

By default the bundle contains:

| File | Contents |
|---|---|
| `environment.txt` | Timestamp, host, git commit/branch, Godot version and user-data paths |
| `settings.cfg` | The persisted player settings, if present |
| `saves.txt` | Slot names, byte sizes and SHA-256 checksums only |
| `playtest_sessions/**` | Latest world/editor/full session markdown, log and editor metrics |
| `README.txt` | What to attach and the privacy reminder |
| `manifest.json` | Deterministic inventory of every bundled regular file (path, bytes, SHA-256) |

Save JSON is copied only with `--include-saves`, which writes `PRIVACY.txt`. The script never uploads anything.

On Linux the default user directory is:

```text
~/.local/share/godot/app_userdata/Townsmith Phase 0/
```

Override it with `TOWNSMITH_USER_DIR=/path` for a portable or test install.

### Bundle manifest

After all bundle content is collected and before archiving, the script writes
`manifest.json` at the bundle root in every bundle, both archived and with
`--no-archive`:

```json
{
  "files": [
    {
      "bytes": 227,
      "path": "README.txt",
      "sha256": "71c15c9fafeaf645b9837ba3ba4a18c3a7f05be9cea73cd65c54e83db5932107"
    }
  ],
  "format": "townsmith.log_bundle.manifest",
  "version": 1
}
```

- `files` lists every regular file under the bundle root except `manifest.json`
  itself, including collected playtest sessions and opt-in saves, sorted by
  relative path.
- Each entry has the relative POSIX `path`, byte size `bytes`, and lowercase
  SHA-256. JSON keys are sorted, indentation is fixed, encoding is UTF-8, and
  the file ends with a newline.
- Only relative paths, sizes, and hashes of files already in the bundle are
  recorded: there are no absolute temp paths or timestamps in the manifest
  (timestamps stay in `environment.txt`). Symlinks are neither followed nor
  listed. The manifest does not add secrets beyond the files already bundled;
  review `settings.cfg` and opt-in saves as before.
- Because nothing volatile is embedded, two bundles with identical file content
  have byte-identical `manifest.json` even when written to different output
  directories.

Inspect or verify a bundle manifest:

```bash
python3 -m json.tool /tmp/my-bug/manifest.json
tar -xOzf log_bundles/<UTC>.tar.gz <basename>/manifest.json
python3 - /tmp/my-bug <<'PY'
import hashlib, json, os, sys
root = sys.argv[1]
manifest = json.load(open(os.path.join(root, "manifest.json"), encoding="utf-8"))
assert manifest["format"] == "townsmith.log_bundle.manifest" and manifest["version"] == 1
for entry in manifest["files"]:
    data = open(os.path.join(root, entry["path"]), "rb").read()
    assert len(data) == entry["bytes"]
    assert hashlib.sha256(data).hexdigest() == entry["sha256"]
print(f"manifest ok: {len(manifest['files'])} files")
PY
```

### JSON summary (`--json`)

`--json` makes `collect_logs.sh` print one compact, sorted-key JSON object on
stdout after the bundle, manifest, and (when enabled) archive action completes.
It replaces the `LOG_BUNDLE status=ok ...` marker on stdout; without `--json`
the default marker, bundle bytes, bundle contents, privacy rules, and exit codes
are unchanged.

```bash
./scripts/collect_logs.sh /tmp/my-bug --no-archive --json
./scripts/collect_logs.sh /tmp/my-bug --include-saves --json
./scripts/collect_logs.sh /tmp/my-bug --no-archive --json | python3 -m json.tool
```

Success schema:

```json
{
  "archive": false,
  "bundle": "/tmp/my-bug",
  "error": null,
  "file_bytes": 1234,
  "file_count": 6,
  "include_saves": false,
  "manifest": "/tmp/my-bug/manifest.json",
  "manifest_sha256": "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0c1d2e3f4a5b6c7d8e9f0a1b2",
  "output": "/tmp/my-bug",
  "status": "ok"
}
```

- `status` is `ok` on success.
- `output` is the resolved absolute bundle directory; `bundle` is the final
  artifact (`<output>.tar.gz` when `archive` is true, otherwise `<output>`).
- `manifest` is `<output>/manifest.json`; `manifest_sha256` is the lowercase
  SHA-256 of the exact manifest bytes.
- `file_count` and `file_bytes` are the number of regular files and total byte
  size listed in `manifest.json` (`manifest.json` itself is excluded, as in the
  manifest inventory).
- `include_saves` and `archive` reflect `--include-saves` and the absence of
  `--no-archive`.
- `error` is `null` on success.

The JSON is written with sorted keys, compact separators, UTF-8, and one
trailing newline, so the same content and output path produce byte-identical
stdout across runs. It contains no timestamps, host names, or other environment
fields; paths vary only with the supplied output directory (or the default
timestamped `log_bundles/<UTC>` path).

On a collection, manifest, archive, or summary failure with `--json`, stdout
still contains exactly one bounded JSON error object and the script preserves
the original non-zero exit status:

```json
{"archive":true,"bundle":null,"error":{"code":"manifest_failed","exit":1,"stage":"manifest"},"file_bytes":null,"file_count":null,"include_saves":false,"manifest":null,"manifest_sha256":null,"output":"/tmp/my-bug","status":"error"}
```

`error.stage` is one of `collect`, `manifest`, `archive`, or `summary`;
`error.code` is `collection_failed`, `manifest_failed`, `archive_failed`, or
`summary_failed`; and `error.exit` is the preserved non-zero exit code. Fields
that were not produced stay `null`. No raw stderr, absolute internal paths, or
unbounded messages are embedded.

CLI parsing is strict: `--json=VALUE` (values are rejected), a duplicate
`--json`, unknown options, and more than one positional output directory exit
`2` with a message on stderr and create no bundle. Existing `--help`, `--log`,
`--include-saves`, and `--no-archive` behavior is preserved. Exit codes remain
`0` on success (clean archive, `--no-archive`, or even helper skips), `2` on CLI
usage errors, and the failing command's non-zero status on collection,
manifest, archive, or summary failures.

```bash
# Verify the summary hash against the written manifest.
./scripts/collect_logs.sh /tmp/my-bug --no-archive --json > /tmp/summary.json
python3 - <<'PY'
import hashlib, json
doc = json.load(open("/tmp/summary.json"))
assert doc["status"] == "ok"
raw = open(doc["manifest"], "rb").read()
assert hashlib.sha256(raw).hexdigest() == doc["manifest_sha256"]
PY
```

Run `bash scripts/smoke_repo_tooling.sh` for the TOOL-05 manifest and `--json`
summary regression checks (valid compact JSON, success/error schema, strict
CLI rejection, archive/`--no-archive`, opt-in saves, deterministic bytes, and
unchanged default marker).

### In-game report bundle (Copy / Export TSV)

The pause menu's **Report a problem** dialog writes a local folder under
`user://reports/<UTC>/` ([[107 - Privacy and Crash Consent]] §8). Its **Copy**
and **Export TSV** actions describe the file list the dialog would write
without writing a bundle, copying the save, or touching a log:

| Column | Contents |
|---|---|
| File | `manifest.json`, `save.json` or `save-note.txt`, `log.txt`, `screenshot.png` |
| Kind | Manifest, Save, Log, Screenshot |
| Bytes | Byte size when known before writing (the save); `—` otherwise |
| State | Included or Skipped |
| Reason | Always included / Included / Selected / Crash reports are Off / Declined for this bundle / City not saved / Save too large / Log not found / Not selected |
| Missing | A localized reason for every `—` cell, or None |

Rows are always the four artifacts in that fixed order (manifest, save, log,
screenshot), independent of focus, selection, or scroll; the screenshot and
consent toggles only change a row's state. Cells are tab-separated, and
tabs/newlines/backslashes are quoted. The header row and every reason are
localized (EN/DE).

Export writes `user://exports/bug_bundle.tsv` atomically (`.tmp` + rename) and
refuses lists above 1,024 rows or 1 MiB before writing anything. Copy uses the
system clipboard when one exists and reports an honest "clipboard unavailable"
status on headless runs instead of pretending.

`GODOT=/path/to/godot bash scripts/smoke_bug_bundle_export.sh` covers the
model, the dialog focus ring, EN/DE text, caps, and read-only behavior;
`scripts/smoke_bug_bundle.sh` still covers the writer and consent matrix.

## 3. What to attach

- The bundle tarball (or the individual `environment.txt`, `saves.txt`, and log).
- The exact steps and expected/actual behavior from the bug template.
- A screenshot or short clip for visual issues.
- The save only when loading is involved; say explicitly that it is attached.

## 4. Common checks

| Symptom | First check |
|---|---|
| `Godot not found` | Set `GODOT=/path/to/godot`; `./run.sh` builds the extension for you |
| Extension fails to load | `./scripts/build_godot_ext.sh debug`, then restart |
| `./run.sh` fails with `E0463`, `SIGBUS`, or `failed to map segment` | A corrupt Cargo `target/` cache; remove it and rebuild (see [Corrupted Cargo target cache](#corrupted-cargo-target-cache)) |
| Missing strings or `!key!` | `./scripts/check_locale.sh`; attach the output |
| Save fails | `AUTOSAVE_ASYNC` / save status line; `saves.txt` checksums; disk space |
| Editor thumbnail missing | Library **Repair** (`EDITOR_THUMBNAIL_REPAIR`) |
| Browser empty | Confirm the library root and `--root`/`--thumbnails` arguments |
| Performance complaint | Attach the route, resolution, GPU, and a benchmark or frame probe result |

### Corrupted Cargo target cache

If `./run.sh` or `./scripts/build_godot_ext.sh` fails with `error[E0463]`
(missing crates), `SIGBUS`, `failed to map segment from shared object`, or
`Invalid argument` on a generated file under `target/`, the source tree is
usually fine. An ignored Cargo cache artifact was left invalid, for example
after an interrupted build or a full disk. Clear the cache and rerun:

```bash
rm -rf target
# or: cargo clean --manifest-path Cargo.toml
./run.sh
```

`scripts/build_godot_ext.sh` honors `CARGO_TARGET_DIR` (relative or absolute),
so a fresh target directory is also a safe workaround when the default cache
cannot be removed yet:

```bash
CARGO_TARGET_DIR=/tmp/townsmith-target ./run.sh
```

Check `df -h` first when the disk is full; the build needs free space for the
Rust target directory and the Godot import cache. After the cache is rebuilt,
`./run.sh` should launch normally. Include the exact compiler error and the
`environment.txt` support bundle when reporting a repeat failure.

### GDExtension build output

`./scripts/build_godot_ext.sh [debug|release] [--json]` builds the extension
and copies it to `godot/bin/libtownsmith_core.so`. The default text output is
unchanged: `Copied <source> -> <dest>` plus `BUILD_INFO ...` when
`scripts/version.sh` is available.

`--json` prints exactly one compact object on stdout instead:

```json
{"status":"ok","profile":"debug","library":"godot/bin/libtownsmith_core.so","reused":false,"bytes":123456,"sha256":"…"}
```

`profile` is `debug` or `release`, `library` is repo-relative, and `reused` is
`true` when `TOWNSMITH_REUSE_EXT=1` skipped a fresh build. `bytes` and `sha256`
identify the copied library. Failures print
`{"status":"error","code":"…","message":"…"}` on stdout when `--json` was
requested and keep the non-zero exit code, with a bounded diagnostic on stderr.
Arguments are strict: duplicate flags or profiles, `--json=VALUE`, unknown
flags, and extra positionals exit 2.

## 5. Crash wrapper

`scripts/crash_report.sh` wraps a Godot launch and captures a local report only when the process exits non-zero or by signal:

```bash
./scripts/crash_report.sh --path godot res://world_placement.tscn
./scripts/crash_report.sh -- --playtest
./scripts/crash_report.sh --settings /path/to/settings.cfg --path godot
./scripts/smoke_crash_report.sh
```

The wrapper reads `[privacy] crash_reports` from the settings file (`--settings`, then `TOWNSMITH_SETTINGS`, then the Godot user directory). With `off` it runs the game but writes no log or report and prints `CRASH_CONSENT skipped=1 reason=off`; `ask` (default) and `always` capture locally. There is no upload path in this build.

On success it prints `CRASH_REPORT status=clean path=<log>` and creates no report directory. On failure it prints `CRASH_REPORT status=captured path=<dir> exit=N` and writes `report.md`, `godot.log`, and `environment.txt` under `crash_reports/crash_<UTC>/` (gitignored). The wrapper is local-only: no network, no automatic upload, and no save copying. Attach the report directory to a bug report after reviewing it.

### JSON summary

`--json` replaces the markers with exactly one compact JSON object on stdout; child output and diagnostics move to stderr. Stable key order:

```json
{"status":"captured","crash_id":"crash_<UTC>","crash_count":1,"exit":7,"signal":"none","reason":null,"files":[{"path":"crash_<UTC>/environment.txt","bytes":580,"sha256":"<hex>"},{"path":"crash_<UTC>/godot.log","bytes":5,"sha256":"<hex>"},{"path":"crash_<UTC>/report.md","bytes":1501,"sha256":"<hex>"}],"bytes":2086,"manifest_sha256":"<hex>"}
```

- `status` is `clean` (exit 0), `captured` (non-zero exit or signal), or `skipped` (consent `off`: `reason` is `"off"`, the child still runs, and `exit` is its status).
- `crash_id` is the `crash_<UTC>` report directory name (`null` when nothing was captured) and `crash_count` is `0` or `1`.
- `files` lists the written files by path relative to the report root (`crash_reports/` or `--out`), sorted by path, with byte size and SHA-256; `bytes` is their total and `manifest_sha256` is the SHA-256 of the sorted `path<TAB>sha256` lines (`null` when no file was written).
- No separate captured-at timestamp field or absolute path is emitted.

Failures print one bounded object instead: `{"status":"error","code":"<stable code>","message":"<bounded>"}`. Stable codes are `invalid_arguments` (exit 2), `godot_missing` (exit 127), and `internal_error`. Arguments are strict: duplicate wrapper flags (`--json`, `--out`, `--settings`, `--self-test`), `--json=VALUE`, and, in `--json` mode, unknown flags or stray positionals exit 2. Without `--json`, unrecognized arguments still pass through to Godot; with `--json`, pass Godot arguments after `--`.

`--self-test` also runs the JSON contract cases and prints `CRASH_REPORT_JSON_SELFTEST cases=<n> status=ok` alongside the unchanged `CRASH_REPORT_SELFTEST` text marker.

## 6. Related

- [[100 - Manual Test Checklist]] — routes and bug template.
- [[102 - Settings and Accessibility]] — settings file schema and location.
- [[107 - Privacy and Crash Consent]] — consent modes, local-only evidence, deletion, and store checklist.
- [[75 - Save Load Stress]] — atomic writes and corruption behavior.
- [[87 - Dedicated Server Operations]] — server logs and runbook.
- [[101 - Phase 8 Release Readiness]] — crash-reporting gap and release gates.
