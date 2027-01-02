extends RefCounted
## t84 고라니 다섯과 멧돼지 세 마리. 자리와 행동은 Rust(BionBeasts), 여기는 모델을 세우고 땅 높이에 붙여 동작을 튼다.
## DLL 이나 모델이 없으면 아무것도 그리지 않는다.

const GameData := preload("res://core/game_data.gd")
const Grid := preload("res://core/grid.gd")
const CLIPS := ["idle", "walk", "run", "eat", "alert", "sleep"]  # native/animals/src/mammals.rs 와 같은 차례
# 종 0 암고라니, 1 수고라니, 2 새끼, 3 어미 멧돼지, 4 어린 멧돼지. walk, run 은 클립 한 바퀴의 땅 빠르기(m/s)
const KINDS := [
	{"model": "beast_deer", "scale": 1.0, "walk": 0.9, "run": 4.2},
	{"model": "beast_buck", "scale": 1.0, "walk": 0.9, "run": 4.2},
	{"model": "beast_deer", "scale": 0.72, "walk": 0.9, "run": 4.2},
	{"model": "beast_boar", "scale": 1.0, "walk": 0.9, "run": 4.0},
	{"model": "beast_boar", "scale": 0.55, "walk": 0.9, "run": 4.0},
]
# t76 작은 짐승: 5 다람쥐, 6 너구리, 7 고양이(mammals.rs SMALL). walk, run 은 클립 한 바퀴의 땅 빠르기
const SMALL_KINDS := {
	5: {"model": "beast_chipmunk", "scale": 1.0, "walk": 0.7, "run": 1.6, "show": 35.0},
	6: {"model": "beast_raccoondog", "scale": 1.0, "walk": 0.6, "run": 2.6, "show": 110.0},
	7: {"model": "beast_cat", "scale": 1.0, "walk": 0.7, "run": 2.2, "show": 70.0},
}
const SMALL_ORDER := [5, 5, 5, 5, 6, 6, 7, 7]
const NEAR_M := 22.0    # 이 안은 자세한 모델
const SHOW_M := 160.0   # 이 밖은 그리지 않고 동작도 멈춘다
const DRY_M := 1.2      # 이보다 낮은 땅에는 가지 않는다

var rows := PackedFloat32Array()
var step_usec := 0
var _core: Object = null
var _root: Node3D = null
var _nodes: Array = []   # 마리마다 {near, far, kind}
var _home := Vector2.ZERO
var small := PackedFloat32Array()
var _little: Array = []   # 마리마다 {near, far, kind}

static func run(host: Node, delta: float) -> void:
	var it: Variant = host.get_meta("beasts") if host.has_meta("beasts") else null
	if not (it is RefCounted):
		it = load_self()
		host.set_meta("beasts", it)
	it.update(host, delta)
	preload("res://render/otter_view.gd").run(host, delta)
	preload("res://render/upo_birds.gd").run(host, delta)
	preload("res://render/rain_soak.gd").run(host, delta)

static func load_self() -> RefCounted:
	return preload("res://render/beasts.gd").new()

func update(host: Node, delta: float) -> void:
	var player: Variant = host.get("_player")
	var world: Variant = host.get("_world")
	var sim: Variant = host.get("_sim")
	if not (player is Node3D) or not (world is Object) or not (sim is Object) or not host.has_meta("homestead_paths"):
		return
	if not is_instance_valid(_root) and not _build(host, world):
		return
	var began := Time.get_ticks_usec()
	var at: Vector3 = (player as Node3D).position
	rows = _core.call("step", delta, at, int(sim.call("get_total_minutes")))
	step_usec = Time.get_ticks_usec() - began
	if _core.has_method("step_small"):
		small = _core.call("step_small", delta, at, int(sim.call("get_total_minutes")))
		if small.size() == _little.size() * 7:
			for i: int in _little.size():
				_show_small(i, world, Vector2(at.x, at.z))
	if rows.size() != _nodes.size() * 6:
		return
	for i: int in _nodes.size():
		_show(i, world, Vector2(at.x, at.z))

