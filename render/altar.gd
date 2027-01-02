# 산 위 돌 제단(t67, 참성단을 본뜬 곳)과 소사나무. 섬 모양 2의 정한 봉우리에만 놓는다. 자원(assets/altar)이 없으면 아무것도 안 한다.
extends RefCounted

const NODE_NAME := "Altar"
const DIR := "res://assets/altar/"
const SPOT := Vector2(128.0, 20.0)
const SPOT_H := 104.6
const KEEP_HALF := Vector2(13.0, 13.0)
const CLEAR_M := 18.0  # 능선 숲이 비우는 반지름: 참성단 둘레는 바위가 드러나 있다
const LOD_END: PackedFloat32Array = [60.0, 900.0]
const Shader_ := preload("res://render/dondae.gdshader")
# 소사나무: 단 옆 낮은 돌단 위에 한 그루. [가로, 세로(자리에서), 높이(땅이면 -1), 돌림, 크기]
const TREES: Array = [[3.3, 0.4, 0.92, 0.0, 1.0]]  # t106: 돌단 위에 한 그루(천연기념물 502호를 본뜸)

static func keep_rect() -> Rect2:
	return Rect2(SPOT - KEEP_HALF, KEEP_HALF * 2.0)

static func here(world: Variant) -> bool:
	return world != null and world.has_method("height_at") and absf(float(world.height_at(SPOT)) - SPOT_H) < 0.6

static func ensure(host: Node, world: Variant) -> void:
	var made: int = int(host.get_meta("altar_world", 0))
	if world == null or made == (world as Object).get_instance_id():
		return
	host.set_meta("altar_world", (world as Object).get_instance_id())
	var old: Node = host.get_node_or_null(NODE_NAME)
	if old != null:
		old.name = NODE_NAME + "Old"
		old.queue_free()
	if not here(world):
		return
	var node: Node3D = build(world)
	if node != null:
		host.add_child(node)

# 흉내 game_data(시험)에는 _asset 이 없다
static func _art(path: String) -> Variant:
	var data: Object = preload("res://core/game_data.gd")
	return data.call("_asset", path) if data.has_method("_asset") else null

static func _meshes(path: String) -> Array:
	var scene: Variant = _art(path)
	if not (scene is PackedScene):
		return []
	var from: Node = (scene as PackedScene).instantiate()
	var found: Array[Node] = from.find_children("*", "MeshInstance3D", true, false)
	if from is MeshInstance3D:
		found.append(from)
	var out: Array = []
	for n: Node in found:
		out.append((n as MeshInstance3D).mesh)
	from.free()
	return out

static func build(world: Variant) -> Node3D:
	if _meshes(DIR + "altar_l0.glb").is_empty():  # 자원이 없는 판(시험)에서는 돌 재질도 읽지 않는다
		return null
	var assets := preload("res://core/game_data.gd")
	var rows: Array = assets.scenery_assets().get("rock_slab", [])
	if rows.is_empty():
		return null
	var rock: Variant = (rows[0]["lods"][0] as Mesh).surface_get_material(0)
	if not (rock is ShaderMaterial):
		return null
	var base_y: float = float(world.height_at(SPOT))
	var mat := ShaderMaterial.new()
	mat.shader = Shader_
	mat.set_shader_parameter("albedo_tex", rock.get_shader_parameter("albedo_tex"))
	mat.set_shader_parameter("surf_tex", rock.get_shader_parameter("surf_tex"))
	mat.set_shader_parameter("base_y", base_y)
	var node := Node3D.new()
	node.name = NODE_NAME
	node.position = Vector3(SPOT.x, base_y, SPOT.y)
	var begin := 0.0
	for i in LOD_END.size():
		var stone: Array = _meshes(DIR + "altar_l%d.glb" % i)
		var tree: Array = _meshes(DIR + "altar_tree_l%d.glb" % i)
		if stone.is_empty() or tree.is_empty():
			node.free()
			return null
		var view := MeshInstance3D.new()
		view.mesh = stone[0]
		view.material_override = mat
		view.visibility_range_begin = begin
		view.visibility_range_end = LOD_END[i]
		node.add_child(view)
		if i == 0:
			# 국가 사적을 본뜬 곳: 오르는 놀이가 없게 단과 계단을 통째로 두르는 벽
			var body := StaticBody3D.new()
			for part: Array in [[Vector3(4.9, 4.0, 4.9), Vector3(0.0, 1.5, 0.0)], [Vector3(1.9, 4.0, 1.5), Vector3(-1.2, 1.5, 3.1)], [Vector3(2.2, 4.0, 2.2), Vector3(3.3, 1.5, 0.4)]]:
				var shape := BoxShape3D.new()
				shape.size = part[0]
				var cs := CollisionShape3D.new()
				cs.shape = shape
				cs.position = part[1]
				body.add_child(cs)
			node.add_child(body)
		for m: Mesh in tree:
			for s in m.get_surface_count():
				var tm: StandardMaterial3D = m.surface_get_material(s) as StandardMaterial3D
				if tm != null and tm.resource_name.begins_with("hornbeam_leaf"):
					tm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
					tm.alpha_scissor_threshold = 0.4
					tm.cull_mode = BaseMaterial3D.CULL_DISABLED
		for t: Array in TREES:
			var at := Vector2(float(t[0]), float(t[1]))
			var y: float = float(t[2]) if float(t[2]) >= 0.0 else float(world.height_at(SPOT + at)) - base_y
			for m: Mesh in tree:
				var leaf := MeshInstance3D.new()
				leaf.mesh = m
				leaf.transform = Transform3D(Basis(Vector3.UP, float(t[3])).scaled(Vector3.ONE * float(t[4])), Vector3(at.x, y, at.y))
				leaf.visibility_range_begin = begin
				leaf.visibility_range_end = LOD_END[i]
				node.add_child(leaf)
			if i == 0 and float(t[2]) < 0.0:
				var trunk := StaticBody3D.new()
				var cyl := CylinderShape3D.new()
				cyl.radius = 0.4 * float(t[4])
				cyl.height = 2.0
				var c := CollisionShape3D.new()
				c.shape = cyl
				c.position = Vector3(at.x, y + 1.0, at.y)
				trunk.add_child(c)
				node.add_child(trunk)
		begin = LOD_END[i]
	return node
