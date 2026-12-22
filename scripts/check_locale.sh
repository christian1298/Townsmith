#!/usr/bin/env bash
# Static EN/DE locale table gate for the Godot slices.
#
# Parses the runtime `TABLES` const in `godot/editor_i18n.gd` and
# `godot/world_i18n.gd`, plus the `DISPLAY` const in
# `godot/content_i18n.gd`, without Godot or any third-party tool, and
# asserts:
#   1. EN and DE expose the same key set (no duplicates either).
#   2. Each locale meets its file's key floor (ratchet floor).
#   3. No value is empty or whitespace-only.
#   4. `{0}` / `{name}` placeholder sets match between EN and DE per key.
#   5. Every EN key also exists in DE (the missing count is reported, and the
#      floors are pinned to the current table sizes so a silent key loss fails).
#
# Usage:
#   scripts/check_locale.sh            # both tables, independent floors
#   scripts/check_locale.sh [FILE]     # one table; world_i18n.gd gets world floor
#   scripts/check_locale.sh --json     # all tables, one compact JSON object
#   scripts/check_locale.sh --self-test
#
# `--json` prints exactly one compact JSON object on stdout and nothing else:
#   {"status":"ok","editor":365,"world":6428,"content":34,"missing_de":0,"missing_en":0}
# It covers the static three-table gate only; the pseudo-locale gate still runs
# in text mode (use `scripts/check_pseudo_locale.py --json` for its own report).
# A failing table prints one bounded object and exits 1 (the text failure exit):
#   {"status":"error","code":"locale_check_failed","message":"<bounded text>"}
# Bad arguments print on stdout when --json was requested and exit 2:
#   {"status":"error","code":"invalid_arguments","message":"<bounded text>"}
# Duplicate --json, `--json=VALUE`, unknown flags, a second positional, and
# --json combined with [FILE] or --self-test are rejected; a short diagnostic
# stays on stderr.
#
# `--root DIR` is test-only: it redirects the default table paths under DIR
# (used by the self-test fixtures) and is rejected with --self-test.
#
# Default success prints one line per table plus a summary:
#   LOCALE_CHECK file=godot/editor_i18n.gd keys=345 min=345 missing_de=0 missing_en=0 status=ok
#   LOCALE_CHECK file=godot/world_i18n.gd keys=4579 min=4579 missing_de=0 missing_en=0 status=ok
#   LOCALE_CHECK file=godot/content_i18n.gd keys=34 min=34 missing_de=0 missing_en=0 status=ok
#   LOCALE_CHECK editor=365 world=6762 content=34 missing_de=0 status=ok
#
# Single-file success keeps the original contract:
#   LOCALE_CHECK keys=111 status=ok
#
# Failure prints `LOCALE_CHECK status=fail` plus file/key details and exits 1.
# `--self-test` builds throwaway fixtures and proves the failure paths fire;
# after the legacy text cases it runs a JSON phase and ends with
# `LOCALE_JSON_SELFTEST cases=<n> status=ok`.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REAL_ROOT="$ROOT"
SCRIPT="$ROOT/scripts/$(basename "${BASH_SOURCE[0]}")"
# Table paths are assigned after argument parsing; --root (test-only) moves them.
EDITOR_FILE=""
WORLD_FILE=""
CONTENT_FILE=""
EDITOR_MIN_KEYS=399
WORLD_MIN_KEYS=7556
CONTENT_MIN_KEYS=34
LOCALES=(en de)

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

usage() {
	echo "usage: $(basename "$0") [FILE] | --self-test" >&2
	exit 2
}

