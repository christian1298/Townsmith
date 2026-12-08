#!/usr/bin/env bash
# Capture one world session and one editor session into a single folder.
#
# Usage:
#   GODOT=/path/to/godot ./scripts/full_playtest_session.sh [output-directory]
#   GODOT=/path/to/godot ./scripts/full_playtest_session.sh --smoke [output-directory]
#
# Layout:
#   <dir>/world/{playtest_session.json,playtest_session.md,godot.log}
#   <dir>/editor/{editor_metrics.json,editor_session.md,godot.log}
#   <dir>/session_index.md
#
# Recordings are local only; the default folder is gitignored.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
SMOKE=0
OUT_DIR=""
for arg in "$@"; do
	case "$arg" in
		--smoke)
			SMOKE=1
			;;
		--help|-h)
			sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*)
			if [[ -z "$OUT_DIR" ]]; then
				OUT_DIR="$arg"
			else
				echo "Unexpected argument: $arg" >&2
				exit 2
			fi
			;;
	esac
done
OUT_DIR="${OUT_DIR:-$ROOT/full_playtest_sessions/$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
WORLD_DIR="$OUT_DIR/world"
EDITOR_DIR="$OUT_DIR/editor"
WORLD_LOG="$OUT_DIR/world.log"
EDITOR_LOG="$OUT_DIR/editor.log"
STARTED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
BUILD_COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
SMOKE_ARG=()
if [[ $SMOKE -eq 1 ]]; then
	SMOKE_ARG=(--smoke)
fi

STATUS="ok"
WORLD_STATUS="skipped"
EDITOR_STATUS="skipped"

if ! "$ROOT/scripts/playtest_session.sh" "${SMOKE_ARG[@]}" "$WORLD_DIR" >"$WORLD_LOG" 2>&1; then
	WORLD_STATUS="failed"
	STATUS="world_failed"
else
	WORLD_STATUS="ok"
	if ! "$ROOT/scripts/editor_playtest_session.sh" "${SMOKE_ARG[@]}" "$EDITOR_DIR" >"$EDITOR_LOG" 2>&1; then
		EDITOR_STATUS="failed"
		STATUS="editor_failed"
	else
		EDITOR_STATUS="ok"
	fi
fi
FINISHED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

WORLD_MARKER="$(grep -E '^PLAYTEST_PROBE ' "$WORLD_LOG" 2>/dev/null | tail -1 || true)"
EDITOR_MARKER="$(grep -E '^EDITOR_PLAYTEST_SESSION ' "$EDITOR_LOG" 2>/dev/null | tail -1 || true)"

index="$OUT_DIR/session_index.md"
{
	cat <<EOF
# Townsmith combined playtest session

> Generated $FINISHED from build \`$BUILD_COMMIT\` (started $STARTED). Keep this folder local; do not commit recordings.

## Capture status

| Half | Status | Log |
|---|---|---|
| World | $WORLD_STATUS | \`world.log\` |
| Editor | $EDITOR_STATUS | \`editor.log\` |

## Markers

\`\`\`text
${WORLD_MARKER:-PLAYTEST_PROBE (missing)}
${EDITOR_MARKER:-EDITOR_PLAYTEST_SESSION (missing)}
\`\`\`

## Files

- \`world/playtest_session.json\` — every mapped world input with \`t_s\`, plus 10 s snapshots.
- \`world/playtest_session.md\` — metadata, end state, control usage, rating questions, issue blocks.
- \`world/godot.log\` — full world run output.
- \`editor/editor_metrics.json\` — coarse authoring action counts; no coordinates or names.
- \`editor/editor_session.md\` — build, durations, action table, bug skeleton.
- \`editor/godot.log\` — full editor run output.

## Bug report skeleton

### Issue 1

- **Title:**
- **Half / route step:**
- **What you did:**
- **What you expected:**
- **What happened:**
- **Repro (exact keys/clicks):**
- **Severity:** blocker / major / minor
- **Evidence (file + timestamp):**
- **Suspected cause:**
- **Suggested fix (one line):**

### Issue 2

- **Title:**
- **Half / route step:**
- **What you did:**
- **What you expected:**
- **What happened:**
- **Repro (exact keys/clicks):**
- **Severity:** blocker / major / minor
- **Evidence (file + timestamp):**
- **Suspected cause:**
- **Suggested fix (one line):**

## Ratings (world session)

| # | Question | Score (1-5) | Why / quote |
|---|---|---:|---|
| R1 | I always knew what to do next. | | |
| R2 | Placing a building and watching it get constructed felt clear and responsive. | | |
| R3 | I understood how industry, utilities, and services changed the city. | | |
| R4 | Saving and loading gave me confidence that nothing was lost. | | |
| R5 | I would play another 30 minutes without a guide. | | |
EOF
} >"$index"

if [[ $SMOKE -eq 1 ]]; then
	echo "FULL_PLAYTEST_SESSION status=$STATUS dir=$OUT_DIR world=$WORLD_STATUS editor=$EDITOR_STATUS"
	exit 0
fi

echo "Combined playtest session written to $OUT_DIR"
if [[ "$STATUS" != "ok" ]]; then
	echo "Warning: capture status=$STATUS (see session_index.md)." >&2
	exit 1
fi
