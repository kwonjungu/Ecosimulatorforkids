extends RefCounted

const Grid := preload("res://core/grid.gd")
const MAX_STUMPS := 24
const MAX_TREE_STUMPS := 256  # 벤 나무가 없어진 자리마다 남아야 한다
const SEEN_M := 80.0
const SIDES := 24
const HEIGHT := 0.35
const CHIPS := 12

static var _skins: Dictionary = {}  # 껍질 재질 -> [옆, 윗면]


static func add(parent: Node3D, pos: Vector3, seed_value: int, keep: int = MAX_STUMPS) -> Dictionary:
	if parent == null or not is_instance_valid(parent) or not pos.is_finite():
		return {"ok": false}
	var root: Node3D = parent.get_node_or_null("Stumps") as Node3D
	if root == null:
		root = Node3D.new()
		root.name = "Stumps"
		parent.add_child(root)
	while root.get_child_count() >= keep:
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
	body.visibility_range_end = SEEN_M
	stump.add_child(body)
	var chips := MeshInstance3D.new()
	chips.name = "Chips"
	chips.mesh = _chip_mesh(rng)
	chips.visibility_range_end = SEEN_M
	stump.add_child(chips)
	dress(parent, stump)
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


# 옆은 뿌리 쪽으로 벌어지고 가장자리 둘레는 조금 고르지 않다(윗면 높이는 평평). 윗면 UV는 원판(가운데 0.5, 가장자리가 껍질 테)
static func _body_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	var radius: PackedFloat32Array = PackedFloat32Array()
	var roots: float = float(rng.randi_range(4, 5))
	var turn: float = rng.randf_range(0.0, TAU)
	for i in SIDES:
		var angle: float = TAU * float(i) / float(SIDES)
		radius.append(0.24 * (1.0 + 0.07 * sin(angle * 3.0 + turn) + rng.randf_range(-0.05, 0.05)))
	var side := SurfaceTool.new()
	side.begin(Mesh.PRIMITIVE_TRIANGLES)
	var levels: Array[float] = [0.0, 0.04, 0.11, 0.21, HEIGHT]
	for row in levels.size():
		for i in SIDES + 1:
			var k: int = i % SIDES
			var angle: float = TAU * float(k) / float(SIDES)
			var y: float = levels[row]
			var low: float = clampf(1.0 - y / 0.2, 0.0, 1.0)
			var root: float = pow(maxf(cos((angle - turn) * roots), 0.0), 2.0)
			var r: float = radius[k] * (1.0 + low * low * (0.16 + 0.45 * root))
			side.set_uv(Vector2(3.0 * float(i) / float(SIDES), -y / 0.6))
			side.set_color(Color(0.0, 0.0, 0.0, 0.8 if row == 0 else 1.0))
			side.add_vertex(Vector3(cos(angle) * r, y, sin(angle) * r))
	var wide: int = SIDES + 1
	for row in levels.size() - 1:
		for i in SIDES:
			var a: int = row * wide + i
			for k: int in [a, a + 1, a + wide + 1, a, a + wide + 1, a + wide]:
				side.add_index(k)
	side.generate_normals()
	side.generate_tangents()
	var mesh := side.commit()
	var top := SurfaceTool.new()
	top.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shares: Array[float] = [1.0, 0.55]
	for share: float in shares:
		for i in SIDES:
			var angle: float = TAU * float(i) / float(SIDES)
			var r: float = radius[i] * share
			_cap(top, Vector3(cos(angle) * r, HEIGHT, sin(angle) * r), Vector2(cos(angle), sin(angle)) * 0.5 * share)
	_cap(top, Vector3(0.0, HEIGHT, 0.0), Vector2.ZERO)
	for i in SIDES:
		var j: int = (i + 1) % SIDES
		for k: int in [i, j, SIDES + j, i, SIDES + j, SIDES + i, SIDES + i, SIDES + j, SIDES * 2]:
			top.add_index(k)
	top.generate_tangents()
	top.commit(mesh)
	mesh.surface_set_material(0, _material(Color(0.24, 0.16, 0.09)))
	mesh.surface_set_material(1, _material(Color(0.5, 0.4, 0.27)))
	return mesh


static func _cap(st: SurfaceTool, at: Vector3, off: Vector2) -> void:
	st.set_uv(Vector2(0.5, 0.5) + off)
	st.set_color(Color(0.0, 0.0, 0.0, 1.0))
	st.set_normal(Vector3.UP)
	st.add_vertex(at)


# 숲의 나무가 쓰는 껍질 재질과 통나무 잘린 면(solid.gdshader 의 나이테)을 입힌다. 그림이 없는 장면은 민 빛깔 그대로
static func dress(host: Node, stump: Node3D, kind: String = "tree_conifer") -> void:
	var assets: Variant = host.get_meta("view_assets") if host.has_meta("view_assets") else null
	var grove: Variant = (assets as Dictionary).get("grove") if assets is Dictionary else null
	var variants: Variant = (grove as Dictionary).get("tree_broad" if kind == "tree_broad" else "tree_conifer") if grove is Dictionary else null
	if not (variants is Array) or (variants as Array).is_empty():
		return
	var tree: Mesh = (variants as Array)[0]["lods"][0]
	for s in tree.get_surface_count():
		var bark := tree.surface_get_material(s) as ShaderMaterial
		if bark == null or bark.get_shader_parameter("moss_base") == null:
			continue
		var key: int = bark.get_instance_id()
		if not _skins.has(key):
			# duplicate()는 그리기 스레드를 기다려(14ms) 쓰지 않는다
			var side := ShaderMaterial.new()
			side.shader = bark.shader
			for param: String in ["albedo_tex", "normal_tex", "moss_tex", "moss_base"]:
				side.set_shader_parameter(param, bark.get_shader_parameter(param))
			side.set_shader_parameter("tint", Color(1.07, 1.07, 1.07))  # 인스턴스 밝기가 없는 만큼
			var cut := ShaderMaterial.new()
			cut.shader = bark.shader
			cut.set_shader_parameter("rings", 1.0)
			cut.set_shader_parameter("tint", Color("#8C7C64"))
			cut.set_shader_parameter("albedo_tex", bark.get_shader_parameter("albedo_tex"))  # 가장자리의 껍질 테
			cut.set_shader_parameter("moss_tex", bark.get_shader_parameter("moss_tex"))
			_skins[key] = [side, cut]
		var body := stump.get_node("Body") as MeshInstance3D
		body.set_surface_override_material(0, _skins[key][0])
		body.set_surface_override_material(1, _skins[key][1])
		return


static func _chip_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in CHIPS:
		var angle := rng.randf_range(0.0, TAU)
		var dist := rng.randf_range(0.4, 0.9)
		var center := Vector3(cos(angle) * dist, 0.015, sin(angle) * dist)
		var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU))
		var half := Vector3(rng.randf_range(0.018, 0.045), 0.007, rng.randf_range(0.008, 0.018))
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
	mesh.surface_set_material(0, _material(Color(0.46, 0.35, 0.21)))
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
			add(parent, at, Grid.cell_id(Grid.world_to_cell(Vector2(at.x, at.z))), maxi(MAX_STUMPS, mini((list as Array).size(), MAX_TREE_STUMPS)))
