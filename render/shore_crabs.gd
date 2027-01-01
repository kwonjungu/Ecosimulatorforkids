extends RefCounted

const COUNT: int = 8
const RADIUS: float = 14.0
const FLEE_RADIUS: float = 2.5
const BIOMES: Array = ["ESTUARY", "BEACH"]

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
		root.set_meta("mesh", _mesh())
	var rng: RandomNumberGenerator = root.get_meta("rng")
	for node: Node in root.get_children():
		var crab: Node3D = node as Node3D
		var at := Vector2(crab.position.x, crab.position.z)
		if at.distance_to(player_xz) > RADIUS or not _walkable(world, at, minute, weather):
			root.remove_child(crab)
			crab.free()
			continue
		_move(crab, world, at, player_xz, delta, minute, weather)
	for attempt in 40:
		if root.get_child_count() >= COUNT:
			break
		var angle: float = rng.randf_range(0.0, TAU)
		var reach: float = rng.randf_range(FLEE_RADIUS + 0.5, RADIUS - 0.5)
		var spot: Vector2 = player_xz + Vector2(cos(angle), sin(angle)) * reach
		if not _walkable(world, spot, minute, weather):
			continue
		var made := MeshInstance3D.new()
		made.mesh = root.get_meta("mesh")
		made.position = Vector3(spot.x, float(world.height_at(spot)), spot.y)
		made.rotation.y = rng.randf_range(0.0, TAU)
		made.set_meta("clock", rng.randf_range(0.0, 4.0))
		made.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		made.visibility_range_end = 40.0
		root.add_child(made)
	return root.get_child_count()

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

static func _mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Vector3(0, 0.045, 0)
	var rim: Array = [Vector3(0.05, 0.025, 0), Vector3(0.025, 0.025, 0.035), Vector3(-0.025, 0.025, 0.035), Vector3(-0.05, 0.025, 0), Vector3(-0.025, 0.025, -0.035), Vector3(0.025, 0.025, -0.035)]
	for i in 6:
		st.add_vertex(top)
		st.add_vertex(rim[i])
		st.add_vertex(rim[(i + 1) % 6])
	for side: float in [-1.0, 1.0]:
		for z: float in [-0.025, 0.0, 0.025]:
			st.add_vertex(Vector3(side * 0.04, 0.028, z - 0.005))
			st.add_vertex(Vector3(side * 0.04, 0.028, z + 0.005))
			st.add_vertex(Vector3(side * 0.085, 0.0, z * 1.6))
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.34, 0.22)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, mat)
	return mesh
