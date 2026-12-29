# file: play/idle_hint_clock.gd
extends RefCounted

const IDLE_SPEED_MPS: float = 0.3
const MAX_HINT_SECONDS: float = 600.0
const KEY_META: String = "idle_hint_key"


func tick(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Object):
		return {"ok": false}
	if not is_instance_valid(host):
		return {"ok": false}
	if not is_finite(delta) or delta <= 0.0:
		return {"ok": false}
	var h: Object = host as Object
	var player_value: Variant = h.get("_player")
	var player: CharacterBody3D = player_value as CharacterBody3D
	if player == null:
		return {"ok": false}
	if not h.has_meta("case"):
		return {"ok": false}
	var case_value: Variant = h.get_meta("case")
	if case_value == null or not (case_value is Object) or not is_instance_valid(case_value as Object):
		return {"ok": false}
	var case_obj: Object = case_value as Object
	if not case_obj.has_method("get_state"):
		return {"ok": false}
	var state_value: Variant = case_obj.call("get_state")
	if not (state_value is Dictionary):
		return {"ok": false}
	var state: Dictionary = state_value as Dictionary
	var count: int = int(state.get("count", 0))
	var name: String = str(state.get("name", ""))
	var solved: bool = bool(state.get("solved", false))
	if solved or count < 1:
		return {"ok": false}
	var has_prev: bool = false
	var prev_count: int = 0
	var prev_name: String = ""
	if h.has_meta(KEY_META):
		var prev_value: Variant = h.get_meta(KEY_META)
		if prev_value is Array and (prev_value as Array).size() == 2:
			prev_count = int((prev_value as Array)[0])
			prev_name = str((prev_value as Array)[1])
			has_prev = true
	var changed: bool = has_prev and (count != prev_count or name != prev_name)
	h.set_meta(KEY_META, [count, name])
	var cur: float = 0.0
	if h.has_meta("hint_walk_seconds"):
		var raw: Variant = h.get_meta("hint_walk_seconds")
		if typeof(raw) == TYPE_FLOAT or typeof(raw) == TYPE_INT:
			cur = float(raw)
	if not is_finite(cur) or cur < 0.0:
		cur = 0.0
	if changed:
		cur = 0.0
	else:
		var speed: float = Vector2(player.velocity.x, player.velocity.z).length()
		if is_finite(speed) and speed < IDLE_SPEED_MPS:
			cur += delta
	cur = clampf(cur, 0.0, MAX_HINT_SECONDS)
	h.set_meta("hint_walk_seconds", cur)
	return {"ok": true, "seconds": cur}
