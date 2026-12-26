#!/usr/bin/env bash
# Run one deterministic shard of the standalone UI contract smoke list.
#
# Usage:
#   scripts/run_standalone_ui_smokes.sh [SHARD SHARDS] [--json]
#   scripts/run_standalone_ui_smokes.sh --names [--json]
#   scripts/run_standalone_ui_smokes.sh --self-test
#
# Text mode is unchanged: SHARD SHARDS (default 0 1) runs that shard in
# registry order and --names prints one name per line.
#
# `--json` prints exactly one compact object on stdout:
#   --names: {"status":"ok","count":180,"names":["smoke_...", ...]}
#   run ok:  {"status":"ok","shard":0,"shards":180,"total":180,"ran":1}
#   run err: {"status":"error","shard":0,"shards":180,"name":"smoke_...","exit":7}
# `total` is the registry size and `ran` is the number of smokes this shard
# executed. In JSON run mode each smoke's verbose output goes to stderr so
# stdout stays machine-readable; the first failure stops the shard and keeps
# the smoke's exit code (timeout stays 124).
#
# A duplicate registry name is an error in every mode and exits 1; with --json
# it prints {"status":"error","code":"duplicate_smoke","name":"..."}.
#
# Strict arguments: only --json, --names, --self-test, and at most two numeric
# positionals. Duplicate flags, --json=VALUE, unknown flags, non-numeric or
# out-of-range shards, extra positionals, --names with positionals, and
# --self-test with any other argument print a bounded stderr message and exit 2.
#
# --self-test runs deterministic fixtures instead of real smokes and ends with
# `UI_REGISTRY_JSON_SELFTEST cases=<n> status=ok`.
#
# Test-only environment (used by --self-test; no effect on normal runs):
#   TOWNSMITH_UI_SMOKE_FIXTURES
#     Directory holding `smokes.list` (one smoke name per line) and stub
#     `<name>.sh` scripts; it replaces the embedded registry and the scripts/
#     lookup. Internal; not a supported user option.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
cd "$ROOT"
FIXTURE_DIR="${TOWNSMITH_UI_SMOKE_FIXTURES:-}"
SCRIPTS_DIR="./scripts"
SMOKES=(
  smoke_chat_panel
  smoke_settlement_editor
  smoke_time_vote_ui
  smoke_district_panel
  smoke_content_mismatch
  smoke_policy_editor
  smoke_policy_presets_save
  smoke_tax_sliders
  smoke_district_policy_ui
  smoke_blueprint_browser
  smoke_world_library
  smoke_road_drag
  smoke_time_controls
  smoke_time_rebind
  smoke_first_hour
  smoke_first_hour_service
  smoke_first_hour_guide_export
  smoke_building_detail
  smoke_building_ops
  smoke_building_context
  smoke_construction_visuals
  smoke_condition_visuals
  smoke_minimap
  smoke_minimap_layers
  smoke_minimap_districts
  smoke_construction_a11y
  smoke_completion_groups
  smoke_sound_cues
  smoke_milestones
  smoke_utility_lines
  smoke_citizen_detail
  smoke_repair_tool
  smoke_repair_all
  smoke_condition_effects
  smoke_stalled_sites
  smoke_stalled_chip_group
  smoke_stalled_sites_export
  smoke_building_move
  smoke_one_way_roads
  smoke_weather_sim
  smoke_waste
  smoke_fire_service
  smoke_health
  smoke_police
  smoke_data_table
  smoke_night_lights
  smoke_tourism
  smoke_upgrade
  smoke_terraform
  smoke_events_panel
  smoke_events_summary
  smoke_pedestrian_ui
  smoke_road_tier
  smoke_upgrade_visuals
  smoke_achievements
  smoke_event_markers
  smoke_bus_markers
  smoke_build_catalog
  smoke_locate_building
  smoke_research_ui
  smoke_zone_growth
  smoke_zone_grow
  smoke_zone_auto_grow
  smoke_advisor_actions
  smoke_land_value_overlay
  smoke_rtl_world_hud
  smoke_rtl_panels
  smoke_radius_preview
  smoke_road_access
  smoke_debt_panel
  smoke_season_panel
  smoke_dashboard_index
  smoke_happiness_breakdown
  smoke_placement_stats
  smoke_placement_stats_export
  smoke_service_staffing
  smoke_age_transition
  smoke_age_roadmap
  smoke_construction_queue
  smoke_one_way_recalc
  smoke_pack_dates
  smoke_photo_gallery
  smoke_rtl_editor
  smoke_rtl_editors
  smoke_crime_settlements
  smoke_notification_filter
  smoke_notification_focus
  smoke_land_value_heatmap
  smoke_land_value_inspector
  smoke_editor_recent_materials
  smoke_rtl_settlement_screen
  smoke_rtl_chat_panel
  smoke_minimap_transit
  smoke_weather_wet_surface
  smoke_bus_line_editor
  smoke_controls_filter
  smoke_editor_recent_persist
  smoke_road_width
  smoke_pedestrian_undo
  smoke_keybind_import_picker
  smoke_notification_unread
  smoke_rtl_mod_manager
  smoke_local_content_mismatch
  smoke_rtl_benchmark_screens
  smoke_overlay_palette
  smoke_overlay_palette_export
  smoke_achievements_filter
  smoke_locate_sort
  smoke_notification_search
  smoke_data_table_filter
  smoke_research_search
  smoke_events_kind_filter
  smoke_photo_gallery_sort
  smoke_settings_search
  smoke_catalog_sort
  smoke_night_lights_expanded
  smoke_bus_line_delete
  smoke_land_value_sort
  smoke_minimap_color_mode
  smoke_minimap_legend
  smoke_minimap_oneway_arrows
  smoke_rtl_mp_panels
  smoke_controls_copy_export
  smoke_controls_help_export
  smoke_notifications_export
  smoke_bug_bundle_export
  smoke_construction_queue_sort
  smoke_service_staffing_filter
  smoke_research_status_filter
  smoke_production_panel_filter
  smoke_budget_export
  smoke_locate_district_filter
  smoke_profile_rename
  smoke_settings_export_import
  smoke_loan_borrow
  smoke_bus_line_duplicate
  smoke_weather_wind_row
  smoke_district_budget_export
  smoke_events_summary_export
  smoke_land_value_export
  smoke_research_export
  smoke_construction_queue_export
  smoke_photo_delete_all
  smoke_minimap_construction
  smoke_minimap_events
  smoke_production_export
  smoke_production_recipe
  smoke_service_staffing_export
  smoke_locate_export
  smoke_achievements_sort
  smoke_events_export
  smoke_maintenance_export
  smoke_budget_sort
  smoke_happiness_export
  smoke_zone_mix_export
  smoke_editor_help_filter
  smoke_zone_growth_export
  smoke_minimap_zoom
  smoke_season_export
  smoke_blueprint_copy_details
  smoke_age_roadmap_export
  smoke_photo_copy_path
  smoke_achievements_export
  smoke_loans_export
  smoke_demand_export
  smoke_demand_sort
  smoke_advisor_export
  smoke_build_catalog_export
  smoke_citizen_detail_export
  smoke_building_detail_export
  smoke_minimap_export
  smoke_mod_manager_filter
  smoke_editor_library_copy_hash
  smoke_blueprint_export
  smoke_chat_copy
  smoke_chat_panel_export
  smoke_server_status_copy
  smoke_server_status_export
  smoke_dashboard_index_export
  smoke_time_vote_copy
  smoke_bus_line_export
  smoke_district_panel_export
  smoke_policy_export
  smoke_photo_metadata_export
  smoke_photo_mode_export
  smoke_save_slots_export
  smoke_save_pack_badge
  smoke_settings_export
  smoke_language_packs_export
  smoke_resource_packs_export
  smoke_resource_packs_sort
  smoke_campaign_objectives_export
  smoke_objective_card_export
  smoke_notification_sort
  smoke_research_sort
  smoke_data_table_sort
  smoke_events_sort
  smoke_events_summary_sort
  smoke_mod_detail_export
  smoke_mod_selection_export
  smoke_time_vote_export
  smoke_loans_sort
  smoke_maintenance_sort
  smoke_season_sort
  smoke_settlement_screen_export
  smoke_photo_thumb_cache
  smoke_blueprint_deps
  smoke_settlement_editor_export
  smoke_age_roadmap_sort
  smoke_toast_export
  smoke_happiness_sort
  smoke_bus_lines_export
  smoke_bus_lines_sort
  smoke_advisor_history_export
  smoke_advisor_history_sort
  smoke_camera_presets_export
  smoke_district_policy_export
  smoke_keybind_profiles_export
  smoke_keybind_conflicts_export
  smoke_keybind_conflicts_sort
  smoke_minimap_legend_export
  smoke_color_mode_export
  smoke_light_mode
  smoke_editor_theme
  smoke_ui_theme
  smoke_pack_theme
  smoke_focus_audit
  smoke_hud_light
  smoke_layout_200
  smoke_reduced_motion_audit
  smoke_theme_matrix
  smoke_content_read_only_freeze
  smoke_input_isolation
  smoke_content_definitions
  smoke_live_pack_catalog
  smoke_live_pack_selection
  smoke_world_live_pack
  smoke_content_browser
)

