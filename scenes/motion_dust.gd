# file: scenes/motion_dust.gd
extends RefCounted


## 불러온 뒤: 앞 자리의 동물 위치를 잊는다. 남겨 두면 자리 차이를 뛴 것으로 보고 헛 흙먼지를 낸다
func reset(host: Variant) -> void:
	for entry: Variant in host.get_meta("motion_dust_active", []):
		if entry is Dictionary and is_instance_valid(entry.get("node")):
			entry["node"].free()
	for key: String in ["motion_dust_active", "motion_dust_prev", "motion_dust_next", "motion_dust_clock"]:
		if host.has_meta(key):
			host.remove_meta(key)


func tick(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Node3D) or not is_instance_valid(host):
		return {"ok": false}
	if not is_finite(delta) or delta <= 0.0:
		return {"ok": false}
	var player: Variant = host.get("_player")
	var world: Variant = host.get("_world")
	var sim: Variant = host.get("_sim")
	if player == null or not (player is Object):
		return {"ok": false}
	if world == null or not (world is Object):
		return {"ok": false}
	if sim == null or not (sim is Object):
		return {"ok": false}
	if not world.has_method("height_at") or not world.has_method("biome_at") or not world.has_method("water_at"):
		return {"ok": false}
	if not sim.has_method("get_total_minutes") or not sim.has_method("get_weather"):
		return {"ok": false}
	if not host.has_meta("animal_views"):
		return {"ok": false}
	var animal_views: Variant = host.get_meta("animal_views")
	if not (animal_views is Dictionary):
		return {"ok": false}

	var clock: float = 0.0
	if host.has_meta("motion_dust_clock"):
		var saved_clock: Variant = host.get_meta("motion_dust_clock")
		if _is_number(saved_clock):
			var c: float = float(saved_clock)
			if is_finite(c) and c >= 0.0:
				clock = c
	clock += delta

	var active: Array = []
	if host.has_meta("motion_dust_active"):
		var saved_active: Variant = host.get_meta("motion_dust_active")
		if saved_active is Array:
			var raw_active: Array = saved_active
			for entry: Variant in raw_active:
				if not (entry is Dictionary):
					continue
				var e: Dictionary = entry
				var node_v: Variant = e.get("node", null)
				if not (node_v is GPUParticles3D) or not is_instance_valid(node_v):
					continue
				var born_v: Variant = e.get("born", 0.0)
				if not _is_number(born_v):
					continue
				var born: float = float(born_v)
				if not is_finite(born):
					continue
				if clock - born >= 0.8:
					(node_v as GPUParticles3D).free()
					continue
				active.append(e)

	var prev: Dictionary = {}
	if host.has_meta("motion_dust_prev"):
		var saved_prev: Variant = host.get_meta("motion_dust_prev")
		if saved_prev is Dictionary:
			prev = saved_prev
	var next: Dictionary = {}
	if host.has_meta("motion_dust_next"):
		var saved_next: Variant = host.get_meta("motion_dust_next")
		if saved_next is Dictionary:
			next = saved_next

	var keys: Array = (animal_views as Dictionary).keys()
	keys.sort()
	for k: Variant in keys:
		if not (k is String):
			continue
		var key: String = k
		var node_v: Variant = (animal_views as Dictionary).get(key, null)
		if not (node_v is Node3D) or not is_instance_valid(node_v):
			prev.erase(key)
			next.erase(key)
			continue
		var node: Node3D = node_v
		var pos: Vector3 = node.position
		if not is_finite(pos.x) or not is_finite(pos.y) or not is_finite(pos.z):
			prev.erase(key)
			next.erase(key)
			continue
		if not prev.has(key):
			prev[key] = pos
			continue
		var prev_v: Variant = prev.get(key, null)
		if not (prev_v is Vector3):
			prev[key] = pos
			continue
		var prev_pos: Vector3 = prev_v
		var moved_xz: float = Vector2(pos.x - prev_pos.x, pos.z - prev_pos.z).length()
		prev[key] = pos
		if moved_xz > 25.0:
			continue
		var speed: float = moved_xz / delta
		if speed < 3.0:
			continue
		var player_pos: Vector3 = (player as Node3D).position
		if Vector2(pos.x, pos.z).distance_to(Vector2(player_pos.x, player_pos.z)) > 40.0:
			continue
		var xz: Vector2 = Vector2(pos.x, pos.z)
		var ground_raw: Variant = world.call("height_at", xz)
		if not _is_number(ground_raw):
			continue
		var ground_y: float = float(ground_raw)
		if not is_finite(ground_y):
			continue
		var gap: float = pos.y - ground_y
		if gap < -0.5 or gap > 1.0:
			continue
		var minute: int = int(sim.call("get_total_minutes"))
		var weather: Dictionary = sim.call("get_weather")
		var water: Variant = world.call("water_at", xz, minute, weather)
		if not (water is Dictionary):
			continue
		var depth_v: Variant = (water as Dictionary).get("depth", 0.0)
		if not _is_number(depth_v):
			continue
		if float(depth_v) > 0.05:
			continue
		var biome: String = String(world.call("biome_at", xz))
		if biome in ["OCEAN", "RIDGE", "ROCKY_SHORE"] or String(weather.get("kind", "")) in ["RAIN", "STORM"] or float(weather.get("rain_mm_h", 0.0)) > 0.0:
			continue  # 바위와 젖은 땅에서는 먼지가 나지 않는다
		var next_v: Variant = next.get(key, 0.0)
		var next_time: float = 0.0
		if _is_number(next_v):
			next_time = float(next_v)
		if clock < next_time:
			continue
		if active.size() >= 6:
			continue
		var puff: GPUParticles3D = _make_puff(host, biome, Vector3(pos.x, ground_y + 0.05, pos.z))
		active.append({"node": puff, "born": clock})
		next[key] = clock + 0.25

	for pk: Variant in prev.keys():
		if not (animal_views as Dictionary).has(pk):
			prev.erase(pk)
	for nk: Variant in next.keys():
		if not (animal_views as Dictionary).has(nk):
			next.erase(nk)

	host.set_meta("motion_dust_prev", prev)
	host.set_meta("motion_dust_next", next)
	host.set_meta("motion_dust_active", active)
	host.set_meta("motion_dust_clock", clock)
	return {"ok": true, "spawned": _spawned_count(active, clock), "active": active.size()}


