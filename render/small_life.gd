extends RefCounted
## 작은 생물(t59b, t74): 참새 떼, 잠자리, 메뚜기, 마을·물새. 계산은 Rust(BionLife), 여기는 땅 높이와 앉을 자리를 건네고 MultiMesh 에 넣는다.
## DLL 이나 모델이 없으면 아무것도 그리지 않는다.

const GameData := preload("res://core/game_data.gd")
const Patches := preload("res://world/scatter_patches.gd")
const Biomes := preload("res://world/biomes.gd")
const SHADER := preload("res://render/shaders/small_life.gdshader")
const MODELS := "res://assets/smalllife/smalllife.glb"
const BIRDS := "res://assets/smalllife/villagebirds.glb"
const Voice := preload("res://render/bird_voice.gd")
const Geese := preload("res://render/far_geese.gd")
const Spots := preload("res://render/bug_spots.gd")
const BUGS := "res://assets/smalllife/bugs.glb"
## 손톱만 한 것은 이 밖에서는 안 그린다(m)
const TINY_M := 14.0
const NEST_TREE_M := 9.0   # 둥지 나무의 키
const FRESH: Array[String] = ["RIVER", "LAKE", "FRESHWATER", "WETLAND"]
const WATER_SIDE := 45    # 민물 자리를 찾는 격자 45 x 45, 2.5 m (110 m)
const WATER_STEP_M := 2.5
const WATER_PER_FRAME := 12
const STEP_M := 4.0
const SIDE := 49          # 땅 창 192 m
const RECENTER_M := 24.0
const PER_FRAME := 24     # 땅 꼭짓점 읽기를 여러 프레임에 나눈다(첫 창은 200씩)
const SCAN_PER_FRAME := 80   # 앉을 자리를 찾을 때 한 프레임에 보는 묶음·포기 수(200을 넘기지 않는다)
const SCAN_M := 34.0
const NEAR_LOD_M := 9.0   # 가까워질 때 9 m, 멀어질 때 11 m 에서 바꾼다(경계에서 깜빡이지 않게)
const FAR_LOD_M := 11.0

