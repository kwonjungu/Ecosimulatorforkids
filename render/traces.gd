# file: render/traces.gd
extends Node3D

const MAX_INSTANCES: int = 2000
const VIEW_DISTANCE: float = 32.0
const LIFT: float = 0.012

var _last_source: RefCounted = null
var _instances: Dictionary = {}
var _multimeshes: Dictionary = {}
var _meshes: Dictionary = {}
var _textures: Dictionary = {}


const TrackShapes := preload('res://render/track_shapes.gd')
const Wander := preload("res://ecology/wander.gd")

func _color(pattern: int, freshness: float) -> Color:
	var a: float = clampf(freshness, 0.0, 1.0)
	match pattern:
		11:
			return Color(0.75, 0.72, 0.65, a)
		12:
			return Color(0.25, 0.55, 0.25, a)
		13:
			return Color(0.85, 0.55, 0.25, a)
		14:
			return Color(0.95, 0.85, 0.35, a)
	return Color(0.35, 0.27, 0.18, a)


func _ellipse(img: Image, cx: int, cy: int, rx: int, ry: int, col: Color) -> void:
	for y: int in range(img.get_height()):
		for x: int in range(img.get_width()):
			var vx: float = float(x - cx) / float(rx)
			var vy: float = float(y - cy) / float(ry)
			if vx * vx + vy * vy <= 1.0:
				img.set_pixel(x, y, col)


func _texture(pattern: int) -> Texture2D:
	if _textures.has(pattern):
		return _textures[pattern]
	var img: Image = Image.create(64, 32, false, Image.FORMAT_RGBA8)
	for y: int in range(img.get_height()):
		for x: int in range(img.get_width()):
			img.set_pixel(x, y, Color(0, 0, 0, 0))
	if pattern <= 10:
		var col: Color = Color(0.2, 0.15, 0.1, 0.9)
		_ellipse(img, 32, 18, 14, 8, col)
		var shape: Dictionary = TrackShapes.get_shape('A%02d' % pattern)
		if bool(shape.get('ok', false)):
			var toes: int = int(shape['toes'])
			for t: int in range(toes):
				_ellipse(img, 32 + (2 * t - (toes - 1)) * 4, 7, 3, 3, col)
		else:
			for t: int in range(2 + pattern % 3):
				_ellipse(img, 22 + t * 7, 7, 4, 4, col)
	elif pattern == 11:
		for i: int in range(12):
			for k: int in range(20):
				img.set_pixel(6 + i * 4 + k / 3, 4 + k, Color(0.8, 0.8, 0.75, 0.85))
	elif pattern == 12:
		for i: int in range(10):
			for k: int in range(26):
				img.set_pixel(5 + i * 6 + (k % 3) - 1, 28 - k, Color(0.2, 0.5, 0.2, 0.9))
	elif pattern == 13:
		_ellipse(img, 30, 16, 16, 12, Color(0.85, 0.55, 0.25, 0.95))
	else:
		for i: int in range(20):
			_ellipse(img, 6 + (i * 13) % 52, 5 + (i * 7) % 22, 2, 2, Color(0.95, 0.85, 0.3, 0.95))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	_textures[pattern] = tex
	return tex

func _ensure(pattern: int) -> void:
	if _instances.has(pattern):
		return
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = _texture(pattern)
	var mesh: PlaneMesh = PlaneMesh.new()
	mesh.size = Vector2(0.14, 0.09)
	mesh.material = mat
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = false
	mm.mesh = mesh
	mm.instance_count = 0
	mm.set_meta("trace_buffer", PackedFloat32Array())
	var inst: MultiMeshInstance3D = MultiMeshInstance3D.new()
	inst.name = "Trace%d" % pattern
	inst.multimesh = mm
	inst.visible = true
	add_child(inst)
	_instances[pattern] = inst
	_multimeshes[pattern] = mm
	_meshes[pattern] = mesh

