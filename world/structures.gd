extends RefCounted

const Water := preload("res://world/water.gd")
const TerrainMesh := preload("res://render/terrain_mesh.gd")
const StructureShader := preload("res://render/shaders/structure.gdshader")
const DOCK_WIDTH_M := 2.4
const DOCK_PLANK_WIDTH_M := 0.18
const DOCK_PLANK_GAP_M := 0.025
const DOCK_PILING_RADIUS_M := 0.11
const DOCK_PILING_SPACING_M := 2.5
const DOCK_CLEARANCE_HIGH_TIDE_M := 0.65
const DOCK_MIN_LOW_DEPTH_M := 1.2
const DOCK_MIN_EMBED_M := 0.35
const DOCK_MAX_LEN_M := 64.0
const CABIN_EAVE_M := 0.55
const CabinModel := preload("res://render/cabin_model.gd")
const Timber := preload("res://render/timber.gd")
const StoneWork := preload("res://render/stone_work.gd")
const DeckWood := preload("res://render/deck_wood.gd")
const PHOTO_KEYS := {0: "wood_planks", 2: "roof_shingles", 6: "bark_oak"}
static var _textures := {}
static var _photos := {}
static var _materials := {}

static func get_shared_textures() -> Dictionary:
	if _textures.is_empty():
		var noise := FastNoiseLite.new()
		noise.seed = 4719
		noise.frequency = 0.09
		var image := noise.get_seamless_image(128, 128)
		image.convert(Image.FORMAT_RGB8)
		var normals := image.duplicate() as Image
		normals.bump_map_to_normal_map(2.0)
		image.generate_mipmaps()
		normals.generate_mipmaps(true)
		_textures = {"noise_tex": ImageTexture.create_from_image(image), "normal_tex": ImageTexture.create_from_image(normals)}
	return _textures.duplicate()

static func set_textures(textures: Dictionary) -> void:
	_photos = textures.duplicate()
	for kind in _materials:
		_bind_photo(_materials[kind], kind)

static func _bind_photo(mat: ShaderMaterial, kind: int) -> void:
	var key: int = clampi(kind, 0, 6)
	var prefix: String = PHOTO_KEYS.get(key, "")
	var enabled: bool = not prefix.is_empty()
	for channel in ["albedo", "normal", "hra"]:
		var texture: Texture2D = _photos.get(prefix + "_" + channel) as Texture2D
		enabled = enabled and texture != null
		mat.set_shader_parameter("photo_" + channel, texture)
	mat.set_shader_parameter("use_photo", enabled)
	var colors: Array[Color] = [Color("916544"), Color("80796c"), Color("5b4a3c"), Color("b79462"), Color("484e55"), Color("ffbc70"), Color("65452f")]
	var roughness_values: Array[float] = [0.85, 0.94, 0.8, 0.95, 0.45, 0.22, 0.9]
	mat.set_shader_parameter("base_color", colors[key])
	mat.set_shader_parameter("roughness_val", roughness_values[key])
	mat.set_shader_parameter("metallic_val", 0.65 if key == 4 else 0.0)
	mat.set_shader_parameter("always_glow", 1.0 if key == 5 else 0.0)
	if key == 0:
		mat.set_shader_parameter("base_color", Color("897c6b"))
		mat.set_shader_parameter("roughness_val", 0.85)
	if key == 5:
		mat.set_shader_parameter("base_color", Color("253542"))
		mat.set_shader_parameter("roughness_val", 0.18)
		mat.set_shader_parameter("metallic_val", 0.0)
		mat.set_shader_parameter("always_glow", 1.0)
		mat.set_shader_parameter("emission_color", Color("ffad55"))
		mat.set_shader_parameter("emission_strength", 1.6)

static func make_material(kind: int = 0) -> ShaderMaterial:
	var key := clampi(kind, 0, 6)
	if not _materials.has(key):
		_materials[key] = _build_material(key)
	return _materials[key]

static func _root(type: String, origin: Vector3, yaw: float, parent: Node3D, flags: Array) -> Node3D:
	var root := Node3D.new()
	root.name = type.to_pascal_case()
	root.position = origin
	root.rotation.y = yaw
	root.set_meta("structure_type", type)
	for flag in flags:
		root.set_meta("has_" + flag, true)
	if parent != null:
		parent.add_child(root)
	return root

static func _light(root: Node3D, label: String, position: Vector3, energy: float) -> void:
	var light: OmniLight3D = OmniLight3D.new()
	light.name = label
	light.position = position
	light.light_color = Color("ffb066")
	light.omni_range = 14.0
	var value: Variant = make_material(5).get_shader_parameter("night_factor")
	var factor: float = 0.0 if value == null else clampf(float(value), 0.0, 1.0)
	light.set_meta("base_energy", energy)
	light.light_energy = energy * factor
	root.add_child(light)
	if label == "WindowLight" or label == "LanternLight":
		light.add_to_group("lantern_fog_lights")

static func _sample_ground_y(waterways: Dictionary, xz: Vector2) -> float:
	var n := int(waterways.get("size", 0))
	var cell := float(waterways.get("cell_size", 16.0))
	var heights: PackedFloat32Array = waterways.get("heights", PackedFloat32Array())
	if n <= 0 or cell <= 0.0 or heights.size() != n * n:
		return 0.0
	var half := n * cell * 0.5
	if xz.x < -half or xz.y < -half or xz.x >= half or xz.y >= half:
		return -26.0
	return TerrainMesh.sample_grid_bilinear(heights, n, cell, xz)

static var _ground: Array = []  # [waterways, biomes]: 그 세계의 그려진 땅

static func use_ground(waterways: Dictionary, biomes: Dictionary) -> void:
	_ground = [waterways, biomes]

## 말뚝·계단·다리 끝을 놓는 높이 = 그려지고 걸어지는 땅. 자리를 찾을 때는 _sample_ground_y(원본)를 써서 시설이 옮겨지지 않게 한다
static func _drawn_y(waterways: Dictionary, xz: Vector2) -> float:
	var raw: float = _sample_ground_y(waterways, xz)
	if raw <= -26.0 or _ground.is_empty() or not is_same(_ground[0], waterways):
		return raw
	return TerrainMesh.surface_height(waterways, _ground[1], xz)

