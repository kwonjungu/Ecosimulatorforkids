# file: world/signposts.gd
extends RefCounted

const Structures := preload("res://world/structures.gd")

static func build(parent: Node3D, world: RefCounted, paths: Dictionary) -> Dictionary:
	if parent == null or world == null or not world.has_method("height_at"):
		return {"ok": false}
	var old: Node = parent.get_node_or_null("Signposts")
	if old != null:
		parent.remove_child(old)
		old.free()
	var holder := Node3D.new()
	holder.name = "Signposts"
	parent.add_child(holder)
	var count: int = 0
	for key: String in ["coast", "forest", "field"]:
		var points: PackedVector2Array = paths.get(key, PackedVector2Array())
		if points.size() < 6:
			continue
		var here: Array = _along(points, 8.0)
		var at: Vector2 = here[0]
		var dir: Vector2 = here[1]
		var aim: Vector2 = (_along(points, 14.0)[0] - at).normalized()
		if aim == Vector2.ZERO:
			aim = dir
		var xz: Vector2 = at + Vector2(-dir.y, dir.x) * 1.8
		var sign := Node3D.new()
		sign.name = "Sign_" + key
		sign.position = Vector3(xz.x, world.height_at(xz), xz.y)
		sign.rotation.y = atan2(-aim.y, aim.x)
		holder.add_child(sign)
		_add_parts(sign)
		count += 1
	return {"ok": true, "count": count}

static func _along(points: PackedVector2Array, distance: float) -> Array:
	var left: float = distance
	var dir := Vector2.RIGHT
	for i: int in points.size() - 1:
		var length: float = points[i].distance_to(points[i + 1])
		if length <= 0.0:
			continue
		dir = (points[i + 1] - points[i]) / length
		if left <= length:
			return [points[i] + dir * left, dir]
		left -= length
	return [points[points.size() - 1], dir]

static func _add_parts(sign: Node3D) -> void:
	var post = Structures.Part.new()
	post.pole(Vector3(0, -0.3, 0), Vector3(0, 1.35, 0), 0.07)
	post.attach(sign, "Post", Structures.make_material(6))
	var board = Structures.Part.new()
	var outline: Array = [Vector2(-0.1, 1.05), Vector2(0.55, 1.05), Vector2(0.75, 1.175), Vector2(0.55, 1.3), Vector2(-0.1, 1.3)]
	var front: Array = []
	var back: Array = []
	for p: Vector2 in outline:
		front.append(Vector3(p.x, p.y, 0.025))
		back.append(Vector3(p.x, p.y, -0.025))
	board.face(front[0], front[4], front[3], front[1])
	board.face(front[1], front[3], front[2], front[2])
	board.face(back[0], back[1], back[3], back[4])
	board.face(back[1], back[2], back[3], back[3])
	for i: int in outline.size():
		var j: int = (i + 1) % outline.size()
		board.face(front[i], front[j], back[j], back[i])
	board.attach(sign, "Board", Structures.make_material(0))