# Print `key<TAB>value` for one locale block of the TABLES const.
parse_locale() {
	local locale="$1" file="$2" marker="$3"
	awk -v locale="$locale" -v marker="$marker" '
		function bad_line(message) {
			printf "locale parse error: %s (line %d: %s)\n", message, NR, $0 > "/dev/stderr"
			bad = 1
		}
		$0 == "const " marker " := {" { in_table = 1; next }
		!in_table { next }
		$0 == "\t\"" locale "\": {" { in_locale = 1; next }
		in_locale && $0 == "\t}," { exit }
		in_locale && $0 ~ /^[ \t]*#/ { next }
		in_locale && $0 ~ /^[ \t]*$/ { next }
		in_locale && substr($0, 1, 3) == "\t\t\"" {
			rest = substr($0, 4)
			pos = index(rest, "\": \"")
			if (pos == 0) {
				bad_line("missing key/value separator")
				next
			}
			key = substr(rest, 1, pos - 1)
			value = substr(rest, pos + 4)
			if (value ~ /",$/) {
				value = substr(value, 1, length(value) - 2)
			} else {
				sub(/"$/, "", value)
			}
			printf "%s\t%s\n", key, value
			next
		}
		in_locale {
			bad_line("unexpected line in locale block")
		}
		END { if (bad) exit 3 }
	' "$file"
}

add_issue() {
	printf '%s\n' "$*" >> "$TMP/issues"
}

# Sorted keys present in `reference` but absent from `target`.
missing_keys() {
	LC_ALL=C comm -23 "$TMP/$1.keys" "$TMP/$2.keys"
}

# Marker const for a file.
marker_for_file() {
	local file="$1"
	if [[ "$(basename "$file")" == "content_i18n.gd" ]]; then
		printf '%s\n' "DISPLAY"
	else
		printf '%s\n' "TABLES"
	fi
}

# Floor for a file: world and content tables ratchet independently.
floor_for_file() {
	local file="$1"
	case "$(basename "$file")" in
		world_i18n.gd) printf '%s\n' "$WORLD_MIN_KEYS" ;;
		content_i18n.gd) printf '%s\n' "$CONTENT_MIN_KEYS" ;;
		*) printf '%s\n' "$EDITOR_MIN_KEYS" ;;
	esac
}

# Validate one file. Issues land in "$TMP/issues"; the EN key count is left in
# AUDIT_COUNT (0 when the table could not be read) and the EN/DE missing counts
# in AUDIT_MISSING_DE / AUDIT_MISSING_EN.
audit_file() {
	local file="$1" min="$2" locale keys_file count duplicates marker
	: > "$TMP/issues"
	AUDIT_COUNT=0
	AUDIT_MISSING_DE=0
	AUDIT_MISSING_EN=0
	marker="$(marker_for_file "$file")"

	if [[ ! -f "$file" ]]; then
		add_issue "file not found: $file"
	else
		for locale in "${LOCALES[@]}"; do
			if ! parse_locale "$locale" "$file" "$marker" > "$TMP/$locale.tsv"; then
				add_issue "could not parse the '$locale' table in $file"
			fi
			keys_file="$TMP/$locale.keys"
			cut -f1 "$TMP/$locale.tsv" | LC_ALL=C sort > "$keys_file"

			count="$(wc -l < "$keys_file" | tr -d ' ')"
			if (( count < min )); then
				add_issue "$locale has $count keys, minimum is $min"
			fi

			duplicates="$(uniq -d "$keys_file" | head -n 5)"
			if [[ -n "$duplicates" ]]; then
				while IFS= read -r key; do
					add_issue "duplicate key in $locale: $key"
				done <<< "$duplicates"
			fi
		done
		AUDIT_COUNT="$(wc -l < "$TMP/en.keys" | tr -d ' ')"
	fi

	if [[ -s "$TMP/en.tsv" && -s "$TMP/de.tsv" ]]; then
		local missing_de missing_en missing_de_count missing_en_count
		missing_de="$(missing_keys en de)"
		missing_en="$(missing_keys de en)"
		missing_de_count=0
		missing_en_count=0
		if [[ -n "$missing_de" ]]; then
			missing_de_count="$(printf '%s\n' "$missing_de" | wc -l | tr -d ' ')"
		fi
		if [[ -n "$missing_en" ]]; then
			missing_en_count="$(printf '%s\n' "$missing_en" | wc -l | tr -d ' ')"
		fi
		AUDIT_MISSING_DE="$missing_de_count"
		AUDIT_MISSING_EN="$missing_en_count"
		if (( missing_de_count > 0 )); then
			add_issue "DE is missing $missing_de_count key(s) that exist in EN"
			while IFS= read -r key; do
				[[ -n "$key" ]] && add_issue "  missing in DE: $key"
			done <<< "$(printf '%s\n' "$missing_de" | awk 'NR <= 20')"
		fi
		if (( missing_en_count > 0 )); then
			add_issue "EN is missing $missing_en_count key(s) that exist in DE"
			while IFS= read -r key; do
				[[ -n "$key" ]] && add_issue "  missing in EN: $key"
			done <<< "$(printf '%s\n' "$missing_en" | awk 'NR <= 20')"
		fi

		for locale in "${LOCALES[@]}"; do
			awk -F '\t' -v locale="$locale" '
				{
					value = $2
					gsub(/^[ \t]+|[ \t]+$/, "", value)
					if (value == "") {
						printf "empty value: %s %s\n", locale, $1
					}
				}
			' "$TMP/$locale.tsv" >> "$TMP/issues"
		done

		# Compare placeholder sets, not values: `{0}` and `{name}` may move
		# inside a translation but the parameter contract must stay identical.
		awk -F '\t' '
			function collect(text, found,    rest, key) {
				delete found
				n = 0
				rest = text
				while (match(rest, /\{[A-Za-z0-9_]+\}/)) {
					key = substr(rest, RSTART, RLENGTH)
					rest = substr(rest, RSTART + RLENGTH)
					if (!(key in found)) {
						found[key] = 1
						n++
					}
				}
				return n
			}
			function join_set(found,    name, out, first) {
				out = ""
				first = 1
				for (name in found) {
					if (!first) {
						out = out ","
					}
					out = out name
					first = 0
				}
				return out
			}
			FNR == NR { en[$1] = $2; next }
			{
				if (!($1 in en)) {
					next
				}
				# Empty values are reported above; do not double-report them.
				if (en[$1] ~ /^[ \t]*$/ || $2 ~ /^[ \t]*$/) {
					next
				}
				en_count = collect(en[$1], en_placeholders)
				de_count = collect($2, de_placeholders)
				mismatch = (en_count != de_count)
				if (!mismatch) {
					for (name in en_placeholders) {
						if (!(name in de_placeholders)) {
							mismatch = 1
							break
						}
					}
				}
				if (mismatch) {
					printf "placeholder mismatch: %s en=(%s) de=(%s)\n", $1, join_set(en_placeholders), join_set(de_placeholders)
				}
			}
		' "$TMP/en.tsv" "$TMP/de.tsv" >> "$TMP/issues"
	fi

	[[ ! -s "$TMP/issues" ]]
}

