extends RefCounted
## u6 우포의 새(10월 초). 자리와 행동은 Rust(BionBeasts step_upo_birds), 여기는 모델과 물결만.
## 섬(강화도)에는 없다. 셰이더와 버퍼 꼴은 t74 작은 생물(small_life.gd)의 것을 그대로 쓴다.

const GameData := preload("res://core/game_data.gd")
const Region := preload("res://world/region.gd")
const SmallLife := preload("res://render/small_life.gd")
const NEAR_M := 28.0
const WAKES := 100  # upo_buffer 의 새 물결
const SPLASHES := 101  # 잉어가 튄 둥근 물결
const SHOW_M := 250.0  # 이 밖의 새는 한 점도 안 된다
const MAX_KINDS := 6  # 물결 둘과 합쳐 묶음 여덟 개 안
const WAKE_ALPHA := 0.22  # 새의 물결은 옅고 짧다(1.1 m)
## [모델 이름, 마리 수(upo.rs COUNT), t74 의 어느 새 꼴, 크기 배율]
const KINDS := [["spotbill", 24, "spotbill", 1.0], ["mallard", 5, "spotbill", 0.97], ["mallardf", 5, "spotbill", 0.9], ["teal", 10, "spotbill", 0.6],
	["coot", 7, "spotbill", 0.64], ["grebe", 4, "spotbill", 0.5], ["greategret", 5, "egret", 1.45],
	["moorhen", 3, "spotbill", 0.55], ["goose", 9, "spotbill", 1.4], ["goosel", 4, "spotbill", 1.4],
	["ibis", 4, "egret", 1.35], ["snakehead", 2, "spotbill", 0.4]]

var _core: Object = null
var _root: Node3D = null
var _draw: Array = []  # 종마다 [가까운 것, 먼 것]
var _wake: MultiMeshInstance3D = null
var _tried: Object = null
var _splash: MultiMeshInstance3D = null

static func run(host: Node, delta: float) -> void:
	var it: Variant = host.get_meta("upo_birds") if host.has_meta("upo_birds") else null
	if not (it is RefCounted):
		it = preload("res://render/upo_birds.gd").new()
		host.set_meta("upo_birds", it)
	it.update(host, delta)

func update(host: Node, delta: float) -> void:
	var player: Variant = host.get("_player")
	var world: Variant = host.get("_world")
	if not (player is Node3D) or not (world is Object):
		return
	if not is_instance_valid(_root):
		if _tried == world:
			return
		_tried = world
		if not _build(host, world, (player as Node3D).position):
			return
	var at: Vector3 = (player as Node3D).position
	var speed := 0.0
	if player is CharacterBody3D:
		speed = Vector2((player as CharacterBody3D).velocity.x, (player as CharacterBody3D).velocity.z).length()
	var sim: Variant = host.get("_sim")
	if sim is Object and (sim as Object).has_method("get_total_minutes"):
		var total := int((sim as Object).call("get_total_minutes"))
		_core.call("set_upo_clock", total / 1440, total % 1440)
	_core.call("step_upo_birds", delta, at, speed >= 0.3 and speed < 1.3)
	var found: Array = []
	for i: int in KINDS.size():
		var near := INF
		var buf: PackedFloat32Array = _core.call("upo_buffer", i)
		for k: int in range(0, buf.size(), 16):
			if buf[k + 5] > 0.5:
				near = minf(near, Vector2(buf[k + 3] - at.x, buf[k + 11] - at.z).length())
		found.append([near, i, buf])
	found.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for rank: int in found.size():
		var near: float = found[rank][0]
		var use := 0 if near < NEAR_M else 1
		for lod: int in 2:
			var node: MultiMeshInstance3D = _draw[found[rank][1]][lod]
			node.visible = lod == use and near < SHOW_M and rank < MAX_KINDS
			if node.visible:
				_fill(node, found[rank][2], 16, at)
	_fill(_wake, _core.call("upo_buffer", WAKES), 12, at)
	_fill(_splash, _core.call("upo_buffer", SPLASHES), 16, at)

