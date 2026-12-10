## Movement-key schemes shared by the editor and the world cameras.
##
## v1 deliberately ships two schemes rather than a full per-action key
## capture UI: WASD (default) and arrow keys. The setting is stored separately from `settings.cfg`
## so a reset of audio/display settings does not silently change movement.
extends RefCounted

const PATH := "user://input_bindings.cfg"
const SCHEMES := ["wasd", "arrows"]
const DEFAULT_SCHEME := "wasd"
const SCHEME_KEYS := {
	"wasd": {"forward": KEY_W, "back": KEY_S, "left": KEY_A, "right": KEY_D},
	"arrows": {"forward": KEY_UP, "back": KEY_DOWN, "left": KEY_LEFT, "right": KEY_RIGHT},
}

static var _scheme := DEFAULT_SCHEME
static var _loaded := false


static func sanitize_scheme(raw) -> String:
	var value := str(raw).to_lower()
	return value if SCHEMES.has(value) else DEFAULT_SCHEME


## Current scheme, loading the file once on first use.
static func scheme() -> String:
	if not _loaded:
		load_bindings()
	return _scheme


static func key_for(action: String) -> int:
	var keys: Dictionary = SCHEME_KEYS[scheme()]
	return int(keys.get(action, 0))


static func set_scheme(raw) -> String:
	_scheme = sanitize_scheme(raw)
	_loaded = true
	return _scheme


static func load_bindings(path: String = PATH) -> String:
	_scheme = DEFAULT_SCHEME
	_loaded = true
	if path.is_empty() or not FileAccess.file_exists(path):
		return _scheme
	var config := ConfigFile.new()
	if config.load(path) == OK:
		_scheme = sanitize_scheme(config.get_value("input", "movement_scheme", DEFAULT_SCHEME))
	return _scheme


static func save_bindings(path: String = PATH) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var dir := path.get_base_dir()
	if not dir.is_empty():
		var dir_error := DirAccess.make_dir_recursive_absolute(dir)
		if dir_error != OK and dir_error != ERR_ALREADY_EXISTS:
			return dir_error
	var config := ConfigFile.new()
	config.set_value("input", "movement_scheme", _scheme)
	return config.save(path)


static func reset_defaults() -> String:
	_scheme = DEFAULT_SCHEME
	_loaded = true
	return _scheme