# 서식지는 world/biomes.gd BIOMES 의 번호
const KINDS := [
	{"id": "sparrow", "rule": "flock", "count": 10, "radius_m": 32.0, "flee_m": 12.0, "sneak_m": 5.0, "from_h": 6, "to_h": 18, "habitat": [3]},
	{"id": "reddragonfly", "rule": "hover", "count": 6, "radius_m": 24.0, "flee_m": 1.8, "sneak_m": 0.6, "from_h": 9, "to_h": 17, "habitat": [3, 6]},
	{"id": "skimmer", "rule": "hover", "count": 4, "radius_m": 30.0, "flee_m": 2.2, "sneak_m": 0.8, "from_h": 9, "to_h": 17, "habitat": [6, 2, 3]},
	{"id": "grasshopper", "rule": "hopper", "count": 18, "radius_m": 20.0, "flee_m": 2.0, "sneak_m": 0.7, "from_h": 6, "to_h": 19, "habitat": [3]},
	{"id": "ricehopper", "rule": "hopper", "count": 24, "radius_m": 18.0, "flee_m": 1.9, "sneak_m": 0.7, "from_h": 6, "to_h": 19, "habitat": [3, 6]},
	{"id": "magpie", "rule": "flock", "gait": "stride", "count": 3, "radius_m": 55.0, "flee_m": 9.0, "sneak_m": 4.0, "from_h": 6, "to_h": 18, "habitat": [3, 4]},
	{"id": "turtledove", "rule": "flock", "gait": "walk", "count": 2, "radius_m": 45.0, "flee_m": 9.0, "sneak_m": 3.5, "from_h": 6, "to_h": 18, "habitat": [4, 3]},
	{"id": "tit", "rule": "flock", "gait": "branch", "count": 6, "radius_m": 35.0, "flee_m": 4.0, "sneak_m": 2.0, "from_h": 6, "to_h": 18, "habitat": [4]},
	{"id": "spotbill", "rule": "swim", "count": 4, "radius_m": 55.0, "flee_m": 14.0, "sneak_m": 7.0, "from_h": 5, "to_h": 19, "habitat": [6]},
	{"id": "egret", "rule": "wade", "count": 2, "radius_m": 55.0, "flee_m": 14.0, "sneak_m": 7.0, "from_h": 6, "to_h": 18, "habitat": [6]},
	{"id": "spider", "rule": "perch", "count": 3, "radius_m": 18.0, "flee_m": 0.4, "sneak_m": 0.2, "from_h": 0, "to_h": 24, "habitat": []},
	{"id": "bee", "rule": "visit", "count": 5, "radius_m": 14.0, "flee_m": 0.9, "sneak_m": 0.3, "from_h": 9, "to_h": 17, "habitat": []},
	{"id": "ladybird", "rule": "climb", "count": 4, "radius_m": 10.0, "flee_m": 0.5, "sneak_m": 0.2, "from_h": 8, "to_h": 18, "habitat": []},
	{"id": "ant", "rule": "trail", "count": 24, "radius_m": 14.0, "flee_m": 0.3, "sneak_m": 0.2, "from_h": 7, "to_h": 19, "habitat": []},
	{"id": "snail", "rule": "crawl", "count": 4, "radius_m": 12.0, "flee_m": 0.3, "sneak_m": 0.2, "from_h": 0, "to_h": 24, "habitat": []},
	{"id": "strider", "rule": "skate", "count": 8, "radius_m": 16.0, "flee_m": 1.2, "sneak_m": 0.5, "from_h": 7, "to_h": 18, "habitat": []},
	{"id": "mantis", "rule": "perch", "count": 2, "radius_m": 14.0, "flee_m": 0.5, "sneak_m": 0.2, "from_h": 8, "to_h": 19, "habitat": []},
	{"id": "cricket", "rule": "perch", "count": 6, "radius_m": 22.0, "flee_m": 1.2, "sneak_m": 0.4, "from_h": 17, "to_h": 5, "habitat": []},
	{"id": "treefrog", "rule": "perch", "count": 4, "radius_m": 20.0, "flee_m": 0.8, "sneak_m": 0.3, "from_h": 0, "to_h": 24, "habitat": []},
]
## 몸이 큰 새는 가까운 모델을 더 멀리까지 쓴다(m)
const LOD_M := {"magpie": 24.0, "turtledove": 20.0, "spotbill": 28.0, "egret": 28.0, "tit": 10.0,
	"spider": 2.5, "bee": 2.5, "ladybird": 1.5, "ant": 1.5, "snail": 3.0, "strider": 2.5, "mantis": 3.0, "cricket": 2.5, "treefrog": 3.0}
## 날갯짓 빠르기(rad/s), 걸을 때 머리를 내미는 거리, 꼬리 까딱임
const BIRD_MOVES := {"sparrow": [75.0, 0.0, 0.0], "magpie": [28.0, 0.006, 0.28], "turtledove": [40.0, 0.016, 0.0], "tit": [80.0, 0.0, 0.08], "spotbill": [32.0, 0.01, 0.0], "egret": [16.0, 0.02, 0.0]}
const FORMS := {"sparrow": [0, Vector3(0.022, 0.066, 0.0), Vector3(0.0, 0.032, 0.0)],
	"reddragonfly": [1, Vector3(0.0028, 0.0135, 0.0075), Vector3.ZERO], "skimmer": [1, Vector3(0.0035, 0.0169, 0.0094), Vector3.ZERO],
	"grasshopper": [2, Vector3(0.0018, 0.0141, 0.006), Vector3(0.0042, 0.0081, 0.0018)], "ricehopper": [2, Vector3(0.0011, 0.0087, 0.0037), Vector3(0.0026, 0.005, 0.0011)],
	"magpie": [0, Vector3(0.039, 0.184, 0.0), Vector3(0.0, 0.112, -0.005)], "turtledove": [0, Vector3(0.037, 0.132, 0.0), Vector3(0.0, 0.074, -0.004)],
	"tit": [0, Vector3(0.020, 0.067, 0.0), Vector3(0.0, 0.030, -0.002)], "spotbill": [0, Vector3(0.072, 0.195, 0.0), Vector3(0.0, 0.100, -0.010)],
	"egret": [0, Vector3(0.046, 0.330, 0.0), Vector3(0.0, 0.258, -0.015)],
	"spider": [4, Vector3.ZERO, Vector3(0.0, 0.004, 0.0)], "bee": [3, Vector3(0.0013, 0.0066, 0.0013), Vector3.ZERO],
	"ladybird": [3, Vector3.ZERO, Vector3.ZERO], "ant": [3, Vector3.ZERO, Vector3.ZERO], "snail": [5, Vector3.ZERO, Vector3.ZERO],
	"strider": [3, Vector3.ZERO, Vector3.ZERO], "mantis": [6, Vector3(0.0, 0.0315, 0.022), Vector3.ZERO],
	"cricket": [5, Vector3.ZERO, Vector3.ZERO], "treefrog": [5, Vector3.ZERO, Vector3.ZERO]}