func _basis(normal: Vector3, direction: Vector2) -> Basis:
	var n: Vector3 = normal.normalized()
	var dir: Vector3 = Vector3(direction.x, 0.0, direction.y) if direction.length() > 0.001 else Vector3(1, 0, 0)
	var proj: Vector3 = dir - n * dir.dot(n)
	if proj.length() < 0.001:
		var pick: Vector3 = Vector3(0, 0, 1) if absf(n.x) > 0.9 else Vector3(1, 0, 0)
		proj = pick - n * pick.dot(n)
	var z_axis: Vector3 = -proj.normalized()
	var x_axis: Vector3 = n.cross(z_axis).normalized()
	return Basis(x_axis, n, z_axis)


func _append(data: PackedFloat32Array, b: Basis, o: Vector3, col: Color) -> void:
	data.append(b.x.x)
	data.append(b.y.x)
	data.append(b.z.x)
	data.append(o.x)
	data.append(b.x.y)
	data.append(b.y.y)
	data.append(b.z.y)
	data.append(o.y)
	data.append(b.x.z)
	data.append(b.y.z)
	data.append(b.z.z)
	data.append(o.z)
	data.append(col.r)
	data.append(col.g)
	data.append(col.b)
	data.append(col.a)


func _move_pattern(species_id: String) -> int:
	var start: int = species_id.length()
	while start > 0:
		var ch: String = species_id[start - 1]
		if ch >= "0" and ch <= "9":
			start -= 1
		else:
			break
	if start >= species_id.length():
		return 1
	var num: int = 0
	for i: int in range(start, species_id.length()):
		num = num * 10 + int(species_id[i])
	if num >= 1 and num <= 10:
		return num
	return 1


func refresh(source: RefCounted, cam_pos: Vector3) -> void:
	_last_source = source
	for p: int in range(1, 15):
		_ensure(p)
	var buffers: Dictionary = {}
	for p: int in range(1, 15):
		buffers[p] = PackedFloat32Array()
	var evs: Array = []
	if source != null and source.has_method("events"):
		evs = source.events()
	var total: int = 0
	for idx: int in range(evs.size() - 1, -1, -1):
		if total >= MAX_INSTANCES:
			break
		var ev: Dictionary = evs[idx]
		var kind: String = ev.get("kind", "")
		if kind == "rain":
			continue
		var pos: Vector3 = ev.get("position", Vector3.ZERO)
		if cam_pos.distance_to(pos) > VIEW_DISTANCE:
			continue
		var normal: Vector3 = ev.get("normal", Vector3.UP)
		if normal.length() <= 0.0:
			normal = Vector3.UP
		normal = normal.normalized()
		var direction: Vector2 = ev.get("direction", Vector2.ZERO)
		var freshness: float = clampf(float(ev.get("freshness", 1.0)), 0.0, 1.0)
		var wet: bool = bool(ev.get("wet", false))
		var pattern: int = 0
		var count: int = 1
		var stride: float = 0.0
		var size_scale: float = 1.0
		var spacing: float = 0.0
		if kind == "move":
			var species_id: String = String(ev.get("species_id", ""))
			pattern = _move_pattern(species_id)
			stride = 0.24 + float(pattern) * 0.035
			var delta_len: float = Vector2(ev.get("delta", Vector2.ZERO)).length()
			var shape: Dictionary = TrackShapes.get_shape(species_id)
			if bool(shape.get('ok', false)):
				var profile: Dictionary = Wander.get_profile(species_id)
				var walk_speed: float = float(profile.get("walk", 0.0))
				var run_speed: float = float(profile.get("run", 0.0))
				var running: bool = delta_len / 1.5 > (walk_speed + run_speed) * 0.5
				stride = float(shape['run_stride_m']) if running else float(shape['stride_m'])
				size_scale = float(shape['size_cm']) / 9.0
				spacing = float(shape['spacing_m'])
			if stride <= 0.0:
				count = 1
			else:
				count = int(floor(delta_len / stride)) + 1
		elif kind == "kill":
			pattern = 11
		elif kind == "grass":
			pattern = 12
		elif kind == "forage":
			pattern = 13
		elif kind == "visit":
			pattern = 14
		else:
			continue
		var b: Basis = _basis(normal, direction)
		var col: Color = _color(pattern, freshness)
		if kind == "move" and wet:
			col.r *= 0.6
			col.g *= 0.6
			col.b *= 0.6
		var data: PackedFloat32Array = PackedFloat32Array()
		for k: int in range(count):
			if total >= MAX_INSTANCES:
				break
			var dist: float = float(k) * stride if kind == "move" else 0.0
			var dx: float = -direction.x * dist if kind == "move" else 0.0
			var dz: float = -direction.y * dist if kind == "move" else 0.0
			if kind == "move" and spacing > 0.0:
				var right: Vector2 = Vector2.ZERO
				if direction.length() > 0.001:
					var nrm: Vector2 = direction.normalized()
					right = Vector2(-nrm.y, nrm.x)
				var side: float = 1.0 if k % 2 == 0 else -1.0
				var lat: float = spacing * 0.5 * side
				dx += right.x * lat
				dz += right.y * lat
			var y: float = pos.y - (normal.x * dx + normal.z * dz) / normal.y
			_append(data, Basis(b.x * size_scale, b.y, b.z * size_scale), Vector3(pos.x + dx, y, pos.z + dz) + normal * LIFT, col)
			total += 1
		var prev: PackedFloat32Array = buffers[pattern]
		prev.append_array(data)
		buffers[pattern] = prev
	for p: int in range(1, 15):
		_upload_multimesh(_multimeshes[p], buffers[p])

