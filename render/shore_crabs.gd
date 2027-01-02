extends RefCounted

const GameData := preload("res://core/game_data.gd")
const Footing := preload("res://render/step_ground.gd")
const COUNT: int = 8
const RADIUS: float = 14.0
const FLEE_RADIUS: float = 2.5
const HOME_REACH: float = 1.0  # 굴에서 이보다 멀리 걷지 않는다
const LOD_M: float = 6.0
const MODEL := "res://assets/models/crab.glb"  # forge/crab/build.py
const BIOMES: Array = ["ESTUARY", "BEACH"]
const SHADER := """shader_type spatial;
instance uniform float walk = 0.0;
instance uniform float pick = 0.0;
instance uniform float seed = 0.0;
instance uniform vec3 tint = vec3(1.0);
void vertex() {
	float limb = floor(UV.x + 0.5);
	float t = UV.y;
	if (limb > 0.5 && limb < 8.5) {  // 다리: 이웃끼리, 좌우끼리 번갈아 든다
		float ph = TIME * 16.0 + mod(limb + step(4.5, limb), 2.0) * PI + seed;
		VERTEX.y += max(sin(ph), 0.0) * walk * t * 0.007;
		VERTEX.x += cos(ph) * walk * t * 0.005;
	} else if (limb > 8.5) {  // 집게: 바닥을 집고(앞 절반) 입으로 가져간다(뒤 절반). 좌우가 번갈아
		float c = fract(TIME * 0.6 + seed * 0.16 + step(9.5, limb) * 0.5);
		float down = smoothstep(0.0, 0.2, c) * (1.0 - smoothstep(0.3, 0.5, c));
		float up = smoothstep(0.4, 0.6, c) * (1.0 - smoothstep(0.75, 0.95, c));
		float w = pick * t * t;
		VERTEX.y += (-0.011 * down + 0.004 * up) * w;
		VERTEX = mix(VERTEX, vec3(VERTEX.x * 0.2, VERTEX.y, 0.014 + (VERTEX.z - 0.014) * 0.4), up * w);
	}
}
void fragment() {
	ALBEDO = COLOR.rgb * tint;
	ROUGHNESS = 0.45;
}
"""
## 굴: 젖은 흙이라 반들거리지 않는다(구멍에 하늘이 비쳐 단추처럼 보였다)
const BURROW_SHADER := """shader_type spatial;
instance uniform vec3 tint = vec3(1.0);
void fragment() {
	ALBEDO = COLOR.rgb * tint;
	ROUGHNESS = 1.0;
	SPECULAR = 0.05;
}
"""
const SAND_BURROW := Vector3(2.0, 1.9, 1.6)  # 모래밭의 굴은 바닥을 닮아 밝다
const TINTS: Array[Vector3] = [Vector3(1.0, 1.0, 1.0), Vector3(1.12, 1.0, 0.86), Vector3(0.75, 0.80, 0.85)]  # 올리브, 갈색, 짙은 회갈

static func update(parent: Node3D, world: Object, player_xz: Vector2, delta: float, minute: int = 720, weather: Dictionary = {}) -> int:
	if parent == null or world == null:
		return 0
	var root: Node3D = parent.get_node_or_null("ShoreCrabs") as Node3D
	if root == null:
		root = Node3D.new()
		root.name = "ShoreCrabs"
		parent.add_child(root)
		var seeded := RandomNumberGenerator.new()
		seeded.seed = 2030
		root.set_meta("rng", seeded)
		var scene: Resource = GameData._asset(MODEL)
		if scene is PackedScene:
			var made: Node = (scene as PackedScene).instantiate()
			root.set_meta("meshes", meshes_from(made))
			made.free()
		if (root.get_meta("meshes", {}) as Dictionary).is_empty():
			root.set_meta("meshes", _plain_meshes())
	var meshes: Dictionary = root.get_meta("meshes") if root.has_meta("meshes") else {}
	var rng: RandomNumberGenerator = root.get_meta("rng")
	for node: Node in root.get_children():
		var crab: Node3D = node as Node3D
		var at := Vector2(crab.position.x, crab.position.z)
		if at.distance_to(player_xz) > RADIUS or not _walkable(world, at, minute, weather):
			root.remove_child(crab)
			crab.free()
			continue
		_live(crab, world, player_xz, delta, minute, weather)
	var missed: int = 0  # 물가인지 재는 일은 값이 드니 한 번에 헛짚는 자리는 몇 곳까지만
	for attempt in 40:
		if root.get_child_count() >= COUNT or missed >= 12:
			break
		var angle: float = rng.randf_range(0.0, TAU)
		var reach: float = rng.randf_range(FLEE_RADIUS + 0.5, RADIUS - 0.5)
		var spot: Vector2 = player_xz + Vector2(cos(angle), sin(angle)) * reach
		if not _walkable(world, spot, minute, weather):
			continue
		if not _wet_shore(world, spot, minute, weather):
			missed += 1
			continue
		var crab: Node3D = make_crab(meshes, rng)
		crab.position = Vector3(spot.x, float(world.height_at(spot)), spot.y)
		root.add_child(crab)
		var burrow: Node3D = crab.get_node("Burrow")
		burrow.position = crab.position
		burrow.basis = _lean(world, spot, 0.0)
		if Footing.at(world, spot) == "sand":
			(burrow as MeshInstance3D).set_instance_shader_parameter("tint", SAND_BURROW)
		crab.set_meta("home", spot)
		_pose(crab, world)
	return root.get_child_count()