report_issues() {
	local file="$1"
	{
		echo "LOCALE_CHECK status=fail"
		echo "  file: $file"
		sed 's/^/  /' "$TMP/issues"
	} >&2
}

# Legacy single-file mode: `LOCALE_CHECK keys=N status=ok`.
check_file() {
	local file="$1" min="${2:-}"
	if [[ -z "$min" ]]; then
		min="$(floor_for_file "$file")"
	fi
	if ! audit_file "$file" "$min"; then
		report_issues "$file"
		return 1
	fi
	echo "LOCALE_CHECK keys=$AUDIT_COUNT status=ok"
}

relative_to_root() {
	printf '%s\n' "${1#"$ROOT/"}"
}

# Default mode: both tables, independent floors, one deterministic line each.
check_all() {
	local failed=0 editor_count=0 world_count=0 content_count=0 status=ok
	local editor_missing=0 world_missing=0 content_missing=0

	if audit_file "$EDITOR_FILE" "$EDITOR_MIN_KEYS"; then
		editor_count="$AUDIT_COUNT"
		editor_missing="$AUDIT_MISSING_DE"
		echo "LOCALE_CHECK file=$(relative_to_root "$EDITOR_FILE") keys=$editor_count min=$EDITOR_MIN_KEYS missing_de=$AUDIT_MISSING_DE missing_en=$AUDIT_MISSING_EN status=ok"
	else
		failed=1
		editor_count="$AUDIT_COUNT"
		editor_missing="$AUDIT_MISSING_DE"
		echo "LOCALE_CHECK file=$(relative_to_root "$EDITOR_FILE") keys=$editor_count min=$EDITOR_MIN_KEYS missing_de=$AUDIT_MISSING_DE missing_en=$AUDIT_MISSING_EN status=fail"
		report_issues "$EDITOR_FILE"
	fi

	if audit_file "$WORLD_FILE" "$WORLD_MIN_KEYS"; then
		world_count="$AUDIT_COUNT"
		world_missing="$AUDIT_MISSING_DE"
		echo "LOCALE_CHECK file=$(relative_to_root "$WORLD_FILE") keys=$world_count min=$WORLD_MIN_KEYS missing_de=$AUDIT_MISSING_DE missing_en=$AUDIT_MISSING_EN status=ok"
	else
		failed=1
		world_count="$AUDIT_COUNT"
		world_missing="$AUDIT_MISSING_DE"
		echo "LOCALE_CHECK file=$(relative_to_root "$WORLD_FILE") keys=$world_count min=$WORLD_MIN_KEYS missing_de=$AUDIT_MISSING_DE missing_en=$AUDIT_MISSING_EN status=fail"
		report_issues "$WORLD_FILE"
	fi

	if audit_file "$CONTENT_FILE" "$CONTENT_MIN_KEYS"; then
		content_count="$AUDIT_COUNT"
		content_missing="$AUDIT_MISSING_DE"
		echo "LOCALE_CHECK file=$(relative_to_root "$CONTENT_FILE") keys=$content_count min=$CONTENT_MIN_KEYS missing_de=$AUDIT_MISSING_DE missing_en=$AUDIT_MISSING_EN status=ok"
	else
		failed=1
		content_count="$AUDIT_COUNT"
		content_missing="$AUDIT_MISSING_DE"
		echo "LOCALE_CHECK file=$(relative_to_root "$CONTENT_FILE") keys=$content_count min=$CONTENT_MIN_KEYS missing_de=$AUDIT_MISSING_DE missing_en=$AUDIT_MISSING_EN status=fail"
		report_issues "$CONTENT_FILE"
	fi

	if (( failed )); then
		status=fail
	fi
	echo "LOCALE_CHECK editor=$editor_count world=$world_count content=$content_count missing_de=$((editor_missing + world_missing + content_missing)) status=$status"
	(( ! failed ))
}