static func find_dock_plan(dock_cell: Vector2i, waterways: Dictionary, max_len_m: float = DOCK_MAX_LEN_M, min_depth_m: float = DOCK_MIN_LOW_DEPTH_M) -> Dictionary:
	var cell := float(waterways.get("cell_size", 16.0))
	var origin := (Vector2(dock_cell) + Vector2.ONE * (0.5 - float(waterways.get("size", 128)) * 0.5)) * cell
	var low := Water.tide_height(540)
	var high := Water.tide_height(180)
	var deck := maxf(high + DOCK_CLEARANCE_HIGH_TIDE_M, _sample_ground_y(waterways, origin) + 0.12)
	var limit := clampf(max_len_m, 0.0, DOCK_MAX_LEN_M)
	var best := -INF
	var plan := {}
	for i in 16:
		var dir := Vector2.RIGHT.rotated(TAU * i / 16.0)
		var run := 0
		var length := minf(0.5, limit)
		while length > 0.0:
			var tip := maxf(0.0, low - _sample_ground_y(waterways, origin + dir * length))
			run = run + 1 if tip >= min_depth_m else 0
			if length == limit or (run >= 8 and length >= 8.0):
				var depths: Array[float] = []
				var distance := length * 0.6
				while distance <= length + 0.001:
					depths.append(maxf(0.0, low - _sample_ground_y(waterways, origin + dir * distance)))
					distance += 0.5
				depths.sort()
				var median := depths[depths.size() >> 1]
				var valid := median >= min_depth_m and tip >= min_depth_m
				var score := (1000.0 - length + minf(tip, 26.0) * 0.01) if valid else median
				if score > best:
					best = score
					plan = {"origin_xz": origin, "direction": dir, "length_m": length, "width_m": DOCK_WIDTH_M,
						"deck_y": deck, "deck_bottom_y": deck - 0.08, "high_tide_y": high, "low_tide_y": low,
						"outer_median_low_depth_m": median, "tip_low_depth_m": tip, "min_piling_embed_m": 0.5,
						"plank_width_m": DOCK_PLANK_WIDTH_M, "plank_gap_m": DOCK_PLANK_GAP_M,
						"piling_radius_m": DOCK_PILING_RADIUS_M, "piling_spacing_m": DOCK_PILING_SPACING_M}
				if valid:
					break
			if length == limit:
				break
			length = minf(length + 0.5, limit)
	return plan

static func _planks(part: Part, width: float, start: float, length: float, y: float) -> void:
	var step := DOCK_PLANK_WIDTH_M + DOCK_PLANK_GAP_M
	var count := maxi(1, floori((length + DOCK_PLANK_GAP_M) / step))
	var offset := (length - (count - 1) * step - DOCK_PLANK_WIDTH_M) * 0.5
	var sawn: bool = DeckWood.material() != null
	for i in count:
		var at := Vector3(0, y - 0.04, start + offset + i * step + 0.09)
		if sawn:
			DeckWood.plank(part.surface, at, Vector3(width, 0.08, DOCK_PLANK_WIDTH_M))
		else:
			part.box(at, Vector3(width, 0.08, DOCK_PLANK_WIDTH_M))

## 널의 재질: 결 그림이 있으면 그것, 없으면 옛 판자
static func _plank_material() -> ShaderMaterial:
	var sawn: ShaderMaterial = DeckWood.material()
	return sawn if sawn != null else make_material()

static func _deck(root: Node3D, waterways: Dictionary, start: float, length: float, y: float, width: float, fallback: float) -> void:
	var dock: bool = root.get_meta("structure_type") == "dock"
	var lantern: bool = root.has_meta("has_lantern")
	var boards: Part = Part.new()
	var beams: Part = _timber_part("sawn")
	var posts: Part = _timber_part("log")
	var rails: Part = _timber_part("rope" if dock else "sawn")
	_planks(boards, width, start, length, y)
	var intervals: int = maxi(1, ceili(length / DOCK_PILING_SPACING_M))
	var edge: float = width * 0.5 - 0.12
	for side: float in [-edge, edge]:
		beams.box(Vector3(side, y - 0.14, start + length * 0.5), Vector3(0.16, 0.12, length))
		for i: int in range(intervals + 1):
			var z: float = start + minf(i * DOCK_PILING_SPACING_M, length)
			var point: Vector3 = root.position + root.basis * Vector3(side, 0, z)
			var ground: float = fallback if waterways.is_empty() else _drawn_y(waterways, Vector2(point.x, point.z))
			var top: float = y + (1.9 if lantern and i == intervals and side > 0 else 0.95)
			posts.pole(Vector3(side, minf(ground - 0.5, y - 0.3), z), Vector3(side, top, z), DOCK_PILING_RADIUS_M)
			if i == 0:
				continue
			var previous: float = start + (i - 1) * DOCK_PILING_SPACING_M
			var last: Vector3 = Vector3(side, y + 0.8, previous)
			for j: int in range(1, 6):
				var t: float = j / 5.0
				var next: Vector3 = Vector3(side, y + 0.8 - (0.16 if dock else 0.04) * sin(PI * t), lerpf(previous, z, t))
				rails.pole(last, next, 0.025)
				last = next
	boards.attach(root, "Planks", _plank_material())
	beams.attach(root, "Beams", _timber_material("sawn", make_material()))
	posts.attach(root, "Pilings", _timber_material("log", make_material(6)))
	rails.attach(root, "Ropes" if dock else "Rails", _timber_material("rope" if dock else "sawn", make_material(3)))
	if lantern:
		var frame: Part = Part.new()
		var glow: Part = Part.new()
		var center: Vector3 = Vector3(edge, y + 2.05, start + length)
		for dy: float in [-0.15, 0.15]:
			frame.box(center + Vector3.UP * dy, Vector3(0.28, 0.06, 0.28))
		glow.box(center, Vector3(0.2, 0.24, 0.2))
		frame.attach(root, "Lantern", make_material(4))
		glow.attach(root, "LanternGlow", make_material(5))
		_light(root, "LanternLight", center, 2.8)