const WING_SHADER := preload("res://render/shaders/small_life_wing.gdshader")

var step_usec := 0
var seat_usec := 0    # 자리 찾기가 가장 오래 걸린 프레임
var update_usec := 0  # update 전체에서 가장 오래 걸린 프레임
var _roofs := PackedVector3Array()
var _roofs_done := false
var _keys: Array = []   # 묶음은 열쇠만 쥔다. 묶음째 쥐면 식물 쪽이 새로 만들 때 옛것을 놓는 값(5 ms)을 우리가 낸다
var _view_groups: Object = null
var _group := 0
var _items: Array = []
var _item := 0
var _kind := ""
var _top := 0.0
var _scanning := false
var _core: Object = null
var _root: Node3D = null
var _draw := {}
var _center := Vector2.INF
var _next := Vector2.INF
var _h := PackedFloat32Array()
var _b := PackedByteArray()
var _fill := 0
var _last_player := Vector3.INF
var _speed := 0.0
var _scan_in := 0.0
var _tops := PackedVector3Array()
var _head := Vector3.ZERO
var _reach := 0.0
var _drawn := false
var _limbs := PackedVector3Array()
var _voice: RefCounted = null
var _spots: RefCounted = null
var _geese: RefCounted = null
var _water := PackedVector3Array()
var _depth := PackedFloat32Array()
var _water_at := Vector2.INF
var _water_i := WATER_SIDE * WATER_SIDE
var water_usec := 0

static func _art(path: String) -> Resource:  # 시험의 흉내 game_data 에는 _asset 이 없다
	var data: Script = GameData
	for m: Dictionary in data.get_script_method_list():
		if m["name"] == "_asset":
			return data.call("_asset", path)
	return null

static func run(host: Node, delta: float) -> void:
	var it: Variant = host.get_meta("small_life") if host.has_meta("small_life") else null
	if not (it is RefCounted):
		it = load_self()
		host.set_meta("small_life", it)
	it.update(host, delta)
	preload("res://render/beasts.gd").run(host, delta)

static func load_self() -> RefCounted:
	return preload("res://render/small_life.gd").new()

func update(host: Node, delta: float) -> void:
	var player: Variant = host.get("_player")
	var world: Variant = host.get("_world")
	var sim: Variant = host.get("_sim")
	if not (player is Node3D) or not (world is Object) or not (sim is Object) or not world.has_method("biome_at"):
		return
	if not is_instance_valid(_root) and not _build(host):
		return
	var began := Time.get_ticks_usec()
	var dt := clampf(delta, 0.0, 0.1)
	var at: Vector3 = (player as Node3D).position
	if dt > 0.0:
		var moved: float = 0.0 if _last_player == Vector3.INF else Vector2(at.x - _last_player.x, at.z - _last_player.z).length()
		_speed = lerpf(_speed, 0.0 if moved > 3.0 else moved / dt, 1.0 - exp(-dt * 8.0))
		_last_player = at
	if not _ground(world, Vector2(at.x, at.z)):
		return
	_scan_in -= dt
	var t1 := Time.get_ticks_usec()
	_find_water(world, Vector2(at.x, at.z), int(sim.call("get_total_minutes")))
	if _center != Vector2.INF:
		water_usec = maxi(water_usec, Time.get_ticks_usec() - t1)
	var t0 := Time.get_ticks_usec()
	if _scanning:
		_scan(host, at)
		seat_usec = maxi(seat_usec, Time.get_ticks_usec() - t0)
	elif _scan_in <= 0.0:
		_scan_in = 3.0
		_scan_start(host)
	var weather: Variant = sim.call("get_weather")
	var kind := String(weather.get("kind", "")) if weather is Dictionary else ""
	var wind := float(weather.get("wind_mps", 0.0)) if weather is Dictionary else 0.0
	var eye: Camera3D = host.get_viewport().get_camera_3d() if host.is_inside_tree() else null
	if eye != null:
		_core.call("set_view", Vector2(-eye.global_transform.basis.z.x, -eye.global_transform.basis.z.z))
	step_usec = int(_core.call("step", dt, at, _speed, _speed >= 0.3 and _speed < 1.3, int(sim.call("get_total_minutes")) % 1440,
		0.0 if kind == "CLEAR" or kind == "CLOUDY" else 1.0, Vector2(wind, 0.0)))
	if dt > 0.0:
		_show(at)
		_spots.call("webs", _root, _core.call("buffer", "spider"), int(sim.call("get_total_minutes")))
		if _core.has_method("sounds"):
			_voice.call("play", host, _root, _core.call("sounds"))
		_voice.call("play", host, _root, _geese.call("update", at, int(sim.call("get_total_minutes")), dt))
	if _center != Vector2.INF and seat_usec > 0:  # 첫 창을 채우는 동안은 세지 않는다
		update_usec = maxi(update_usec, Time.get_ticks_usec() - began)

