# file: render/rain_soak.gd
# 비에 젖은 빛깔: 땅과 같은 젖음 값(0~1)으로 짐승 털, 사람 옷, 나무줄기를 어둡고 조금 반들거리게 한다.
# 물새는 깃이 물을 튕기므로 손대지 않는다. 지붕 밑의 사람은 더 젖지 않고 천천히 마른다.
extends RefCounted

const GameData := preload("res://core/game_data.gd")
const COAT := 0.23       # 털과 옷이 다 젖었을 때 덜어 내는 밝기
const SKIN := 0.12       # 머리(얼굴과 모자)
const GLOSS := 0.3       # 거칠기를 덜어 내는 비율
const DRY_ROOF_S := 180.0  # 지붕 밑에서 다 마르는 초
const WET_S := 20.0        # 빗속에서 옷이 젖는 초
const EVERY_S := 3.0       # 새로 생긴 줄기 재질을 다시 찾는 간격
const FURRED := ["A05", "A06", "A09", "beast_deer", "beast_buck", "beast_boar", "beast_chipmunk", "beast_raccoondog"]

var coat := 0.0     # 짐승과 줄기: 땅을 그대로 따른다
var person := -1.0  # 주인공. 음수면 아직 첫 값이 없다
var _fur: Array = []
var _fur_loaded := false
var _trunks: Array = []
var _wait := 0.0
var _coat_done := -1.0
var _person_done := -1.0

static func run(host: Node, delta: float) -> void:
	var it: Variant = host.get_meta("rain_soak") if host.has_meta("rain_soak") else null
	if not (it is RefCounted):
		it = load_self()
		host.set_meta("rain_soak", it)
	it.update(host, delta)

static func load_self() -> RefCounted:
	return preload("res://render/rain_soak.gd").new()

## 사람의 젖음: ground 는 땅의 젖음, rain 은 지금 비(mm/h)
static func person_step(now: float, ground: float, rain: float, indoors: bool, delta: float) -> float:
	if now < 0.0:
		return 0.0 if indoors else ground
	if indoors:
		return maxf(0.0, now - delta / DRY_ROOF_S)
	if rain > 0.0 and ground > now:
		return minf(ground, now + delta / WET_S)
	return minf(now, ground)  # 비가 그치면 땅과 함께 마른다. 마른 몸이 젖은 땅에 나와도 다시 젖지는 않는다

## 재질 하나를 w 만큼 적신다. 처음 빛깔은 재질에 적어 두고 늘 거기서 계산한다
static func soak(mat: BaseMaterial3D, w: float, dark: float) -> void:
	if not mat.has_meta("dry"):
		mat.set_meta("dry", [mat.albedo_color, mat.roughness])
	var dry: Array = mat.get_meta("dry")
	var c: Color = dry[0]
	var k := 1.0 - dark * w
	mat.albedo_color = Color(c.r * k, c.g * k, c.b * k, c.a)
	mat.roughness = float(dry[1]) * (1.0 - GLOSS * w)

func update(host: Node, delta: float) -> void:
	var world: Variant = host.get("_world")
	var sim: Variant = host.get("_sim")
	var player: Variant = host.get("_player")
	if not (world is Object) or not (sim is Object) or not (player is Node3D) or not (world as Object).has_method("terrain_rain_wetness"):
		return
	var weather: Dictionary = (sim as Object).call("get_weather")
	var found: Dictionary = (world as Object).call("terrain_rain_wetness", weather)
	coat = clampf(float(found.get("wet", 0.0)), 0.0, 1.0)
	var at: Vector3 = (player as Node3D).position
	var indoors: bool = preload("res://world/footprints.gd").in_cabin(host, Vector2(at.x, at.z))
	person = person_step(person, coat, float(found.get("rain_mm_h", 0.0)), indoors, delta)
	_wait -= delta
	var again := _wait <= 0.0
	if again:
		_wait = EVERY_S
	var coat_q := snappedf(coat, 0.02)
	var person_q := snappedf(maxf(person, 0.0), 0.02)
	if coat_q != _coat_done or (again and coat_q > 0.0):
		if not _fur_loaded:
			_load_fur()
		for mat: BaseMaterial3D in _fur:
			soak(mat, coat_q, COAT)
		if again or _trunks.is_empty():
			_find_trunks(host)
		for mat: ShaderMaterial in _trunks:
			mat.set_shader_parameter("rain_soak", coat_q)
		_coat_done = coat_q
	if person_q != _person_done or (again and person_q > 0.0):  # 손에 새로 든 것이나 갈아 끼운 몸도 따라온다
		_soak_person(player as Node3D, person_q)
		_person_done = person_q

func _load_fur() -> void:
	_fur_loaded = true
	for file: String in FURRED:
		for lod: int in 2:
			var scene: Variant = GameData._asset("res://assets/models/%s_lod%d.glb" % [file, lod])
			if not (scene is PackedScene):
				continue
			var node: Node = (scene as PackedScene).instantiate()
			for found: Node in node.find_children("*", "MeshInstance3D", true, false):
				var mesh: Mesh = (found as MeshInstance3D).mesh
				for s: int in (mesh.get_surface_count() if mesh != null else 0):
					var mat := mesh.surface_get_material(s) as BaseMaterial3D
					if mat != null and not _fur.has(mat):
						_fur.append(mat)
			node.free()

func _soak_person(player: Node3D, w: float) -> void:
	for found: Node in player.find_children("*", "MeshInstance3D", true, false):
		var mesh := found as MeshInstance3D
		if mesh.mesh == null:
			continue
		var dark := SKIN if mesh.name == "Head" else COAT
		for s: int in mesh.mesh.get_surface_count():
			var mat := mesh.get_active_material(s) as BaseMaterial3D
			if mat != null:
				soak(mat, w, dark)

# 숲의 줄기와 통나무 재질(solid.gdshader 의 rain_soak)
func _find_trunks(host: Node) -> void:
	_trunks.clear()
	var stage: Variant = host.get_meta("view_stage") if host.has_meta("view_stage") else null
	var grove: Node = (stage as Node).get_node_or_null("GroveRoot") if is_instance_valid(stage) else null
	if grove == null:
		return
	var seen := {}
	for found: Node in grove.find_children("*", "MultiMeshInstance3D", true, false):
		var many := (found as MultiMeshInstance3D).multimesh
		var mesh: Mesh = many.mesh if many != null else null
		for s: int in (mesh.get_surface_count() if mesh != null else 0):
			var mat := mesh.surface_get_material(s) as ShaderMaterial
			if mat == null or seen.has(mat):
				continue
			seen[mat] = true
			if mat.shader != null and mat.shader.resource_path.ends_with("solid.gdshader"):
				_trunks.append(mat)