static func build_dock(dock_cell: Vector2i, waterways: Dictionary, parent: Node3D = null) -> Node3D:
	var plan := find_dock_plan(dock_cell, waterways)
	var o: Vector2 = plan.origin_xz
	var d: Vector2 = plan.direction
	var root := _root("dock", Vector3(o.x, 0, o.y), atan2(d.x, d.y), parent, ["planks", "pilings", "rope", "lantern"])
	root.set_meta("dock_plan", plan)
	for key in ["deck_y", "deck_bottom_y", "direction", "length_m", "outer_median_low_depth_m", "min_piling_embed_m"]:
		root.set_meta(key, plan[key])
	_deck(root, waterways, 0, plan.length_m, plan.deck_y, DOCK_WIDTH_M, -1.0)
	var coil: Part = _timber_part("rope")
	var coil_x: float = -0.95
	var coil_z: float = plan.length_m - 1.1
	for layer: int in 2:
		var layer_y: float = plan.deck_y + (0.035 if layer == 0 else 0.105)
		var previous: Vector3 = Vector3(coil_x + 0.16, layer_y, coil_z)
		for segment: int in 16:
			var angle: float = TAU * float(segment + 1) / 16.0
			var next: Vector3 = Vector3(coil_x + 0.16 * cos(angle), layer_y, coil_z + 0.16 * sin(angle))
			coil.pole(previous, next, 0.035)
			previous = next
	coil.attach(root, "RopeCoil", _timber_material("rope", make_material(3)))
	var cleat: Part = Part.new()
	var cleat_x: float = -0.95
	var cleat_z: float = plan.length_m - 0.58
	cleat.box(Vector3(cleat_x, plan.deck_y + 0.02, cleat_z), Vector3(0.10, 0.04, 0.34))
	cleat.box(Vector3(cleat_x, plan.deck_y + 0.075, cleat_z - 0.10), Vector3(0.07, 0.11, 0.07))
	cleat.box(Vector3(cleat_x, plan.deck_y + 0.075, cleat_z + 0.10), Vector3(0.07, 0.11, 0.07))
	cleat.box(Vector3(cleat_x, plan.deck_y + 0.12, cleat_z), Vector3(0.06, 0.06, 0.30))
	cleat.attach(root, "Cleat", make_material(4))
	var deck_collision: StaticBody3D = StaticBody3D.new()
	deck_collision.name = "DeckCollision"
	root.add_child(deck_collision)
	var deck_shape: CollisionShape3D = CollisionShape3D.new()
	var deck_box: BoxShape3D = BoxShape3D.new()
	deck_box.size = Vector3(DOCK_WIDTH_M, 0.2, plan.length_m)
	deck_shape.shape = deck_box
	deck_shape.position = Vector3(0.0, plan.deck_y - 0.1, plan.length_m * 0.5)
	deck_collision.add_child(deck_shape)
	if not waterways.is_empty() and _sample_ground_y(waterways, o) < 0.9:
		var best_reach: float = -1.0
		var best_way: Vector2 = Vector2.ZERO
		for dir_i: int in 16:
			var way: Vector2 = Vector2.RIGHT.rotated(TAU * float(dir_i) / 16.0)
			var dist: float = 0.5
			while dist <= 80.0:
				if _sample_ground_y(waterways, o + way * dist) >= 0.9:
					if best_reach < 0.0 or dist < best_reach:
						best_reach = dist
						best_way = way
					break
				dist += 0.5
		if best_reach >= 0.0:
			var end_y: float = _drawn_y(waterways, o + best_way * best_reach) + 0.1
			var walkway := Node3D.new()
			walkway.name = "Walkway"
			walkway.rotation.y = atan2(best_way.x, best_way.y) - atan2(d.x, d.y)
			root.add_child(walkway)
			var boards := Part.new()
			# 널 한 장은 평평하니, 비탈이 급하면 더 잘게 나눠 밟는 경사면과 0.06m 안에서 만나게 한다
			var count: int = maxi(ceili(best_reach / 1.5), ceili(absf(end_y - float(plan.deck_y)) / 0.12))
			var piece: float = best_reach / float(count)
			for i: int in count:
				var y_i: float = lerpf(plan.deck_y, end_y, (float(i) + 0.5) / float(count))
				_planks(boards, 1.6, float(i) * piece, piece, y_i)
			var posts := _timber_part("log")
			var z: float = 0.0
			while z <= best_reach:
				var board_y: float = lerpf(plan.deck_y, end_y, z / best_reach)
				var ground: float = _drawn_y(waterways, o + best_way * z)
				var bottom: float = minf(ground, board_y) - 0.5
				var top: float = board_y - 0.08
				for side: float in [-0.65, 0.65]:
					posts.box(Vector3(side, (bottom + top) * 0.5, z), Vector3(DOCK_PILING_RADIUS_M * 2.0, top - bottom, DOCK_PILING_RADIUS_M * 2.0))
				z += DOCK_PILING_SPACING_M
			boards.attach(walkway, "Planks", _plank_material())
			posts.attach(walkway, "Pilings", _timber_material("log", make_material(6)))
			walkway.set_meta("reach", best_reach)
			walkway.set_meta("end_y", end_y)
			_walkway_collision(walkway, best_reach, plan.deck_y, end_y)
	return root

# 널 윗면은 경사면 하나다. 가장자리를 41도로 깎아, 땅과의 턱이 낮은 곳은 옆과 끝에서 걸어 올라선다
static func _walkway_collision(walkway: Node3D, reach: float, from_y: float, to_y: float) -> void:
	var points := PackedVector3Array()
	for side: float in [-1.0, 1.0]:
		points.append_array([Vector3(side * 0.8, from_y, 0.0), Vector3(side * 0.8, to_y, reach),
			Vector3(side * 1.2, from_y - 0.35, -0.4), Vector3(side * 1.2, to_y - 0.35, reach + 0.4)])
	var shape := ConvexPolygonShape3D.new()
	shape.points = points
	var collision := CollisionShape3D.new()
	collision.shape = shape
	var body := StaticBody3D.new()
	body.name = "WalkwayCollision"
	walkway.add_child(body)
	body.add_child(collision)

## 점(부두의 부모 좌표)이 잔교나 널다리 위인가. 여기서는 발밑 물을 셈하지 않는다
static func on_dock(dock: Node3D, point: Vector3) -> bool:
	return dock_top(dock, point) < INF

## 그 자리의 널 윗면 높이. 널다리는 뭍 쪽으로 기울어 내려간다. 널 밖이면 INF
static func dock_top(dock: Node3D, point: Vector3) -> float:
	var plan: Dictionary = dock.get_meta("dock_plan")
	var local: Vector3 = dock.transform.affine_inverse() * point
	var deck_y: float = float(plan.get("deck_y", 0.0))
	if absf(local.x) <= float(plan["width_m"]) * 0.5 and local.z >= 0.0 and local.z <= float(plan["length_m"]):
		return deck_y
	var walkway := dock.get_node_or_null("Walkway") as Node3D
	if walkway == null or not walkway.has_meta("reach"):
		return INF
	local = walkway.transform.affine_inverse() * local
	var reach: float = float(walkway.get_meta("reach"))
	if absf(local.x) > 1.2 or local.z < -0.4 or local.z > reach + 0.4:  # 충돌체(_walkway_collision)와 같은 자리
		return INF
	var end: float = float(walkway.get_meta("end_y")) if walkway.has_meta("end_y") else deck_y
	var beyond: float = maxf(maxf(-local.z, local.z - reach), absf(local.x) - 0.8)  # 끝 너머와 옆 빗면은 깎은 면을 따라 낮아진다
	return lerpf(deck_y, end, clampf(local.z / maxf(reach, 0.001), 0.0, 1.0)) - 0.35 * clampf(beyond / 0.4, 0.0, 1.0)