## 모델 파일이 없는 곳(시험 사본)에서 대신 쓰는 납작한 상자
static func _plain_meshes() -> Dictionary:
	var box := BoxMesh.new()
	box.size = Vector3(0.042, 0.012, 0.028)
	return {"male_lod0": box, "male_lod1": box, "female_lod0": box, "female_lod1": box, "burrow": box}

## 모델 파일의 마디 이름 -> 메시
static func meshes_from(scene: Node) -> Dictionary:
	var out: Dictionary = {}
	var shader := Shader.new()
	shader.code = SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	var flat := Shader.new()
	flat.code = BURROW_SHADER
	var dull := ShaderMaterial.new()
	dull.shader = flat
	for node: Node in [scene] + scene.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var mesh: Mesh = mi.mesh
		for i: int in mesh.get_surface_count():
			mesh.surface_set_material(i, dull if String(mi.name) == "burrow" else mat)
		out[String(mi.name)] = mesh
	for need: String in ["male_lod0", "male_lod1", "female_lod0", "female_lod1", "burrow"]:
		if not out.has(need):
			return {}
	return out

## 게 한 마리: 몸(가까운 모델, 먼 모델)과 굴
static func make_crab(meshes: Dictionary, rng: RandomNumberGenerator) -> Node3D:
	var crab := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	crab.add_child(body)
	var sex: String = "male" if rng.randf() < 0.5 else "female"
	var size: float = rng.randf_range(1.0, 1.2)  # 등딱지 4.2~5.0 cm
	var tint: Vector3 = TINTS[rng.randi_range(0, TINTS.size() - 1)]
	var seed_value: float = rng.randf_range(0.0, TAU)
	for lod: int in 2:
		var mi := MeshInstance3D.new()
		mi.name = "Lod%d" % lod
		mi.mesh = meshes["%s_lod%d" % [sex, lod]]
		mi.scale = Vector3.ONE * size
		mi.visibility_range_begin = 0.0 if lod == 0 else LOD_M
		mi.visibility_range_end = LOD_M if lod == 0 else 40.0
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if lod == 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_instance_shader_parameter("tint", tint)
		mi.set_instance_shader_parameter("seed", seed_value)
		body.add_child(mi)
	var burrow := MeshInstance3D.new()
	burrow.name = "Burrow"
	burrow.top_level = true  # 게가 걸어도 굴은 제자리
	burrow.mesh = meshes["burrow"]
	burrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	burrow.visibility_range_end = 30.0
	crab.add_child(burrow)
	crab.rotation.y = rng.randf_range(0.0, TAU)
	crab.set_meta("clock", rng.randf_range(0.0, 4.0))
	crab.set_meta("emerge", rng.randf_range(8.0, 20.0))
	return crab

## 물가의 젖은 모래나 펄인가: 땅 빛깔이 모래·펄이고, 물때가 닿는 낮은 땅이거나 6 m 안에 물이 있다
static func _wet_shore(world: Object, xz: Vector2, minute: int, weather: Dictionary) -> bool:
	if not Footing.at(world, xz) in ["sand", "mud"]:
		return false
	if float(world.height_at(xz)) < 0.9:  # 썰물에 드러난 갯벌(만조 0.86 m)
		return true
	for i: int in 8:
		var near: Vector2 = xz + Vector2.RIGHT.rotated(TAU * i / 8.0) * 6.0
		if String(world.water_at(near, minute, weather).get("kind", "DRY")) != "DRY":
			return true
	return false