func _build(host: Node, world: Object) -> bool:
	if not ClassDB.class_exists(&"BionBeasts"):
		return false
	var biomes: Variant = world.get("_biomes")
	var marks: Variant = world.get("_landmarks")
	if not (biomes is Dictionary) or not (marks is Dictionary) or not (biomes as Dictionary).has("biome_ids"):
		return false
	var cell: Variant = (marks as Dictionary).get("landmarks", {}).get("settlement")
	if not (cell is Vector2i):
		return false
	_home = Grid.cell_center(cell)
	var paths := PackedVector2Array()
	for meta: String in ["homestead_paths", "landmark_trails_paths"]:
		var all: Dictionary = host.get_meta(meta) if host.has_meta(meta) else {}
		var keys: Array = all.keys()
		keys.sort()
		for key: Variant in keys:
			var line: PackedVector2Array = all[key]
			for k: int in range(1, line.size()):  # 8 m 안쪽 간격으로 촘촘히
				var n := maxi(1, int(ceil(line[k - 1].distance_to(line[k]) / 8.0)))
				for j: int in n:
					paths.append(line[k - 1].lerp(line[k], float(j) / float(n)))
	_core = ClassDB.instantiate(&"BionBeasts")
	if not bool(_core.call("configure", {"seed": int(world.get("_seed")), "biome": dry_cells(world, biomes["biome_ids"]), "paths": paths, "home": _home})):
		return false
	_root = Node3D.new()
	_root.name = "Beasts"
	host.add_child(_root)
	_nodes.clear()
	for kind: int in [0, 2, 1, 1, 0, 3, 4, 4]:  # mammals.rs KIND 와 같다
		var one := {"kind": kind, "near": _model(String(KINDS[kind]["model"]) + "_lod0", KINDS[kind]), "far": _model(String(KINDS[kind]["model"]) + "_lod1", KINDS[kind])}
		_nodes.append(one)
	_little.clear()
	for kind: int in SMALL_ORDER:
		var file := String(SMALL_KINDS[kind]["model"])
		_little.append({"kind": kind, "near": _model(file + "_lod0", SMALL_KINDS[kind]), "far": _model(file + "_lod1", SMALL_KINDS[kind])})
	_lay_traces(world, _core.call("traces"))
	return true

## 16 m 칸의 가운데나 네 귀퉁이 쪽이 낮거나(밀물이 드는 갯벌) 물이면 바다(255)로 친다
static func dry_cells(world: Object, ids: PackedByteArray) -> PackedByteArray:
	var out := ids.duplicate()
	for i: int in out.size():
		if out[i] == 255:
			continue
		var at := Grid.cell_center(Grid.id_to_cell(i))
		for off: Vector2 in [Vector2.ZERO, Vector2(6, 6), Vector2(-6, 6), Vector2(6, -6), Vector2(-6, -6)]:
			var p := at + off
			var wet := float(world.call("height_at", p)) < DRY_M
			if not wet and world.has_method("water_at"):
				wet = String((world.call("water_at", p, 720) as Dictionary).get("kind", "DRY")) != "DRY"
			if wet:
				out[i] = 255
				break
	return out

func _model(file: String, kind: Dictionary) -> Node3D:
	var scene: Resource = GameData._asset("res://assets/models/%s.glb" % file)
	if not (scene is PackedScene):
		return null
	var node: Node3D = (scene as PackedScene).instantiate()
	node.scale = Vector3.ONE * float(kind["scale"])
	node.visible = false
	_root.add_child(node)
	var anim: AnimationPlayer = _player_of(node)
	if anim != null:
		for name: String in anim.get_animation_list():
			anim.get_animation(name).loop_mode = Animation.LOOP_LINEAR
	return node

static func _player_of(node: Node) -> AnimationPlayer:
	var found: Array[Node] = node.find_children("*", "AnimationPlayer", true, false)
	return null if found.is_empty() else found[0] as AnimationPlayer

func _show(i: int, world: Object, here: Vector2) -> void:
	var base := i * 6
	_pose(_nodes[i], KINDS[int(_nodes[i]["kind"])], SHOW_M, true, Vector2(rows[base], rows[base + 1]), rows[base + 2], int(rows[base + 3]), rows[base + 4], world, here)

func _show_small(i: int, world: Object, here: Vector2) -> void:
	var base := i * 7
	var kind: Dictionary = SMALL_KINDS[int(_little[i]["kind"])]
	_pose(_little[i], kind, float(kind["show"]), small[base + 6] > 0.5, Vector2(small[base], small[base + 1]), small[base + 2], int(small[base + 3]), small[base + 4], world, here)

func _pose(one: Dictionary, kind: Dictionary, show_m: float, seen: bool, xz: Vector2, yaw: float, what: int, speed: float, world: Object, here: Vector2) -> void:
	var far := xz.distance_to(here)
	var use: Node3D = one["near"] if far < NEAR_M or one["far"] == null else one["far"]
	for node: Variant in [one["near"], one["far"]]:
		if node == null:
			continue
		var shown: bool = seen and node == use and far < show_m
		(node as Node3D).visible = shown
		var anim := _player_of(node)
		if anim == null:
			continue
		if not shown:
			anim.pause()
			continue
		var clip: String = CLIPS[what]
		var pace := 1.0
		if clip == "walk" or clip == "run":  # 발이 미끄러지지 않게 걸음을 빠르기에 맞춘다
			pace = speed / (float(kind[clip]) * float(kind["scale"]))
		var full := _clip_name(anim, clip)
		if full == "" and clip == "walk":
			full = _clip_name(anim, "hop")  # 다람쥐는 걷지 않고 깡충 뛴다
		if full != "" and (anim.current_animation != full or not anim.is_playing()):
			anim.play(full, 0.25)
		anim.speed_scale = pace
		(node as Node3D).position = Vector3(xz.x, float(world.call("height_at", xz)), xz.y)
		(node as Node3D).rotation.y = yaw

