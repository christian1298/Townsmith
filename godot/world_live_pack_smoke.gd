extends RefCounted

## Headless world-scene contract for the Wave 104 D-045 live-pack opt-in
## (`--live-pack-dir <abs> --live-pack-id <id>`) and live placement pricing.
##
## Boots the real `world_placement.tscn` with a temporary live pack, then:
##   - verifies the bridge-loaded identity and localized HUD status;
##   - checks the armed ghost/info/preview and placement-preview cost use the
##     live-derived price + `pricing_source=live`, not the authored cost;
##   - clears the live pack and verifies authored pricing returns with no stale
##     live price/tag, then reloads the pack;
##   - switches to a pack missing a counted material and verifies the full
##     bridge refusal message surfaces, the ghost/placement card is cleared,
##     `_place_at_target()` refuses, and no store/treasury mutates;
##   - places the acceptance house through the real `_place_at_target()` path
##     and checks the derived total, first installment, construction site, and
##     treasury debit;
##   - builds a one-voxel package with a lower authored cost and verifies the
##     live derivation overrides it in info/preview/placement/treasury;
##   - checks EN/DE strings, read-only surfaces around pack changes, and prints
##     a deterministic checksum for the two-run comparison in the shell smoke.
##
## Prints exactly:
##   WORLD_LIVE_PACK_SMOKE status=ok checks=<n> loaded=1 identity=1 ghost=1 ui=1 charge=1 forged=1 unpriced=1 cleared=1 revert=1 i18n=1 readonly=1 checksum=<16 hex>

const DERIVED_COST := 64224.0
const AUTHORED_COST := 38028.8
const DERIVED_INSTALLMENT := 1926.72
const AUTHORED_INSTALLMENT := 1140.86
const FORGED_AUTHORED_COST := 0.4
const FORGED_LIVE_COST := 1.0
const FORGED_INSTALLMENT := 0.03
const STARTING_TREASURY := 100000.0
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0

var _checks := 0
var _failed: Array[String] = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failed.append(label)
	return condition


func _near(left: float, right: float, tolerance := 0.01) -> bool:
	return absf(left - right) <= tolerance


func _balance(core) -> float:
	var economy: Dictionary = core.economy_state()
	if bool(economy.get("open", false)):
		return float(economy.get("balance", 0.0))
	return STARTING_TREASURY


func _construction_site(world, placement_id: int) -> Dictionary:
	return world._construction_site_for(placement_id)