## 한 마리의 한 걸음. 사람이 다가오면 굴로 달아나 숨고, 멀어지고 한참 뒤에 나온다
static func _live(crab: Node3D, world: Object, player_xz: Vector2, delta: float, minute: int, weather: Dictionary) -> void:
	var home: Vector2 = crab.get_meta("home", Vector2(crab.position.x, crab.position.z))
	var at := Vector2(crab.position.x, crab.position.z)
	var state: String = crab.get_meta("state", "out")
	var depth: float = crab.get_meta("depth", 0.0)  # 0 = 밖, 1 = 굴 속
	var near: bool = home.distance_to(player_xz) < FLEE_RADIUS or at.distance_to(player_xz) < FLEE_RADIUS
	var walk: float = 0.0
	var pick: float = 0.0
	if state == "out" and near:
		state = "flee"
	if state == "flee":
		walk = 1.0
		var to: Vector2 = home - at
		if to.length() > 0.02:
			var next: Vector2 = at + to.limit_length(1.2 * delta)
			crab.position = Vector3(next.x, float(world.height_at(next)), next.y)
			crab.rotation.y = atan2(-to.y, to.x)  # 옆으로 달린다
		else:
			state = "in"
			crab.set_meta("wait", crab.get_meta("emerge", 12.0))
	elif state == "in":
		depth = minf(depth + delta / 0.25, 1.0)
		var wait: float = float(crab.get_meta("wait", 12.0))
		if home.distance_to(player_xz) > FLEE_RADIUS + 1.5:
			wait -= delta
		else:
			wait = float(crab.get_meta("emerge", 12.0))
		crab.set_meta("wait", wait)
		if wait <= 0.0:
			state = "rise"
	elif state == "rise":
		depth = maxf(depth - delta / 1.2, 0.0)
		if near:
			state = "in"
		elif depth <= 0.0:
			state = "out"
	else:
		var before: Vector2 = at
		if at.distance_to(home) > HOME_REACH:
			var back: Vector2 = home - at
			var next: Vector2 = at + back.limit_length(0.15 * delta)
			crab.position = Vector3(next.x, float(world.height_at(next)), next.y)
			crab.rotation.y = atan2(-back.y, back.x)
		else:
			_move(crab, world, at, player_xz, delta, minute, weather)
		walk = 1.0 if Vector2(crab.position.x, crab.position.z).distance_to(before) > 0.001 * delta else 0.0
		pick = 1.0 - walk
	crab.set_meta("state", state)
	crab.set_meta("depth", depth)
	(crab.get_node("Body") as Node3D).visible = depth < 0.99
	for mi: Node in crab.get_node("Body").get_children():
		(mi as MeshInstance3D).set_instance_shader_parameter("walk", walk)
		(mi as MeshInstance3D).set_instance_shader_parameter("pick", pick)
	_pose(crab, world)

## 몸을 땅 기울기에 맞추고, 굴에 드는 만큼 내린다
static func _pose(crab: Node3D, world: Object) -> void:
	var at := Vector2(crab.position.x, crab.position.z)
	var body: Node3D = crab.get_node("Body")
	var lean: Basis = _lean(world, at, crab.rotation.y)
	body.basis = Basis(Vector3.UP, -crab.rotation.y) * lean  # 부모가 이미 yaw 만큼 돌았다
	body.position = Vector3(0.0, -0.035 * float(crab.get_meta("depth", 0.0)), 0.0)

static func _lean(world: Object, at: Vector2, yaw: float) -> Basis:
	var h: float = float(world.height_at(at))
	var up := Vector3(h - float(world.height_at(at + Vector2(0.1, 0.0))), 0.1, h - float(world.height_at(at + Vector2(0.0, 0.1)))).normalized()
	return Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, yaw)

static func _walkable(world: Object, xz: Vector2, minute: int = 720, weather: Dictionary = {}) -> bool:
	if not BIOMES.has(String(world.biome_at(xz))):
		return false
	var water: Dictionary = world.water_at(xz, minute, weather)
	var ground: float = float(world.height_at(xz))
	if not is_finite(ground):
		return false
	if String(water.get("kind", "")) == "DRY":
		return true
	if water.has("surface_y"):
		return float(water["surface_y"]) <= ground
	return float(water.get("depth", INF)) <= 0.0

static func _move(crab: Node3D, world: Object, at: Vector2, player_xz: Vector2, delta: float, minute: int = 720, weather: Dictionary = {}) -> void:
	var step: Vector2
	if at.distance_to(player_xz) < FLEE_RADIUS:
		var away: Vector2 = (at - player_xz).normalized()
		if away == Vector2.ZERO:
			away = Vector2.RIGHT
		crab.rotation.y = atan2(-away.y, away.x)
		step = away * 1.2 * delta
	else:
		var clock: float = float(crab.get_meta("clock", 0.0)) + delta
		crab.set_meta("clock", clock)
		var phase: float = fmod(clock, 4.0)
		if (phase > 1.0 and phase < 2.0) or phase > 3.0:
			return
		var side: float = 1.0 if phase < 2.0 else -1.0
		step = Vector2(cos(crab.rotation.y), -sin(crab.rotation.y)) * side * 0.15 * delta
	var next: Vector2 = at + step
	if not _walkable(world, next, minute, weather):
		if at.distance_to(player_xz) >= FLEE_RADIUS:
			return
		step = step.rotated(PI * 0.5)
		next = at + step
		if not _walkable(world, next, minute, weather):
			step = -step
			next = at + step
			if not _walkable(world, next, minute, weather):
				return
		crab.rotation.y = atan2(-step.y, step.x)
	crab.position = Vector3(next.x, float(world.height_at(next)), next.y)
