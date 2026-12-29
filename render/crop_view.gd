# file: render/crop_view.gd
extends RefCounted

const Grid = preload("res://core/grid.gd")

func update(parent: Node3D, world: RefCounted, sim: RefCounted) -> Dictionary:
	if parent == null or not is_instance_valid(parent):
		return {"ok": false}
	if world == null or not is_instance_valid(world):
		return {"ok": false}
	if sim == null or not is_instance_valid(sim):
		return {"ok": false}
	if not world.has_method("height_at") or not world.has_method("get_world_data"):
		return {"ok": false}
	if not sim.has_method("get_farm_plots"):
		return {"ok": false}
	var root: Node3D = _ensure_root(parent)
	var stems: MultiMeshInstance3D = _ensure_multimesh(root, "Stems")
	var fruits: MultiMeshInstance3D = _ensure_multimesh(root, "Fruits")
	var world_data: Variant = world.get_world_data()
	var cell: Variant = _farmland_cell(world_data)
	if not (cell is Vector2i):
		_clear(stems, fruits)
		return {"ok": false}
	var center: Vector2 = Grid.cell_center(cell)
	if not is_finite(center.x) or not is_finite(center.y):
		_clear(stems, fruits)
		return {"ok": false}
	var ground_raw: Variant = world.height_at(center)
	var ground_y: float = 0.0
	if (ground_raw is float or ground_raw is int) and is_finite(float(ground_raw)):
		ground_y = float(ground_raw)
	else:
		_clear(stems, fruits)
		return {"ok": false}
	# 밭 이랑은 둘레 15점의 가장 높은 땅에 놓인다. 작물은 이랑 윗면(+0.195)에 심는다
	for dx: float in [-2.45, -1.225, 0.0, 1.225, 2.45]:
		for dz: float in [-1.85, 0.0, 1.85]:
			ground_y = maxf(ground_y, float(world.height_at(center + Vector2(dx, dz))))
	var plots: Variant = sim.get_farm_plots()
	if not (plots is Dictionary):
		_clear(stems, fruits)
		return {"ok": false}
	var keys: Array = plots.keys()
	var stem_count: int = 0
	var fruit_count: int = 0
	var limit: int = mini(6, keys.size())
	for i: int in range(limit):
		var plot: Variant = plots[keys[i]]
		if not (plot is Dictionary):
			continue
		var stage: Variant = plot.get("stage", "")
		if stage != "GROWING" and stage != "READY":
			continue
		stem_count += 6
		if stage == "READY":
			fruit_count += 6
	var stem_data: PackedFloat32Array = PackedFloat32Array()
	stem_data.resize(stem_count * 12)
	var fruit_data: PackedFloat32Array = PackedFloat32Array()
	fruit_data.resize(fruit_count * 12)
	var stem_index: int = 0
	var fruit_index: int = 0
	for i: int in range(limit):
		var plot: Variant = plots[keys[i]]
		if not (plot is Dictionary):
			continue
		var stage: Variant = plot.get("stage", "")
		if stage != "GROWING" and stage != "READY":
			continue
		var growth: float = _growth_of(plot)
		var height_m: float = 0.05 + 0.55 * growth
		var pz: float = center.y + (-1.5 + float(i) * 0.6)
		for col: int in range(6):
			var px: float = center.x + (-2.0 + float(col) * 0.8)
			var stem_basis: Basis = Basis.IDENTITY.scaled(Vector3(1.0, height_m, 1.0))
			_write_transform(stem_data, stem_index, stem_basis, Vector3(px, ground_y + 0.195, pz))
			stem_index += 1
			if stage == "READY":
				_write_transform(fruit_data, fruit_index, Basis.IDENTITY, Vector3(px, ground_y + 0.195 + height_m, pz))
				fruit_index += 1
	_upload(stems, stem_data)
	_upload(fruits, fruit_data)
	return {"ok": true, "instances": stem_count, "fruits": fruit_count}

func _farmland_cell(world_data: Variant) -> Variant:
	if not (world_data is Dictionary):
		return null
	var landmarks: Variant = world_data.get("landmarks", null)
	if not (landmarks is Dictionary):
		return null
	var inner: Variant = landmarks.get("landmarks", null)
	if not (inner is Dictionary):
		return null
	return inner.get("farmland", null)

func _growth_of(plot: Dictionary) -> float:
	var value: Variant = plot.get("growth", null)
	if not (value is float or value is int):
		return 0.0
	if not is_finite(float(value)):
		return 0.0
	return clampf(float(value), 0.0, 1.0)

func _ensure_root(parent: Node3D) -> Node3D:
	for child: Node in parent.get_children():
		if child.name == "CropRoot" and child is Node3D:
			_prune_children(child as Node3D)
			return child as Node3D
	var root: Node3D = Node3D.new()
	root.name = "CropRoot"
	parent.add_child(root)
	return root

func _prune_children(root: Node3D) -> void:
	for child: Node in root.get_children():
		if child.name != "Stems" and child.name != "Fruits":
			child.queue_free()

