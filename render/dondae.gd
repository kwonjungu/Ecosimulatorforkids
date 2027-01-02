# 바다 곶의 돈대(t67). 돌 하나하나는 섬 모양 2의 그 자리 땅에 맞춰 블렌더에서 쌓았다. 그리는 면과 부딪힘 면이 같다.
# 자원(assets/dondae)이 없거나 다른 섬 모양이면 아무것도 안 한다.
extends RefCounted

const NODE_NAME := "Dondae"
const DIR := "res://assets/dondae/"
const SPOT := Vector2(32.0, -670.0)
const SPOT_H := 2.74
const KEEP_HALF := Vector2(18.0, 18.0)
const LOD_END: PackedFloat32Array = [120.0, 900.0]
const Shader_ := preload("res://render/dondae.gdshader")

static func keep_rect() -> Rect2:
	return Rect2(SPOT - KEEP_HALF, KEEP_HALF * 2.0)

static func here(world: Variant) -> bool:
	return world != null and world.has_method("height_at") and absf(float(world.height_at(SPOT)) - SPOT_H) < 0.4

static func ensure(host: Node, world: Variant) -> void:
	var made: int = int(host.get_meta("dondae_world", 0))
	if world == null or made == (world as Object).get_instance_id():
		return
	host.set_meta("dondae_world", (world as Object).get_instance_id())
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

static func build(world: Variant) -> Node3D:
	var assets := preload("res://core/game_data.gd")
	var rows: Array = assets.scenery_assets().get("rock_slab", [])
	if rows.is_empty():
		return null
	var rock: Variant = (rows[0]["lods"][0] as Mesh).surface_get_material(0)
	if not (rock is ShaderMaterial):
		return null
	var mat := ShaderMaterial.new()
	mat.shader = Shader_
	mat.set_shader_parameter("albedo_tex", rock.get_shader_parameter("albedo_tex"))
	mat.set_shader_parameter("surf_tex", rock.get_shader_parameter("surf_tex"))
	mat.set_shader_parameter("base_y", float(world.height_at(SPOT)))
	var node := Node3D.new()
	node.name = NODE_NAME
	node.position = Vector3(SPOT.x, float(world.height_at(SPOT)), SPOT.y)
	node.add_child(_yard(world, mat))
	var begin := 0.0
	for i in LOD_END.size():
		var scene: Variant = _art(DIR + "dondae_l%d.glb" % i)
		if not (scene is PackedScene):
			node.free()
			return null
		var from: Node = (scene as PackedScene).instantiate()
		var found: Array[Node] = from.find_children("*", "MeshInstance3D", true, false)
		if from is MeshInstance3D:
			found.append(from)
		var mesh: Mesh = (found[0] as MeshInstance3D).mesh
		from.free()
		var view := MeshInstance3D.new()
		view.mesh = mesh
		view.material_override = mat
		view.visibility_range_begin = begin
		view.visibility_range_end = LOD_END[i]
		begin = LOD_END[i]
		node.add_child(view)
		if i == 0:
			var body := StaticBody3D.new()
			var shape := ConcavePolygonShape3D.new()
			shape.set_faces(mesh.get_faces())
			var cs := CollisionShape3D.new()
			cs.shape = shape
			body.add_child(cs)
			node.add_child(body)
	return node

## 안마당: 누런 마른 풀이 섞인 짧은 풀. 바닥 얇은 막(얼룩)과 작은 포기를 땅 높이에 맞춰 깐다
const SEA := Vector2(0.38, -0.925)
const Yard_ := preload("res://render/dondae_yard.gdshader")

static func _yard(world: Variant, stone_mat: ShaderMaterial) -> Node3D:
	var side := Vector2(-SEA.y, SEA.x).normalized()
	var sea := SEA.normalized()
	var base_y: float = float(world.height_at(SPOT))
	var at := func(u: float, v: float, lift: float) -> Vector3:
		var d: Vector2 = side * u + sea * v
		return Vector3(d.x, float(world.height_at(SPOT + d)) - base_y + lift, d.y)
	var inside := func(u: float, v: float) -> bool:
		return v > -5.7 and pow(u / 13.0, 2.0) + pow((v + 6.4) / 12.0, 2.0) < 1.0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var step := 0.5
	for i in range(-27, 27):
		for j in range(-12, 13):
			var u: float = i * step
			var v: float = j * step
			if not inside.call(u + step * 0.5, v + step * 0.5):
				continue
			for q: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]:
				st.set_normal(Vector3.UP)
				st.set_color(Color(0, 0, 0))
				st.add_vertex(at.call(u + q.x * step, v + q.y * step, 0.025))
	var rng := RandomNumberGenerator.new()
	rng.seed = 67
	for k in 4200:
		var u := rng.randf_range(-13.0, 13.0)
		var v := rng.randf_range(-5.7, 5.6)
		if not inside.call(u, v):
			continue
		var root: Vector3 = at.call(u, v, 0.0)
		var dry := 1.0 if rng.randf() < 0.75 else 0.5
		for b in 5:
			var a := rng.randf_range(0.0, TAU)
			var out := Vector3(cos(a), 0.0, sin(a))
			var across := Vector3(-out.z, 0.0, out.x) * 0.009
			var tip: Vector3 = root + out * rng.randf_range(0.03, 0.09) + Vector3.UP * rng.randf_range(0.05, 0.13)
			for p: Vector3 in [root + across, tip, root - across]:
				st.set_normal((Vector3.UP + out * 0.4).normalized())
				st.set_color(Color(dry, rng.randf(), 0))
				st.add_vertex(p)
	var view := MeshInstance3D.new()
	view.mesh = st.commit()
	var mat := ShaderMaterial.new()
	mat.shader = Yard_
	mat.set_shader_parameter("surf_tex", stone_mat.get_shader_parameter("surf_tex"))
	view.material_override = mat
	view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	view.visibility_range_end = 90.0
	return view