static func build_bridge(origin: Vector3, flow_dir: Vector2 = Vector2(0.0, 1.0), span_m: float = 16.0, parent: Node3D = null, waterways: Dictionary = {}) -> Node3D:
	var span: float = span_m if is_finite(span_m) and span_m > 0.0 else 16.0
	var origin_y: float = origin.y if is_finite(origin.y) else 0.0
	var yaw: float = atan2(flow_dir.y, -flow_dir.x) if not flow_dir.is_zero_approx() else PI * 0.5
	var root: Node3D = _root("bridge", Vector3(origin.x, 0.0, origin.z), yaw, parent, ["stone_slabs", "edge_stones", "abutments"])
	var across_xz: Vector2 = Vector2(sin(yaw), cos(yaw))
	var center_xz: Vector2 = Vector2(origin.x, origin.z)
	var end_a_xz: Vector2 = center_xz - across_xz * span * 0.5
	var end_b_xz: Vector2 = center_xz + across_xz * span * 0.5
	var bank_a_y: float = origin_y
	var bank_b_y: float = origin_y
	var center_ground_y: float = origin_y
	if not waterways.is_empty():
		var sampled_a: float = _drawn_y(waterways, end_a_xz)
		if is_finite(sampled_a) and sampled_a > -25.0:
			bank_a_y = sampled_a
		var sampled_b: float = _drawn_y(waterways, end_b_xz)
		if is_finite(sampled_b) and sampled_b > -25.0:
			bank_b_y = sampled_b
		var sampled_center: float = _drawn_y(waterways, center_xz)
		if is_finite(sampled_center) and sampled_center > -25.0:
			center_ground_y = sampled_center
	var water_y: float = minf(bank_a_y, bank_b_y) - 1.0
	if not waterways.is_empty():
		var water: Dictionary = Water.water_at(center_xz, 180, {}, waterways)
		var surface_y: float = float(water.get("surface_y", water_y))
		if String(water.get("kind", "DRY")) != "DRY" and is_finite(surface_y):
			water_y = surface_y
	var end_top_a: float = maxf(bank_a_y, water_y + 0.3)
	var end_top_b: float = maxf(bank_b_y, water_y + 0.3)
	var apex_top_y: float = maxf(end_top_a, end_top_b) + 0.35
	root.set_meta("bridge_water_y", water_y)
	root.set_meta("bank_a_y", bank_a_y)
	root.set_meta("bank_b_y", bank_b_y)
	root.set_meta("end_top_a", end_top_a)
	root.set_meta("end_top_b", end_top_b)
	root.set_meta("apex_top", apex_top_y)
	var slab_count: int = 9
	var width_m: float = 3.8
	var thickness_m: float = 0.28
	var step_m: float = span / float(slab_count)
	var slab_len_m: float = maxf(0.1, step_m - 0.06)
	var tops: Array[float] = []
	for i: int in range(slab_count):
		var top: float = 0.0
		if i <= 4:
			var t_a: float = float(i) / 4.0
			var s_a: float = t_a * t_a * (3.0 - 2.0 * t_a)
			top = end_top_a + (apex_top_y - end_top_a) * s_a
		else:
			var t_b: float = float(slab_count - 1 - i) / 4.0
			var s_b: float = t_b * t_b * (3.0 - 2.0 * t_b)
			top = end_top_b + (apex_top_y - end_top_b) * s_b
		tops.append(top)
	var cut: ShaderMaterial = StoneWork.material()  # 돌 그림이 있으면 돌을 쌓은 모습(치수는 같다)
	var stone: ShaderMaterial = cut if cut != null else make_material(1)
	for i: int in range(slab_count):
		var slab_center_z: float = -span * 0.5 + (float(i) + 0.5) * step_m
		var top: float = tops[i]
		var slab: Part = Part.new()
		if cut != null:
			StoneWork.wall(slab.surface, Vector3(0.0, top - thickness_m * 0.5, slab_center_z), Vector3(width_m, thickness_m, step_m), 3 + i % 2, 1)
		else:
			slab.box(Vector3(0.0, top - thickness_m * 0.5, slab_center_z), Vector3(width_m, thickness_m, slab_len_m))
		slab.attach(root, "Slab_%d" % i, stone)
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "SlabCollision"
	root.add_child(body)
	for i: int in range(slab_count):
		var slab_center_z: float = -span * 0.5 + (float(i) + 0.5) * step_m
		var top: float = tops[i]
		var collision: CollisionShape3D = CollisionShape3D.new()
		collision.name = "SlabCollision_%d" % i
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = Vector3(width_m, thickness_m, slab_len_m)
		collision.shape = shape
		collision.position = Vector3(0.0, top - thickness_m * 0.5, slab_center_z)
		body.add_child(collision)
	var edge_stones: Part = Part.new()
	for i: int in range(slab_count):
		var slab_center_z: float = -span * 0.5 + (float(i) + 0.5) * step_m
		var top: float = tops[i]
		for side_x: float in [-1.72, 1.72]:
			if cut == null:
				edge_stones.box(Vector3(side_x, top + 0.06, slab_center_z), Vector3(0.36, 0.24, slab_len_m))
				continue
			for part: int in 2:  # 난간 돌: 칸마다 길이와 높이가 다른 둘
				var seed: float = fposmod(sin(float(i * 4 + part) * 12.9898 + side_x) * 43758.5453, 1.0)
				var long: float = step_m * (0.5 + (seed - 0.5) * 0.24 * (1.0 if part == 0 else -1.0))
				var z0: float = slab_center_z - step_m * 0.5 + (0.0 if part == 0 else step_m - long)
				var tall: float = 0.2 + 0.07 * fposmod(seed * 7.0, 1.0)
				StoneWork.stone(edge_stones.surface, Vector3(side_x, top - 0.06 + tall * 0.5, z0 + long * 0.5), Vector3(0.34 + 0.05 * seed, tall, long - 0.02), seed)
	edge_stones.attach(root, "EdgeStones", stone)
	for end_index: int in range(2):
		var end_top: float = end_top_a if end_index == 0 else end_top_b
		var bank_y: float = bank_a_y if end_index == 0 else bank_b_y
		var center_z: float = (1.0 if end_index == 1 else -1.0) * (span * 0.5 - 0.7)
		var abutment_top: float = end_top - thickness_m
		var abutment_bottom: float = minf(bank_y, center_ground_y) - 0.6
		if abutment_bottom > abutment_top - 0.5:
			abutment_bottom = abutment_top - 0.5
		var height: float = abutment_top - abutment_bottom
		var abutment: Part = Part.new()
		if cut != null:
			StoneWork.wall(abutment.surface, Vector3(0.0, (abutment_top + abutment_bottom) * 0.5, center_z), Vector3(4.2, height, 1.4), 4, maxi(1, roundi(height / 0.34)), 0.03)
		else:
			abutment.box(Vector3(0.0, (abutment_top + abutment_bottom) * 0.5, center_z), Vector3(4.2, height, 1.4))
		abutment.attach(root, "Abutment_%d" % end_index, stone)
	if cut != null:  # 난간 끝은 큰 돌이 땅에 반쯤 묻혀 마무리된다
		var ends: Part = Part.new()
		for end_index: int in 2:
			var side: float = -1.0 if end_index == 0 else 1.0
			var end_top: float = end_top_a if end_index == 0 else end_top_b
			for side_x: float in [-1.78, 1.78]:
				for k: int in 3:
					var seed: float = fposmod(sin(float(end_index * 7 + k) * 4.7 + side_x * 3.3) * 43758.5453, 1.0)
					var at := Vector3(side_x + signf(side_x) * 0.16 * float(k), 0.0, side * (span * 0.5 + 0.12 + 0.28 * float(k)))
					var world_at: Vector3 = root.transform * at
					var ground: float = _drawn_y(waterways, Vector2(world_at.x, world_at.z)) if not waterways.is_empty() else end_top - 0.3
					var crown: float = clampf(ground + 0.3 - 0.07 * float(k), end_top - 0.55, end_top + 0.34 - 0.14 * float(k))
					var size := Vector3(0.5 - 0.08 * float(k) + 0.14 * seed, maxf(0.25, crown - ground + 0.2), 0.42 - 0.05 * float(k))
					at.y = crown - size.y * 0.5
					StoneWork.stone(ends.surface, at, size, seed)
		ends.attach(root, "EndStones", stone)
	if not waterways.is_empty():
		_end_ramps(root, waterways, span, [end_top_a, end_top_b], stone)
	return root

