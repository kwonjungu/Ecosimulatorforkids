# file: world/moored_boat.gd
extends RefCounted

const Structures := preload("res://world/structures.gd")

const SEGMENTS: int = 12

static func update(root: Node3D, tide_y: float, time_sec: float, wind_now: Variant = null) -> Dictionary:
	if root == null or not is_finite(tide_y) or not is_finite(time_sec):
		return {"ok": false}
	var dock: Node3D = root.get_node_or_null("LM_dock") as Node3D
	if dock == null or not dock.has_meta("length_m"):
		return {"ok": false}
	var boat: Node3D = dock.get_node_or_null("MooredBoat") as Node3D
	if boat == null:
		boat = _build()
		dock.add_child(boat)
	boat.position = Vector3(-1.95, tide_y + 0.03 * sin(time_sec * 1.6), float(dock.get_meta("length_m")) - 2.0)
	var rock_rad: float = _rock_rotation(boat, dock, root, wind_now, time_sec)
	boat.rotation.z = rock_rad
	return {"ok": true}

static func _section(i: int) -> Array:
	var z: float = -1.5 + 3.0 * i / SEGMENTS
	var w: float = maxf(0.04, 0.55 * pow(maxf(0.0, 1.0 - pow(z / 1.5, 2.0)), 0.7))
	return [Vector3(-w, 0.26, z), Vector3(-w * 0.7, -0.15, z), Vector3(w * 0.7, -0.15, z), Vector3(w, 0.26, z)]

static func _build() -> Node3D:
	var boat := Node3D.new()
	boat.name = "MooredBoat"
	var hull = Structures.Part.new()
	var seats = Structures.Part.new()
	var oars = Structures.Part.new()
	var rope = Structures.Part.new()
	for i: int in SEGMENTS:
		var a: Array = _section(i)
		var b: Array = _section(i + 1)
		for k: int in 3:
			hull.face(a[k], a[k + 1], b[k + 1], b[k])
			hull.face(b[k], b[k + 1], a[k + 1], a[k])
	for z: float in [-0.55, 0.55]:
		seats.box(Vector3(0.0, 0.12, z), Vector3(0.82, 0.05, 0.2))
	for x: float in [-0.2, 0.2]:
		oars.pole(Vector3(x, 0.0, -0.9), Vector3(x, 0.05, 0.6), 0.025)
		oars.box(Vector3(x, 0.05, 0.8), Vector3(0.14, 0.03, 0.4))
	var last := Vector3(0.05, 0.24, 1.42)
	for i: int in range(1, 7):
		var t: float = i / 6.0
		var next := Vector3(lerpf(0.05, 0.73, t), 0.24 + 0.3 * t - 0.2 * sin(PI * t), lerpf(1.42, 1.6, t))
		rope.pole(last, next, 0.02)
		last = next
	hull.attach(boat, "Hull", Structures.make_material(0))
	seats.attach(boat, "Seats", Structures.make_material(6))
	oars.attach(boat, "Oars", Structures.make_material(6))
	rope.attach(boat, "Rope", Structures.make_material(3))
	return boat


static func _rock_rotation(boat: Node3D, dock: Node3D, root: Node3D, passed: Variant, time_sec: float) -> float:
	var base_rad: float = boat.rotation.z
	var base_value: Variant = boat.get_meta("wind_rock_base") if boat.has_meta("wind_rock_base") else null
	if (typeof(base_value) == TYPE_FLOAT or typeof(base_value) == TYPE_INT) and is_finite(float(base_value)):
		base_rad = float(base_value)
	var target_deg: float = 0.0
	var source: Variant = _wind_source(boat, dock, root, passed)
	if source is Dictionary:
		target_deg = _wind_target_deg(source as Dictionary, boat)
	var current_deg: float = 0.0
	var current_value: Variant = boat.get_meta("wind_rock_deg") if boat.has_meta("wind_rock_deg") else null
	if (typeof(current_value) == TYPE_FLOAT or typeof(current_value) == TYPE_INT) and is_finite(float(current_value)):
		current_deg = clampf(float(current_value), -4.0, 4.0)
	var step_sec: float = 0.0
	var last_value: Variant = boat.get_meta("wind_rock_time") if boat.has_meta("wind_rock_time") else null
	if (typeof(last_value) == TYPE_FLOAT or typeof(last_value) == TYPE_INT) and is_finite(float(last_value)):
		step_sec = clampf(time_sec - float(last_value), 0.0, 0.3)
	var smoothed_deg: float = move_toward(current_deg, target_deg, 4.0 * step_sec)
	boat.set_meta("wind_rock_base", base_rad)
	boat.set_meta("wind_rock_deg", smoothed_deg)
	boat.set_meta("wind_rock_time", time_sec)
	var factor: float = 0.7 + 0.3 * cos(time_sec * 1.6)
	return base_rad + deg_to_rad(smoothed_deg * factor)


static func _wind_source(boat: Node3D, dock: Node3D, root: Node3D, passed: Variant) -> Variant:
	if passed != null:
		return passed
	if boat.has_meta("wind_now"):
		return boat.get_meta("wind_now")
	if dock.has_meta("wind_now"):
		return dock.get_meta("wind_now")
	var cursor: Node = root
	while cursor != null:
		if cursor.has_meta("wind_now"):
			return cursor.get_meta("wind_now")
		cursor = cursor.get_parent()
	return null


static func _wind_target_deg(wind: Dictionary, boat: Node3D) -> float:
	var dir_value: Variant = wind.get("dir", null)
	if not (dir_value is Vector2):
		return 0.0
	var dir2: Vector2 = dir_value as Vector2
	if not is_finite(dir2.x) or not is_finite(dir2.y):
		return 0.0
	var dir_len: float = dir2.length()
	if not is_finite(dir_len) or dir_len <= 0.000001:
		return 0.0
	var strength: float = 0.0
	var strength_value: Variant = wind.get("strength", null)
	if typeof(strength_value) == TYPE_FLOAT or typeof(strength_value) == TYPE_INT:
		if not is_finite(float(strength_value)):
			return 0.0
		strength = float(strength_value)
		if strength < 0.0 or strength > 1.5:
			return 0.0
	else:
		return 0.0
	if strength <= 0.0:
		return 0.0
	var side_axis: Vector3 = _world_basis(boat).x
	side_axis.y = 0.0
	var side_len: float = side_axis.length()
	if not is_finite(side_len) or side_len <= 0.000001:
		return 0.0
	side_axis = side_axis / side_len
	var side: float = (dir2.x / dir_len) * side_axis.x + (dir2.y / dir_len) * side_axis.z
	return clampf(-side * strength / 1.5 * 4.0, -4.0, 4.0)


static func _world_basis(node: Node3D) -> Basis:
	var result: Basis = node.transform.basis
	var cursor: Node = node.get_parent()
	while cursor != null:
		if cursor is Node3D:
			result = (cursor as Node3D).transform.basis * result
		cursor = cursor.get_parent()
	return result