# --- JSON mode --------------------------------------------------------------

# Emit the one-line success object. Field order is the documented contract.
emit_ok_json() {
	local editor="$1" world="$2" content="$3" missing_de="$4" missing_en="$5"
	JSON_EDITOR="$editor" JSON_WORLD="$world" JSON_CONTENT="$content" \
		JSON_MISSING_DE="$missing_de" JSON_MISSING_EN="$missing_en" \
		python3 - <<'PY'
import json
import os

payload = {
    "status": "ok",
    "editor": int(os.environ["JSON_EDITOR"]),
    "world": int(os.environ["JSON_WORLD"]),
    "content": int(os.environ["JSON_CONTENT"]),
    "missing_de": int(os.environ["JSON_MISSING_DE"]),
    "missing_en": int(os.environ["JSON_MISSING_EN"]),
}
print(json.dumps(payload, separators=(",", ":")))
PY
}

# Emit one bounded, path-free error object. The checkout root is replaced so a
# fixture or CI message never leaks an absolute path.
emit_error_json() {
	local code="$1" message="$2"
	JSON_CODE="$code" JSON_MESSAGE="$message" JSON_ROOT="$ROOT" python3 - <<'PY'
import json
import os

message = " ".join(os.environ["JSON_MESSAGE"].split())
root = os.environ["JSON_ROOT"]
message = message.replace(root + "/", "").replace(root, ".")
if len(message) > 512:
    message = message[:509] + "..."
print(json.dumps({"status": "error", "code": os.environ["JSON_CODE"], "message": message},
                 separators=(",", ":")))
PY
}

# Bounded single-line text for stderr diagnostics.
bound_text() {
	local text="$1" limit="${2:-512}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	if (( ${#text} > limit )); then
		text="${text:0:limit-3}..."
	fi
	printf '%s' "$text"
}

# Strict CLI failure: a JSON error when --json was requested, otherwise the
# historical usage line. Always exits 2.
cli_error() {
	local message="$1"
	if (( JSON_HINT )); then
		emit_error_json "invalid_arguments" "$message"
		printf 'check_locale: %s\n' "$(bound_text "$message")" >&2
	else
		printf '%s: %s\n' "$(basename "$0")" "$message" >&2
		usage
	fi
	exit 2
}

json_collect_issues() {
	local label="$1"
	if [[ -s "$TMP/issues" ]]; then
		awk -v label="$label" '{ print label ": " $0 }' "$TMP/issues" >> "$TMP/json_issues"
	fi
}

# Same three-table audit as check_all, but one compact object on stdout and no
# text markers. The pseudo-locale gate stays a text-mode step.
check_all_json() {
	local failed=0 editor_count=0 world_count=0 content_count=0
	local missing_de=0 missing_en=0 message extra

	: > "$TMP/json_issues"

	if audit_file "$EDITOR_FILE" "$EDITOR_MIN_KEYS" 2>/dev/null; then :; else failed=1; fi
	editor_count="$AUDIT_COUNT"
	missing_de=$((missing_de + AUDIT_MISSING_DE))
	missing_en=$((missing_en + AUDIT_MISSING_EN))
	json_collect_issues "$(relative_to_root "$EDITOR_FILE")"

	if audit_file "$WORLD_FILE" "$WORLD_MIN_KEYS" 2>/dev/null; then :; else failed=1; fi
	world_count="$AUDIT_COUNT"
	missing_de=$((missing_de + AUDIT_MISSING_DE))
	missing_en=$((missing_en + AUDIT_MISSING_EN))
	json_collect_issues "$(relative_to_root "$WORLD_FILE")"

	if audit_file "$CONTENT_FILE" "$CONTENT_MIN_KEYS" 2>/dev/null; then :; else failed=1; fi
	content_count="$AUDIT_COUNT"
	missing_de=$((missing_de + AUDIT_MISSING_DE))
	missing_en=$((missing_en + AUDIT_MISSING_EN))
	json_collect_issues "$(relative_to_root "$CONTENT_FILE")"

	if (( failed )); then
		message="$(awk 'NR <= 4 { printf "%s%s", (NR > 1 ? "; " : ""), $0 }' "$TMP/json_issues")"
		extra=$(( $(wc -l < "$TMP/json_issues") - 4 ))
		if (( extra > 0 )); then
			message="$message; (+$extra more)"
		fi
		emit_error_json "locale_check_failed" "$message"
		return 1
	fi
	emit_ok_json "$editor_count" "$world_count" "$content_count" "$missing_de" "$missing_en"
}

