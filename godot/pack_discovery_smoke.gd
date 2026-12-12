extends Node

## Startup discovery contract for community language packs (docs/16 §11).
##
## `scripts/smoke_pack_discovery.sh` sets `XDG_DATA_HOME` to a fresh directory
## and writes `user://languages/fr.json` before this process starts, so `_ready`
## is the first frame that can observe the default pack directory. Nothing here
## calls `set_language_pack_dir()` before the startup assertions: the point is
## that a pack installed before launch is already active without a directory
## change. The contract then proves that explicit reloads replace rather than
## append (no duplicate code) and that removing the file falls back to EN.
##
## Prints:
##   PACK_DISCOVERY status=ok startup=1 idempotent=1 fallback=1 removed=1

const WorldI18n = preload("res://world_i18n.gd")

const PACK_PATH := "user://languages/fr.json"
const PACK_CODE := "fr"
const PACK_KEY := "base.ui.menu.title"
const PACK_VALUE := "Villeforge"
const ENGLISH_VALUE := "Townsmith"

var _failures: PackedStringArray = []


func _ready() -> void:
	if not OS.get_cmdline_user_args().has("--pack-discovery-smoke"):
		return
	var flags := {"startup": 0, "idempotent": 0, "fallback": 0, "removed": 0}
	var i18n = WorldI18n.new()

	# The shell writes the fixture before boot. A missing file is a harness
	# error, not a discovery result, so name it explicitly.
	if not FileAccess.file_exists(PACK_PATH):
		_fail("fixture_missing")
	elif WorldI18n.pack_count() != 1:
		_fail("startup_pack_count=%d" % WorldI18n.pack_count())
	elif not WorldI18n.available_locales().has(PACK_CODE):
		_fail("startup_locale")
	elif i18n.set_locale(PACK_CODE) != PACK_CODE:
		_fail("startup_set_locale=%s" % i18n.locale())
	elif i18n.t(PACK_KEY) != PACK_VALUE:
		_fail("startup_value=%s" % i18n.t(PACK_KEY))
	else:
		flags["startup"] = 1

	# A reload replaces the table wholesale; two reloads must leave one code.
	var before := WorldI18n.pack_count()
	WorldI18n.reload_language_packs()
	WorldI18n.reload_language_packs()
	if WorldI18n.pack_count() != before:
		_fail("idempotent_count=%d/%d" % [WorldI18n.pack_count(), before])
	elif WorldI18n.available_locales().count(PACK_CODE) != 1:
		_fail("idempotent_duplicate=%d" % WorldI18n.available_locales().count(PACK_CODE))
	elif i18n.t(PACK_KEY) != PACK_VALUE:
		_fail("idempotent_value=%s" % i18n.t(PACK_KEY))
	else:
		flags["idempotent"] = 1

	# Removing the file and rescanning drops the pack: its keys disappear from
	# the table and the same code now resolves to the built-in English locale.
	var global_path := ProjectSettings.globalize_path(PACK_PATH)
	if FileAccess.file_exists(PACK_PATH) and DirAccess.remove_absolute(global_path) != OK:
		_fail("remove_failed")
	WorldI18n.reload_language_packs()
	if WorldI18n.pack_count() != 0:
		_fail("removed_pack_count=%d" % WorldI18n.pack_count())
	elif WorldI18n.available_locales().has(PACK_CODE):
		_fail("removed_locale")
	else:
		flags["removed"] = 1
	if i18n.set_locale(PACK_CODE) != "en":
		_fail("fallback_locale=%s" % i18n.locale())
	elif i18n.t(PACK_KEY) != ENGLISH_VALUE:
		_fail("fallback_value=%s" % i18n.t(PACK_KEY))
	elif i18n.t("base.ui.missing.from.removed.pack") != "!base.ui.missing.from.removed.pack!":
		_fail("fallback_marker")
	else:
		flags["fallback"] = 1

	if _failures.is_empty():
		print(
			"PACK_DISCOVERY status=ok startup=%d idempotent=%d fallback=%d removed=%d"
			% [flags["startup"], flags["idempotent"], flags["fallback"], flags["removed"]]
		)
		get_tree().quit(0)
	else:
		var problem := ",".join(_failures)
		push_error("Pack discovery smoke failed: %s" % problem)
		print("PACK_DISCOVERY status=error problem=%s" % problem)
		get_tree().quit(1)


func _fail(reason: String) -> void:
	_failures.append(reason)