func _fill(node: MultiMeshInstance3D, buf: PackedFloat32Array, stride: int, at: Vector3) -> void:
	var mm := node.multimesh
	if buf.is_empty() or buf.size() > mm.instance_count * stride:
		mm.visible_instance_count = 0
		return
	mm.visible_instance_count = buf.size() / stride
	var full := buf.duplicate()
	full.resize(mm.instance_count * stride)
	mm.buffer = full
	node.custom_aabb = AABB(at - Vector3(1100, 60, 1100), Vector3(2200, 120, 2200))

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
	if not core.has_method("configure_upo_birds") or not bool(core.call("configure_upo_birds", Region._cover, Region._h, surface, int(world.get("_seed")), Vector2(start.x, start.z))):
		return false
	_core = core
	_root = Node3D.new()
	_root.name = "UpoBirds"
	host.add_child(_root)
	var meshes := {}
	for path: String in ["res://assets/smalllife/villagebirds.glb", "res://assets/smalllife/upobirds.glb"]:
		var scene: Resource = GameData._asset(path)
		if scene is PackedScene:
			var tree: Node = (scene as PackedScene).instantiate()
			for n: Node in tree.find_children("*", "MeshInstance3D", true, false):
				meshes[String(n.name)] = (n as MeshInstance3D).mesh
			tree.free()
	var dresser: RefCounted = SmallLife.new()
	_draw.clear()
	for k: Array in KINDS:
		var like: String = k[2]
		var form: Array = SmallLife.FORMS[like]
		var sized := [form[0], (form[1] as Vector3) * float(k[3]), (form[2] as Vector3) * float(k[3])]
		var pair: Array = []
		for lod: String in ["_lod0", "_lod1"]:
			var mesh: Variant = meshes.get(String(k[0]) + lod)
			dresser.call("_dress", mesh, sized, SmallLife.BIRD_MOVES[like])
			pair.append(_many(String(k[0]) + lod, mesh, int(k[1]), true))
		_draw.append(pair)
	var ripple := _ripple()
	_wake = _many("wake", ripple, 40, false)
	_splash = _many("splash", _ring(), 4, false)
	_splash.multimesh.instance_count = 0
	_splash.multimesh.use_colors = true
	_splash.multimesh.instance_count = 4
	_splash.visible = true
	return true

# 헤엄치는 새 뒤의 옅은 V: 끝으로 갈수록 사라진다
func _ripple() -> ArrayMesh:
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	for side: float in [-1.0, 1.0]:
		var head := Vector3(side * 0.05, 0.0, -0.08)
		var mid := Vector3(side * 0.24, 0.0, -0.55)
		var tail := Vector3(side * 0.42, 0.0, -1.1)
		var wide := Vector3(side * 0.07, 0.0, 0.0)
		for pair: Array in [[head, 0.0], [mid - wide, 0.0], [mid, 1.0], [head, 0.0], [mid, 1.0], [mid + wide, 0.0], [mid - wide, 0.0], [tail, 0.0], [mid, 1.0], [mid, 1.0], [tail, 0.0], [mid + wide, 0.0]]:
			verts.append(pair[0])
			colors.append(Color(0.78, 0.82, 0.84, float(pair[1]) * WAKE_ALPHA))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = colors
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.4
	mat.render_priority = 2
	mesh.surface_set_material(0, mat)
	return mesh

# 둥근 물결: 가는 동심원 셋. 줄마다 안팎은 투명, 가운데 선만 옅게. 안쪽일수록 더 옅다
const RINGS := [[1.0, 0.34], [0.68, 0.24], [0.40, 0.15]]
const LINE := 0.018
func _ring() -> ArrayMesh:
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	for ring: Array in RINGS:
		var radii := [float(ring[0]) - LINE, float(ring[0]), float(ring[0]) + LINE]
		for i: int in 32:
			var a := Vector3(cos(i * TAU / 32.0), 0.0, sin(i * TAU / 32.0))
			var b := Vector3(cos((i + 1) * TAU / 32.0), 0.0, sin((i + 1) * TAU / 32.0))
			for band: int in 2:
				var inner := 0.0 if band == 0 else 1.0
				for pair: Array in [[a * radii[band], inner], [a * radii[band + 1], 1.0 - inner], [b * radii[band + 1], 1.0 - inner], [a * radii[band], inner], [b * radii[band + 1], 1.0 - inner], [b * radii[band], inner]]:
					verts.append(pair[0])
					colors.append(Color(0.8, 0.84, 0.86, float(pair[1]) * float(ring[1])))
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
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.render_priority = 2
	mesh.surface_set_material(0, mat)
	return mesh

func _many(label: String, mesh: Variant, count: int, custom: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = custom
	mm.instance_count = count
	mm.mesh = mesh
	var node := MultiMeshInstance3D.new()
	node.name = label
	node.multimesh = mm
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visible = label == "wake"
	_root.add_child(node)
	return node