# --- self-test -------------------------------------------------------------

write_fixture() {
	local path="$1" keys="$2" marker="${3:-TABLES}" i
	{
		printf 'const %s := {\n\t"en": {\n' "$marker"
		for ((i = 1; i <= keys; i++)); do
			printf '\t\t"base.test.key_%03d": "Value %d {0} {name}",\n' "$i" "$i"
		done
		printf '\t},\n\t"de": {\n'
		for ((i = 1; i <= keys; i++)); do
			printf '\t\t"base.test.key_%03d": "Wert %d {0} {name}",\n' "$i" "$i"
		done
		printf '\t},\n}\n'
	} > "$path"
}

remove_key() {
	local file="$1" locale="$2" key="$3"
	awk -v loc="$locale" -v key="$key" '
		$0 == "\t\"" loc "\": {" { in_block = 1; print; next }
		in_block && $0 == "\t}," { in_block = 0; print; next }
		in_block && index($0, "\"" key "\": ") { next }
		{ print }
	' "$file"
}

set_value() {
	local file="$1" locale="$2" key="$3" value="$4"
	awk -v loc="$locale" -v key="$key" -v value="$value" '
		$0 == "\t\"" loc "\": {" { in_block = 1; print; next }
		in_block && $0 == "\t}," { in_block = 0; print; next }
		in_block && index($0, "\"" key "\": ") {
			printf "\t\t\"%s\": \"%s\",\n", key, value
			next
		}
		{ print }
	' "$file"
}

expect_pass() {
	local name="$1" file="$2" min="$3"
	local log="$TMP/self_$name.log"
	if ! "$SCRIPT" "$file" > "$log" 2>&1; then
		echo "LOCALE_SELF_TEST case=$name status=fail expected=pass" >&2
		sed 's/^/  /' "$log" >&2
		exit 1
	fi
	if ! grep -qx "LOCALE_CHECK keys=$min status=ok" "$log"; then
		echo "LOCALE_SELF_TEST case=$name status=fail reason=bad-marker" >&2
		sed 's/^/  /' "$log" >&2
		exit 1
	fi
	echo "LOCALE_SELF_TEST case=$name status=ok"
}

expect_fail() {
	local name="$1" file="$2" min="$3" pattern="$4"
	local log="$TMP/self_$name.log"
	if "$SCRIPT" "$file" > "$log" 2>&1; then
		echo "LOCALE_SELF_TEST case=$name status=fail expected=nonzero-exit" >&2
		sed 's/^/  /' "$log" >&2
		exit 1
	fi
	if ! grep -qF "$pattern" "$log"; then
		echo "LOCALE_SELF_TEST case=$name status=fail reason=missing-message" >&2
		echo "  expected: $pattern" >&2
		sed 's/^/  /' "$log" >&2
		exit 1
	fi
	echo "LOCALE_SELF_TEST case=$name status=ok"
}