# --- shared helpers --------------------------------------------------------

# Collapse a diagnostic to one bounded line.
bounded() {
	local text="$1" max="${2:-240}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	if (( ${#text} > max )); then
		text="${text:0:max-3}..."
	fi
	printf '%s' "$text"
}

# Strict CLI failure: bounded stderr diagnostic, exit 2.
cli_error() {
	printf '%s: %s\n' "$(basename "$0")" "$(bounded "$1")" >&2
	exit 2
}

# Quote a registry name as a JSON string. Names are identifiers by contract;
# the escapes cover a fixture that is less well behaved.
json_quote() {
	local text="$1"
	text="${text//\\/\\\\}"
	text="${text//\"/\\\"}"
	text="${text//$'\n'/\\n}"
	text="${text//$'\r'/\\r}"
	text="${text//$'\t'/\\t}"
	printf '"%s"' "$text"
}

# --- arguments -------------------------------------------------------------

JSON=0
NAMES=0
SELF_TEST=0
POSITIONALS=()

for arg in "$@"; do
	case "$arg" in
		--json)
			if (( JSON )); then cli_error "duplicate argument: --json"; fi
			JSON=1
			;;
		--names)
			if (( NAMES )); then cli_error "duplicate argument: --names"; fi
			NAMES=1
			;;
		--self-test)
			if (( SELF_TEST )); then cli_error "duplicate argument: --self-test"; fi
			SELF_TEST=1
			;;
		--json=* | --names=* | --self-test=*)
			cli_error "invalid argument: $arg"
			;;
		-*)
			cli_error "unknown argument: $arg"
			;;
		*)
			POSITIONALS+=("$arg")
			;;
	esac