## 다리 끝이 땅(물밑)보다 턱 높이 넘게 떠 있으면 돌계단을 놓는다. 그쪽에서도 올라탄다
static func _end_ramps(root: Node3D, waterways: Dictionary, span: float, tops: Array, stone: Material) -> void:
	var body: StaticBody3D = null
	var steps: Part = Part.new()
	for i: int in 2:
		var side: float = -1.0 if i == 0 else 1.0
		var top: float = tops[i]
		var from: float = side * (span * 0.5 - 0.05)
		var reach: float = 0.0
		var foot: float = top
		for k: int in 3:  # 발치의 땅을 보고 길이를 다시 잡는다. 경사 37도 남짓
			var p: Vector3 = root.transform * Vector3(0.0, 0.0, from + side * reach)
			foot = _drawn_y(waterways, Vector2(p.x, p.z))
			reach = clampf((top - foot) / 0.75, 0.0, 5.0)
		if top - foot <= 0.36:
			continue
		if body == null:
			body = StaticBody3D.new()
			body.name = "EndRamps"
			root.add_child(body)
		var points := PackedVector3Array()
		for x: float in [-1.6, 1.6]:
			points.append(Vector3(x, top, from))
			points.append(Vector3(x, foot - 0.02, from + side * reach))
			points.append(Vector3(x, foot - 0.4, from + side * reach))
			points.append(Vector3(x, foot - 0.4, from))
		var shape := CollisionShape3D.new()
		var hull := ConvexPolygonShape3D.new()
		hull.points = points
		shape.shape = hull
		body.add_child(shape)
		var count: int = ceili((top - foot) / 0.22)
		var rise: float = (top - foot) / float(count)
		var tread: float = reach / float(count)
		for n: int in count:
			var y: float = top - rise * (float(n) + 0.5)
			var h: float = y - (foot - 0.4)
			if StoneWork.material() != null:
				StoneWork.wall(steps.surface, Vector3(0.0, y - h * 0.5, from + side * tread * (float(n) + 0.5)), Vector3(3.2, h, tread), 2 + (n + i) % 3, 1)
			else:
				steps.box(Vector3(0.0, y - h * 0.5, from + side * tread * (float(n) + 0.5)), Vector3(3.2, h, tread))
	if body != null:
		steps.attach(root, "EndSteps", stone)

static func build_wetland_deck(origin: Vector3, yaw_rad: float = 0.0, parent: Node3D = null, waterways: Dictionary = {}) -> Node3D:
	var at := Vector2(origin.x, origin.z)
	var direction := Vector2(sin(yaw_rad), cos(yaw_rad))
	var nearest := 64.5
	if not waterways.is_empty():
		for i in 16:
			var ray := Vector2.RIGHT.rotated(TAU * i / 16.0)
			var distance := 0.0
			while distance < nearest:
				if _sample_ground_y(waterways, at + ray * distance) <= -1.0:
					nearest = distance
					direction = ray
					break
				distance += 0.5
	if nearest <= 64.0:
		at += direction * (nearest - 3.1)
	var root := _root("wetland_deck", Vector3(at.x, 0, at.y), atan2(direction.x, direction.y), parent, ["planks", "pilings", "rails", "lantern"])
	_deck(root, waterways, -3.1, 6.2, maxf(origin.y + 0.75, 1.5), 2.2, origin.y - 0.3)
	_deck_furniture(root, maxf(origin.y + 0.75, 1.5), 3.1)
	var deck_y: float = maxf(origin.y + 0.75, 1.5)
	var land: Vector3 = root.position + root.basis * Vector3(0.0, 0.0, -3.1)
	var ground: float = origin.y if waterways.is_empty() else _drawn_y(waterways, Vector2(land.x, land.z))
	if not waterways.is_empty():  # 계단 발치의 땅이 더 낮으면 거기까지 내린다
		var foot: Vector3 = root.position + root.basis * Vector3(0.0, 0.0, -3.1 - 0.3 * float(maxi(0, ceili((deck_y - ground) / 0.25))))
		ground = minf(ground, _drawn_y(waterways, Vector2(foot.x, foot.z)))
	var count: int = ceili((deck_y - ground) / 0.25)
	if count > 1:
		var rise: float = (deck_y - ground) / float(count)
		var steps: Part = Part.new()
		for i: int in range(1, count + 1):
			# 맨 아래는 반 단짜리 디딤판이다. 없으면 오르막 충돌체가 빈 곳에서 발을 들어 올린다
			var top: float = deck_y - rise * (float(i) if i < count else float(i) - 0.5)
			var height: float = top - (ground - 0.3)
			steps.box(Vector3(0.0, top - height * 0.5, -3.1 - 0.3 * (float(i) - 0.5)), Vector3(2.2, height, 0.3))
		steps.attach(root, "Steps", make_material())
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "DeckCollision"
	root.add_child(body)
	var deck_shape: CollisionShape3D = CollisionShape3D.new()
	var deck_box: BoxShape3D = BoxShape3D.new()
	deck_box.size = Vector3(2.2, 0.2, 6.2)
	deck_shape.shape = deck_box
	deck_shape.position = Vector3(0.0, deck_y - 0.1, 0.0)
	body.add_child(deck_shape)
	if count > 1:
		var far: float = -3.1 - 0.3 * float(count)
		var points: PackedVector3Array = PackedVector3Array()
		for x: float in [-1.1, 1.1]:
			points.append(Vector3(x, deck_y, -3.1))
			points.append(Vector3(x, ground, far))
			points.append(Vector3(x, ground - 0.3, far))
			points.append(Vector3(x, ground - 0.3, -3.1))
		var stair_shape: CollisionShape3D = CollisionShape3D.new()
		var stair_convex: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
		stair_convex.points = points
		stair_shape.shape = stair_convex
		body.add_child(stair_shape)
	return root

static func _gable(part: Part, run: float, height: float, length: float, pitch: float) -> void:
	for side in [-1.0, 1.0]:
		part.box(Vector3(side * run * 0.5, height + run * tan(pitch) * 0.5, 0), Vector3(run / cos(pitch), 0.14, length), Basis(Vector3.BACK, -side * pitch))

