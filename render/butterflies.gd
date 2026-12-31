# file: render/butterflies.gd
extends RefCounted

var _t: float = 0.0
var _alpha: float = 0.0
var _last_msec: int = -1
var _root: Node3D = null
var _nodes: Array = []
var _wing_l: Array = []
var _wing_r: Array = []
var _targets: Array = []
var _target_time: Array = []
var _target_dur: Array = []
var _phases: Array = []
var _speeds: Array = []
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

func update(host: Variant, delta: float = -1.0) -> Dictionary:
	var dt: float = 0.0
	if not is_finite(delta):
		dt = 0.0
	elif delta >= 0.0:
		dt = delta
	else:
		var now: int = Time.get_ticks_msec()
		if _last_msec < 0:
			dt = 0.0
		else:
			dt = float(now - _last_msec) / 1000.0
		_last_msec = now
	if dt > 0.1:
		dt = 0.1
	if dt < 0.0:
		dt = 0.0
	if host == null or not (host is Node3D):
		return {"ok": false}
	var player: Variant = host.get("_player")
	var world: Variant = host.get("_world")
	var sim: Variant = host.get("_sim")
	if player == null or world == null or sim == null:
		return {"ok": false}
	if not (player is Node3D) or not (world is Object) or not (sim is Object):
		return {"ok": false}
	if not world.has_method("biome_at") or not world.has_method("height_at"):
		return {"ok": false}
	if not sim.has_method("get_total_minutes") or not sim.has_method("get_weather"):
		return {"ok": false}
	_t += dt
	var ppos: Vector3 = (player as Node3D).position
	var biome: Variant = world.call("biome_at", Vector2(ppos.x, ppos.z))
	var minutes: int = int(sim.call("get_total_minutes"))
	var weather: Variant = sim.call("get_weather")
	var kind: String = ""
	if weather is Dictionary:
		kind = String((weather as Dictionary).get("kind", ""))
	var tod: int = minutes % 1440
	var active: bool = biome == "MEADOW" and tod >= 420 and tod < 1080 and (kind == "CLEAR" or kind == "CLOUDY")
	if active:
		_alpha += 0.5 * dt
		if _alpha > 1.0:
			_alpha = 1.0
	else:
		_alpha -= 0.5 * dt
		if _alpha < 0.0:
			_alpha = 0.0
	if _alpha <= 0.0:
		_clear()
		return {"ok": true, "count": 0, "alpha": 0.0, "active": active}
	if not is_instance_valid(_root):
		_spawn(host, player, world)
	_update_materials()
	if active:
		_move_all(player, world, dt)
		_flap()
	return {"ok": true, "count": _nodes.size(), "alpha": _alpha, "active": active}

func _clear() -> void:
	if is_instance_valid(_root):
		_root.free()
	_root = null
	_nodes.clear()
	_wing_l.clear()
	_wing_r.clear()
	_targets.clear()
	_target_time.clear()
	_target_dur.clear()
	_phases.clear()
	_speeds.clear()

func _spawn(host: Variant, player: Variant, world: Variant) -> void:
	_rng.randomize()
	_root = Node3D.new()
	_root.name = "Butterflies"
	host.add_child(_root)
	var ppos: Vector3 = (player as Node3D).position
	var bases: Array = [Color(0.95, 0.8, 0.15), Color(0.95, 0.95, 0.95), Color(0.95, 0.55, 0.15)]
	for i in range(8):
		var angle: float = _rng.randf_range(0.0, TAU)
		var dist: float = _rng.randf_range(6.0, 14.0)
		var xz: Vector2 = Vector2(ppos.x + cos(angle) * dist, ppos.z + sin(angle) * dist)
		var ground: float = float(world.call("height_at", xz))
		var node: Node3D = Node3D.new()
		node.name = "Butterfly" + str(i)
		node.position = Vector3(xz.x, ground + _rng.randf_range(0.5, 1.1), xz.y)
		_root.add_child(node)
		node.add_child(_make_body())
		var base: Color = bases[i % 3]
		var wl: MeshInstance3D = _make_wing(node, "WingL", -1, base)
		var wr: MeshInstance3D = _make_wing(node, "WingR", 1, base)
		_nodes.append(node)
		_wing_l.append(wl)
		_wing_r.append(wr)
		_targets.append(node.position)
		_target_time.append(0.0)
		_target_dur.append(0.0)
		_phases.append(_rng.randf_range(0.0, TAU))
		_speeds.append(_rng.randf_range(0.6, 1.6))