func _build(host: Node) -> bool:
	if not ClassDB.class_exists(&"BionLife"):
		return false
	var meshes := {}  # 모델이 없으면 빈 MultiMesh(아무것도 안 그린다)
	for path: String in [MODELS, BIRDS, BUGS]:
		var scene: Variant = _art(path)
		if scene is PackedScene:
			var tree: Node = (scene as PackedScene).instantiate()
			for n: Node in tree.find_children("*", "MeshInstance3D", true, false):
				meshes[String(n.name)] = (n as MeshInstance3D).mesh
			tree.free()
	_voice = Voice.new()
	_voice.call("prepare")
	_geese = Geese.new()
	_spots = Spots.new()
	_core = ClassDB.instantiate(&"BionLife")
	var kinds: Array = []
	for k: Dictionary in KINDS:
		var one := k.duplicate()
		one["habitat"] = PackedByteArray(k["habitat"])
		if one["id"] == "spotbill" and _region_of(host):
			one["count"] = 0  # 우포의 흰뺨검둥오리는 upo_birds.gd 가 14마리를 둔다
		kinds.append(one)
	_core.call("configure", {"seed": 2026, "kinds": kinds})
	_root = Node3D.new()
	_root.name = "SmallLife"
	host.add_child(_root)
	_draw.clear()
	for k: Dictionary in KINDS:
		var id := String(k["id"])
		var pair: Array = []
		for lod: String in ["_lod0", "_lod1"]:
			_dress(meshes.get(id + lod), FORMS[id], BIRD_MOVES.get(id, [75.0, 0.0, 0.0]))
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = true
			mm.instance_count = int(k["count"])
			mm.mesh = meshes.get(id + lod)  # 자료가 든 뒤에는 바꾸지 않는다(바꾸면 그래픽카드에서 되읽어 멈춘다)
			var node := MultiMeshInstance3D.new()
			node.name = id if lod == "_lod0" else id + "_far"
			node.multimesh = mm
			node.visible = false
			_root.add_child(node)
			pair.append(node)
		_draw[id] = {"near": pair[0], "far": pair[1], "is_far": true}
	_geese.call("build", _root)
	_center = Vector2.INF
	_next = Vector2.INF
	return true

static func _region_of(host: Node) -> bool:
	var world: Variant = host.get("_world")
	var ways: Variant = world.get("_waterways") if world is Object else null
	return ways is Dictionary and (ways as Dictionary).has("region")

# 모델이 들고 온 그림을 우리 셰이더에 옮긴다. 날개 면(wing_*)만 비치는 셰이더
func _dress(mesh: Variant, form: Array, moves: Array) -> void:
	if not (mesh is Mesh):
		return
	for i in (mesh as Mesh).get_surface_count():
		var from: Material = (mesh as Mesh).surface_get_material(i)
		if not (from is BaseMaterial3D):
			continue  # 이미 입혔다
		var mat := ShaderMaterial.new()
		mat.shader = WING_SHADER if from.resource_name.begins_with("wing") else SHADER
		mat.set_shader_parameter("albedo", (from as BaseMaterial3D).albedo_texture)
		mat.set_shader_parameter("form", form[0])
		mat.set_shader_parameter("wing_root", form[1])
		mat.set_shader_parameter("hip", form[2])
		mat.set_shader_parameter("flap", moves[0])
		mat.set_shader_parameter("head_bob", moves[1])
		mat.set_shader_parameter("tail_flick", moves[2])
		(mesh as Mesh).surface_set_material(i, mat)