static func build_cabin(origin: Vector3, yaw_rad: float = 0.0, parent: Node3D = null) -> Node3D:
	var root := _root("cabin", origin, yaw_rad, parent, ["foundation", "posts", "walls", "window_frames", "windows", "gable_roof"])
	root.set_meta("eave_m", CABIN_EAVE_M)
	root.set_meta("roof_pitch_deg", 32.0)
	var foundation := Part.new()
	var posts := Part.new()
	var walls := Part.new()
	var frames := Part.new()
	var panes := Part.new()
	var roof := Part.new()
	var eaves := Part.new()
	foundation.box(Vector3(0, 0.05, 0), Vector3(5.2, 1.1, 4.2))
	# 앞 계단. 땅이 낮아도 닿도록 아래로 세 단을 더 두고, 모든 단은 밑을 땅속까지 채운다
	for i in range(-3, 3):
		var top: float = 0.2 + i * 0.2
		foundation.box(Vector3(0, (top - 1.2) * 0.5, 2.85 - i * 0.3), Vector3(1.4, top + 1.2, 0.3))
	for side in [-1.0, 1.0]:
		for z in [-2.0, 2.0]:
			posts.box(Vector3(side * 2.4, 1.95, z), Vector3(0.2, 2.7, 0.2))
		frames.box(Vector3(side * 0.55, 1.6, 2.1), Vector3(0.1, 2.0, 0.2))
		for i in 9:
			var y := 0.75 + i * 0.3
			walls.box(Vector3(side * 2.4, y, 0), Vector3(0.14, 0.3, 4.0))
			walls.box(Vector3(0, y, -2), Vector3(4.8, 0.3, 0.14))
			if i >= 7:
				walls.box(Vector3(0, y, 2), Vector3(4.8, 0.3, 0.14))
			else:
				walls.box(Vector3(side * 1.5, y, 2), Vector3(1.8, 0.3, 0.14))
		var window := Vector3(side * 1.45, 1.8, 2.1)
		panes.box(window, Vector3(0.8, 0.8, 0.08))
		for offset in [-0.45, 0.45]:
			frames.box(window + Vector3.RIGHT * offset, Vector3(0.1, 1, 0.14))
			frames.box(window + Vector3.UP * offset, Vector3(0.8, 0.1, 0.14))
		eaves.box(Vector3(side * 2.95, 2.96, 0), Vector3(0.12, 0.2, 5.1))
		for i in 9:
			var bottom := 3.3 + i * 0.17
			var half := minf(2.4, 2.95 - (bottom - 2.96) / tan(deg_to_rad(32.0)))
			if half > 0:
				walls.box(Vector3(0, bottom + 0.085, side * 2), Vector3(half * 2, 0.17, 0.14))
	_side_windows(frames, panes)
	frames.box(Vector3(0, 2.65, 2.1), Vector3(1.2, 0.1, 0.2))
	_gable(roof, 2.95, 2.96, 5.1, deg_to_rad(32.0))
	foundation.attach(root, "Foundation", make_material(1))
	posts.attach(root, "Posts", make_material(6))
	walls.attach(root, "Walls", make_material())
	frames.attach(root, "WindowFrames", make_material(4))
	panes.attach(root, "WindowPanes", glass_material())
	roof.attach(root, "Roof", make_material(2))
	eaves.attach(root, "Eaves", make_material())
	var trim := Part.new()
	var pitch := deg_to_rad(32.0)
	trim.pole(Vector3(0.0, 2.96 + 2.95 * tan(pitch) + 0.07, -2.55), Vector3(0.0, 2.96 + 2.95 * tan(pitch) + 0.07, 2.55), 0.1)
	for side in [-1.0, 1.0]:
		for end_z in [-2.55, 2.55]:
			trim.box(Vector3(side * 2.95 * 0.5, 2.96 + 2.95 * tan(pitch) * 0.5, end_z), Vector3(2.95 / cos(pitch), 0.18, 0.1), Basis(Vector3.BACK, -side * pitch))
	trim.attach(root, "RoofTrim", make_material())
	var chimney := Part.new()
	for i in 19:
		var offset := 0.015 if i % 2 == 0 else -0.015
		var width := 0.5 + (0.02 if i % 2 == 0 else -0.02)
		var depth := 0.7 + (0.02 if i % 3 == 0 else -0.02)
		chimney.box(Vector3(2.05, 0.6 + 0.125 + float(i) * 0.25, -0.8 + offset), Vector3(width, 0.25, depth))
	chimney.box(Vector3(2.05, 5.41, -0.8), Vector3(0.62, 0.12, 0.82))
	chimney.box(Vector3(2.05, 5.57, -0.8), Vector3(0.28, 0.2, 0.28))
	chimney.box(Vector3(1.7, 1.2, -0.8), Vector3(0.2, 0.12, 0.4))
	chimney.attach(root, "Chimney", make_material(1))
	var door := Part.new()
	for i in 4:
		door.box(Vector3(-0.525, 1.585, 1.145 + float(i) * 0.25), Vector3(0.09, 1.93, 0.24))
	door.box(Vector3(-0.525, 0.85, 1.52), Vector3(0.09, 0.18, 1.0))
	door.box(Vector3(-0.525, 2.3, 1.52), Vector3(0.09, 0.18, 1.0))
	door.attach(root, "Door", make_material(6))
	var handle := Part.new()
	handle.box(Vector3(-0.63, 1.5, 1.15), Vector3(0.14, 0.07, 0.07))
	handle.box(Vector3(-0.71, 1.5, 1.15), Vector3(0.06, 0.12, 0.12))
	handle.attach(root, "DoorHandle", make_material(4))
	var body := StaticBody3D.new()
	body.name = "WallCollision"
	root.add_child(body)
	var solids: Array = [
		[Vector3(0.0, 1.95, -2.0), Vector3(4.8, 2.7, 0.14)],
		[Vector3(-2.4, 1.95, 0.0), Vector3(0.14, 2.7, 4.0)],
		[Vector3(2.4, 1.95, 0.0), Vector3(0.14, 2.7, 4.0)],
		[Vector3(-1.5, 1.95, 2.0), Vector3(1.8, 2.7, 0.14)],
		[Vector3(1.5, 1.95, 2.0), Vector3(1.8, 2.7, 0.14)],
		[Vector3(2.05, 3.0, -0.8), Vector3(0.52, 4.8, 0.72)],
	]
	for solid: Array in solids:
		var shape := BoxShape3D.new()
		shape.size = solid[1]
		var collision := CollisionShape3D.new()
		collision.shape = shape
		collision.position = solid[0]
		body.add_child(collision)
	_stair_ramp(root)
	root.set_meta("has_chimney", true)
	root.set_meta("has_door", true)
	_light(root, "WindowLight", Vector3(0, 1.8, 2.6), 1.8)
	CabinModel.dress(root, glass_material())
	return root

# 걷는 발은 계단 코를 잇는 비탈 하나를 밟는다

static func _stair_ramp(root: Node3D) -> void:
	var points := PackedVector3Array()
	for x: float in [-0.7, 0.7]:
		points.append_array([Vector3(x, 0.6, 2.1), Vector3(x, 0.6, 2.4), Vector3(x, -0.6, 4.2), Vector3(x, -1.2, 4.2), Vector3(x, -1.2, 2.1)])
	var shape := ConvexPolygonShape3D.new()
	shape.points = points
	var collision := CollisionShape3D.new()
	collision.shape = shape
	var body := StaticBody3D.new()
	body.name = "StairCollision"
	root.add_child(body)
	body.add_child(collision)

static func build_camp(origin: Vector3, yaw_rad: float = 0.0, parent: Node3D = null) -> Node3D:
	var root: Node3D = _root("camp", origin, yaw_rad, parent, ["tent", "benches", "campfire"])
	var tent: Part = Part.new()
	var seats: Part = Part.new()
	var stones: Part = Part.new()
	var logs: Part = Part.new()
	var flames: Part = Part.new()
	_gable(tent, 1.4, 0.05, 2.6, 0.8)
	for seat_index: int in 2:
		var seat_x: float = -1.5 if seat_index == 0 else 1.5
		seats.pole(Vector3(seat_x, 0.22, 1.8), Vector3(seat_x, 0.22, 3.5), 0.22)
	for stone_index: int in 10:
		var stone_angle: float = TAU * float(stone_index) / 10.0
		stones.box(Vector3(0.65 * cos(stone_angle), 0.12, 2.6 + 0.65 * sin(stone_angle)), Vector3(0.35, 0.24, 0.3), Basis(Vector3.UP, -stone_angle))
	for log_index: int in 3:
		var log_angle: float = deg_to_rad(60.0 * float(log_index))
		var log_dir: Vector2 = Vector2(cos(log_angle), sin(log_angle))
		var log_half_length: float = 0.25
		logs.pole(Vector3(-log_dir.x * log_half_length, 0.18, 2.6 - log_dir.y * log_half_length), Vector3(log_dir.x * log_half_length, 0.18, 2.6 + log_dir.y * log_half_length), 0.06)
	flames.pole(Vector3(0.0, 0.16, 2.6), Vector3(0.0, 0.90, 2.6), 0.065)
	for flame_index: int in 3:
		var flame_angle: float = TAU * float(flame_index) / 3.0
		var flame_base: Vector2 = Vector2(cos(flame_angle), sin(flame_angle)) * 0.12
		flames.pole(Vector3(flame_base.x, 0.16, 2.6 + flame_base.y), Vector3(0.0, 0.88, 2.6), 0.06)
	tent.attach(root, "Tent", make_material(3))
	seats.attach(root, "Benches", make_material(6))
	stones.attach(root, "FireRing", make_material(1))
	logs.attach(root, "FireLogs", make_material(6))
	flames.attach(root, "Flames", flame_material())
	_light(root, "FireLight", Vector3(0, 0.55, 2.6), 2.2)
	return root

