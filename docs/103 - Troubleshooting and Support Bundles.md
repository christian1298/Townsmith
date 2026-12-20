---
title: Troubleshooting and Support Bundles
project: Townsmith
status: active
updated: 2026-12-20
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

Run `bash scripts/smoke_repo_tooling.sh` for the TOOL-05 manifest regression
check (valid JSON, sorted relative paths, exact sizes/checksums, no symlink
following, deterministic bytes, archive inclusion).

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

## 6. Related

- [[100 - Manual Test Checklist]] — routes and bug template.
- [[102 - Settings and Accessibility]] — settings file schema and location.
- [[107 - Privacy and Crash Consent]] — consent modes, local-only evidence, deletion, and store checklist.
- [[75 - Save Load Stress]] — atomic writes and corruption behavior.
- [[87 - Dedicated Server Operations]] — server logs and runbook.
- [[101 - Phase 8 Release Readiness]] — crash-reporting gap and release gates.
