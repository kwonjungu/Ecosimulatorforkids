# file: scenes/motion_swim.gd
extends RefCounted


func tick(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Object) or not is_instance_valid(host):
		return {"ok": false}
	if not is_finite(delta) or delta < 0.0:
		return {"ok": false}
	var world: Variant = host.get("_world")
	if not (world is Object) or not (world as Object).has_method("water_at"):
		return {"ok": false}
	var sim: Variant = host.get("_sim")
	if not (sim is Object) or not (sim as Object).has_method("get_total_minutes") or not (sim as Object).has_method("get_weather"):
		return {"ok": false}
	if not host.has_meta("animal_views"):
		return {"ok": false}
	var views: Variant = host.get_meta("animal_views")
	if not (views is Dictionary):
		return {"ok": false}
	if not host.has_meta("animal_renderer"):
		return {"ok": false}
	var renderer: Variant = host.get_meta("animal_renderer")
	if not (renderer is Object):
		return {"ok": false}
	var species_map: Variant = (renderer as Object).get("_species")
	if not (species_map is Dictionary):
		return {"ok": false}
	var minute: int = int((sim as Object).call("get_total_minutes"))
	var weather_raw: Variant = (sim as Object).call("get_weather")
	var weather: Dictionary = weather_raw if weather_raw is Dictionary else {}
	var cur: float = 0.0
	if host.has_meta("motion_swim_clock"):
		var raw_clock: Variant = host.get_meta("motion_swim_clock")
		if (raw_clock is int or raw_clock is float) and is_finite(float(raw_clock)):
			cur = maxf(0.0, float(raw_clock))
	var clock: float = cur + delta
	host.set_meta("motion_swim_clock", clock)
	var bob: float = 0.02 * sin(TAU * 1.5 * clock)
	var count: int = 0
	for key in (views as Dictionary).keys():
		var k: String = str(key)
		if str((species_map as Dictionary).get(k, "")) != "A05":
			continue
		var node: Variant = (views as Dictionary).get(k)
		if not (node is Node3D):
			continue
		var pos: Vector3 = (node as Node3D).position
		if not is_finite(pos.x) or not is_finite(pos.z):
			continue
		var w: Variant = (world as Object).call("water_at", Vector2(pos.x, pos.z), minute, weather)
		if not (w is Dictionary):
			continue
		if not (w as Dictionary).has("depth") or not (w as Dictionary).has("surface_y"):
			continue
		var depth_raw: Variant = (w as Dictionary).get("depth")
		var surface_raw: Variant = (w as Dictionary).get("surface_y")
		if not (depth_raw is int or depth_raw is float) or not (surface_raw is int or surface_raw is float):
			continue
		if not is_finite(float(depth_raw)) or not is_finite(float(surface_raw)):
			continue
		var depth: float = float(depth_raw)
		var surface: float = float(surface_raw)
		if depth <= 0.2:
			continue
		# 얕은 곳에서는 바닥 위에 둔다. 0.001은 float32 반올림이 바닥 밑으로 가지 않게 하는 여유
		(node as Node3D).position = Vector3(pos.x, clampf(surface - 0.28 + bob, surface - depth + 0.001, surface), pos.z)
		count += 1
	return {"ok": true, "count": count}