func _make_wing(parent: Node3D, wing_name: String, side: int, base: Color) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = wing_name
	mi.mesh = _make_wing_mesh(side, base)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	mi.material_override = mat
	parent.add_child(mi)
	mi.transparency = 1.0 - _alpha
	return mi

func _make_wing_mesh(side: int, base: Color) -> ArrayMesh:
	var pts: Array = [
		Vector3(0.0, 0.0, 0.0),
		Vector3(0.09, 0.0, 0.035),
		Vector3(0.085, 0.0, -0.025),
		Vector3(0.05, 0.0, -0.05),
		Vector3(0.02, 0.0, -0.04),
		Vector3(0.02, 0.0, 0.045),
	]
	var verts: PackedVector3Array = PackedVector3Array()
	var norms: PackedVector3Array = PackedVector3Array()
	var cols: PackedColorArray = PackedColorArray()
	var dark: Color = base.darkened(0.55)
	for i in range(pts.size()):
		var p: Vector3 = pts[i]
		verts.append(Vector3(p.x * float(side), p.y, p.z))
		norms.append(Vector3.UP)
		if i == 1 or i == 3:
			cols.append(dark)
		else:
			cols.append(base)
	var idx: PackedInt32Array = PackedInt32Array([0, 1, 2, 0, 2, 3, 0, 3, 4, 0, 4, 5])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _update_materials() -> void:
	for w in _wing_l:
		(w as MeshInstance3D).transparency = 1.0 - _alpha
	for w in _wing_r:
		(w as MeshInstance3D).transparency = 1.0 - _alpha
	for n in _nodes:
		var body: MeshInstance3D = (n as Node3D).get_node_or_null("Body") as MeshInstance3D
		if body != null:
			body.transparency = 1.0 - _alpha

func _flap() -> void:
	for i in range(_nodes.size()):
		var a: float = 0.25 + 0.8 * sin(TAU * 8.0 * _t + float(_phases[i]))
		(_wing_r[i] as MeshInstance3D).rotation.z = a
		(_wing_l[i] as MeshInstance3D).rotation.z = -a

func _move_all(player: Variant, world: Variant, dt: float) -> void:
	var ppos: Vector3 = (player as Node3D).position
	for i in range(_nodes.size()):
		var node: Node3D = _nodes[i]
		var pos: Vector3 = node.position
		var flat: Vector2 = Vector2(pos.x - ppos.x, pos.z - ppos.z)
		var d: float = flat.length()
		if d < 4.0:
			var dir: Vector2 = flat / d if d > 0.001 else Vector2.RIGHT
			pos.x = ppos.x + dir.x * 4.2
			pos.z = ppos.z + dir.y * 4.2
			node.position = _enforce_ring(pos, ppos, world)
			_targets[i] = node.position + Vector3(dir.x, 0.0, dir.y) * 2.0
			_target_time[i] = 0.0
			node.rotation.y = atan2(dir.x, dir.y)
			continue
		elif d > 18.0:
			var angle: float = _rng.randf_range(0.0, TAU)
			var nd: float = _rng.randf_range(6.0, 14.0)
			pos.x = ppos.x + cos(angle) * nd
			pos.z = ppos.z + sin(angle) * nd
		_target_time[i] = float(_target_time[i]) + dt
		var target: Vector3 = _targets[i]
		var to_target: Vector3 = target - pos
		if to_target.length() < 0.3 or float(_target_time[i]) >= float(_target_dur[i]):
			_pick_target(i, pos, ppos, world)
			target = _targets[i]
			to_target = target - pos
		var step: float = float(_speeds[i]) * dt
		if step > 0.0 and to_target.length() > 0.001:
			pos += to_target.normalized() * minf(step, to_target.length())
		if to_target.x * to_target.x + to_target.z * to_target.z > 0.000001:
			node.rotation.y = atan2(to_target.x, to_target.z)
		pos = _enforce_ring(pos, ppos, world)
		node.position = pos