func _ensure_multimesh(root: Node3D, mesh_name: String) -> MultiMeshInstance3D:
	for child: Node in root.get_children():
		if child.name == mesh_name and child is MultiMeshInstance3D:
			var instance: MultiMeshInstance3D = child as MultiMeshInstance3D
			if instance.multimesh == null:
				instance.multimesh = _make_multimesh()
			if instance.multimesh.mesh == null:
				instance.multimesh.mesh = _make_mesh(mesh_name)
			_apply_material(instance, mesh_name)
			return instance
	var instance: MultiMeshInstance3D = MultiMeshInstance3D.new()
	instance.name = mesh_name
	instance.multimesh = _make_multimesh()
	instance.multimesh.mesh = _make_mesh(mesh_name)
	root.add_child(instance)
	_apply_material(instance, mesh_name)
	return instance

func _make_multimesh() -> MultiMesh:
	var multimesh: MultiMesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = false
	multimesh.use_custom_data = false
	multimesh.instance_count = 0
	return multimesh

func _apply_material(instance: MultiMeshInstance3D, mesh_name: String) -> void:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	if mesh_name == "Fruits":
		material.albedo_color = Color(0.85, 0.12, 0.10)
	else:
		material.albedo_color = Color(0.25, 0.55, 0.20)
	instance.material_override = material
	var mesh: ArrayMesh = instance.multimesh.mesh as ArrayMesh
	if mesh != null and mesh.get_surface_count() > 0:
		mesh.surface_set_material(0, material)

func _make_mesh(mesh_name: String) -> ArrayMesh:
	if mesh_name == "Fruits":
		return _make_fruit_mesh()
	return _make_stem_mesh()

func _make_stem_mesh() -> ArrayMesh:
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var tris: Array = []
	var h: float = 0.02
	var corners: Array = [Vector3(-h, 0.0, h), Vector3(h, 0.0, h), Vector3(h, 0.0, -h), Vector3(-h, 0.0, -h)]
	for i: int in range(4):
		var a: Vector3 = corners[i]
		var b: Vector3 = corners[(i + 1) % 4]
		var up: Vector3 = Vector3(0.0, 1.0, 0.0)
		var out_dir: Vector3 = (a + b).normalized()
		tris.append([a, b, b + up, out_dir])
		tris.append([a, b + up, a + up, out_dir])
	for i: int in range(6):
		var angle: float = TAU * float(i) / 6.0 + float(i % 2) * 0.4
		var dir: Vector3 = Vector3(cos(angle), 0.0, sin(angle))
		var side: Vector3 = Vector3(-dir.z, 0.0, dir.x)
		var base: Vector3 = dir * h + Vector3(0.0, 0.15 + 0.13 * float(i), 0.0)
		var left: Vector3 = base + dir * 0.1 + side * 0.09 + Vector3(0.0, 0.05, 0.0)
		var right: Vector3 = base + dir * 0.1 - side * 0.09 + Vector3(0.0, 0.05, 0.0)
		var tip: Vector3 = base + dir * 0.2 + Vector3(0.0, 0.08, 0.0)
		for tri: Array in [[base, left, tip], [base, tip, right]]:
			var n: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0]).normalized()
			if n.y < 0.0:
				n = -n
			tris.append([tri[0], tri[1], tri[2], n])
			tris.append([tri[0], tri[1], tri[2], -n])
	for tri: Array in tris:
		var p0: Vector3 = tri[0]
		var p1: Vector3 = tri[1]
		var p2: Vector3 = tri[2]
		var n: Vector3 = tri[3]
		if (p2 - p0).cross(p1 - p0).dot(n) < 0.0:
			var swap: Vector3 = p1
			p1 = p2
			p2 = swap
		vertices.append_array(PackedVector3Array([p0, p1, p2]))
		normals.append_array(PackedVector3Array([n, n, n]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _make_fruit_mesh() -> ArrayMesh:
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var r: float = 0.07
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				var p0: Vector3 = Vector3(sx * r, 0.0, 0.0)
				var p1: Vector3 = Vector3(0.0, sy * r, 0.0)
				var p2: Vector3 = Vector3(0.0, 0.0, sz * r)
				var n: Vector3 = Vector3(sx, sy, sz).normalized()
				if (p2 - p0).cross(p1 - p0).dot(n) < 0.0:
					var swap: Vector3 = p1
					p1 = p2
					p2 = swap
				vertices.append_array(PackedVector3Array([p0, p1, p2]))
				normals.append_array(PackedVector3Array([n, n, n]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _write_transform(data: PackedFloat32Array, index: int, basis: Basis, origin: Vector3) -> void:
	var j: int = index * 12
	data[j + 0] = basis.x.x
	data[j + 1] = basis.y.x
	data[j + 2] = basis.z.x
	data[j + 3] = origin.x
	data[j + 4] = basis.x.y
	data[j + 5] = basis.y.y
	data[j + 6] = basis.z.y
	data[j + 7] = origin.y
	data[j + 8] = basis.x.z
	data[j + 9] = basis.y.z
	data[j + 10] = basis.z.z
	data[j + 11] = origin.z

func _upload(instance: MultiMeshInstance3D, data: PackedFloat32Array) -> void:
	var multimesh: MultiMesh = instance.multimesh
	var count: int = data.size() / 12
	multimesh.instance_count = count
	if data.size() > 0:
		multimesh.buffer = data
	else:
		multimesh.buffer = PackedFloat32Array()
	multimesh.set_meta("trace_buffer", data)

func _clear(stems: MultiMeshInstance3D, fruits: MultiMeshInstance3D) -> void:
	_upload(stems, PackedFloat32Array())
	_upload(fruits, PackedFloat32Array())