done

if (( ${#POSITIONALS[@]} > 2 )); then
	cli_error "too many positional arguments: ${POSITIONALS[*]}"
fi

if (( SELF_TEST )); then
	if (( JSON || NAMES )) || (( ${#POSITIONALS[@]} > 0 )); then
		cli_error "invalid combination: --self-test cannot be combined with other arguments"
	fi
else
	if (( NAMES )) && (( ${#POSITIONALS[@]} > 0 )); then
		cli_error "invalid combination: --names does not take SHARD SHARDS"
	fi

	SHARD="${POSITIONALS[0]:-0}"
	SHARDS="${POSITIONALS[1]:-1}"
	if [[ ! "$SHARD" =~ ^[0-9]+$ || ! "$SHARDS" =~ ^[0-9]+$ ]]; then
		cli_error "invalid shard arguments: SHARD=$(bounded "$SHARD") SHARDS=$(bounded "$SHARDS") (require 0 <= SHARD < SHARDS)"
	fi
	# Normalize leading zeros so the range check is decimal, not octal.
	SHARD=$((10#$SHARD))
	SHARDS=$((10#$SHARDS))
	if (( SHARDS < 1 || SHARD >= SHARDS )); then
		cli_error "invalid shard arguments: SHARD=$SHARD SHARDS=$SHARDS (require 0 <= SHARD < SHARDS)"
	fi
fi

# --- registry --------------------------------------------------------------

if [[ -n "$FIXTURE_DIR" ]]; then
	[[ -f "$FIXTURE_DIR/smokes.list" ]] || cli_error "fixture list not found: $FIXTURE_DIR/smokes.list"
	mapfile -t SMOKES <"$FIXTURE_DIR/smokes.list"
	SCRIPTS_DIR="$FIXTURE_DIR"
fi

DUPLICATE_NAME=""
find_duplicate() {
	local name
	declare -A seen=()
	for name in "${SMOKES[@]}"; do
		if [[ -n "${seen[$name]:-}" ]]; then
			DUPLICATE_NAME="$name"
			return 0
		fi
		seen["$name"]=1
	done
	return 1
}

# --- names -----------------------------------------------------------------

emit_names_json() {
	local name sep=""
	printf '{"status":"ok","count":%d,"names":[' "${#SMOKES[@]}"
	for name in "${SMOKES[@]}"; do
		printf '%s%s' "$sep" "$(json_quote "$name")"
		sep=","
	done
	printf ']}\n'
}

# --- run -------------------------------------------------------------------

run_shard_json() {
	local shard="$1" shards="$2"
	local index smoke rc ran=0 total="${#SMOKES[@]}"
	for index in "${!SMOKES[@]}"; do
		if (( index % shards != shard )); then continue; fi
		smoke="${SMOKES[$index]}"
		printf '== %s (shard %s/%s) ==\n' "$smoke" "$shard" "$shards" >&2
		rc=0
		if [[ "$smoke" == "smoke_settlement_editor" ]]; then
			timeout --kill-after=15s 600s bash "$SCRIPTS_DIR/$smoke.sh" --smoke >&2 || rc=$?
		else
			timeout --kill-after=15s 600s bash "$SCRIPTS_DIR/$smoke.sh" >&2 || rc=$?
		fi
		if (( rc != 0 )); then
			printf '{"status":"error","shard":%d,"shards":%d,"name":%s,"exit":%d}\n' \
				"$shard" "$shards" "$(json_quote "$smoke")" "$rc"
			return "$rc"
		fi
		ran=$((ran + 1))
	done
	printf '{"status":"ok","shard":%d,"shards":%d,"total":%d,"ran":%d}\n' \
		"$shard" "$shards" "$total" "$ran"
}

run_shard_text() {
	local shard="$1" shards="$2"
	local index smoke
	for index in "${!SMOKES[@]}"; do
		if (( index % shards != shard )); then continue; fi
		smoke="${SMOKES[$index]}"
		echo "== $smoke (shard $shard/$shards) =="
		if [[ "$smoke" == "smoke_settlement_editor" ]]; then
			timeout --kill-after=15s 600s bash "$SCRIPTS_DIR/$smoke.sh" --smoke
		else
			timeout --kill-after=15s 600s bash "$SCRIPTS_DIR/$smoke.sh"
		fi
	done
}

# --- self-test -------------------------------------------------------------

# Deterministic fixture cases; no real smoke runs and nothing is written
# outside the temporary directory. TOWNSMITH_UI_SMOKE_FIXTURES is the
# documented test-only override exercised here.
self_test() {
	SELFTEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-ui-registry-selftest.XXXXXX")"
	local tmp="$SELFTEST_TMP"
	trap 'rm -rf "$SELFTEST_TMP"' EXIT

	local cases=0 OUT="" ERR="" RC=0

	fail() {
		printf 'UI_REGISTRY_JSON_SELFTEST case=%s status=fail reason=%s\n' "$1" "$2" >&2
		if [[ -n "${3:-}" ]]; then printf '%s\n' "$3" >&2; fi
		exit 1
	}
	pass() {
		cases=$((cases + 1))
		printf 'UI_REGISTRY_JSON_SELFTEST case=%s status=ok\n' "$1"
	}
	expect_rc() {
		[[ "$RC" -eq "$2" ]] || fail "$1" "expected-exit-$2-got-$RC" "$OUT$ERR"
	}
	expect_out() {
		[[ "$OUT" == "$2" ]] || fail "$1" "unexpected-stdout" "expected: $2"$'\n'"actual: $OUT"
	}
	run_fixture() {
		local dir="$1"
		shift
		OUT=""
		ERR=""
		RC=0
		OUT="$(TOWNSMITH_UI_SMOKE_FIXTURES="$dir" bash "$SELF" "$@" 2>"$tmp/err")" || RC=$?
		ERR="$(cat "$tmp/err")"
	}
	write_stub() {
		local path="$1" code="$2"
		cat >"$path" <<EOF
#!/usr/bin/env bash
echo "stub \$(basename "\$0" .sh) code=$code"
exit $code
EOF
	}

	local ok_dir="$tmp/ok" fail_dir="$tmp/fail" missing_dir="$tmp/missing" dup_dir="$tmp/duplicate"
	mkdir -p "$ok_dir" "$fail_dir" "$missing_dir" "$dup_dir"

	printf 'smoke_pass_a\nsmoke_pass_b\n' >"$ok_dir/smokes.list"
	write_stub "$ok_dir/smoke_pass_a.sh" 0
	write_stub "$ok_dir/smoke_pass_b.sh" 0

	printf 'smoke_pass_a\nsmoke_fail_b\n' >"$fail_dir/smokes.list"
	write_stub "$fail_dir/smoke_pass_a.sh" 0
	write_stub "$fail_dir/smoke_fail_b.sh" 7

	printf 'smoke_missing\n' >"$missing_dir/smokes.list"

	printf 'smoke_dup\nsmoke_dup\n' >"$dup_dir/smokes.list"
	write_stub "$dup_dir/smoke_dup.sh" 0

	run_fixture "$ok_dir" --names
	expect_rc names_text 0
	expect_out names_text $'smoke_pass_a\nsmoke_pass_b'
	[[ -z "$ERR" ]] || fail names_text expected-empty-stderr "$ERR"
	pass names_text

	run_fixture "$ok_dir" --names --json
	expect_rc names_json 0
	expect_out names_json '{"status":"ok","count":2,"names":["smoke_pass_a","smoke_pass_b"]}'
	[[ -z "$ERR" ]] || fail names_json expected-empty-stderr "$ERR"
	pass names_json

	run_fixture "$dup_dir" --names --json
	expect_rc duplicate_json 1
	expect_out duplicate_json '{"status":"error","code":"duplicate_smoke","name":"smoke_dup"}'
	pass duplicate_json

	run_fixture "$dup_dir" --names
	expect_rc duplicate_text 1
	[[ -z "$OUT" ]] || fail duplicate_text expected-empty-stdout "$OUT"
	[[ "$ERR" == *"duplicate smoke name: smoke_dup"* ]] ||
		fail duplicate_text missing-stderr-message "$ERR"
	pass duplicate_text

	run_fixture "$ok_dir" 0 1 --json
	expect_rc run_pass_json 0
	expect_out run_pass_json '{"status":"ok","shard":0,"shards":1,"total":2,"ran":2}'
	[[ "$ERR" == *"stub smoke_pass_a code=0"* ]] ||
		fail run_pass_json missing-smoke-output-on-stderr "$ERR"
	pass run_pass_json

	run_fixture "$ok_dir" 0 1
	expect_rc run_pass_text 0
	[[ "$OUT" == *"== smoke_pass_a (shard 0/1) =="* ]] ||
		fail run_pass_text missing-header "$OUT"
	[[ "$OUT" == *"stub smoke_pass_a code=0"* ]] ||
		fail run_pass_text missing-smoke-output "$OUT"
	pass run_pass_text

	run_fixture "$ok_dir" 1 2 --json
	expect_rc run_shard_json 0
	expect_out run_shard_json '{"status":"ok","shard":1,"shards":2,"total":2,"ran":1}'
	[[ "$ERR" == *"smoke_pass_b"* && "$ERR" != *"smoke_pass_a"* ]] ||
		fail run_shard_json wrong-shard-selection "$ERR"
	pass run_shard_json

	run_fixture "$fail_dir" 0 1 --json
	expect_rc run_fail_json 7
	expect_out run_fail_json '{"status":"error","shard":0,"shards":1,"name":"smoke_fail_b","exit":7}'
	pass run_fail_json

	run_fixture "$missing_dir" 0 1 --json
	expect_rc run_missing_json 127
	expect_out run_missing_json '{"status":"error","shard":0,"shards":1,"name":"smoke_missing","exit":127}'
	pass run_missing_json

	strict() {
		local name="$1"
		shift
		run_fixture "$ok_dir" "$@"
		expect_rc "$name" 2
		[[ -z "$OUT" ]] || fail "$name" expected-empty-stdout "$OUT"
		[[ -n "$ERR" ]] || fail "$name" expected-stderr ""
		(( ${#ERR} <= 1024 )) || fail "$name" stderr-not-bounded "$ERR"
		pass "$name"
	}
	strict cli_duplicate_json --json --json
	strict json_value --json=1
	strict unknown_flag --bogus
	strict bad_shard --json 0 0
	strict non_numeric --json x 1
	strict extra_positional --json 0 1 2
	strict names_positional --names 0
	strict selftest_combo --self-test --json

	printf 'UI_REGISTRY_JSON_SELFTEST cases=%s status=ok\n' "$cases"
}

# --- dispatch --------------------------------------------------------------

if (( SELF_TEST )); then
	self_test
	exit 0
fi

if find_duplicate; then
	if (( JSON )); then
		printf '{"status":"error","code":"duplicate_smoke","name":%s}\n' "$(json_quote "$DUPLICATE_NAME")"
	else
		printf 'duplicate smoke name: %s\n' "$DUPLICATE_NAME" >&2
	fi
	exit 1
fi

if (( NAMES )); then
	if (( JSON )); then
		emit_names_json
	else
		printf '%s\n' "${SMOKES[@]}"
	fi
	exit 0
fi

if (( JSON )); then
	run_shard_json "$SHARD" "$SHARDS"
else
	run_shard_text "$SHARD" "$SHARDS"
fi
