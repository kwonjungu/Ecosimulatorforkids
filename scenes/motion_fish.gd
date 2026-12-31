extends RefCounted
const JUMP_TIME_SEC := 0.6
const MIN_INTERVAL_SEC := 4.5
const MAX_INTERVAL_SEC := 9.5
const MIN_DIST_M := 6.0
const MAX_DIST_M := 30.0
const MIN_DEPTH_M := 0.6
const PEAK_M := 0.38
const TRAVEL_M := 1.1
var _world: Variant = null
var _root: Node3D = null
var _fish: MeshInstance3D = null
var _ripple_mesh: ArrayMesh = null
var _drop_mesh: ArrayMesh = null
var _drop_material: StandardMaterial3D = null
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _verts: PackedVector3Array = PackedVector3Array()
var _normals: PackedVector3Array = PackedVector3Array()
var _timer: float = 0.0
var _elapsed: float = 0.0
var _jump_count: int = 0
var _jump_t: float = -1.0
var _jump_from: Vector3 = Vector3.ZERO
var _jump_dir: Vector2 = Vector2.RIGHT
var _ripples: Array = []
var _drops: Array = []
func setup(parent: Node3D, world: Variant, seed_value: int = 2026) -> Dictionary:
	if parent == null or world == null or not (world is Object):
		return {"ok": false}
	var w: Object = world as Object
	if w == null or not w.has_method("biome_at") or not w.has_method("water_at"):
		return {"ok": false}
	clear()
	_world = world
	_rng.seed = seed_value
	_root = Node3D.new()
	_root.name = "MotionFishRoot"; parent.add_child(_root)
	_fish = MeshInstance3D.new()
	_fish.name = "MotionFish"
	_fish.mesh = _make_fish_mesh()
	var fm: StandardMaterial3D = StandardMaterial3D.new()
	fm.albedo_color = Color(0.38, 0.55, 0.60)
	fm.cull_mode = BaseMaterial3D.CULL_DISABLED
	_fish.material_override = fm
	_fish.visible = false; _root.add_child(_fish)
	_ripple_mesh = _make_ripple_mesh()
	_drop_mesh = _make_drop_mesh()
	_drop_material = StandardMaterial3D.new()
	_drop_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_drop_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_drop_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_drop_material.albedo_color = Color(0.80, 0.92, 1.0, 0.85)
	_timer = _rng.randf_range(MIN_INTERVAL_SEC, MAX_INTERVAL_SEC)
	_jump_t = -1.0; _elapsed = 0.0; _jump_count = 0
	return {"ok": true}
func tick(delta: float, player_xz: Vector2, minute: int, weather: Dictionary) -> Dictionary:
	if _root == null or _fish == null or _world == null:
		return {"ok": false}
	if not is_finite(player_xz.x) or not is_finite(player_xz.y):
		return {"ok": false}
	var dt: float = delta
	if not is_finite(dt) or dt < 0.0:
		dt = 0.0
	dt = minf(dt, 0.25)
	var events: Array = []
	var started: int = 0
	_elapsed += dt
	_update_splash(dt)
	if _jump_t >= 0.0:
		var landed: Dictionary = _update_jump(dt)
		if not landed.is_empty():
			events.append(landed)
	_timer -= dt
	if _timer <= 0.0 and _jump_t < 0.0:
		var ev: Dictionary = _try_jump(player_xz, minute, weather)
		if ev.is_empty():
			_timer = 1.0
		else:
			events.append(ev)
			started = 1
			_timer = _rng.randf_range(MIN_INTERVAL_SEC, MAX_INTERVAL_SEC)
	return {"ok": true, "elapsed": _elapsed, "jump_count": _jump_count, "jumps_started": started, "active": _jump_t >= 0.0, "fish_position": _fish.position, "events": events, "ripple_count": _ripples.size(), "droplet_count": _drops.size()}
func clear() -> void:
	if _root != null and is_instance_valid(_root):
		_root.free()
	_root = null; _fish = null; _world = null
	_ripples.clear(); _drops.clear()
	_jump_t = -1.0; _jump_count = 0; _elapsed = 0.0; _timer = 0.0