# 그려지는 땅의 4 m 꼭짓점을 창만큼 읽어 건넨다. 새 창이 다 찰 때까지는 옛 창을 쓴다
func _ground(world: Object, xz: Vector2) -> bool:
	if _next == Vector2.INF and (_center == Vector2.INF or _center.distance_to(xz) > RECENTER_M):
		_next = (xz / STEP_M).round() * STEP_M
		_h.resize(SIDE * SIDE)
		_b.resize(SIDE * SIDE)
		_fill = 0
	if _next != Vector2.INF:
		var origin := _next - Vector2.ONE * float(SIDE / 2) * STEP_M
		var end := mini(_fill + (PER_FRAME if _center != Vector2.INF else 200), SIDE * SIDE)
		while _fill < end:
			var p := origin + Vector2(_fill % SIDE, _fill / SIDE) * STEP_M
			_h[_fill] = float(world.call("height_at", p))
			var biome: int = Biomes.BIOMES.find(String(world.call("biome_at", p)))
			_b[_fill] = biome if biome >= 0 else Biomes.OCEAN_ID
			_fill += 1
		if _fill == SIDE * SIDE:
			_core.call("set_ground", _h, SIDE, STEP_M, _b, origin)
			_center = _next
			_next = Vector2.INF
	return _center != Vector2.INF

# 앉을 자리: 참새는 덤불 꼭대기와 지붕, 잠자리는 키 큰 풀과 덤불 끝. 둘레 칸만, 한 프레임에 조금씩 보고 고르는 셈은 Rust 가 한다
func _scan_start(host: Node) -> void:
	if not _roofs_done:
		_find_roofs(host)
	var view: Variant = host.get_meta("scatter_view") if host.has_meta("scatter_view") else null
	_view_groups = view if view is Object and view.get("_groups") is Dictionary else null
	_keys = view.get("_groups").keys() if _view_groups != null else []
	_group = 0
	_items = []
	_item = 0
	_core.call("seats_begin")
	_spots.call("begin")
	_tops.clear()
	_limbs.clear()
	_scanning = true

# 지붕은 마을이 선 뒤 한 번만 찾는다
func _find_roofs(host: Node) -> void:
	var town := host.get_node_or_null("SettlementRoot")
	if town == null or town.get_child_count() == 0:
		return
	_roofs_done = true
	for n: Node in town.find_children("Roof", "MeshInstance3D", true, false):
		var roof := n as MeshInstance3D
		if roof.mesh == null:
			continue
		var box: AABB = roof.mesh.get_aabb()
		var long_x := box.size.x >= box.size.z
		for i in 6:
			var f := (float(i) + 0.5) / 6.0
			var local := box.position + Vector3(box.size.x * (f if long_x else 0.5), box.size.y, box.size.z * (0.5 if long_x else f))
			_roofs.append(roof.global_transform * local)