static func _clip_name(anim: AnimationPlayer, clip: String) -> String:
	for name: String in anim.get_animation_list():
		if name.begins_with(clip):
			return name
	return ""

# 흔적: 0 파헤친 흙, 1 진흙 자리, 2 두 갈래 발자국, 3 눌린 풀자리, 4 콩알 똥
func _lay_traces(world: Object, data: PackedFloat32Array) -> void:
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var ground := func(p: Vector2, lift: float) -> Vector3:
		return Vector3(p.x, float(world.call("height_at", p)) + lift, p.y)
	var tri := func(a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
		for v: Vector3 in [a, b, c]:
			verts.append(v)
			colors.append(color)
	# 가장자리가 들쭉날쭉한 얼룩. high 가 있으면 가운데가 솟은 흙덩이
	var put := func(center: Vector2, rx: float, rz: float, yaw: float, lift: float, color: Color, ragged: float, salt: int, high: float = 0.004) -> void:
		var points := 16 if rx > 0.1 else 7
		var rim: Array[Vector3] = []
		for k: int in points:
			var a := TAU * float(k) / float(points)
			var r := 1.0 - ragged * float(hash(Vector2i(salt, k)) % 1000) / 1000.0
			rim.append(ground.call(center + Vector2(cos(a) * rx * r, sin(a) * rz * r).rotated(-yaw), lift))
		for k: int in points:
			tri.call(ground.call(center, lift + high), rim[k], rim[(k + 1) % points], color.darkened(0.12 * float(hash(Vector2i(k, salt)) % 100) / 100.0))
	for i: int in range(0, data.size(), 5):
		var kind := int(data[i])
		var at := Vector2(data[i + 1], data[i + 2])
		var yaw := data[i + 3]
		var size := data[i + 4]
		var forward := Vector2(-sin(yaw), -cos(yaw))
		var rnd := RandomNumberGenerator.new()
		rnd.seed = hash(Vector2(at.x, at.y))
		var spot := func(radius: float) -> Vector2:
			return at + Vector2.from_angle(rnd.randf() * TAU) * radius * sqrt(rnd.randf())
		if kind == 0:  # 파헤친 흙: 젖은 속흙 위에 뒤집힌 덩이와 낙엽
			put.call(at, size * 0.55, size * 0.4, yaw, 0.03, Color(0.19, 0.12, 0.07), 0.6, i)
			for k: int in 46:
				var r := rnd.randf_range(0.03, 0.09)
				put.call(spot.call(size * 0.62), r, r * 0.7, rnd.randf() * TAU, 0.035, Color(0.3, 0.2, 0.11) if k % 3 else Color(0.5, 0.35, 0.16), 0.5, i + k, r * 0.6)
		elif kind == 1:  # 진흙 자리: 젖은 웅덩이와 튄 흙
			put.call(at, 0.65, 0.48, yaw, 0.025, Color(0.24, 0.19, 0.13), 0.55, i)
			put.call(at, 0.34, 0.26, yaw, 0.035, Color(0.14, 0.11, 0.08), 0.4, i + 1)
			for k: int in 30:
				var r := rnd.randf_range(0.015, 0.05)
				put.call(spot.call(0.95), r, r * 0.8, rnd.randf() * TAU, 0.032, Color(0.22, 0.17, 0.11), 0.4, i + k, r * 0.5)
		elif kind == 2:  # 두 갈래 발자국: 밟힌 진흙 테 안에 두 쪽
			put.call(at, 0.055, 0.065, yaw, 0.028, Color(0.33, 0.25, 0.16), 0.3, i)
			for side: float in [-0.018, 0.018]:
				put.call(at + Vector2(-forward.y, forward.x) * side, 0.014, 0.036, yaw, 0.036, Color(0.07, 0.05, 0.03), 0.0, i)
		elif kind == 3:  # 누운 자리: 한쪽으로 눌려 둥글게 누운 마른 풀
			for k: int in 170:
				var a := rnd.randf() * TAU
				var r := sqrt(rnd.randf())
				var mid := at + Vector2(cos(a) * 0.55 * r, sin(a) * 0.4 * r)
				var along := Vector2(-sin(a), cos(a)).rotated(rnd.randf_range(-0.35, 0.35)) * rnd.randf_range(0.07, 0.15)
				var wide := along.orthogonal().normalized() * 0.006
				var lift := 0.02 + rnd.randf() * 0.04
				tri.call(ground.call(mid - along + wide, lift), ground.call(mid - along - wide, lift), ground.call(mid + along, lift + 0.01),
					Color(0.62, 0.54, 0.29).lerp(Color(0.38, 0.4, 0.18), rnd.randf()))
		else:  # 콩알 똥 무더기
			for k: int in 34:
				put.call(spot.call(0.11), 0.008, 0.011, rnd.randf() * TAU, 0.022, Color(0.08, 0.055, 0.03), 0.0, i + k, 0.012)
	if verts.is_empty():
		return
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
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, mat)
	var node := MeshInstance3D.new()
	node.name = "BeastTraces"
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(node)
