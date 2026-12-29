# file: ui/settings_io.gd
extends RefCounted

const SettingsState := preload("res://ui/settings_state.gd")
const SaveFile := preload("res://core/save_file.gd")
const PATH := "user://settings.cfg"

static func save(state: Variant) -> Dictionary:
	var source: Variant = state
	if state is Object and (state as Object).has_method("get_state"):
		source = (state as Object).call("get_state")
	var clean: Dictionary = SettingsState.sanitize(source)
	var written: Dictionary = SaveFile.write_text(PATH, var_to_str(clean))
	if not bool(written.get("ok", false)):
		return {"ok": false, "code": String(written.get("code", "NO_WRITE"))}
	return {"ok": true, "path": PATH}

static func load_state() -> RefCounted:
	var state: RefCounted = SettingsState.new()
	var read: Dictionary = SaveFile.read_text(PATH)
	if not bool(read.get("ok", false)):
		return state
	var text: String = String(read.get("text", ""))
	if text.is_empty() or not text.begins_with("{"):
		return state
	var parsed: Variant = str_to_var(text)
	if not (parsed is Dictionary):
		return state
	state.apply(parsed)
	return state