func _scan(host: Node, at: Vector3) -> void:
	var assets: Variant = host.get_meta("scatter_assets") if host.has_meta("scatter_assets") else null
	var bushes := PackedVector3Array()
	var tips := PackedVector3Array()
	var here := Vector2(at.x, at.z)
	var left := SCAN_PER_FRAME
	while left > 0:
		left -= 1
		if _item >= _items.size():
			if _group >= _keys.size() or not (assets is Dictionary) or not is_instance_valid(_view_groups):
				_scanning = false
				break
			var g: Dictionary = (_view_groups.get("_groups") as Dictionary).get(_keys[_group], {})
			_group += 1
			_items = []
			_item = 0
			_kind = String(g.get("kind", ""))
			var shown: Variant = g.get("node")
			_drawn = is_instance_valid(shown) and (shown as Node3D).visible
			var tree := _kind.begins_with("tree") or _kind == "wind_pine"
			var tall := tree or _kind.begins_with("shrub") or _kind.begins_with("bush") or _kind.begins_with("grass_tall") \
				or _kind.begins_with("grass_seed") or _kind.begins_with("grass_dry") or _kind.begins_with("reed")
			# 묶음 가운데가 먼 것은 건너뛴다(둘레 칸만)
			if (tall or Spots.wants(_kind)) and assets.has(_kind) and (g.get("center", here) as Vector2).distance_to(here) < SCAN_M + 46.0:
				_items = g["items"]
				var mesh: Mesh = assets[_kind][g["variant"]]["lods"][0]
				_top = mesh.get_aabb().end.y
				_head = _spots.call("head", mesh) if Spots.wants(_kind) else Vector3.ZERO
				var box := mesh.get_aabb()
				_reach = (box.size.x + box.size.z) * 0.25
			continue
		var xf: Transform3D = (_items[_item] as Dictionary)["xform"]
		_item += 1
		var xz := Vector2(xf.origin.x, xf.origin.z)
		if xz.distance_to(here) > SCAN_M:
			continue
		var tip := xf * Vector3(0.0, _top * Patches.height_share(_kind, xz), 0.0)
		if _drawn and Spots.wants(_kind):  # 그려지지 않는 포기에는 앉히지 않는다
			_spots.call("add", _kind, xf, Vector3(_head.x, _head.y * Patches.height_share(_kind, xz), _head.z), _reach)
		if _kind.begins_with("tree") or _kind == "wind_pine":
			if tip.y - xf.origin.y > 3.5:
				_tops.append(tip)
				for i in 3:  # 갓 속 가지: 키의 반쯤, 줄기에서 조금 밖
					var a := float(i) * 2.1 + xz.x
					_limbs.append(xf * Vector3(cos(a) * 0.9, _top * (0.42 + 0.09 * i), sin(a) * 0.9))
			continue
		if not (_kind.begins_with("shrub") or _kind.begins_with("bush") or _kind.begins_with("grass") or _kind.begins_with("reed")):
			continue
		var bush := _kind.begins_with("shrub") or _kind.begins_with("bush")
		if bush and tip.y - xf.origin.y > 0.4:
			bushes.append(tip)
		if tip.y - xf.origin.y > 0.25:
			tips.append(tip)
	_core.call("seats_add", bushes, tips)
	if not _scanning:
		_core.call("seats_end", at, _roofs)
		if _core.has_method("seats_trees"):
			_core.call("seats_trees", at, _roofs, _tops, _limbs)
		_spots.call("end", _core, at, _roofs)
		_nest(host, host.get_meta("scatter_assets") if host.has_meta("scatter_assets") else null)
		_keys = []
		_items = []

## 까치 둥지 하나: 집 곁에 따로 세운 큰 나무(전봇대 대신)의 갓 속, 줄기가 갈라지는 곳
## 나무는 SettlementRoot 에 두어 solids 가 줄기를 막는다
func _nest(host: Node, assets: Variant) -> void:
	var places: Node = host.get_node_or_null("SettlementRoot")
	if places == null or places.has_node("NestTree") or _roofs.is_empty() or not (assets is Dictionary) or not (assets as Dictionary).has("tree_broad"):
		return
	var world: Object = host.call("get_world") if host.has_method("get_world") else host.get("_world")
	var spot := nest_spot(world, _roofs)
	if spot == Vector3.INF:
		return
	var mesh: Mesh = null  # 가장 큰 활엽수
	for row: Dictionary in assets["tree_broad"]:
		var m: Mesh = row["lods"][0]
		if mesh == null or m.get_aabb().end.y > mesh.get_aabb().end.y:
			mesh = m
	var grow := NEST_TREE_M / maxf(mesh.get_aabb().end.y, 1.0)
	var tree := MeshInstance3D.new()
	tree.mesh = mesh
	tree.transform = Transform3D(Basis().scaled(Vector3.ONE * grow), Vector3(0.0, -0.1, 0.0))
	var mm := nest_twigs()
	var node := MultiMeshInstance3D.new()
	node.name = "Nest"
	node.multimesh = mm
	node.position = Vector3(0.0, NEST_Y, 0.0)
	var holder := Node3D.new()
	holder.name = "NestTree"
	holder.set_meta("structure_type", "nest_tree")
	holder.position = spot
	holder.add_child(tree)
	holder.add_child(node)
	var bark := StandardMaterial3D.new()
	bark.albedo_color = Color(0.40, 0.33, 0.25)
	bark.roughness = 1.0
	bark.backlight_enabled = true
	bark.backlight = Color(0.2, 0.16, 0.11)
	for seg: Array in nest_limbs():
		var from: Vector3 = seg[0]
		var to: Vector3 = seg[1]
		var limb := CylinderMesh.new()
		limb.bottom_radius = seg[2]
		limb.top_radius = seg[3]
		limb.height = from.distance_to(to) + float(seg[3])  # 마디가 벌어지지 않게 조금 겹친다
		limb.radial_segments = 6
		limb.rings = 0
		limb.material = bark
		var along := (to - from).normalized()
		var across := along.cross(Vector3.RIGHT if absf(along.x) < 0.9 else Vector3.FORWARD).normalized()
		var fork := MeshInstance3D.new()
		fork.mesh = limb
		fork.transform = Transform3D(Basis(along.cross(across), along, across), node.position + (from + to) * 0.5)
		holder.add_child(fork)
	places.add_child(holder)