func _try_jump(player_xz: Vector2, minute: int, weather: Dictionary) -> Dictionary:
	for _try in range(12):
		var angle: float = _rng.randf_range(0.0, TAU)
		var dist: float = _rng.randf_range(MIN_DIST_M, MAX_DIST_M)
		var xz: Vector2 = player_xz + Vector2(cos(angle), sin(angle)) * dist
		var biome: String = str(_world.biome_at(xz))
		if biome != "FRESHWATER" and biome != "ESTUARY":
			continue
		var water_v: Variant = _world.water_at(xz, minute, weather)
		if not (water_v is Dictionary):
			continue
		var water: Dictionary = water_v as Dictionary
		var depth: float = float(water.get("depth", 0.0))
		var surface_y: float = float(water.get("surface_y", 0.0))
		if not is_finite(depth) or not is_finite(surface_y) or depth <= MIN_DEPTH_M:
			continue
		var heading: float = _rng.randf_range(0.0, TAU)
		_jump_dir = Vector2(cos(heading), sin(heading))
		_jump_from = Vector3(xz.x, surface_y, xz.y)
		_jump_t = 0.0
		_jump_count += 1
		_place_fish(0.0)
		_spawn_splash(_jump_from, 0.45, 6)
		return {"kind": "jump", "position": _jump_from, "surface_y": surface_y}
	return {}
func _update_jump(dt: float) -> Dictionary:
	_jump_t += dt
	var u: float = clampf(_jump_t / JUMP_TIME_SEC, 0.0, 1.0)
	if u >= 1.0:
		_place_fish(1.0)
		var entry: Vector3 = _fish.position
		_fish.visible = false
		_jump_t = -1.0
		_spawn_splash(entry, 0.65, 8)
		return {"kind": "splash", "position": entry, "surface_y": entry.y}
	_place_fish(u)
	return {}
func _place_fish(u: float) -> void:
	_fish.position = Vector3(_jump_from.x + _jump_dir.x * TRAVEL_M * u, _jump_from.y + 4.0 * PEAK_M * u * (1.0 - u), _jump_from.z + _jump_dir.y * TRAVEL_M * u)
	var pitch: float = clampf(atan2(4.0 * PEAK_M * (1.0 - 2.0 * u) / JUMP_TIME_SEC, TRAVEL_M / JUMP_TIME_SEC), -1.0, 1.0)
	var yaw: float = atan2(-_jump_dir.y, _jump_dir.x)
	_fish.basis = Basis(Vector3.UP, yaw) * Basis(Vector3(0.0, 0.0, 1.0), pitch)
	_fish.visible = true
func _spawn_splash(at: Vector3, end_radius: float, drop_count: int) -> void:
	if _root == null:
		return
	var host: Node = _root.get_parent()
	if host != null and host.has_meta("water_fx"):  # 주인공 물보라와 같은 부드러운 고리
		(host.get_meta("water_fx") as Object).call("ring_at", at, 0.1, end_radius, 0.9, 0.9)
	else:
		_spawn_flat_ripple(at, end_radius)
	_spawn_drops(at, drop_count)
func _spawn_flat_ripple(at: Vector3, end_radius: float) -> void:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = "MotionRipple"
	mi.mesh = _ripple_mesh
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_color = Color(0.66, 0.78, 0.86, 0.26)
	mi.material_override = m
	mi.position = Vector3(at.x, at.y + 0.02, at.z)
	mi.scale = Vector3(0.12, 1.0, 0.12)
	_root.add_child(mi)
	_ripples.append({"node": mi, "age": 0.0, "life": 0.9, "end_r": end_radius})
func _spawn_drops(at: Vector3, drop_count: int) -> void:
	for _i in range(drop_count):
		var dn: MeshInstance3D = MeshInstance3D.new()
		dn.name = "MotionDrop"
		dn.mesh = _drop_mesh
		dn.material_override = _drop_material
		var s: float = _rng.randf_range(0.025, 0.045)
		dn.scale = Vector3(s, s, s)
		dn.position = Vector3(at.x, at.y + 0.03, at.z)
		_root.add_child(dn)
		var ang: float = _rng.randf_range(0.0, TAU)
		var spd: float = _rng.randf_range(0.3, 0.9)
		var vel: Vector3 = Vector3(cos(ang) * spd, _rng.randf_range(1.1, 2.0), sin(ang) * spd)
		_drops.append({"node": dn, "vel": vel, "age": 0.0, "life": 0.5, "surface_y": at.y})
func _update_splash(dt: float) -> void:
	for i in range(_ripples.size() - 1, -1, -1):
		var r: Dictionary = _ripples[i] as Dictionary
		var node: MeshInstance3D = r.get("node", null) as MeshInstance3D
		if node == null or not is_instance_valid(node):
			_ripples.remove_at(i)
			continue
		var age: float = float(r.get("age", 0.0)) + dt
		r["age"] = age
		var life: float = float(r.get("life", 0.9))
		var u: float = clampf(age / life, 0.0, 1.0)
		var rad: float = lerpf(0.12, float(r.get("end_r", 0.6)), u)
		node.scale = Vector3(rad, 1.0, rad)
		var mat: StandardMaterial3D = node.material_override as StandardMaterial3D
		if mat != null:
			mat.albedo_color = Color(0.66, 0.78, 0.86, 0.26 * (1.0 - u))
		if age >= life:
			node.free()
			_ripples.remove_at(i)
	for i in range(_drops.size() - 1, -1, -1):
		var d: Dictionary = _drops[i] as Dictionary
		var dn: MeshInstance3D = d.get("node", null) as MeshInstance3D
		if dn == null or not is_instance_valid(dn):
			_drops.remove_at(i)
			continue
		var dage: float = float(d.get("age", 0.0)) + dt
		d["age"] = dage
		var vel: Vector3 = d.get("vel", Vector3.ZERO) as Vector3
		vel.y -= 9.8 * dt
		d["vel"] = vel
		dn.position = dn.position + vel * dt
		if dage >= float(d.get("life", 0.5)) or dn.position.y < float(d.get("surface_y", 0.0)):
			dn.free()
			_drops.remove_at(i)
