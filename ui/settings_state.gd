# file: ui/settings_state.gd
extends RefCounted

const ACTIONS: Array[String] = ["forward", "back", "left", "right", "sprint", "gather", "map", "inventory", "crafting", "journal", "inspect", "save", "load"]
const DEFAULT_BINDINGS := {
	"forward": KEY_W, "back": KEY_S, "left": KEY_A, "right": KEY_D, "sprint": KEY_SHIFT,
	"gather": KEY_E, "map": KEY_TAB, "inventory": KEY_I, "crafting": KEY_C, "journal": KEY_J,
	"inspect": KEY_F, "save": KEY_F5, "load": KEY_F9,
}
const GRAPHICS_TIERS: Array[String] = ["LOW", "MEDIUM", "HIGH"]

var _state: Dictionary = {}

static func sanitize(data: Variant) -> Dictionary:
	var src: Dictionary = {}
	if typeof(data) == TYPE_DICTIONARY:
		src = data
	var out: Dictionary = {}
	out["bindings"] = _sanitize_bindings(src.get("bindings", null))
	out["gamepad_enabled"] = _sanitize_bool(src.get("gamepad_enabled", null), true)
	out["gamepad_deadzone"] = _sanitize_float(src.get("gamepad_deadzone", null), 0.25, 0.05, 0.5)
	out["mouse_sensitivity"] = _sanitize_float(src.get("mouse_sensitivity", null), 0.0028, 0.0005, 0.01)
	out["master_volume"] = _sanitize_float(src.get("master_volume", null), 1.0, 0.0, 1.0)
	out["ambience_volume"] = _sanitize_float(src.get("ambience_volume", null), 1.0, 0.0, 1.0)
	out["effects_volume"] = _sanitize_float(src.get("effects_volume", null), 1.0, 0.0, 1.0)
	out["screen_shake"] = _sanitize_bool(src.get("screen_shake", null), true)
	out["motion_blur"] = _sanitize_bool(src.get("motion_blur", null), true)
	out["graphics_tier"] = _sanitize_tier(src.get("graphics_tier", null))
	return out

static func _sanitize_bool(value: Variant, fallback: bool) -> bool:
	if typeof(value) == TYPE_BOOL:
		return value
	return fallback

static func _sanitize_float(value: Variant, fallback: float, lo: float, hi: float) -> float:
	if typeof(value) == TYPE_INT:
		var f: float = float(value)
		return clampf(f, lo, hi)
	if typeof(value) == TYPE_FLOAT:
		var fv: float = value
		if not is_finite(fv):
			return fallback
		return clampf(fv, lo, hi)
	return fallback

static func _sanitize_tier(value: Variant) -> String:
	if typeof(value) == TYPE_STRING:
		for tier: String in GRAPHICS_TIERS:
			if value == tier:
				return tier
	return "HIGH"

static func _sanitize_bindings(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		return DEFAULT_BINDINGS.duplicate()
	var src: Dictionary = value
	# 지도가 생기기 전 저장: 소지품이 옛 기본 키(Tab) 그대로면 새 기본 키(I)로 옮기고 Tab은 지도에 준다. 바꿔 둔 키는 그대로
	if not src.has("map") and typeof(src.get("inventory")) == TYPE_INT and int(src.get("inventory")) == KEY_TAB:
		src = src.duplicate()
		src.erase("inventory")
	var used: Dictionary = {}
	var out: Dictionary = {}
	for action: String in ACTIONS:
		var v: Variant = src.get(action, null)
		if typeof(v) == TYPE_INT and v > 0 and not used.has(v):
			out[action] = v
			used[v] = true
		else:
			out[action] = 0
	for action: String in ACTIONS:
		if out[action] <= 0:
			var base: int = DEFAULT_BINDINGS[action]
			if not used.has(base):
				out[action] = base
				used[base] = true
			else:
				for other: String in ACTIONS:
					var cand: int = DEFAULT_BINDINGS[other]
					if not used.has(cand):
						out[action] = cand
						used[cand] = true
						break
	return out

static func _sanitize_one(key: String, value: Variant) -> Variant:
	match key:
		"bindings":
			return _sanitize_bindings(value)
		"gamepad_enabled":
			return _sanitize_bool(value, true)
		"gamepad_deadzone":
			return _sanitize_float(value, 0.25, 0.05, 0.5)
		"mouse_sensitivity":
			return _sanitize_float(value, 0.0028, 0.0005, 0.01)
		"master_volume":
			return _sanitize_float(value, 1.0, 0.0, 1.0)
		"ambience_volume":
			return _sanitize_float(value, 1.0, 0.0, 1.0)
		"effects_volume":
			return _sanitize_float(value, 1.0, 0.0, 1.0)
		"screen_shake":
			return _sanitize_bool(value, true)
		"motion_blur":
			return _sanitize_bool(value, true)
		"graphics_tier":
			return _sanitize_tier(value)
	return null

func _init() -> void:
	_state = sanitize(null)

func get_state() -> Dictionary:
	return _state.duplicate(true)

func apply(data: Variant) -> Dictionary:
	_state = sanitize(data)
	return get_state()

func set_value(key: String, value: Variant) -> Dictionary:
	if not _state.has(key):
		return {"ok": false, "code": "UNKNOWN_KEY"}
	var fixed: Variant = _sanitize_one(key, value)
	_state[key] = fixed
	var ret_value: Variant = fixed.duplicate(true) if typeof(fixed) == TYPE_DICTIONARY else fixed
	return {"ok": true, "key": key, "value": ret_value}

func rebind(action: String, key_code: int) -> Dictionary:
	if not ACTIONS.has(action):
		return {"ok": false, "code": "UNKNOWN_ACTION"}
	if key_code <= 0:
		return {"ok": false, "code": "BAD_KEY"}
	var bindings: Dictionary = _state["bindings"]
	var previous: int = bindings[action]
	var swapped: String = ""
	for other: String in ACTIONS:
		if other != action and bindings[other] == key_code:
			bindings[other] = previous
			swapped = other
			break
	bindings[action] = key_code
	_state["bindings"] = bindings
	return {"ok": true, "action": action, "key": key_code, "swapped": swapped}

func apply_to_sound(sound: RefCounted) -> Dictionary:
	if sound == null or not sound.has_method("set_volumes"):
		return {"ok": false}
	sound.call("set_volumes", _state["master_volume"], _state["ambience_volume"], _state["effects_volume"])
	return {"ok": true}