## 까치 둥지의 잔가지: 지름 75 cm 의 성긴 공. 대부분은 겉을 감아 얽히고, 일부는 반지름의 3분의 1까지 삐져나온다.
## 사이로 하늘이 비치고, 역광에서도 검게 뭉치지 않게 밝은 갈색에 뒤비침을 준다
const NEST_R := 0.36
const FORK_LEAN := 0.1  # 받침 가지 셋의 벌어짐: 끝이 둥지 속에 들어가야 떠 보이지 않는다
const NEST_Y := NEST_TREE_M - 0.05  # 갓 꼭대기의 갈래: 더 깊으면 잎에 묻히고 더 높으면 얹힌 공이 된다
static func nest_twigs() -> MultiMesh:
	var stick := CylinderMesh.new()
	stick.top_radius = 0.0035
	stick.bottom_radius = 0.0065
	stick.height = 1.0
	stick.radial_segments = 4
	stick.rings = 0
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.47, 0.39, 0.29)
	wood.roughness = 1.0
	wood.backlight_enabled = true
	wood.backlight = Color(0.35, 0.28, 0.2)
	stick.material = wood
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = stick
	var places := nest_places()
	mm.instance_count = places.size()
	for i in places.size():
		mm.set_instance_transform(i, places[i])
	return mm

## 둥지를 낀 갈래(둥지 가운데 기준, [아래, 위, 아래 굵기, 위 굵기]). 갓 속 줄기에서 올라온 가지가 셋으로
## 갈라져 둥지 옆을 지난다. 끝은 둥지 위로 조금만: 길게 뻗으면 갓 위의 죽은 가지로 보였다
static func nest_limbs() -> Array:
	var crotch := Vector3(0.02, -0.7, -0.02)
	var out: Array = [[Vector3(-0.05, -2.6, 0.04), crotch, 0.125, 0.085]]
	var tops := [0.5, 0.39, 0.43]
	for k in 3:
		var a := 0.4 + k * TAU / 3.0 + (0.25 if k == 1 else 0.0)
		var side := Vector3(cos(a), 0.0, sin(a))
		var mid := side * 0.27 + Vector3(0.0, -0.24, 0.0)
		var top: Vector3 = side * (0.36 + 0.04 * k) + Vector3(0.0, float(tops[k]), 0.0)
		out.append([crotch, mid, 0.07, 0.052])
		out.append([mid, top, 0.052, 0.012])
		var knot := mid.lerp(top, 0.6)
		out.append([knot, knot + side.rotated(Vector3.UP, 1.3) * 0.16 + Vector3(0.0, 0.1, 0.0), 0.016, 0.006])
	return out