func _pick_target(i: int, pos: Vector3, ppos: Vector3, world: Variant) -> void:
	var angle: float = _rng.randf_range(0.0, TAU)
	var off: float = _rng.randf_range(1.0, 2.2)
	var xz: Vector2 = Vector2(pos.x + cos(angle) * off, pos.z + sin(angle) * off)
	var flat: Vector2 = Vector2(xz.x - ppos.x, xz.y - ppos.z)
	var d: float = flat.length()
	if d < 4.5:
		var dir: Vector2 = flat / maxf(d, 0.001) if d > 0.001 else Vector2(1.0, 0.0)
		xz = Vector2(ppos.x + dir.x * 4.5, ppos.z + dir.y * 4.5)
	elif d > 17.5:
		var dir2: Vector2 = flat / d
		xz = Vector2(ppos.x + dir2.x * 17.5, ppos.z + dir2.y * 17.5)
	var ground: float = float(world.call("height_at", xz))
	_targets[i] = Vector3(xz.x, ground + _rng.randf_range(0.4, 1.2), xz.y)
	_target_time[i] = 0.0
	_target_dur[i] = _rng.randf_range(1.0, 3.0)

func _enforce_ring(pos: Vector3, ppos: Vector3, world: Variant) -> Vector3:
	var flat: Vector2 = Vector2(pos.x - ppos.x, pos.z - ppos.z)
	var d: float = flat.length()
	if d < 4.0:
		var dir: Vector2 = flat / maxf(d, 0.001) if d > 0.001 else Vector2(1.0, 0.0)
		pos.x = ppos.x + dir.x * 4.2
		pos.z = ppos.z + dir.y * 4.2
	elif d > 18.0:
		var dir2: Vector2 = flat / d
		pos.x = ppos.x + dir2.x * 17.8
		pos.z = ppos.z + dir2.y * 17.8
	var ground: float = float(world.call("height_at", Vector2(pos.x, pos.z)))
	if pos.y < ground + 0.3:
		pos.y = ground + 0.3
	elif pos.y > ground + 1.4:
		pos.y = ground + 1.4
	return pos

func _make_body() -> MeshInstance3D:
	var verts: PackedVector3Array = PackedVector3Array()
	var norms: PackedVector3Array = PackedVector3Array()
	var rings: Array = [Vector2(-0.028, 0.0005), Vector2(-0.02, 0.004), Vector2(-0.008, 0.0025), Vector2(0.0, 0.007), Vector2(0.008, 0.005), Vector2(0.013, 0.0025), Vector2(0.018, 0.0045), Vector2(0.022, 0.0005)]
	for i: int in range(rings.size() - 1):
		var a: Vector2 = rings[i]
		var b: Vector2 = rings[i + 1]
		for k: int in range(6):
			var t0: float = TAU * float(k) / 6.0
			var t1: float = TAU * float(k + 1) / 6.0
			var d0: Vector3 = Vector3(cos(t0), sin(t0), 0.0)
			var d1: Vector3 = Vector3(cos(t1), sin(t1), 0.0)
			var p0: Vector3 = d0 * a.y + Vector3(0.0, 0.0, a.x)
			var p1: Vector3 = d1 * a.y + Vector3(0.0, 0.0, a.x)
			var p2: Vector3 = d1 * b.y + Vector3(0.0, 0.0, b.x)
			var p3: Vector3 = d0 * b.y + Vector3(0.0, 0.0, b.x)
			verts.append_array(PackedVector3Array([p0, p1, p2, p0, p2, p3]))
			norms.append_array(PackedVector3Array([d0, d1, d1, d0, d1, d0]))
	for side: float in [-1.0, 1.0]:
		var root: Vector3 = Vector3(side * 0.002, 0.002, 0.02)
		var tip: Vector3 = Vector3(side * 0.012, 0.008, 0.038)
		var wide: Vector3 = Vector3(0.0008, 0.0, 0.0)
		verts.append_array(PackedVector3Array([root - wide, root + wide, tip]))
		norms.append_array(PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.1, 0.06)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = "Body"
	mi.mesh = mesh
	mi.material_override = mat
	mi.transparency = 1.0 - _alpha
	return mi
