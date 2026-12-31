# file: ui/settings_host.gd
extends RefCounted

const SettingsState := preload("res://ui/settings_state.gd")
const SaveFile := preload("res://core/save_file.gd")
const SLOT := "settings"
const SettingsIo := preload("res://ui/settings_io.gd")

var state: RefCounted = null

func _init() -> void:
	state = SettingsState.new()

func get_state() -> Dictionary:
	if state == null:
		return {}
	var result: Variant = state.get_state()
	if result is Dictionary:
		return result
	return {}

func load_saved(sound: RefCounted = null) -> Dictionary:
	var fresh: RefCounted = SettingsState.new()
	var loaded: bool = false
	var read_result: Variant = SaveFile.read(SLOT)
	if read_result is Dictionary:
		var read_dict: Dictionary = read_result
		var saved: Variant = read_dict.get("state", null)
		if bool(read_dict.get("ok", false)) and saved is Dictionary:
			fresh.apply(saved)
			loaded = true
	if not loaded:  # 예전 settings.cfg 만 있는 저장도 읽는다. 없거나 깨졌으면 기본값이다
		fresh = SettingsIo.load_state()
	state = fresh
	var sound_ok: bool = false
	if sound != null:
		var sound_result: Variant = state.apply_to_sound(sound)
		if sound_result is Dictionary and bool((sound_result as Dictionary).get("ok", false)):
			sound_ok = true
	return {"ok": true, "loaded": loaded, "sound": sound_ok, "state": state.get_state()}

func apply_sound(sound: RefCounted) -> Dictionary:
	if state == null:
		return {"ok": false}
	var result: Variant = state.apply_to_sound(sound)
	if result is Dictionary:
		return result
	return {"ok": false}

func save_state() -> Dictionary:
	if state == null:
		return {"ok": false, "code": "NO_STATE"}
	var result: Variant = SaveFile.write(SLOT, state.get_state())
	if result is Dictionary and bool((result as Dictionary).get("ok", false)):
		return {"ok": true, "slot": "settings"}
	var code: String = "NO_WRITE"
	if result is Dictionary:
		code = str((result as Dictionary).get("code", "NO_WRITE"))
	return {"ok": false, "code": code}

func set_value(key: String, value: Variant, sound: RefCounted = null) -> Dictionary:
	if state == null:
		return {"ok": false, "code": "NO_STATE"}
	var before: Dictionary = state.get_state()
	var result: Variant = state.set_value(key, value)
	if not (result is Dictionary):
		return {"ok": false}
	var result_dict: Dictionary = result
	if not bool(result_dict.get("ok", false)):
		return result_dict
	var new_value: Variant = result_dict.get("value", null)
	var changed: bool = false
	if not before.has(key):
		changed = true
	else:
		var old_value: Variant = before.get(key, null)
		if new_value != old_value:
			changed = true
	if changed:
		state.apply_to_sound(sound)
		save_state()
	return {"ok": true, "key": key, "value": new_value, "changed": changed}

func mouse_sensitivity() -> float:
	if state == null:
		return 0.0028
	var snapshot: Dictionary = state.get_state()
	var value: Variant = snapshot.get("mouse_sensitivity", 0.0028)
	if typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT:
		return float(value)
	return 0.0028

func shake_strength() -> float:
	if state == null:
		return 1.0
	var snapshot: Dictionary = state.get_state()
	var value: Variant = snapshot.get("screen_shake", true)
	return 1.0 if bool(value) else 0.0