static func nest_places() -> Array[Transform3D]:
	var list: Array[Transform3D] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 74
	for i in 150:
		var a := rng.randf() * TAU
		var up := rng.randf_range(-1.0, 1.0)
		var dir := Vector3(cos(a) * sqrt(1.0 - up * up), up, sin(a) * sqrt(1.0 - up * up))
		var out_twig := i % 5 == 0  # 다섯에 하나는 바깥으로 삐죽
		var long := rng.randf_range(0.18, 0.24) if out_twig else rng.randf_range(0.22, 0.42)
		var at := dir * NEST_R * (rng.randf_range(0.85, 0.95) if out_twig else rng.randf_range(0.55, 0.9))
		var along := dir.cross(Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))).normalized()
		if along == Vector3.ZERO:
			along = Vector3.RIGHT
		if out_twig:
			along = (dir + along * 0.5).normalized()
		var side := along.cross(Vector3.UP if absf(along.y) < 0.9 else Vector3.RIGHT).normalized()
		var flat := Vector3(1.0, 0.85, 1.0)  # 위아래로 조금 눌린 공
		list.append(Transform3D(Basis(side, along * long, side.cross(along)), at * flat))
	return list

## 둥지 나무 자리: 첫 지붕에서 14 m, 마른 땅이고 다른 지붕에서 8 m 넘게 떨어진 첫 방향. 늘 같은 곳
static func nest_spot(world: Object, roofs: PackedVector3Array) -> Vector3:
	if world == null or roofs.is_empty():
		return Vector3.INF
	for k: int in 16:
		var at := Vector2(roofs[0].x, roofs[0].z) + Vector2.from_angle(0.7 + k * TAU / 16.0) * 14.0
		var y: float = world.call("height_at", at)
		if y < 2.0:
			continue
		var clear := true
		for r: Vector3 in roofs:
			if Vector2(r.x, r.z).distance_to(at) < 8.0:
				clear = false
		if clear:
			return Vector3(at.x, y, at.y)
	return Vector3.INF

## 둘레의 민물(강, 못, 습지)을 조금씩 훑어 물낯 자리와 깊이를 건넨다. 30 m 움직이면 다시
func _find_water(world: Object, xz: Vector2, minute: int) -> void:
	if not world.has_method("water_at") or not _core.has_method("set_water"):
		return
	if _water_i >= WATER_SIDE * WATER_SIDE:
		if _water_at != Vector2.INF and _water_at.distance_to(xz) < 30.0:
			return
		_water_at = (xz / WATER_STEP_M).round() * WATER_STEP_M
		_water_i = 0
		_water.clear()
		_depth.clear()
	var end := mini(_water_i + WATER_PER_FRAME, WATER_SIDE * WATER_SIDE)
	while _water_i < end:
		var p := _water_at + Vector2(_water_i % WATER_SIDE - WATER_SIDE / 2, _water_i / WATER_SIDE - WATER_SIDE / 2) * WATER_STEP_M
		_water_i += 1
		var w: Variant = world.call("water_at", p, minute % 1440)
		if not (w is Dictionary) or not FRESH.has(String(w.get("kind", "DRY"))):
			continue
		var surface := float(w.get("surface_y", 0.0))
		var deep := surface - float(world.call("height_at", p))
		if deep > 0.02:
			_water.append(Vector3(p.x, surface, p.y))
			_depth.append(deep)
	if _water_i >= WATER_SIDE * WATER_SIDE:
		_core.call("set_water", _water, _depth)

func _show(at: Vector3) -> void:
	for id: String in _draw:
		var d: Dictionary = _draw[id]
		var near_node: MultiMeshInstance3D = d["near"]
		var far_node: MultiMeshInstance3D = d["far"]
		var buf: PackedFloat32Array = _core.call("buffer", id)
		if buf.size() != near_node.multimesh.instance_count * 16:
			continue
		var near := INF
		for i in range(0, buf.size(), 16):
			if buf[i + 5] > 0.5:
				near = minf(near, Vector2(buf[i + 3] - at.x, buf[i + 11] - at.z).length())
		var reach := float(LOD_M.get(id, NEAR_LOD_M))
		d["is_far"] = near > (reach if d["is_far"] else reach + FAR_LOD_M - NEAR_LOD_M)
		var use: MultiMeshInstance3D = far_node if d["is_far"] else near_node
		var seen := near < (TINY_M if float(LOD_M.get(id, NEAR_LOD_M)) <= 3.0 else INF)
		near_node.visible = seen and use == near_node
		far_node.visible = seen and use == far_node
		if seen:
			use.multimesh.buffer = buf
			use.custom_aabb = AABB(at - Vector3(90, 60, 90), Vector3(180, 120, 180))
