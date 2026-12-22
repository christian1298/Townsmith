#!/usr/bin/env bash
# Editor playtest session wrapper smoke (docs/98 §24).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

fail() {
	echo "Editor playtest session smoke failed: $*" >&2
	exit 1
}

if ! command -v "$GODOT_BIN" >/dev/null 2>&1 && [[ ! -x "$GODOT_BIN" ]]; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/editor-playtest-session.XXXXXX")"
trap 'rm -rf "$TMP_ROOT"' EXIT
OUT_DIR="$TMP_ROOT/session"

set +e
OUTPUT="$(GODOT="$GODOT_BIN" timeout 120s "$ROOT/scripts/editor_playtest_session.sh" --smoke "$OUT_DIR" 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $STATUS -ne 0 ]]; then
	fail "wrapper exit $STATUS"
fi
if [[ ! -f "$OUT_DIR/godot.log" ]]; then
	fail "missing godot.log"
fi
if ! grep -qE '^EDITOR_PLAYTEST status=ok actions=[0-9]+ duration_s=[0-9.]+ path=.+$' "$OUT_DIR/godot.log"; then
	fail "missing EDITOR_PLAYTEST marker"
fi
if [[ ! -s "$OUT_DIR/editor_metrics.json" ]]; then
	fail "missing editor_metrics.json"
fi
if [[ ! -s "$OUT_DIR/editor_session.md" ]]; then
	fail "missing editor_session.md"
fi

SESSION_MD="$OUT_DIR/editor_session.md"
if ! grep -q '^# Townsmith editor playtest session$' "$SESSION_MD"; then
	fail "editor_session.md heading"
fi
if ! grep -qF "EDITOR_PLAYTEST_SESSION status=ok dir=$OUT_DIR actions=" <<<"$OUTPUT"; then
	fail "wrapper summary marker"
fi

# Section extraction keeps each assertion scoped to the table it belongs to.
section() {
	awk -v start="$2" -v stop="$3" '$0 == start {inside = 1} $0 == stop {inside = 0} inside' "$1"
}

for heading in '## Session' '## Actions' '## Details' '## Last saved package'; do
	if ! grep -qF "$heading" "$SESSION_MD"; then
		fail "missing heading: $heading"
	fi
done

ACTIONS_SECTION="$(section "$SESSION_MD" '## Actions' '## Details')"
DETAILS_SECTION="$(section "$SESSION_MD" '## Details' '## Last saved package')"
SAVE_SECTION="$(section "$SESSION_MD" '## Last saved package' '## Session files')"

if ! grep -qF '| Actions total | 0 |' "$SESSION_MD"; then
	fail "session table lost the actions total"
fi
if ! grep -qF '| _None_ | 0 |' <<<"$ACTIONS_SECTION"; then
	fail "empty Actions table should show _None_"
fi
if ! grep -qF '| _None_ | 0 |' <<<"$DETAILS_SECTION"; then
	fail "empty Details table should show _None_"
fi
if ! grep -qF 'No save this session.' <<<"$SAVE_SECTION"; then
	fail "headless session should report no save"
fi
if grep -qF "$ROOT" "$SESSION_MD"; then
	fail "absolute repository path leaked into editor_session.md"
fi

# Render-only pass: a fixed snapshot with counts, an escaped detail tag, and a
# save summary exercises ordering, escaping, and the saved-package block.
RENDER_JSON="$TMP_ROOT/render_metrics.json"
cat >"$RENDER_JSON" <<'JSON'
{
	"duration_s": 12.5,
	"actions": {"undo": 2, "place": 3, "save": 1},
	"details": {"material:stone": 2, "brush:box|clip": 1},
	"history_max": 7,
	"last_save": {"solid_voxels": 128, "rooms": 3}
}
JSON