func read_trace(pos: Vector3, radius: float) -> Dictionary:
	if _last_source == null or not _last_source.has_method("events"):
		return {}
	var evs: Array = _last_source.events()
	var best: Dictionary = {}
	var best_dist: float = INF
	for ev_v: Variant in evs:
		var ev: Dictionary = ev_v
		if String(ev.get("kind", "")) == "rain":
			continue
		var ep: Vector3 = ev.get("position", Vector3.ZERO)
		var d: float = pos.distance_to(ep)
		if d <= radius and d <= best_dist:
			best = ev
			best_dist = d
	if best.is_empty():
		return {}
	var now: int = 0
	if _last_source.has_method("get_state"):
		var st: Dictionary = _last_source.get_state()
		now = int(st.get("now", 0))
	var age: int = int(best.get("age", 0))
	var freshness: float = float(best.get("freshness", 1.0))
	var species: String = String(best.get("species_id", ""))
	var direction: Vector2 = best.get("direction", Vector2.ZERO)
	var unknown: Array = []
	var hours: float = float(age) / 60.0
	if freshness < 0.5:
		species = ""
		direction = Vector2.ZERO
		hours = floor(float(age) / 60.0)
		unknown.append("species_id")
		unknown.append("direction")
		unknown.append("exact_age")
	elif direction.length() <= 0.0:
		unknown.append("direction")
	var ep2: Vector3 = best.get("position", Vector3.ZERO)
	return {
		"kind": String(best.get("kind", "")),
		"species_id": species,
		"direction": direction,
		"hours_ago": hours,
		"unknown": unknown,
		"minute": now,
		"position": Vector2(ep2.x, ep2.z)}

func _upload_multimesh(mm: Object, buf: PackedFloat32Array) -> bool:
	if mm == null:
		return false
	var stride: int = 12 if mm.transform_format == MultiMesh.TRANSFORM_3D else 8
	if mm.use_colors:
		stride += 4
	if mm.use_custom_data:
		stride += 4
	if buf.size() % stride != 0:
		return false
	var count: int = int(buf.size() / stride)
	mm.instance_count = count
	if count > 0:
		mm.buffer = buf
	mm.set_meta("trace_buffer", buf)
	return true