func run(world) -> void:
	var mods_dir := str(world._arg_value("--live-pack-dir"))
	if mods_dir == "":
		_check(false, "mods_dir")
	if not _check(not world.live_pack_info.is_empty(), "loaded.identity"):
		_finish(world)
		return

	world.i18n.set_locale("en")
	world._update_hud()

	# --- loaded identity + live ghost/info/UI -----------------------------
	_check(str(world.live_pack_info.get("pack_id", "")) == "live:pricing", "loaded.pack_id")
	_check(str(world.live_pack_info.get("pack_version", "")) == "0.1.0", "loaded.version")
	_check(int(world.live_pack_info.get("definitions", 0)) == 5, "loaded.definitions")
	_check(str(world.live_pack_info.get("checksum", "")).begins_with("blake3:"), "loaded.checksum")
	var live_hud: String = str(world.live_pack_hud_line())
	_check(live_hud.contains("live:pricing") and live_hud.contains("0.1.0"), "identity.hud")
	_check(world.status_label.text.contains(live_hud), "identity.hud_visible")

	_check(world.blueprint_info != null and bool(world.blueprint_info.get("ok", false)), "ghost.info_ok")
	_check(_near(float(world.blueprint_info.get("material_cost", -1.0)), DERIVED_COST), "ghost.info_cost")
	_check(str(world.blueprint_info.get("pricing_source", "")) == "live", "ghost.info_source")
	_check(world.ghost.visible and world.blueprint_mesh != null, "ghost.visible")
	_check(world.preview_valid, "ghost.preview_valid:" + str(world.preview_error))
	_check(_near(float(world.preview_validation.get("material_cost", -1.0)), DERIVED_COST), "ghost.valid_cost")
	_check(str(world.preview_validation.get("pricing_source", "")) == "live", "ghost.valid_source")
	_check(world.placement_stats != null and world.placement_stats.visible, "ui.stats_visible")
	var live_cost_text := str(world.placement_stats.row_value("cost"))
	_check(live_cost_text.contains("64,224 total"), "ui.live_total:" + live_cost_text)
	_check(live_cost_text.contains("1,926.72 first payment"), "ui.live_installment:" + live_cost_text)
	_check(live_cost_text.contains("Live pack price"), "ui.live_tag:" + live_cost_text)
	_check(not live_cost_text.contains("38,028"), "ui.live_not_authored")

	# --- clear/revert to authored pricing ---------------------------------
	var state_before_clear := _state_signature(world)
	var cleared: Dictionary = world.clear_live_pack()
	_check(bool(cleared.get("ok", false)) and world.live_pack_info.is_empty(), "cleared.identity")
	_check(_state_signature(world) == state_before_clear, "cleared.readonly_state")
	world._update_hud()
	_check(world.blueprint_info != null and bool(world.blueprint_info.get("ok", false)), "cleared.info_ok")
	_check(_near(float(world.blueprint_info.get("material_cost", -1.0)), AUTHORED_COST), "cleared.authored_cost")
	_check(str(world.blueprint_info.get("pricing_source", "")) == "authored", "cleared.authored_source")
	_check(_near(float(world.preview_validation.get("material_cost", -1.0)), AUTHORED_COST), "cleared.preview_cost")
	_check(str(world.preview_validation.get("pricing_source", "")) == "authored", "cleared.preview_source")
	_check(world.status_label.text.find("Live pack:") < 0, "cleared.hud_cleared")
	var authored_cost_text := str(world.placement_stats.row_value("cost"))
	_check(authored_cost_text.contains("38,029 total"), "cleared.ui_total:" + authored_cost_text)
	_check(authored_cost_text.contains("1,140.86 first payment"), "cleared.ui_installment:" + authored_cost_text)
	_check(not authored_cost_text.contains("Live pack price"), "cleared.ui_no_live_tag")

	# Reload the live pack: derived pricing returns, no stale authored row.
	var reloaded: Dictionary = world.load_live_pack(mods_dir, "live:pricing")
	_check(bool(reloaded.get("ok", false)), "revert.load_ok")
	_check(str(world.live_pack_info.get("pack_id", "")) == "live:pricing", "revert.identity")
	_check(_near(float(world.blueprint_info.get("material_cost", -1.0)), DERIVED_COST), "revert.live_cost")
	_check(str(world.blueprint_info.get("pricing_source", "")) == "live", "revert.live_source")
	_check(str(world.placement_stats.row_value("cost")).contains("Live pack price"), "revert.ui_tag")
	_check(world.preview_valid, "revert.preview_valid")

	# --- unpriced material refusal surfaces and blocks placement ----------
	var state_before_refusal := _state_signature(world)
	var switched: Dictionary = world.load_live_pack(mods_dir, "live:short")
	_check(bool(switched.get("ok", false)), "unpriced.switch_ok")
	_check(str(world.live_pack_info.get("pack_id", "")) == "live:short", "unpriced.identity")
	_check(world.blueprint_info.is_empty(), "unpriced.info_cleared")
	_check(world.blueprint_mesh == null and not world.ghost.visible, "unpriced.ghost_hidden")
	_check(not world.preview_valid and world.preview_error == "blueprint_package_invalid", "unpriced.preview_code")
	_check(world.preview_error_message.contains("cannot be priced"), "unpriced.message")
	_check(world.preview_error_message.contains("unpriced material:5"), "unpriced.material_id")
	_check(world.modal_label != null and world.modal_label.visible, "unpriced.modal_visible")
	_check(world.modal_label.text.contains("cannot be priced"), "unpriced.modal_message")
	_check(not world.placement_stats.visible, "unpriced.stats_hidden")
	var refused_info: Dictionary = world.core.world_blueprint_info(world.blueprint_path)
	_check(not bool(refused_info.get("ok", true)) and str(refused_info.get("error_code", "")) == "blueprint_package_invalid", "unpriced.bridge_info")
	_check(world._place_at_target() == false, "unpriced.place_blocked")
	_check(_state_signature(world) == state_before_refusal, "unpriced.readonly_state")
	_check(world.modal_label.text.contains("cannot be priced"), "unpriced.block_modal_message")

	# Restore full live pack and the armed ghost.
	var restored: Dictionary = world.load_live_pack(mods_dir, "live:pricing")
	_check(bool(restored.get("ok", false)), "unpriced.restore_ok")
	_check(world.preview_valid and world.ghost.visible, "unpriced.restore_ghost")
	_check(_near(float(world.blueprint_info.get("material_cost", -1.0)), DERIVED_COST), "unpriced.restore_cost")
	_check(str(world.placement_stats.row_value("cost")).contains("Live pack price"), "unpriced.restore_ui")

	# --- placement charges derived live cost through the real UI path -----
	world.target_x = FIXTURE_X
	world.target_z = FIXTURE_Z
	world.rotation_deg = 0
	world._refresh_preview(true)
	_check(world.preview_valid, "charge.preview_valid")
	var balance_before := _balance(world.core)
	var spent_before := float(world.core.economy_state().get("construction_spent", 0.0))
	var count_before: int = world.core.world_placement_count()
	_check(world._place_at_target(), "charge.place_ok")
	_check(world.core.world_placement_count() == count_before + 1, "charge.count")
	var placed: Dictionary = world._latest_placement()
	var placed_id := int(placed.get("id", -1))
	_check(_near(float(placed.get("material_cost", -1.0)), DERIVED_COST), "charge.placement_cost")
	var site := _construction_site(world, placed_id)
	_check(_near(float(site.get("cost_total", -1.0)), DERIVED_COST), "charge.site_total")
	_check(_near(float(site.get("cost_paid", -1.0)), DERIVED_INSTALLMENT), "charge.site_paid")
	_check(_near(balance_before - _balance(world.core), DERIVED_INSTALLMENT), "charge.treasury")
	_check(_near(float(world.core.economy_state().get("construction_spent", 0.0)) - spent_before, DERIVED_INSTALLMENT), "charge.spent")

	# --- forged low authored cost is ignored while live -------------------
	var forged_path: String = world.blueprint_path.get_base_dir().path_join("forged_low.tsbp")
	var editor_ok: bool = world.core.create_editor_volume(0, 0, 0) \
		and world.core.editor_clear() \
		and world.core.editor_set_voxel(10, 0, 10, 1)
	_check(editor_ok, "forged.editor")
	var saved: Dictionary = world.core.editor_save_blueprint(
		forged_path, "local:forged_low", "Forged Low"
	)
	_check(bool(saved.get("ok", false)), "forged.saved")
	_check(_near(float(saved.get("material_cost", -1.0)), FORGED_AUTHORED_COST, 0.001), "forged.authored_low")
	world.blueprint_path = forged_path
	world.blueprint_info_cache.clear()
	world._placement_stats_key = ""
	world._ensure_blueprint()
	world._update_hud()
	_check(bool(world.blueprint_info.get("ok", false)), "forged.info_ok")
	_check(_near(float(world.blueprint_info.get("material_cost", -1.0)), FORGED_LIVE_COST), "forged.info_cost")
	_check(str(world.blueprint_info.get("pricing_source", "")) == "live", "forged.info_source")
	var forged_cost_text := str(world.placement_stats.row_value("cost"))
	_check(forged_cost_text.contains("1 total"), "forged.ui_total:" + forged_cost_text)
	_check(forged_cost_text.contains("0.03 first payment"), "forged.ui_installment:" + forged_cost_text)
	_check(forged_cost_text.contains("Live pack price"), "forged.ui_tag")
	var targets: Array = world._stamp_targets(1)
	_check(targets.size() >= 1, "forged.target")
	if targets.size() >= 1:
		var target: Vector2 = targets[0]
		world.target_x = target.x
		world.target_z = target.y
		world.rotation_deg = 0
		world._refresh_preview(true)
		_check(world.preview_valid, "forged.preview_valid:" + str(world.preview_error))
		_check(_near(float(world.preview_validation.get("material_cost", -1.0)), FORGED_LIVE_COST), "forged.preview_cost")
		_check(str(world.preview_validation.get("pricing_source", "")) == "live", "forged.preview_source")
		var forged_count: int = world.core.world_placement_count()
		var forged_balance := _balance(world.core)
		_check(world._place_at_target(), "forged.place_ok")
		_check(world.core.world_placement_count() == forged_count + 1, "forged.place_count")
		var forged_placed: Dictionary = world._latest_placement()
		var forged_id := int(forged_placed.get("id", -1))
		_check(_near(float(forged_placed.get("material_cost", -1.0)), FORGED_LIVE_COST), "forged.placement_cost")
		var forged_site := _construction_site(world, forged_id)
		_check(_near(float(forged_site.get("cost_total", -1.0)), FORGED_LIVE_COST), "forged.site_total")
		_check(_near(float(forged_site.get("cost_paid", -1.0)), FORGED_INSTALLMENT), "forged.site_paid")
		_check(_near(forged_balance - _balance(world.core), FORGED_INSTALLMENT), "forged.treasury")
		_check(not _near(forged_balance - _balance(world.core), 0.01), "forged.not_authored_charge")

	# --- EN/DE localization of live identity and price tag ----------------
	world.i18n.set_locale("de")
	world._update_hud()
	var de_hud: String = str(world.live_pack_hud_line())
	_check(de_hud.contains("Live-Paket:") and de_hud.contains("live:pricing"), "i18n.de_identity")
	_check(world.status_label.text.contains(de_hud), "i18n.de_hud_visible")
	_check(str(world.placement_stats.row_value("cost")).contains("Live-Paketpreis"), "i18n.de_price_tag")
	_check(not world.status_label.text.contains("!base.ui."), "i18n.de_no_raw")
	world.i18n.set_locale("en")
	world._update_hud()
	_check(world.live_pack_hud_line().contains("Live pack:"), "i18n.en_identity")
	_check(not world.status_label.text.contains("!base.ui."), "i18n.en_no_raw")

	_finish(world)


