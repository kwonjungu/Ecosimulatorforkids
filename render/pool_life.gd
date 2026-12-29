extends RefCounted

static func build(parent: Node3D, pools: Array) -> int:
	if parent == null:
		return 0
	var old: Node = parent.get_node_or_null("PoolLife")
	if old != null:
		parent.remove_child(old)
		old.free()
	if pools.is_empty():
		return 0
	var root := Node3D.new()
	root.name = "PoolLife"
	parent.add_child(root)
	var star: ArrayMesh = _star_mesh()
	var anemones: Array = [_anemone_mesh(Color(0.86, 0.36, 0.52)), _anemone_mesh(Color(0.35, 0.62, 0.38))]
	var total: int = 0
	for value: Variant in pools:
		var pool: Dictionary = value
		var cell: Vector2i = pool.get("cell", Vector2i.ZERO)
		var at: Vector3 = pool.get("position", Vector3.ZERO)
		var bottom: float = float(pool.get("bottom", 0.0))
		var radius: float = float(pool.get("radius", 0.0))
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(cell)
		var count: int = rng.randi_range(3, 6)
		for i in count:
			var is_star: bool = i == 0 or (i > 1 and rng.randf() < 0.5)
			var angle: float = rng.randf_range(0.0, TAU)
			var reach: float = sqrt(rng.randf()) * maxf(0.0, radius - 0.2)
			var node := MeshInstance3D.new()
			node.name = ("Star_%d" if is_star else "Anemone_%d") % total
			node.mesh = star if is_star else anemones[rng.randi_range(0, 1)]
			node.position = Vector3(at.x + cos(angle) * reach, bottom + 0.01, at.z + sin(angle) * reach)
			node.rotation.y = rng.randf_range(0.0, TAU)
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.visibility_range_end = 60.0
			root.add_child(node)
			total += 1
	return total

static func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.6
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat

static func _star_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 5:
		var a: float = TAU * float(i) / 5.0
		var tip := Vector3(cos(a) * 0.15, 0.01, sin(a) * 0.15)
		var left := Vector3(cos(a - 0.6) * 0.05, 0.02, sin(a - 0.6) * 0.05)
		var right := Vector3(cos(a + 0.6) * 0.05, 0.02, sin(a + 0.6) * 0.05)
		for v: Vector3 in [Vector3(0, 0.045, 0), left, tip, Vector3(0, 0.045, 0), tip, right]:
			st.add_vertex(v)
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	mesh.surface_set_material(0, _material(Color(0.93, 0.45, 0.13)))
	return mesh

static func _anemone_mesh(color: Color) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 12:
		var a: float = TAU * float(i) / 12.0
		var out := Vector3(cos(a), 0, sin(a))
		var side := Vector3(-sin(a), 0, cos(a)) * 0.012
		for v: Vector3 in [out * 0.03 - side, out * 0.03 + side, out * 0.09 + Vector3(0, 0.09, 0)]:
			st.add_vertex(v)
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	mesh.surface_set_material(0, _material(color))
	return mesh
