extends RefCounted

const Grid := preload("res://core/grid.gd")
const MAX_STUMPS := 24
const SIDES := 10
const HEIGHT := 0.35
const CHIPS := 12


static func add(parent: Node3D, pos: Vector3, seed_value: int) -> Dictionary:
	if parent == null or not is_instance_valid(parent) or not pos.is_finite():
		return {"ok": false}
	var root: Node3D = parent.get_node_or_null("Stumps") as Node3D
	if root == null:
		root = Node3D.new()
		root.name = "Stumps"
		parent.add_child(root)
	while root.get_child_count() >= MAX_STUMPS:
		var old: Node = root.get_child(0)
		root.remove_child(old)
		old.free()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var stump := Node3D.new()
	stump.position = pos
	root.add_child(stump, true)
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = _body_mesh(rng)
	stump.add_child(body)
	var chips := MeshInstance3D.new()
	chips.name = "Chips"
	chips.mesh = _chip_mesh(rng)
	stump.add_child(chips)
	return {"ok": true, "root": root, "stump": stump, "count": root.get_child_count()}


static func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 1.0
	return mat


static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
	var second := b
	var third := c
	if (c - a).cross(b - a).dot(n) < 0.0:
		second = c
		third = b
	for p in [a, second, third]:
		st.set_normal(n)
		st.add_vertex(p)


static func _body_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	var ring: Array[Vector3] = []
	for i in SIDES:
		var angle := TAU * float(i) / float(SIDES)
		var radius := 0.24 * rng.randf_range(0.82, 1.18)
		ring.append(Vector3(cos(angle) * radius, 0.0, sin(angle) * radius))
	var up := Vector3(0.0, HEIGHT, 0.0)
	var side := SurfaceTool.new()
	side.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := SurfaceTool.new()
	top.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SIDES:
		var a := ring[i]
		var b := ring[(i + 1) % SIDES]
		var n := (a + b).normalized()
		_tri(side, a, b, b + up, n)
		_tri(side, a, b + up, a + up, n)
		_tri(top, up, a + up, b + up, Vector3.UP)
	var mesh := side.commit()
	top.commit(mesh)
	mesh.surface_set_material(0, _material(Color(0.24, 0.16, 0.09)))
	mesh.surface_set_material(1, _material(Color(0.72, 0.55, 0.33)))
	return mesh


static func _chip_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in CHIPS:
		var angle := rng.randf_range(0.0, TAU)
		var dist := rng.randf_range(0.4, 0.9)
		var center := Vector3(cos(angle) * dist, 0.015, sin(angle) * dist)
		var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU))
		var half := Vector3(rng.randf_range(0.03, 0.06), 0.012, rng.randf_range(0.012, 0.025))
		var axes: Array[Vector3] = [basis.x * half.x, basis.y * half.y, basis.z * half.z]
		for k in 3:
			for s in [-1.0, 1.0]:
				var n: Vector3 = axes[k].normalized() * s
				var face: Vector3 = center + axes[k] * s
				var u: Vector3 = axes[(k + 1) % 3]
				var v: Vector3 = axes[(k + 2) % 3]
				_tri(st, face - u - v, face + u - v, face + u + v, n)
				_tri(st, face - u - v, face + u + v, face - u + v, n)
	var mesh := st.commit()
	mesh.surface_set_material(0, _material(Color(0.68, 0.5, 0.28)))
	return mesh


# 저장에는 자리만 남긴다. 모양의 씨는 자리의 칸 번호다
static func pack(parent: Node) -> Array:
	var out: Array = []
	var root: Node = parent.get_node_or_null("Stumps") if parent != null else null
	if root != null:
		for stump: Node in root.get_children():
			var at: Vector3 = (stump as Node3D).position
			out.append([at.x, at.y, at.z])
	return out


static func restore(parent: Node3D, list: Variant) -> void:
	var old: Node = parent.get_node_or_null("Stumps")
	if old != null:
		old.free()
	if not (list is Array):
		return
	for row: Variant in list:
		if row is Array and (row as Array).size() == 3:
			var at := Vector3(float(row[0]), float(row[1]), float(row[2]))
			add(parent, at, Grid.cell_id(Grid.world_to_cell(Vector2(at.x, at.z))))
