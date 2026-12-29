# file: scenes/motion_frog.gd
extends RefCounted

var _prev_xz: Dictionary = {}
var _hop_clock: Dictionary = {}


func tick(animal_views: Dictionary, species_by_key: Dictionary, world: Variant, minute: int, weather: Dictionary, delta: float) -> Dictionary:
	if animal_views.is_empty() or species_by_key.is_empty():
		return {"ok": false}
	if world == null or not (world is Object):
		return {"ok": false}
	if not is_instance_valid(world as Object):
		return {"ok": false}
	if not (world as Object).has_method("height_at"):
		return {"ok": false}
	if not is_finite(delta) or delta < 0.0:
		return {"ok": false}
	var adjusted_keys: Dictionary = {}
	var adjusted: int = 0
	var hopping: int = 0
	for key_v in animal_views.keys():
		var key: String = str(key_v)
		if str(species_by_key.get(key, "")) != "A07":
			continue
		var node_v: Variant = animal_views[key_v]
		if not (node_v is Node3D):
			continue
		var node: Node3D = node_v as Node3D
		if not is_instance_valid(node):
			continue
		var xz := Vector2(node.position.x, node.position.z)
		if not is_finite(xz.x) or not is_finite(xz.y):
			continue
		var base: float = _base_y(world, xz, minute, weather)
		if not is_finite(base):
			continue
		var moved: bool = false
		if _prev_xz.has(key):
			var prev_v: Variant = _prev_xz[key]
			if prev_v is Vector2:
				var prev: Vector2 = prev_v
				if prev.distance_to(xz) > 0.001:
					moved = true
		var hop: float = 0.0
		if moved:
			var clock: float = float(_hop_clock.get(key, 0.0)) + delta
			_hop_clock[key] = clock
			var phase: float = fmod(clock * 3.0, 1.0)
			hop = 0.12 * 4.0 * phase * (1.0 - phase)
			hopping += 1
		else:
			_hop_clock[key] = 0.0
		node.position = Vector3(node.position.x, base + hop, node.position.z)
		_prev_xz[key] = xz
		adjusted_keys[key] = true
		adjusted += 1
	var stale_prev: Array = []
	for old_key_v in _prev_xz.keys():
		if not adjusted_keys.has(str(old_key_v)):
			stale_prev.append(old_key_v)
	for stale_v in stale_prev:
		_prev_xz.erase(stale_v)
		_hop_clock.erase(stale_v)
	var stale_clock: Array = []
	for old_clock_key_v in _hop_clock.keys():
		if not adjusted_keys.has(str(old_clock_key_v)):
			stale_clock.append(old_clock_key_v)
	for stale_clock_v in stale_clock:
		_hop_clock.erase(stale_clock_v)
	return {"ok": true, "adjusted": adjusted, "hopping": hopping}


func _base_y(world: Variant, xz: Vector2, minute: int, weather: Dictionary) -> float:
	var ground_v: Variant = world.height_at(xz)
	if not (ground_v is float or ground_v is int):
		return NAN
	var ground: float = float(ground_v)
	if not is_finite(ground):
		return NAN
	var base: float = ground
	if world.has_method("water_at"):
		var water_v: Variant = world.water_at(xz, minute, weather)
		if water_v is Dictionary:
			var water: Dictionary = water_v as Dictionary
			var depth_v: Variant = water.get("depth", 0.0)
			var surface_v: Variant = water.get("surface_y", null)
			if (depth_v is float or depth_v is int) and float(depth_v) > 0.0 and (surface_v is float or surface_v is int) and is_finite(float(surface_v)):
				base = float(surface_v)
	return base