func _tri(a: Vector3, b: Vector3, c: Vector3) -> void:
	var n: Vector3 = (b - a).cross(c - a)
	if n.length() < 0.0000001:
		return
	n = n.normalized()
	for v: Vector3 in [a, b, c]:
		_verts.append(v); _normals.append(n)
func _finish_mesh() -> ArrayMesh:
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = _verts; arr[Mesh.ARRAY_NORMAL] = _normals
	_verts = PackedVector3Array(); _normals = PackedVector3Array()
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh
func _ring(s: Vector3) -> Array:
	return [Vector3(s.x, s.y, 0.0), Vector3(s.x, 0.0, s.z), Vector3(s.x, -s.y, 0.0), Vector3(s.x, 0.0, -s.z)]
func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	_tri(a, b, c)
	_tri(a, c, d)
func _make_fish_mesh() -> ArrayMesh:
	_verts = PackedVector3Array(); _normals = PackedVector3Array()
	var stations: Array = [Vector3(0.125, 0.0, 0.0), Vector3(0.07, 0.030, 0.010), Vector3(0.0, 0.045, 0.016), Vector3(-0.06, 0.030, 0.011), Vector3(-0.10, 0.012, 0.005), Vector3(-0.125, 0.0, 0.0)]
	for i in range(stations.size() - 1):
		var r0: Array = _ring(stations[i] as Vector3)
		var r1: Array = _ring(stations[i + 1] as Vector3)
		for k in range(4):
			_quad(r0[k], r0[(k + 1) % 4], r1[(k + 1) % 4], r1[k])
	_tri(Vector3(-0.10, 0.012, 0.0), Vector3(-0.125, 0.048, 0.0), Vector3(-0.112, 0.0, 0.0))
	_tri(Vector3(-0.10, 0.012, 0.0), Vector3(-0.112, 0.0, 0.0), Vector3(-0.125, -0.048, 0.0))
	_tri(Vector3(-0.10, 0.012, 0.0), Vector3(-0.125, -0.048, 0.0), Vector3(-0.10, -0.012, 0.0))
	_tri(Vector3(0.035, 0.036, 0.0), Vector3(-0.005, 0.068, 0.0), Vector3(-0.045, 0.038, 0.0))
	_tri(Vector3(0.05, -0.01, 0.012), Vector3(0.01, -0.035, 0.045), Vector3(0.0, -0.005, 0.014))
	_tri(Vector3(0.05, -0.01, -0.012), Vector3(0.0, -0.005, -0.014), Vector3(0.01, -0.035, -0.045))
	return _finish_mesh()
func _make_ripple_mesh() -> ArrayMesh:
	_verts = PackedVector3Array(); _normals = PackedVector3Array()
	for i in range(28):
		var a0: float = TAU * float(i) / 28.0
		var a1: float = TAU * float(i + 1) / 28.0
		_quad(Vector3(cos(a0) * 0.465, 0.0, sin(a0) * 0.465), Vector3(cos(a0) * 0.5, 0.0, sin(a0) * 0.5), Vector3(cos(a1) * 0.5, 0.0, sin(a1) * 0.5), Vector3(cos(a1) * 0.465, 0.0, sin(a1) * 0.465))
	return _finish_mesh()
func _make_drop_mesh() -> ArrayMesh:
	_verts = PackedVector3Array(); _normals = PackedVector3Array()
	var ring: Array = []
	for i in range(6):
		var ra: float = TAU * float(i) / 6.0
		ring.append(Vector3(cos(ra) * 0.5, 0.0, sin(ra) * 0.5))
	for i in range(6):
		var p0: Vector3 = ring[i] as Vector3
		var p1: Vector3 = ring[(i + 1) % 6] as Vector3
		_tri(Vector3(0.0, 0.85, 0.0), p1, p0)
		_tri(Vector3(0.0, -0.65, 0.0), p0, p1)
	return _finish_mesh()
