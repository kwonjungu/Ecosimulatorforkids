# file: world/moored_boat.gd
extends RefCounted

const Structures := preload("res://world/structures.gd")

const SEGMENTS: int = 12

static func update(root: Node3D, tide_y: float, time_sec: float) -> Dictionary:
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
