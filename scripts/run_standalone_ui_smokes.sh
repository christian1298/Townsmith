#!/usr/bin/env bash
# Run one deterministic shard of the standalone UI contract smoke list.
#
# Usage: scripts/run_standalone_ui_smokes.sh SHARD SHARDS
# Prints the smoke list with --names for drift checks.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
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
  smoke_radius_preview
  smoke_road_access
  smoke_debt_panel
  smoke_season_panel
  smoke_dashboard_index
  smoke_happiness_breakdown
  smoke_placement_stats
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
  smoke_notifications_export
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
  smoke_advisor_export
  smoke_build_catalog_export
  smoke_citizen_detail_export
  smoke_building_detail_export
  smoke_minimap_export
  smoke_mod_manager_filter
  smoke_editor_library_copy_hash
  smoke_blueprint_export
  smoke_chat_copy
  smoke_server_status_copy
  smoke_dashboard_index_export
  smoke_time_vote_copy
)
if [[ "${1:-}" == "--names" ]]; then
  printf '%s\n' "${SMOKES[@]}"
  exit 0
fi
SHARD="${1:-0}"
SHARDS="${2:-1}"
if [[ ! "$SHARD" =~ ^[0-9]+$ || ! "$SHARDS" =~ ^[0-9]+$ || "$SHARDS" -lt 1 || "$SHARD" -ge "$SHARDS" ]]; then
  echo "Usage: $0 SHARD SHARDS (0 <= SHARD < SHARDS)" >&2
  exit 2
fi
for index in "${!SMOKES[@]}"; do
  if (( index % SHARDS != SHARD )); then continue; fi
  smoke="${SMOKES[$index]}"
  echo "== $smoke (shard $SHARD/$SHARDS) =="
  if [[ "$smoke" == "smoke_settlement_editor" ]]; then
    timeout --kill-after=15s 600s bash "./scripts/$smoke.sh" --smoke
  else
    timeout --kill-after=15s 600s bash "./scripts/$smoke.sh"
  fi
done