func _state_signature(world) -> String:
	return "%s|%s|%s|%.2f" % [
		str(world.core.world_placement_checksum()),
		str(world.core.construction_checksum()),
		str(world.core.economy_checksum()),
		_balance(world.core),
	]


func _deterministic_digest(world) -> String:
	# Path-independent state fingerprint: placement/construction checksums include
	# the temporary absolute blueprint_path, which changes between temp fixtures.
	var parts: Array[String] = []
	var placements: Dictionary = world.core.world_placements()
	parts.append("count=%d" % int(placements.get("count", -1)))
	for placement in placements.get("placements", []):
		parts.append("p:%d:%s:%.2f" % [
			int(placement.get("id", -1)),
			str(placement.get("blueprint_id", "")),
			float(placement.get("material_cost", 0.0)),
		])
	var sites: Dictionary = world.core.construction_sites()
	for site in sites.get("sites", []):
		parts.append("s:%d:%.2f:%.2f:%d" % [
			int(site.get("id", -1)),
			float(site.get("cost_total", 0.0)),
			float(site.get("cost_paid", 0.0)),
			int(site.get("materials_required", 0)),
		])
	var economy: Dictionary = world.core.economy_state()
	parts.append("bal=%.2f" % _balance(world.core))
	parts.append("spent=%.2f" % float(economy.get("construction_spent", 0.0)))
	return "|".join(parts).sha256_text().substr(0, 16)


func _finish(world) -> void:
	if _failed.is_empty():
		var digest := _deterministic_digest(world)
		print("WORLD_LIVE_PACK_SMOKE status=ok checks=%d loaded=1 identity=1 ghost=1 ui=1 charge=1 forged=1 unpriced=1 cleared=1 revert=1 i18n=1 readonly=1 checksum=%s" % [
			_checks, digest,
		])
		world.get_tree().quit(0)
		return
	var summary := ",".join(_failed.slice(0, 4))
	print("WORLD_LIVE_PACK_SMOKE status=error checks=%d failed=%s" % [_checks, summary])
	world.get_tree().quit(1)
