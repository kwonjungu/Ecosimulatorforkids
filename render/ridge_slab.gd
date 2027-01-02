# 능선의 너럭바위 첫 덩어리(t62). 비탈 겉면 그대로: 모델의 높이는 "땅에서 솟은 만큼"이라 불러올 때 땅에 얹는다.
# 그리는 면과 부딪힘 면이 같은 세모다(마른 풀은 부딪힘 없음). 자원(assets/slab)이 없는 판에서는 아무것도 안 한다.
extends RefCounted

const NODE_NAME := "RidgeSlab"
const DIR := "res://assets/slab/"
const SPOT := Vector2(104.6, -38.0)  # 가운데. 산길이 지나는 능선(perf/t62_probe.gd)
const SPOT_H := 84.5  # 그 자리 땅 높이. 다른 섬 모양이면 어긋나므로 놓지 않는다
const DOWN := Vector2(0.382, -0.924)  # 비탈 아래
const KEEP_HALF := Vector2(14.0, 14.0)
const LOD_END: PackedFloat32Array = [60.0, 160.0, 700.0]
const Shader_ := preload("res://render/ridge_slab.gdshader")

static func keep_rect() -> Rect2:
	return Rect2(SPOT - KEEP_HALF, KEEP_HALF * 2.0)

static func here(world: Variant) -> bool:
	return world != null and world.has_method("height_at") and absf(float(world.height_at(SPOT)) - SPOT_H) < 1.0

## 매 프레임 불러도 된다. 한 번 놓은 세계에는 다시 놓지 않는다
static func ensure(host: Node, world: Variant) -> void:
	var made: int = int(host.get_meta("ridge_slab_world", 0))
	if world == null or made == (world as Object).get_instance_id():
		return
	host.set_meta("ridge_slab_world", (world as Object).get_instance_id())
	var old: Node = host.get_node_or_null(NODE_NAME)
	if old != null:
		old.name = NODE_NAME + "Old"
		old.queue_free()
	if not here(world):
		return
	var node: Node3D = build(world, load_parts())
	if node != null:
		host.add_child(node)

# 흉내 game_data(시험)에는 _asset 이 없다
static func _art(path: String) -> Variant:
	var data: Object = preload("res://core/game_data.gd")
	return data.call("_asset", path) if data.has_method("_asset") else null

static func load_parts() -> Dictionary:
	var assets := preload("res://core/game_data.gd")
	var mask: Variant = _art(DIR + "slab_mask.png")
	if not (mask is Texture2D):
		return {}
	# 화강암 그림은 이미 읽어 둔 바위 재질에서 가져온다
	var rock: Variant = null
	var rows: Array = assets.scenery_assets().get("rock_slab", [])
	if not rows.is_empty():
		rock = (rows[0]["lods"][0] as Mesh).surface_get_material(0)
	if not (rock is ShaderMaterial):
		return {}
	var mat := ShaderMaterial.new()
	mat.shader = Shader_
	mat.set_shader_parameter("albedo_tex", rock.get_shader_parameter("albedo_tex"))
	mat.set_shader_parameter("surf_tex", rock.get_shader_parameter("surf_tex"))
	mat.set_shader_parameter("mask_tex", mask)
	var straw := StandardMaterial3D.new()
	straw.albedo_color = Color(0.52, 0.40, 0.21)
	straw.cull_mode = BaseMaterial3D.CULL_DISABLED
	straw.roughness = 1.0
	var lods: Array = []
	for i in 3:
		var scene: Variant = _art(DIR + "slab_0_l%d.glb" % i)
		if not (scene is PackedScene):
			return {}
		var root: Node = (scene as PackedScene).instantiate()
		var found: Array[Node] = root.find_children("*", "MeshInstance3D", true, false)
		if root is MeshInstance3D:
			found.append(root)
		if found.is_empty():
			root.free()
			return {}
		lods.append((found[0] as MeshInstance3D).mesh)
		root.free()
	return {"lods": lods, "rock": mat, "straw": straw}

# 모델의 아래쪽(-Z)을 비탈 아래로 돌리고, 꼭짓점마다 그 자리 땅 높이를 더한다
static func drape(src: Mesh, world: Variant) -> ArrayMesh:
	var basis := Basis(Vector3.UP, atan2(-DOWN.x, -DOWN.y))
	var slope := Vector2(
		float(world.height_at(SPOT + Vector2(7, 0))) - float(world.height_at(SPOT - Vector2(7, 0))),
		float(world.height_at(SPOT + Vector2(0, 7))) - float(world.height_at(SPOT - Vector2(0, 7)))) / 14.0
	var h0: float = float(world.height_at(SPOT))
	var out := ArrayMesh.new()
	for s in src.get_surface_count():
		var a: Array = src.surface_get_arrays(s)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
		for i in v.size():
			var at: Vector3 = basis * v[i]
			at.y += float(world.height_at(SPOT + Vector2(at.x, at.z))) - h0
			v[i] = at
			var r: Vector3 = basis * n[i]
			n[i] = Vector3(r.x - slope.x * r.y, r.y, r.z - slope.y * r.y).normalized()
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_NORMAL] = n
		a[Mesh.ARRAY_TANGENT] = null
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
		var m: Material = src.surface_get_material(s)
		out.surface_set_name(s, m.resource_name if m != null else "")
	return out

static func build(world: Variant, parts: Dictionary) -> Node3D:
	if parts.is_empty():
		return null
	var node := Node3D.new()
	node.name = NODE_NAME
	node.position = Vector3(SPOT.x, float(world.height_at(SPOT)), SPOT.y)
	var begin := 0.0
	for i in (parts["lods"] as Array).size():
		var mesh: ArrayMesh = drape(parts["lods"][i], world)
		var solid := ArrayMesh.new()
		for k in mesh.get_surface_count():
			var grass: bool = mesh.surface_get_name(k) == "dry_grass"
			mesh.surface_set_material(k, parts["straw"] if grass else parts["rock"])
			if not grass:
				solid.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(k))
		var view := MeshInstance3D.new()
		view.mesh = mesh
		view.visibility_range_begin = begin
		view.visibility_range_end = LOD_END[i]
		begin = LOD_END[i]
		node.add_child(view)
		if i == 0:
			var body := StaticBody3D.new()
			var shape := ConcavePolygonShape3D.new()
			shape.set_faces(solid.get_faces())
			var cs := CollisionShape3D.new()
			cs.shape = shape
			body.add_child(cs)
			node.add_child(body)
	return node