self_test() {
	local dir="$TMP/fixtures" valid world_valid content_valid
	mkdir -p "$dir"
	valid="$dir/valid.gd"
	write_fixture "$valid" "$EDITOR_MIN_KEYS"

	expect_pass valid "$valid" "$EDITOR_MIN_KEYS"

	remove_key "$valid" de base.test.key_096 > "$dir/missing_de.gd"
	expect_fail missing_de "$dir/missing_de.gd" "$EDITOR_MIN_KEYS" \
		"missing in DE: base.test.key_096"
	expect_fail missing_de_count "$dir/missing_de.gd" "$EDITOR_MIN_KEYS" \
		"DE is missing 1 key(s) that exist in EN"

	awk '{ print } $0 == "\t\"de\": {" { print "\t\t\"base.test.extra\": \"Extra {0}\"," }' \
		"$valid" > "$dir/extra_de.gd"
	expect_fail extra_de "$dir/extra_de.gd" "$EDITOR_MIN_KEYS" \
		"missing in EN: base.test.extra"
	expect_fail extra_de_count "$dir/extra_de.gd" "$EDITOR_MIN_KEYS" \
		"EN is missing 1 key(s) that exist in DE"

	set_value "$valid" de base.test.key_005 "" > "$dir/empty_value.gd"
	expect_fail empty_value "$dir/empty_value.gd" "$EDITOR_MIN_KEYS" \
		"empty value: de base.test.key_005"

	set_value "$valid" de base.test.key_007 "Wert 7 {1} {name}" > "$dir/bad_placeholder.gd"
	expect_fail bad_placeholder "$dir/bad_placeholder.gd" "$EDITOR_MIN_KEYS" \
		"placeholder mismatch: base.test.key_007"

	write_fixture "$dir/too_few.gd" "$((EDITOR_MIN_KEYS - 1))"
	expect_fail too_few "$dir/too_few.gd" "$EDITOR_MIN_KEYS" \
		"minimum is $EDITOR_MIN_KEYS"

	# World table: same `TABLES` shape, independent lower floor. Every world
	# fixture keeps the real basename so the derived world floor is exercised.
	world_valid="$dir/world/world_i18n.gd"
	mkdir -p "$dir/world" "$dir/world_bad_placeholder" "$dir/world_too_few"
	write_fixture "$world_valid" "$WORLD_MIN_KEYS"
	expect_pass world_valid "$world_valid" "$WORLD_MIN_KEYS"

	set_value "$world_valid" de base.test.key_007 "Wert 7 {1} {name}" \
		> "$dir/world_bad_placeholder/world_i18n.gd"
	expect_fail world_bad_placeholder "$dir/world_bad_placeholder/world_i18n.gd" "$WORLD_MIN_KEYS" \
		"placeholder mismatch: base.test.key_007"

	write_fixture "$dir/world_too_few/world_i18n.gd" "$((WORLD_MIN_KEYS - 1))"
	expect_fail world_too_few "$dir/world_too_few/world_i18n.gd" "$WORLD_MIN_KEYS" \
		"minimum is $WORLD_MIN_KEYS"

	# Content table: `DISPLAY` marker, independent 34-key floor.
	content_valid="$dir/content/content_i18n.gd"
	mkdir -p "$dir/content" "$dir/content_bad_placeholder" "$dir/content_too_few"
	write_fixture "$content_valid" "$CONTENT_MIN_KEYS" DISPLAY
	expect_pass content_valid "$content_valid" "$CONTENT_MIN_KEYS"

	set_value "$content_valid" de base.test.key_007 "Wert 7 {1} {name}" \
		> "$dir/content_bad_placeholder/content_i18n.gd"
	expect_fail content_bad_placeholder "$dir/content_bad_placeholder/content_i18n.gd" "$CONTENT_MIN_KEYS" \
		"placeholder mismatch: base.test.key_007"

	write_fixture "$dir/content_too_few/content_i18n.gd" "$((CONTENT_MIN_KEYS - 1))" DISPLAY
	expect_fail content_too_few "$dir/content_too_few/content_i18n.gd" "$CONTENT_MIN_KEYS" \
		"minimum is $CONTENT_MIN_KEYS"

	echo "LOCALE_SELF_TEST cases=14 status=ok"
}

# --- JSON self-test ---------------------------------------------------------

json_selftest_fail() {
	local name="$1" reason="$2" log="${3:-}"
	echo "LOCALE_JSON_SELFTEST case=$name status=fail reason=$reason" >&2
	if [[ -n "$log" && -f "$log" ]]; then
		sed 's/^/  /' "$log" >&2
	fi
	exit 1
}

json_selftest_inc() {
	JSON_SELFTEST_CASES=$((JSON_SELFTEST_CASES + 1))
}

json_is_valid() {
	python3 -c 'import json, sys; json.loads(sys.stdin.read())' < "$1" 2>/dev/null
}

# One valid table triple under $1/godot; the file names select each floor.
write_json_fixture_root() {
	local root="$1"
	mkdir -p "$root/godot"
	write_fixture "$root/godot/editor_i18n.gd" "$EDITOR_MIN_KEYS"
	write_fixture "$root/godot/world_i18n.gd" "$WORLD_MIN_KEYS"
	write_fixture "$root/godot/content_i18n.gd" "$CONTENT_MIN_KEYS" DISPLAY
}

expect_json_ok() {
	local name="$1" root="$2" expected="$3"
	local log="$TMP/json_$name.out" err="$TMP/json_$name.err" status=0 line
	"$SCRIPT" --root "$root" --json > "$log" 2> "$err" || status=$?
	if (( status != 0 )); then
		json_selftest_fail "$name" "expected-exit-0-got-$status" "$log"
	fi
	if [[ -s "$err" ]]; then
		json_selftest_fail "$name" "unexpected-stderr" "$err"
	fi
	if [[ "$(wc -l < "$log" | tr -d ' ')" != "1" ]]; then
		json_selftest_fail "$name" "expected-one-line" "$log"
	fi
	if ! json_is_valid "$log"; then
		json_selftest_fail "$name" "invalid-json" "$log"
	fi
	line="$(cat "$log")"
	if [[ "$line" != "$expected" ]]; then
		json_selftest_fail "$name" "unexpected-json" "$log"
	fi
	json_selftest_inc
	echo "LOCALE_JSON_SELFTEST case=$name status=ok"
}