func _is_number(v: Variant) -> bool:
	return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT


func _spawned_count(active: Array, clock: float) -> int:
	var count: int = 0
	for entry: Variant in active:
		if entry is Dictionary:
			var e: Dictionary = entry
			var born_v: Variant = e.get("born", 0.0)
			if _is_number(born_v) and float(born_v) == clock:
				count += 1
	return count


func _make_puff(host: Variant, biome: String, position: Vector3) -> GPUParticles3D:
	var root: Variant = null
	if host.has_meta("motion_dust_root"):
		root = host.get_meta("motion_dust_root")
	if not (root is Node3D) or not is_instance_valid(root):
		root = Node3D.new()
		(root as Node3D).name = "MotionDust"
		(host as Node3D).add_child(root as Node3D)
		host.set_meta("motion_dust_root", root)

	var color: Color = Color(0.72, 0.62, 0.48, 0.30)
	if biome == "MEADOW" or biome == "LOWLAND_FOREST":
		color = Color(0.45, 0.47, 0.33, 0.26)

	# 재질, 그림, 모양은 색마다 한 번만 만들어 나눠 쓴다
	var key: int = color.to_rgba32()
	if not _shared.has(key):
		_shared[key] = _puff_parts(color)
	var parts: Array = _shared[key]
	var puff: GPUParticles3D = GPUParticles3D.new()
	puff.name = "MotionDustPuff"
	puff.amount = 12
	puff.lifetime = 0.8
	puff.one_shot = true
	puff.explosiveness = 1.0
	puff.preprocess = 0.0
	puff.process_material = parts[0]
	puff.draw_pass_1 = parts[1]
	puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(root as Node3D).add_child(puff)
	puff.position = position
	puff.emitting = true
	return puff

static var _shared: Dictionary = {}

func _puff_parts(color: Color) -> Array:
	var pm: ParticleProcessMaterial = ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.10
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 60.0
	pm.gravity = Vector3(0.0, -0.18, 0.0)
	pm.initial_velocity_min = 0.10
	pm.initial_velocity_max = 0.40
	pm.scale_min = 0.35
	pm.scale_max = 0.80
	pm.color = color
	# 옅게 피었다가 퍼지면서 사라진다(예전에는 0.8초 뒤 한꺼번에 없어졌다)
	var fade: Gradient = Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.15, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	var ramp: GradientTexture1D = GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	var grow: Curve = Curve.new()
	grow.add_point(Vector2(0.0, 0.4))
	grow.add_point(Vector2(1.0, 1.0))
	var widen: CurveTexture = CurveTexture.new()
	widen.curve = grow
	pm.scale_curve = widen

	var img: Image = Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
	for y: int in 32:
		for x: int in 32:
			var dx: float = (float(x) + 0.5 - 16.0) / 16.0
			var dy: float = (float(y) + 0.5 - 16.0) / 16.0
			var d: float = Vector2(dx, dy).length()
			var a: float = clampf(1.0 - d, 0.0, 1.0)
			var alpha: float = minf(1.0, a * 1.6)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))

	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true  # 이것이 없으면 입자 크기가 무시되어 알마다 18cm 솜뭉치가 된다
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.albedo_color = Color(1.0, 1.0, 1.0, 0.6)
	mat.albedo_texture = ImageTexture.create_from_image(img)

	var mesh: QuadMesh = QuadMesh.new()
	mesh.size = Vector2(0.14, 0.14)
	mesh.material = mat
	return [pm, mesh]