render() {
	local dir="$1"
	set +e
	local output
	output="$(EDITOR_PLAYTEST_RENDER_JSON="$RENDER_JSON" GODOT="$GODOT_BIN" \
		timeout 60s "$ROOT/scripts/editor_playtest_session.sh" "$dir" 2>&1)"
	local status=$?
	set -e
	printf '%s\n' "$output"
	if [[ $status -ne 0 ]]; then
		fail "render-only wrapper exit $status"
	fi
}

RENDER_DIR="$TMP_ROOT/render"
render "$RENDER_DIR"
RENDER_MD="$RENDER_DIR/editor_session.md"
[[ -s "$RENDER_MD" ]] || fail "render-only pass wrote no editor_session.md"

for heading in '## Session' '## Actions' '## Details' '## Last saved package'; do
	if ! grep -qF "$heading" "$RENDER_MD"; then
		fail "render-only markdown missing heading: $heading"
	fi
done

line_of() {
	grep -nF -- "$2" "$1" | head -1 | cut -d: -f1 || true
}

PLACE_LINE="$(line_of "$RENDER_MD" '| `place` | 3 |')"
UNDO_LINE="$(line_of "$RENDER_MD" '| `undo` | 2 |')"
SAVE_LINE="$(line_of "$RENDER_MD" '| `save` | 1 |')"
if [[ -z "$PLACE_LINE" || -z "$UNDO_LINE" || -z "$SAVE_LINE" ]]; then
	fail "render-only Actions table missing a measured row"
fi
if (( PLACE_LINE >= UNDO_LINE || UNDO_LINE >= SAVE_LINE )); then
	fail "Actions rows are not sorted by count descending"
fi
if ! grep -qF '| `brush:box\|clip` | 1 |' "$RENDER_MD"; then
	fail "detail tag with a pipe was not escaped"
fi
if ! grep -qF '| Solid voxels | 128 |' "$RENDER_MD"; then
	fail "last saved package lost the solid-voxel count"
fi
if ! grep -qF '| Rooms | 3 |' "$RENDER_MD"; then
	fail "last saved package lost the room count"
fi
if grep -qF 'No save this session.' "$RENDER_MD"; then
	fail "saved session should not report no save"
fi
if grep -qF "$ROOT" "$RENDER_MD"; then
	fail "absolute repository path leaked into the render-only markdown"
fi

# The same snapshot must render the same tables every time.
RENDER_DIR_2="$TMP_ROOT/render-2"
render "$RENDER_DIR_2"
section "$RENDER_MD" '## Actions' '## Session files' >"$TMP_ROOT/render_a.md"
section "$RENDER_DIR_2/editor_session.md" '## Actions' '## Session files' >"$TMP_ROOT/render_b.md"
if ! diff -u "$TMP_ROOT/render_a.md" "$TMP_ROOT/render_b.md" >/dev/null; then
	fail "repeated render of one fixed snapshot is not deterministic"
fi

# Older or partial snapshots have no details/last_save; they must still render.
OLD_JSON="$TMP_ROOT/old_metrics.json"
printf '{}\n' >"$OLD_JSON"
OLD_DIR="$TMP_ROOT/old"
set +e
OLD_OUTPUT="$(EDITOR_PLAYTEST_RENDER_JSON="$OLD_JSON" GODOT="$GODOT_BIN" \
	timeout 60s "$ROOT/scripts/editor_playtest_session.sh" "$OLD_DIR" 2>&1)"
OLD_STATUS=$?
set -e
printf '%s\n' "$OLD_OUTPUT"
if [[ $OLD_STATUS -ne 0 ]]; then
	fail "render-only wrapper exit $OLD_STATUS for an empty snapshot"
fi
OLD_MD="$OLD_DIR/editor_session.md"
if ! grep -qF '| _None_ | 0 |' <<<"$(section "$OLD_MD" '## Actions' '## Details')"; then
	fail "empty snapshot should show _None_ actions"
fi
if ! grep -qF '| _None_ | 0 |' <<<"$(section "$OLD_MD" '## Details' '## Last saved package')"; then
	fail "empty snapshot should show _None_ details"