expect_json_error() {
	local name="$1" root="$2" fragment="$3"
	local log="$TMP/json_$name.out" err="$TMP/json_$name.err" status=0 line
	"$SCRIPT" --root "$root" --json > "$log" 2> "$err" || status=$?
	if (( status != 1 )); then
		json_selftest_fail "$name" "expected-exit-1-got-$status" "$log"
	fi
	if [[ -s "$err" ]]; then
		json_selftest_fail "$name" "unexpected-stderr" "$err"
	fi
	if [[ "$(wc -l < "$log" | tr -d ' ')" != "1" ]]; then
		json_selftest_fail "$name" "expected-one-line" "$log"
	fi
	if ! json_is_valid "$log"; then
		json_selftest_fail "$name" "invalid-json" "$log"
	fi
	line="$(cat "$log")"
	if [[ "$line" != *'"status":"error"'* ]]; then
		json_selftest_fail "$name" "missing-status-error" "$log"
	fi
	if [[ "$line" != *'"code":"locale_check_failed"'* ]]; then
		json_selftest_fail "$name" "wrong-code" "$log"
	fi
	if [[ "$line" != *"$fragment"* ]]; then
		json_selftest_fail "$name" "missing-message-fragment" "$log"
	fi
	if [[ "$line" == *"$REAL_ROOT"* ]]; then
		json_selftest_fail "$name" "absolute-root-leaked" "$log"
	fi
	json_selftest_inc
	echo "LOCALE_JSON_SELFTEST case=$name status=ok"
}

expect_json_cli_error() {
	local name="$1"
	shift
	local log="$TMP/json_cli_$name.out" err="$TMP/json_cli_$name.err" status=0 line
	"$SCRIPT" "$@" > "$log" 2> "$err" || status=$?
	if (( status != 2 )); then
		json_selftest_fail "$name" "expected-exit-2-got-$status" "$log"
	fi
	if [[ ! -s "$err" ]]; then
		json_selftest_fail "$name" "expected-stderr" "$log"
	fi
	if (( $(wc -c < "$err") > 1024 )); then
		json_selftest_fail "$name" "stderr-not-bounded" "$err"
	fi
	if [[ "$(wc -l < "$log" | tr -d ' ')" != "1" ]]; then
		json_selftest_fail "$name" "expected-one-line" "$log"
	fi
	if ! json_is_valid "$log"; then
		json_selftest_fail "$name" "invalid-json" "$log"
	fi
	line="$(cat "$log")"
	if [[ "$line" != *'"status":"error"'* || "$line" != *'"code":"invalid_arguments"'* ]]; then
		json_selftest_fail "$name" "unexpected-error-object" "$log"
	fi
	if [[ "$line" == *"$REAL_ROOT"* ]]; then
		json_selftest_fail "$name" "absolute-root-leaked" "$log"
	fi
	json_selftest_inc
	echo "LOCALE_JSON_SELFTEST case=$name status=ok"
}