static func build_lookout(origin: Vector3, yaw_rad: float = 0.0, parent: Node3D = null) -> Node3D:
	var root: Node3D = _root("lookout", origin, yaw_rad, parent, ["posts", "platform", "rails", "roof", "ladder", "lantern"])
	var feet := Part.new()
	var posts := Part.new()
	var braces := Part.new()
	var platform := Part.new()
	var rails := Part.new()
	var roof := Part.new()
	var ladder: Part = Part.new()
	var rungs: Part = Part.new()
	var lantern_frame: Part = Part.new()
	var lantern_glow: Part = Part.new()
	for x in [-1.5, 1.5]:
		for z in [-1.5, 1.5]:
			feet.box(Vector3(x, -0.7, z), Vector3(0.65, 2.1, 0.65))
			posts.pole(Vector3(x, -1.9, z), Vector3(x, 5.6, z), 0.13)
		braces.pole(Vector3(x, 0.4, -1.5), Vector3(x, 3.4, 1.5), 0.08)
		braces.pole(Vector3(-1.5, 0.4, x), Vector3(1.5, 3.4, x), 0.08)
		rails.box(Vector3(x, 4.3, 0), Vector3(0.1, 0.1, 3.1))
	rails.box(Vector3(0, 4.3, -1.5), Vector3(3.1, 0.1, 0.1))
	rails.box(Vector3(-0.975, 4.3, 1.5), Vector3(1.15, 0.1, 0.1))
	rails.box(Vector3(0.975, 4.3, 1.5), Vector3(1.15, 0.1, 0.1))
	_planks(platform, 3.4, -1.7, 3.4, 3.4)
	_gable(roof, 2.0, 5.35, 4.0, 0.5)
	for side: float in [-0.3, 0.3]:
		ladder.pole(Vector3(side, -1.2, 2.55 + 1.2 / 4.3), Vector3(side, 4.3, 1.55), 0.045)
	# 디딤널은 한 걸음(0.345m)씩, 비탈 아래 땅속부터 마루 바로 밑까지. 마루 위에는 없어야 사람이 지나간다(player/vault.gd)
	for i in range(-3, 10):
		var y: float = 0.215 + 0.345 * i
		rungs.box(Vector3(0.0, y, 2.55 - y / 4.3), Vector3(0.72, 0.07, 0.07))
	var center: Vector3 = Vector3(1.85, 4.05, 1.5)
	for dy: float in [-0.15, 0.15]:
		lantern_frame.box(center + Vector3.UP * dy, Vector3(0.28, 0.06, 0.28))
	lantern_frame.box(Vector3(1.72, 4.2, 1.5), Vector3(0.3, 0.06, 0.06))
	lantern_glow.box(center, Vector3(0.2, 0.24, 0.2))
	feet.attach(root, "Footings", make_material(1))
	posts.attach(root, "Posts", _timber_material("log", make_material(6)))
	braces.attach(root, "Braces", _timber_material("sawn", make_material()))
	platform.attach(root, "Platform", _plank_material())
	rails.attach(root, "Rails", _timber_material("sawn", make_material()))
	roof.attach(root, "Roof", make_material(2))
	var props := _timber_part("sawn")  # 긴 의자도 널과 같은 나무
	props.box(Vector3(0.0, 3.88, -1.3), Vector3(2.0, 0.08, 0.4))
	for leg_x in [-0.85, 0.85]:
		props.box(Vector3(leg_x, 3.65, -1.3), Vector3(0.1, 0.4, 0.35))
	for i in 3:
		var angle := TAU * float(i) / 3.0
		props.pole(Vector3(0.95 + cos(angle) * 0.25, 3.5, 1.15 + sin(angle) * 0.25), Vector3(0.95, 4.45, 1.15), 0.03)
	props.pole(Vector3(0.95, 4.52, 0.9), Vector3(0.95, 4.52, 1.4), 0.06)
	props.box(Vector3(-1.35, 4.42, -1.35), Vector3(0.3, 0.04, 0.3))
	props.attach(root, "LookoutProps", _timber_material("sawn", make_material()))
	ladder.attach(root, "Ladder", _timber_material("log", make_material(6)))
	rungs.attach(root, "LadderRungs", _timber_material("sawn", make_material()))
	lantern_frame.attach(root, "Lantern", make_material(4))
	lantern_glow.attach(root, "LanternGlow", make_material(5))
	_light(root, "LanternLight", center, 2.0)
	return root

static func build_farmland(origin: Vector3, parent: Node3D = null) -> Node3D:
	var root := _root("farmland", origin, 0, parent, [])
	var soil := Part.new()
	var border := Part.new()
	for i in 6:
		soil.box(Vector3(0, 0.07, -1.5 + i * 0.6), Vector3(4.8, 0.25, 0.48))
	for side in [-1.0, 1.0]:
		border.box(Vector3(side * 2.45, -0.28, 0), Vector3(0.12, 1.1, 3.7))
		border.box(Vector3(0, -0.28, side * 1.8), Vector3(4.8, 1.1, 0.12))
	soil.attach(root, "Bed", make_material(3))
	border.attach(root, "Border", make_material())
	var scarecrow := Node3D.new()
	scarecrow.name = "Scarecrow"
	scarecrow.position = Vector3(2.3, 0.0, 1.65)
	root.add_child(scarecrow)
	var frame := Part.new()
	frame.pole(Vector3(0.0, 0.0, 0.0), Vector3(0.0, 1.78, 0.0), 0.05)
	frame.pole(Vector3(-0.62, 1.35, 0.0), Vector3(0.62, 1.35, 0.0), 0.04)
	frame.attach(scarecrow, "ScarecrowFrame", make_material(6))
	var hat := Part.new()
	hat.box(Vector3(0.0, 1.80, 0.0), Vector3(0.46, 0.05, 0.46))
	hat.box(Vector3(0.0, 1.89, 0.0), Vector3(0.26, 0.16, 0.26))
	hat.attach(scarecrow, "ScarecrowHat", make_material(3))
	return root

static func _update_lights(node: Node, factor: float) -> void:
	if node is OmniLight3D and node.has_meta("base_energy"):
		var light := node as OmniLight3D
		light.light_energy = float(light.get_meta("base_energy", 0.0)) * factor
	for child in node.get_children():
		_update_lights(child, factor)

static var _lit: Array = []
static var _lit_at: int = 0

static func set_night_state(root_node: Node, night_factor: float, time_sec: float = 0.0) -> void:
	var factor := clampf(night_factor, 0.0, 1.0) if is_finite(night_factor) else 0.0
	for glow: ShaderMaterial in [make_material(5), glass_material()]:
		glow.set_shader_parameter("night_factor", factor)
		glow.set_shader_parameter("time_sec", time_sec if is_finite(time_sec) else 0.0)
	flame_material().set_shader_parameter("time_sec", time_sec if is_finite(time_sec) else 0.0)
	CabinModel.set_night(factor)
	if root_node != null:
		# 밝기와 건물 수가 그대로면 마을 전체를 다시 훑지 않는다. 안쪽에 새로 생긴 등은 1초 안에 맞는다
		var now: Array = [root_node.get_instance_id(), factor, root_node.get_child_count()]
		var tick: int = Time.get_ticks_msec()
		if now != _lit or tick - _lit_at >= 1000:
			_lit = now
			_lit_at = tick
			_update_lights(root_node, factor)