fi
if ! grep -qF 'No save this session.' <<<"$(section "$OLD_MD" '## Last saved package' '## Session files')"; then
	fail "empty snapshot should report no save"
fi
if ! grep -qF '| Editor-recorded duration | 0.0 s |' "$OLD_MD"; then
	fail "empty snapshot should default the editor duration to 0.0 s"
fi
if ! grep -qF '| Undo history max | 0 |' "$OLD_MD"; then
	fail "empty snapshot should default the history depth to 0"
fi

# JSON mode: one deterministic object with relative file names and no
# absolute path or timestamp. Render-only keeps this fast and Godot-free.
JSON_DIR="$TMP_ROOT/render-json"
json_render() {
	set +e
	EDITOR_PLAYTEST_RENDER_JSON="$RENDER_JSON" GODOT="$GODOT_BIN" timeout 60s \
		"$ROOT/scripts/editor_playtest_session.sh" --json "$JSON_DIR" \
		>"$1" 2>"$2"
	local status=$?
	set -e
	[[ $status -eq 0 ]] || fail "json render-only wrapper exit $status"
}

json_render "$TMP_ROOT/json-a.out" "$TMP_ROOT/json-a.err"
[[ ! -s "$TMP_ROOT/json-a.err" ]] || fail "json render-only wrote stderr"
[[ "$(wc -l <"$TMP_ROOT/json-a.out" | tr -d ' ')" == "1" ]] || fail "json output is not one line"
if ! python3 - "$TMP_ROOT/json-a.out" <<'PY'
import json
import sys

doc = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert doc["status"] == "ok", doc
assert doc["session"] == "editor", doc
assert doc["actions"] == 6, doc
assert doc["duration_s"] == 12.5, doc
assert doc["history_max"] == 7, doc
assert doc["last_save"] == {"rooms": 3, "solid_voxels": 128}, doc
assert doc["files"] == ["editor_metrics.json", "editor_session.md"], doc
PY
then
	fail "json fields do not match the fixed snapshot"
fi
if grep -qE "$ROOT|$TMP_ROOT" "$TMP_ROOT/json-a.out"; then
	fail "absolute path leaked into --json output"
fi
if grep -qE '[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z' "$TMP_ROOT/json-a.out"; then
	fail "timestamp leaked into --json output"
fi

json_render "$TMP_ROOT/json-b.out" "$TMP_ROOT/json-b.err"
if ! cmp -s "$TMP_ROOT/json-a.out" "$TMP_ROOT/json-b.out"; then
	fail "--json output is not deterministic"
fi

expect_json_arg_error() {
	local name="$1" code="$2"
	shift 2
	local out="$TMP_ROOT/arg-$name.out" err="$TMP_ROOT/arg-$name.err" status=0
	set +e
	GODOT="$GODOT_BIN" "$ROOT/scripts/editor_playtest_session.sh" "$@" >"$out" 2>"$err"
	status=$?
	set -e
	[[ $status -eq 2 ]] || fail "$name: exit $status (expected 2)"
	[[ "$(wc -l <"$out" | tr -d ' ')" == "1" ]] || fail "$name: expected one JSON line"
	if ! python3 - "$out" "$code" <<'PY'
import json
import sys

doc = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert doc["status"] == "error", doc
assert doc["code"] == sys.argv[2], doc
assert doc["step"] == "arguments", doc
PY
	then
		fail "$name: wrong JSON error object"
	fi
	if (( $(wc -c <"$err") >= 1024 )); then
		fail "$name: stderr is not bounded"
	fi
}

expect_json_arg_error duplicate_json duplicate_json --json --json
expect_json_arg_error json_value invalid_json_value --json=1
expect_json_arg_error unknown unknown_option --json --bogus
expect_json_arg_error positional unexpected_positional --json "$TMP_ROOT/a" "$TMP_ROOT/b"
expect_json_arg_error duplicate_smoke duplicate_smoke --json --smoke --smoke

echo "EDITOR_PLAYTEST_SESSION_SMOKE status=ok"