json_self_test() {
	local dir="$TMP/json_fixtures" base first second
	JSON_SELFTEST_CASES=0
	mkdir -p "$dir"

	base="$dir/ok"
	write_json_fixture_root "$base"
	expect_json_ok ok "$base" \
		"{\"status\":\"ok\",\"editor\":$EDITOR_MIN_KEYS,\"world\":$WORLD_MIN_KEYS,\"content\":$CONTENT_MIN_KEYS,\"missing_de\":0,\"missing_en\":0}"

	first="$("$SCRIPT" --root "$base" --json)"
	second="$("$SCRIPT" --root "$base" --json)"
	if [[ "$first" != "$second" ]]; then
		json_selftest_fail determinism "output-changed"
	fi
	json_selftest_inc
	echo "LOCALE_JSON_SELFTEST case=determinism status=ok"

	cp -R "$base" "$dir/missing_de"
	remove_key "$dir/missing_de/godot/editor_i18n.gd" de base.test.key_096 \
		> "$dir/missing_de/godot/editor_i18n.gd.new"
	mv "$dir/missing_de/godot/editor_i18n.gd.new" "$dir/missing_de/godot/editor_i18n.gd"
	expect_json_error missing_de "$dir/missing_de" "DE is missing 1 key(s)"

	cp -R "$base" "$dir/missing_en"
	awk '{ print } $0 == "\t\"de\": {" { print "\t\t\"base.test.extra\": \"Extra {0}\"," }' \
		"$base/godot/editor_i18n.gd" > "$dir/missing_en/godot/editor_i18n.gd"
	expect_json_error missing_en "$dir/missing_en" "EN is missing 1 key(s)"

	cp -R "$base" "$dir/placeholder"
	set_value "$dir/placeholder/godot/editor_i18n.gd" de base.test.key_007 "Wert 7 {1} {name}" \
		> "$dir/placeholder/godot/editor_i18n.gd.new"
	mv "$dir/placeholder/godot/editor_i18n.gd.new" "$dir/placeholder/godot/editor_i18n.gd"
	expect_json_error placeholder "$dir/placeholder" "placeholder mismatch: base.test.key_007"

	cp -R "$base" "$dir/floor"
	write_fixture "$dir/floor/godot/editor_i18n.gd" "$((EDITOR_MIN_KEYS - 1))"
	expect_json_error floor "$dir/floor" "minimum is $EDITOR_MIN_KEYS"

	cp -R "$base" "$dir/malformed"
	printf 'const TABLES := {\n\t"en": {\n\t\t"broken line\n\t},\n}\n' \
		> "$dir/malformed/godot/editor_i18n.gd"
	expect_json_error malformed "$dir/malformed" "could not parse"

	expect_json_cli_error duplicate_json --json --json
	expect_json_cli_error json_value --json=1
	expect_json_cli_error unknown_flag --json --bogus

	echo "LOCALE_JSON_SELFTEST cases=$JSON_SELFTEST_CASES status=ok"
}

# --- arguments --------------------------------------------------------------

JSON_HINT=0
for arg in "$@"; do
	case "$arg" in
		--json | --json=*) JSON_HINT=1 ;;
	esac
done

JSON=0
SELF_TEST=0
ROOT_ARG=""
ROOT_SET=0
FILE_ARG=""

while [[ $# -gt 0 ]]; do
	case "$1" in
		--json)
			if (( JSON )); then
				cli_error "duplicate argument: --json"
			fi
			JSON=1
			shift
			;;
		--json=*)
			cli_error "invalid argument: $1"
			;;
		--self-test)
			if (( SELF_TEST )); then
				cli_error "duplicate argument: --self-test"
			fi
			SELF_TEST=1
			shift
			;;
		--root)
			if (( ROOT_SET )); then
				cli_error "duplicate argument: --root"
			fi
			if [[ $# -lt 2 || "$2" == --* ]]; then
				cli_error "missing value for --root"
			fi
			ROOT_ARG="$2"
			ROOT_SET=1
			shift 2
			;;
		--root=*)
			if (( ROOT_SET )); then
				cli_error "duplicate argument: --root"
			fi
			ROOT_ARG="${1#--root=}"
			if [[ -z "$ROOT_ARG" ]]; then
				cli_error "missing value for --root"
			fi
			ROOT_SET=1
			shift
			;;
		-h | --help)
			usage
			;;
		--)
			cli_error "unknown argument: $1"
			;;
		-*)
			cli_error "unknown argument: $1"
			;;
		*)
			if [[ -n "$FILE_ARG" ]]; then
				cli_error "unexpected positional argument: $1"
			fi
			FILE_ARG="$1"
			shift
			;;
	esac
done

if (( SELF_TEST )) && (( JSON )); then
	cli_error "invalid combination: --self-test and --json"
fi
if (( SELF_TEST )) && [[ -n "$FILE_ARG" ]]; then
	cli_error "invalid combination: --self-test and FILE"
fi
if (( SELF_TEST )) && (( ROOT_SET )); then
	cli_error "invalid combination: --self-test and --root"
fi
if (( JSON )) && [[ -n "$FILE_ARG" ]]; then
	cli_error "invalid combination: --json and FILE"
fi

if (( ROOT_SET )); then
	if [[ -d "$ROOT_ARG" ]]; then
		ROOT="$(cd "$ROOT_ARG" && pwd -P)"
	else
		ROOT="$ROOT_ARG"
	fi
fi
EDITOR_FILE="$ROOT/godot/editor_i18n.gd"
WORLD_FILE="$ROOT/godot/world_i18n.gd"
CONTENT_FILE="$ROOT/godot/content_i18n.gd"

if (( SELF_TEST )); then
	self_test
	json_self_test
elif (( JSON )); then
	check_all_json
elif [[ -n "$FILE_ARG" ]]; then
	check_file "$FILE_ARG"
else
	check_all
	python3 "$ROOT/scripts/check_pseudo_locale.py"
fi
