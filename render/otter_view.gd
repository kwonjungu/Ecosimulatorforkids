extends RefCounted
## u6b 우포의 수달 한 쌍. 자리와 행동은 Rust(BionBeasts step_otter), 여기는 모델·물결·흔적만.
## 섬(강화도)에는 없다. DLL 이나 모델이 없으면 아무것도 그리지 않는다.

const GameData := preload("res://core/game_data.gd")
const Region := preload("res://world/region.gd")
const CLIPS := ["idle", "walk", "run", "eat", "alert", "sleep", "swim"]  # otter.rs 의 동작 번호
const STRIDE := 8
const NEAR_M := 22.0
const SHOW_M := 120.0
const WAKE_SCALE := 1.5
const SINK_M := 0.15  # 헤엄칠 때 몸이 물낯 아래로 잠기는 깊이(otter.rs 와 같다)

var _core: Object = null
var _root: Node3D = null
var _nodes: Array = []  # 마리마다 {"dry": [near, far], "wet": [near, far], "wake": MeshInstance3D}
var _tried: Object = null

static func run(host: Node, delta: float) -> void:
	var it: Variant = host.get_meta("otters") if host.has_meta("otters") else null
	if not (it is RefCounted):
		it = preload("res://render/otter_view.gd").new()
		host.set_meta("otters", it)
	it.update(host, delta)

func update(host: Node, delta: float) -> void:
	var player: Variant = host.get("_player")
	var world: Variant = host.get("_world")
	var sim: Variant = host.get("_sim")
	if not (player is Node3D) or not (world is Object) or not (sim is Object):
		return
	if not is_instance_valid(_root):
		if _tried == world:  # 물가가 없는 땅에서는 한 번만 해 본다
			return
		_tried = world
		if not _build(host, world, (player as Node3D).position):
			return
	var at: Vector3 = (player as Node3D).position
	var rows: PackedFloat32Array = _core.call("step_otter", delta, at, int(sim.call("get_total_minutes")))
	if rows.size() != _nodes.size() * STRIDE:
		return
	for i: int in _nodes.size():
		_pose(_nodes[i], rows.slice(i * STRIDE, (i + 1) * STRIDE), at)

func _build(host: Node, world: Object, start: Vector3) -> bool:
	var ways: Variant = world.get("_waterways")
	if not (ways is Dictionary) or not (ways as Dictionary).has("region") or not ClassDB.class_exists(&"BionBeasts") or not Region._load(int(ways["region"])):
		return false
	var surface: PackedFloat32Array = (ways["river_surface"] as PackedFloat32Array).duplicate()
	var lake: PackedByteArray = ways["lake_mask"]
	for i: int in surface.size():
		if lake[i] == 0:
			surface[i] = NAN
	var core: Object = ClassDB.instantiate(&"BionBeasts")
	if not core.has_method("configure_otter") or not bool(core.call("configure_otter", Region._cover, Region._h, surface, int(world.get("_seed")), Vector2(start.x, start.z))):
		return false
	_core = core
	_root = Node3D.new()
	_root.name = "Otters"
	host.add_child(_root)
	_nodes.clear()
	for i: int in 2:
		var one := {"dry": [_model("beast_otter_lod0"), _model("beast_otter_lod1")], "wet": [_model("beast_otter_wet_lod0"), _model("beast_otter_wet_lod1")], "wake": _wake()}
		_nodes.append(one)
	_lay_traces(core.call("otter_traces"))
	return true

func _model(file: String) -> Node3D:
	var scene: Resource = GameData._asset("res://assets/models/%s.glb" % file)
	if not (scene is PackedScene):
		return null
	var node: Node3D = (scene as PackedScene).instantiate()
	node.visible = false
	_root.add_child(node)
	for anim: Node in node.find_children("*", "AnimationPlayer", true, false):
		for name: String in (anim as AnimationPlayer).get_animation_list():
			(anim as AnimationPlayer).get_animation(name).loop_mode = Animation.LOOP_LINEAR
	return node