static func _side_windows(frames: Part, panes: Part) -> void:
	var side_at := Vector3(-2.48, 1.8, 0.0)
	var back_at := Vector3(0.0, 1.8, -2.08)
	panes.box(side_at, Vector3(0.08, 0.8, 0.8))
	panes.box(back_at, Vector3(0.8, 0.8, 0.08))
	for offset in [-0.45, 0.45]:
		frames.box(side_at + Vector3.BACK * offset, Vector3(0.14, 1.0, 0.1))
		frames.box(side_at + Vector3.UP * offset, Vector3(0.14, 0.1, 0.8))
		frames.box(back_at + Vector3.RIGHT * offset, Vector3(0.1, 1.0, 0.14))
		frames.box(back_at + Vector3.UP * offset, Vector3(0.8, 0.1, 0.14))

static func _deck_furniture(root: Node3D, y: float, end: float) -> void:
	var wood: Part = _timber_part("sawn")
	for x in [-0.98, 0.0, 0.98]:
		wood.pole(Vector3(x, y, end - 0.05), Vector3(x, y + 0.8, end - 0.05), 0.05)
	wood.box(Vector3(0, y + 0.78, end - 0.05), Vector3(2.04, 0.07, 0.09))
	wood.box(Vector3(-0.75, y + 0.425, end - 1.0), Vector3(0.36, 0.05, 1.4))
	for z in [end - 1.55, end - 0.45]:
		wood.box(Vector3(-0.75, y + 0.2, z), Vector3(0.3, 0.4, 0.08))
	wood.pole(Vector3(0.72, y, end - 0.9), Vector3(0.72, y + 0.9, end - 0.9), 0.04)
	wood.box(Vector3(0.72, y + 1.0, end - 0.9), Vector3(0.4, 0.04, 0.6), Basis(Vector3.BACK, deg_to_rad(30.0)))
	wood.attach(root, "DeckFurniture", _timber_material("sawn", make_material()))

static var _glass: ShaderMaterial = null

static var _flame: ShaderMaterial = null

static func _build_material(key: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = StructureShader
	var shared := get_shared_textures()
	for name in shared:
		mat.set_shader_parameter(name, shared[name])
	mat.set_shader_parameter("material_kind", 0 if key == 6 else key)
	var colors := [Color("916544"), Color("80796c"), Color("5b4a3c"), Color("b79462"), Color("484e55"), Color("ffbc70"), Color("65452f")]
	mat.set_shader_parameter("base_color", colors[key])
	mat.set_shader_parameter("roughness_val", [0.85, 0.94, 0.8, 0.95, 0.45, 0.22, 0.9][key])
	mat.set_shader_parameter("metallic_val", 0.65 if key == 4 else 0.0)
	mat.set_shader_parameter("always_glow", 1.0 if key == 5 else 0.0)
	_bind_photo(mat, key)
	return mat

## 창유리는 낮에 하늘을 비추고 불꽃은 낮에도 탄다. 둘 다 등불(종류 5)과 재질을 나눠 쓰면 안 된다

static func glass_material() -> ShaderMaterial:
	if _glass == null:
		_glass = _build_material(5)
	return _glass

static func flame_material() -> ShaderMaterial:
	if _flame == null:
		_flame = _build_material(5)
		_flame.set_shader_parameter("base_color", Color("ff9a3c"))
		_flame.set_shader_parameter("night_factor", 1.0)
	return _flame

## 겉모양만 바꾼다: "log" 둥근 통나무, "sawn" 널과 같은 각목, "rope" 꼬인 밧줄. 그림이 없으면 옛 모양이다
static func _timber_part(style: String) -> Part:
	var part := Part.new()
	if Timber.ready():
		part.style = style
	return part

static func _timber_material(style: String, plain: ShaderMaterial) -> ShaderMaterial:
	return Timber.material(style) if Timber.ready() else plain

class Part:
	var style := ""
	var surface := SurfaceTool.new()
	func _init() -> void:
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	func face(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
		var u := b - a
		var v := d - a
		surface.set_normal(u.cross(v).normalized())
		var uv := [Vector2.ZERO, Vector2(u.length(), 0), Vector2(u.length(), v.length()), Vector2(0, v.length())]
		var corners := [a, b, c, d]
		for i in [0, 2, 1, 0, 3, 2]:
			surface.set_uv(uv[i])
			surface.add_vertex(corners[i])
	func box(center: Vector3, size: Vector3, basis := Basis.IDENTITY) -> void:
		if style == "sawn":
			Timber.beam(surface, center, size, basis)
			return
		if style == "log":
			Timber.round_bar(surface, center - basis.y * size.y * 0.5, center + basis.y * size.y * 0.5, size.x * 0.5, true)
			return
		var axes := [basis.x * size.x, basis.y * size.y, basis.z * size.z]
		for i in 3:
			for sign_x in [-1.0, 1.0]:
				var u: Vector3 = axes[(i + 1) % 3] * sign_x
				var v: Vector3 = axes[(i + 2) % 3]
				var a: Vector3 = center + (axes[i] * sign_x - u - v) * 0.5
				face(a, a + u, a + u + v, a + v)
	func pole(a: Vector3, b: Vector3, radius: float) -> void:
		if style == "log":
			Timber.round_bar(surface, a, b, radius, true)
			return
		if style == "rope":
			Timber.round_bar(surface, a, b, radius * 1.2, false, a.z + a.x)
			return
		if style == "sawn":
			Timber.beam_between(surface, a, b, radius)
			return
		var axis := (b - a).normalized()
		var side := Vector3.RIGHT if absf(axis.y) > 0.9 else Vector3.UP
		var edge := axis.cross(side).normalized() * radius
		for i in 10:
			var next := edge.rotated(axis, TAU / 10.0)
			face(a + edge, a + next, b + next, b + edge)
			edge = next
		var ring: Array[Vector3] = []
		for i in 10:
			ring.append(edge)
			edge = edge.rotated(axis, TAU / 10.0)
		for k in 2:
			var end: Vector3 = b if k == 1 else a
			var out: Vector3 = axis if k == 1 else -axis
			for i in 10:
				var p0: Vector3 = end + ring[i]
				var p1: Vector3 = end + ring[(i + 1) % 10]
				var v1: Vector3 = p0 if k == 0 else p1
				var v2: Vector3 = p1 if k == 0 else p0
				surface.set_normal(out)
				surface.set_uv(Vector2.ZERO)
				surface.add_vertex(end)
				surface.set_uv(Vector2(1.0, 0.0))
				surface.add_vertex(v1)
				surface.set_uv(Vector2(1.0, 1.0))
				surface.add_vertex(v2)
	func attach(root: Node3D, label: String, material: ShaderMaterial) -> void:
		surface.generate_tangents()
		surface.index()
		var node := MeshInstance3D.new()
		node.name = label
		node.mesh = surface.commit()
		node.material_override = material
		root.add_child(node)
