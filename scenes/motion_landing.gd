# file: scenes/motion_landing.gd
extends RefCounted


func _meta_float(host: Object, key: String, fallback: float) -> float:
	if not host.has_meta(key):
		return fallback
	var v: Variant = host.get_meta(key)
	if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
		return fallback
	var f: float = float(v)
	if not is_finite(f):
		return fallback
	return f


func _meta_int(host: Object, key: String, fallback: int) -> int:
	if not host.has_meta(key):
		return fallback
	var v: Variant = host.get_meta(key)
	if typeof(v) != TYPE_INT and typeof(v) != TYPE_FLOAT:
		return fallback
	return int(v)


func _particles_of(host: Object) -> Variant:
	if not host.has_meta("air_particles"):
		return null
	var p: Variant = host.get_meta("air_particles")
	if not (p is Object):
		return null
	if not is_instance_valid(p):
		return null
	return p


func _vector3_finite(v: Vector3) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)


## 불러온 뒤: 내려앉던 몸을 제 높이로 돌리고 먼지를 거둔다
func reset(host: Variant) -> void:
	if not (host is Object):
		return
	var h: Object = host
	var player: Variant = h.get("_player")
	var rig: Variant = (player as Node).get_node_or_null("PlayerVisual/PlayerRig") if player is Node else null
	if rig is Node3D and _meta_float(h, "landing_elapsed", -1.0) >= 0.0:
		(rig as Node3D).position.y = _meta_float(h, "landing_baseline_y", (rig as Node3D).position.y)
	var dust: int = _meta_int(h, "landing_dust_handle", -1)
	var particles: Variant = _particles_of(h)
	if dust >= 1 and particles != null and (particles as Object).has_method("release"):
		(particles as Object).call("release", dust)
	for key: String in ["landing_prev_vy", "landing_elapsed", "landing_depth", "landing_baseline_y", "landing_dust_handle"]:
		if h.has_meta(key):
			h.remove_meta(key)


func tick(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Object) or not is_instance_valid(host):
		return {"ok": false}
	if not is_finite(delta) or delta <= 0.0:
		return {"ok": false}
	var h: Object = host
	var player: Variant = h.get("_player")
	if not (player is CharacterBody3D) or not is_instance_valid(player):
		return {"ok": false}
	var p: CharacterBody3D = player
	var visual: Node = p.get_node_or_null("PlayerVisual")
	if visual == null or not (visual is Node):
		return {"ok": false}
	var rig: Variant = visual.get_node_or_null("PlayerRig")
	if not (rig is Node3D) or not is_instance_valid(rig):
		return {"ok": false}
	var rig3: Node3D = rig
	var cur_vy: float = float(p.velocity.y)
	if not is_finite(cur_vy):
		return {"ok": false}

	var prev_vy: float = _meta_float(h, "landing_prev_vy", 0.0)
	var elapsed: float = _meta_float(h, "landing_elapsed", -1.0)
	var depth_now: float = _meta_float(h, "landing_depth", 0.0)
	var baseline: float = _meta_float(h, "landing_baseline_y", rig3.position.y)
	var on_floor: bool = p.is_on_floor()
	var particles: Variant = _particles_of(h)

	var offset: float = 0.0
	var depth_out: float = 0.0
	var landed: bool = false

	if p.get("swimming") == true:  # 헤엄 높이는 player_rig 것. 남은 눌림과 먼지를 버리고 덮지 않는다
		if elapsed >= 0.0:
			var dust: int = _meta_int(h, "landing_dust_handle", -1)
			if dust >= 1 and particles != null and (particles as Object).has_method("release"):
				(particles as Object).call("release", dust)
			h.set_meta("landing_dust_handle", -1)
			h.set_meta("landing_elapsed", -1.0)
			h.set_meta("landing_depth", 0.0)
		cur_vy = 0.0
	elif elapsed >= 0.0:
		elapsed += delta
		if elapsed >= 0.3:
			rig3.position.y = baseline
			h.set_meta("landing_elapsed", -1.0)
			h.set_meta("landing_depth", 0.0)
			var handle: int = _meta_int(h, "landing_dust_handle", -1)
			if handle >= 1 and particles != null and (particles as Object).has_method("release"):
				(particles as Object).call("release", handle)
			h.set_meta("landing_dust_handle", -1)
			offset = 0.0
			depth_out = 0.0
			landed = false
		else:
			h.set_meta("landing_elapsed", elapsed)
			offset = depth_now * (1.0 - elapsed / 0.3)
			rig3.position.y = baseline - offset
			depth_out = depth_now
			landed = false
	else:
		if prev_vy < -3.0 and on_floor:
			var depth: float = minf((absf(prev_vy) - 3.0) * 0.04, 0.12)
			baseline = rig3.position.y
			offset = depth
			rig3.position.y = baseline - depth
			h.set_meta("landing_elapsed", 0.0)
			h.set_meta("landing_depth", depth)
			h.set_meta("landing_baseline_y", baseline)
			var handle_out: int = -1
			if particles != null and (particles as Object).has_method("spawn") and _vector3_finite(p.global_position):
				var raw: Variant = (particles as Object).call(
					"spawn", "footstep", p.global_position, clampf(depth / 0.12, 0.0, 1.0)
				)
				var got: int = int(raw) if (typeof(raw) == TYPE_INT or typeof(raw) == TYPE_FLOAT) else -1
				if got >= 1:
					handle_out = got
			h.set_meta("landing_dust_handle", handle_out)
			depth_out = depth
			landed = true
		else:
			offset = 0.0
			depth_out = 0.0
			landed = false

	h.set_meta("landing_prev_vy", cur_vy)
	return {"ok": true, "offset": offset, "depth": depth_out, "landed": landed}