# 헤엄칠 때 뒤로 벌어지는 V 물결
func _wake() -> MeshInstance3D:
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	for side: float in [-1.0, 1.0]:
		var a := Vector3(side * 0.06, 0.0, 0.05)
		var b := Vector3(side * 0.75, 0.0, 2.2)
		var c := Vector3(side * 0.6, 0.0, 2.25)
		for pair: Array in [[a, 0.75], [b, 0.0], [c, 0.08]]:
			verts.append(pair[0])
			colors.append(Color(0.92, 0.94, 0.93, pair[1]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	mat.roughness = 0.2
	mat.render_priority = 2  # 물낯보다 나중에 그린다
	mesh.surface_set_material(0, mat)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.scale = Vector3(WAKE_SCALE, 1.0, WAKE_SCALE)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visible = false
	_root.add_child(node)
	return node

func _pose(one: Dictionary, row: PackedFloat32Array, player: Vector3) -> void:
	var at := Vector3(row[0], row[2], row[1])
	var far := Vector2(at.x, at.z).distance_to(Vector2(player.x, player.z))
	var seen := row[6] > 0.5 and far < SHOW_M
	var use: Array = one["wet"] if row[7] > 0.5 and (one["wet"] as Array)[0] != null else one["dry"]
	var pick: Node3D = use[0] if far < NEAR_M or use[1] == null else use[1]
	for set_name: String in ["dry", "wet"]:
		for node: Variant in one[set_name]:
			if node == null:
				continue
			var shown: bool = seen and node == pick
			(node as Node3D).visible = shown
			if not shown:
				continue
			(node as Node3D).position = at
			(node as Node3D).rotation.y = row[3]
			for anim: Node in (node as Node3D).find_children("*", "AnimationPlayer", true, false):
				for name: String in (anim as AnimationPlayer).get_animation_list():
					if name.begins_with(CLIPS[int(row[4])]) and (anim as AnimationPlayer).current_animation != name:
						(anim as AnimationPlayer).play(name, 0.25)
	var wake: MeshInstance3D = one["wake"]
	wake.visible = seen and int(row[4]) == 6 and row[5] > 0.0
	if wake.visible:
		wake.position = at + Vector3(0.0, SINK_M + 0.035, 0.0)  # 물결이 물낯 위에 뜬다
		wake.rotation.y = row[3]

# 흔적: 눈에 띄는 납작한 돌 위의 똥, 그 곁 진흙의 발자국
func _lay_traces(data: PackedFloat32Array) -> void:
	var ball := SphereMesh.new()
	ball.radius = 0.5
	ball.height = 1.0
	ball.radial_segments = 7
	ball.rings = 4
	var colour := func(c: Color) -> StandardMaterial3D:
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = 1.0
		return m
	var stone_mat: StandardMaterial3D = colour.call(Color(0.25, 0.24, 0.21))
	var spraint_mat: StandardMaterial3D = colour.call(Color(0.17, 0.19, 0.15))
	var print_mat: StandardMaterial3D = colour.call(Color(0.13, 0.10, 0.07))
	var blob := func(parent: Node3D, at: Vector3, size: Vector3, mat: StandardMaterial3D) -> MeshInstance3D:
		var node := MeshInstance3D.new()
		node.mesh = ball
		node.material_override = mat
		node.position = at
		node.scale = size
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(node)
		return node
	for i: int in range(0, data.size(), 4):
		var rnd := RandomNumberGenerator.new()
		rnd.seed = int(data[i + 3]) + i
		var ground := Vector3(data[i], data[i + 2], data[i + 1])
		var stone := Node3D.new()
		stone.name = "OtterStone%d" % (i / 4)
		stone.position = ground
		stone.rotation.y = rnd.randf() * TAU
		_root.add_child(stone)
		blob.call(stone, Vector3(0.0, 0.04, 0.0), Vector3(0.46, 0.2, 0.34), stone_mat)  # 꼭대기 0.14 m
		for k: int in 7:
			var spot := Vector3(rnd.randf_range(-0.05, 0.05), 0.142, rnd.randf_range(-0.04, 0.04))
			(blob.call(stone, spot, Vector3(0.045, 0.018, 0.022), spraint_mat) as Node3D).rotation.y = rnd.randf() * TAU
		for k: int in 3:  # 둘레의 작은 돌: 매끈한 알처럼 보이지 않게
			var side := Vector3(rnd.randf_range(-0.22, 0.22), 0.01, (0.17 + rnd.randf() * 0.08) * (1.0 if k % 2 == 0 else -1.0))
			(blob.call(stone, side, Vector3(0.18, 0.09, 0.13) * rnd.randf_range(0.6, 1.1), stone_mat) as Node3D).rotation.y = rnd.randf() * TAU
		for k: int in 8:  # 물갈퀴 발자국
			var step := Vector3(0.38 + k * 0.17, 0.004, (0.07 if k % 2 == 0 else -0.07) + rnd.randf_range(-0.02, 0.02))
			blob.call(stone, step, Vector3(0.062, 0.008, 0.055), print_mat)
