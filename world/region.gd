extends RefCounted
# 다른 동네(섬 모양 3 이상). 실제 높이 자료로 만든 땅을 그대로 쓴다: 바다와 물때가 없고, 물은 고인 물(LAKE)뿐이다.
# 자료는 data/region_N.res 와 world/region_N_data.gd (forge/regions/export.py). 3 = 우포늪
const GameData := preload("res://core/game_data.gd")
const Biomes := preload("res://world/biomes.gd")
const DATA := {3: preload("res://world/region_3_data.gd")}
const FarForest := preload("res://render/far_forest.gd")
const OuterShader := preload("res://render/shaders/outer_land.gdshader")
const OUTER_TREES_M := 1820.0  # 지도 밖 나무를 세우는 거리(지도 가운데에서)
const OUTER_GAP := 15.0
const NEAR_TREES_M := 1376.0  # 이 안(지도 끝에서 350m)은 나무를 6m 간격으로 채운다: 15m 간격이면 가까운 언덕의 맨 비탈이 보인다
const NEAR_GAP := 6.0
const NEAR_TILE := 128.0
const NEAR_SEEN_M := 620.0
const WATER_Y := 9.5  # 우포의 물낯
const V := 513
const N := 128
const CELL := 16.0
const EDGE_M := 1006.0  # 여기서 더 나가지 못한다
enum {WATER, FLOAT, REED, WILLOW, SEDGE, PADDY, FOREST, BANK, VILLAGE, PATH, FIELD}
# 덮개마다의 땅 빛깔 몫 (풀, 흙, 모래, 바위), 이끼, 자갈. 모래가 0.08을 넘으면 땅 셰이더가 누런 얼룩으로 가른다
const TINT := {
	PATH: [Color(0.78, 0.18, 0.04, 0.0), 0.0, 0.0],  # 길섶과 자국 사이의 짧은 풀. 바퀴 자국은 world/levee_path.gd 가 얹는다(t118)
	BANK: [Color(0.80, 0.16, 0.04, 0.0), 0.0, 0.0],
	PADDY: [Color(0.34, 0.60, 0.06, 0.0), 0.0, 0.0],
	FIELD: [Color(0.60, 0.34, 0.06, 0.0), 0.0, 0.0],
	VILLAGE: [Color(0.36, 0.58, 0.06, 0.0), 0.0, 0.15],
	SEDGE: [Color(0.66, 0.30, 0.04, 0.0), 0.05, 0.0],
	WILLOW: [Color(0.62, 0.33, 0.05, 0.0), 0.15, 0.0],
	REED: [Color(0.36, 0.60, 0.04, 0.0), 0.05, 0.0],
	WATER: [Color(0.02, 0.96, 0.02, 0.0), 0.0, 0.0],
	FLOAT: [Color(0.02, 0.96, 0.02, 0.0), 0.0, 0.0],
}
static var here := false  # 지금 지은 땅이 섬이 아닌 동네인가: 먼 바다와 먼 섬을 그리지 않는다(render/horizon_view.gd)
static var _shape := 0
static var _h := PackedFloat32Array()
static var _cover := PackedByteArray()
static var _far := PackedFloat32Array()

static func known(shape: int) -> bool:
	return DATA.has(shape)

static func _load(shape: int) -> bool:
	if _shape == shape:
		return true
	var data: Object = GameData
	var image: Variant = data.call("_asset", "res://data/region_%d.res" % shape) if data.has_method("_asset") else null
	if not (image is Image):
		return false
	var raw: PackedByteArray = (image as Image).get_data()
	var far_n: int = DATA[shape].FAR_N
	if raw.size() < V * V * 3 + far_n * far_n * 2:
		return false
	_h.resize(V * V)
	for i: int in V * V:
		_h[i] = raw.decode_s16(i * 2) * 0.01
	_cover = raw.slice(V * V * 2, V * V * 3)
	_far.resize(far_n * far_n)
	for i: int in far_n * far_n:
		_far[i] = raw.decode_s16(V * V * 3 + i * 2) * 0.01
	_shape = shape
	return true

static func _bytes(text: String) -> PackedByteArray:
	return Marshalls.base64_to_raw(text).decompress(N * N, 1)  # 1 = zlib(deflate)

static func _vertex(x: int, z: int) -> float:
	return _h[clampi(z, 0, V - 1) * V + clampi(x, 0, V - 1)]

## 4m 꼭짓점 사이는 곧게 잇는다
static func ground(p: Vector2) -> float:
	var gx: float = clampf((p.x + 1024.0) / 4.0, 0.0, V - 1.001)
	var gz: float = clampf((p.y + 1024.0) / 4.0, 0.0, V - 1.001)
	var x: int = int(gx)
	var z: int = int(gz)
	return lerpf(lerpf(_vertex(x, z), _vertex(x + 1, z), gx - x), lerpf(_vertex(x, z + 1), _vertex(x + 1, z + 1), gx - x), gz - z)

static func normal(p: Vector2) -> Vector3:
	var x: int = roundi((p.x + 1024.0) / 4.0)
	var z: int = roundi((p.y + 1024.0) / 4.0)
	return Vector3((_vertex(x - 1, z) - _vertex(x + 1, z)) / 8.0, 1.0, (_vertex(x, z - 1) - _vertex(x, z + 1)) / 8.0).normalized()

static func cover_at(p: Vector2) -> int:
	return _cover[clampi(roundi((p.y + 1024.0) / 4.0), 0, V - 1) * V + clampi(roundi((p.x + 1024.0) / 4.0), 0, V - 1)]

## 마른 땅의 몫 0~1. 바다가 없는 동네를 물때가 드는 펄로 칠하면 물가가 새까맣게 된다. 물 밑과 물에서 8m 안만 젖은 흙이 섞인다
static func dry_share(p: Vector2) -> float:
	var wet := 0.0
	for ring: Array in [[0.0, 1.0], [4.0, 0.7], [8.0, 0.4]]:
		for turn: int in (1 if ring[0] == 0.0 else 4):
			var kind: int = cover_at(p + Vector2(ring[0], 0.0).rotated(turn * PI * 0.5))
			if kind == WATER or kind == FLOAT:
				wet = maxf(wet, ring[1])
	return 1.0 - 0.62 * wet

## 길바닥의 몫(땅 셰이더 v_mtn 꼴: 마사토, 얇은 흙, 몫). 첫 값은 어디나 같아야 4m 꼭짓점 사이에서 바위가 비치지 않는다
const TRAIL := 0.8

static func trail(p: Vector2) -> Vector3:
	return Vector3(0.95, 0.0, TRAIL if cover_at(p) == PATH else 0.0)

## 땅 꼭짓점의 빛깔: [빛깔, 이끼, 자갈] 또는 [](군계가 정한 대로)
static func tint(p: Vector2, slope: float) -> Array:
	var kind: int = cover_at(p)
	if not TINT.has(kind) or (slope > 0.62 and kind != BANK):
		return []
	return TINT[kind]

## generate_world 가 받을 [waterways, biomes, landmarks]. 자료가 없으면 []
static func make(shape: int, ground_at: Callable) -> Array:
	if not known(shape) or not _load(shape):
		return []
	var data: Script = DATA[shape]
	var total: int = N * N
	var lake: PackedByteArray = _bytes(data.LAKE)
	var mark: PackedByteArray = _bytes(data.MARK)
	var ids: PackedByteArray = _bytes(data.IDS)
	var heights := PackedFloat32Array()
	var surface := PackedFloat32Array()
	var flow := PackedVector2Array()
	var none := PackedByteArray()
	heights.resize(total)
	surface.resize(total)
	flow.resize(total)
	none.resize(total)
	for i: int in total:
		var h: float = _vertex((i % N) * 4, (i / N) * 4)
		if lake[i] == 1:
			surface[i] = data.LEVELS[mark[i] - 1]
			if ids[i] == 6:
				h = minf(h, _vertex((i % N) * 4 + 2, (i / N) * 4 + 2))  # 물 칸은 칸 가운데의 바닥으로 센다
				h = minf(h, surface[i] - 0.06)
		heights[i] = h
	var ways := {"size": N, "cell_size": CELL, "heights": heights, "river_surface": surface, "flow": flow, "lake_mask": lake,
		"main_river": PackedInt32Array(), "river_length_m": 0.0, "lakes": [], "tributaries": [], "tributary_cell_count": 0,
		"ground": ground_at, "shape": shape, "region": shape}
	for key: String in ["ocean_mask", "coast_mask", "river_mask", "wetland_mask", "intertidal_mask", "tributary_mask"]:
		ways[key] = none.duplicate()
	var biomes: Dictionary = Biomes.new().classify(ways)
	if biomes.is_empty():
		return []
	var names: Array[String] = biomes["biomes"]
	for i: int in total:
		names[i] = Biomes.biome_name_of(ids[i])
	biomes["biome_ids"] = ids
	var counts: Dictionary = biomes["counts"]
	for name: String in counts:
		counts[name] = names.count(name)
	var slope: PackedFloat32Array = biomes["slope"]
	var passable := PackedByteArray()
	var cost := PackedFloat32Array()
	passable.resize(total)
	cost.resize(total)
	for i: int in total:
		passable[i] = 0 if ids[i] == 6 or slope[i] > 0.85 else 1
		cost[i] = 1.0 + slope[i] * 1.5
	var marks: Dictionary = {}
	for key: String in data.CELLS:
		marks[key] = data.CELLS[key]
		passable[data.CELLS[key].y * N + data.CELLS[key].x] = 1
	var no_bridges: Array[Vector2i] = []
	var land := {"size": N, "cell_size": CELL, "passable": passable, "cost": cost, "landmarks": marks, "bridges": no_bridges, "max_walk_distance_m": 0.0,
		"flow": flow, "river_surface": surface, "river_mask": none.duplicate(), "heights": heights, "lake_outlets": []}
	return [ways, biomes, land]

static func start(waterways: Dictionary) -> Vector2:
	return DATA[int(waterways["region"])].START if waterways.has("region") else Vector2.INF

## 지도 밖: 자료로 만든 먼 산과, 더 나가지 못하게 하는 보이지 않는 벽
static func build_outside(parent: Node3D, waterways: Dictionary) -> Node3D:
	var old: Node = parent.get_node_or_null("RegionOutside")
	if old != null:
		old.free()
	var holder := Node3D.new()
	holder.name = "RegionOutside"
	parent.add_child(holder)
	var wall := StaticBody3D.new()
	wall.name = "Edge"
	for side: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
		var slot := CollisionShape3D.new()
		var plane := WorldBoundaryShape3D.new()
		plane.plane = Plane(-side, -EDGE_M)
		slot.shape = plane
		wall.add_child(slot)
	holder.add_child(wall)
	var data: Script = DATA[int(waterways["region"])]
	var n: int = data.FAR_N
	var step: float = data.FAR_STEP
	var half: float = step * (n - 1) * 0.5
	var heights := _outer_heights(n, step, half)
	var wet := _outer_water(n, step, half)
	for i: int in wet.size():
		if wet[i] == 1:
			heights[i] = minf(heights[i], WATER_Y - 0.1)
	var woods := PackedFloat32Array()
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var index := PackedInt32Array()
	woods.resize(n * n)
	for z: int in n:
		for x: int in n:
			var i: int = z * n + x
			verts.append(Vector3(x * step - half, heights[i], z * step - half))
			var slope := Vector2(_far[z * n + mini(x + 1, n - 1)] - _far[z * n + maxi(x - 1, 0)], _far[mini(z + 1, n - 1) * n + x] - _far[maxi(z - 1, 0) * n + x]) / (2.0 * step)
			normals.append(Vector3(-slope.x, 1.0, -slope.y).normalized())
			# 비탈이거나 들보다 높으면 숲이다(등성이는 평평해도 숲)
			woods[i] = 0.0 if wet[i] == 1 else maxf(smoothstep(0.04, 0.10, slope.length()), smoothstep(18.0, 30.0, _far[i]))
			colors.append(Color(woods[i], fposmod(sin(x * 12.9898 + z * 78.233) * 43758.5453, 1.0), float(wet[i])))
	for z: int in n - 1:
		for x: int in n - 1:
			if maxf(absf((x + 0.5) * step - half), absf((z + 0.5) * step - half)) < 1024.0:
				continue
			var a: int = z * n + x
			index.append_array(PackedInt32Array([a, a + 1, a + n, a + 1, a + n + 1, a + n]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var look := ShaderMaterial.new()
	look.shader = OuterShader
	mesh.surface_set_material(0, look)
	var land := MeshInstance3D.new()
	land.name = "FarLand"
	land.mesh = mesh
	land.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(land)
	var trees := _outer_trees(n, step, half, heights, woods, OUTER_GAP, OUTER_TREES_M, 512.0)
	trees.name = "OuterTrees"
	holder.add_child(trees)
	var thick := _outer_trees(n, step, half, heights, woods, NEAR_GAP, NEAR_TREES_M, NEAR_TILE)
	thick.name = "OuterTreesNear"
	for tile: GeometryInstance3D in thick.get_children():
		tile.visibility_range_end = NEAR_SEEN_M
	holder.add_child(thick)
	return holder

## 바깥 땅의 꼭짓점 높이. 지도 끝(1024m)에서는 안쪽 땅보다 조금 낮게 둔다: 높으면 그 밑으로 하늘이 새어 파란 줄이 보인다
static func _outer_heights(n: int, step: float, half: float) -> PackedFloat32Array:
	var out := _far.duplicate()
	for z: int in n:
		for x: int in n:
			var at := Vector2(x * step - half, z * step - half)
			var inside: float = maxf(absf(at.x), absf(at.y))
			if inside > 1024.5:
				continue
			var low: float = ground(at)
			if inside > 1023.5:
				for k: int in range(-8, 9):
					var along: Vector2 = Vector2(0.0, k * 8.0) if absf(at.x) > 1023.5 else Vector2(k * 8.0, 0.0)
					low = minf(low, ground(at + along))
				out[z * n + x] = low - 1.7  # 안쪽 먼 땅(island_silhouette.gd)은 1.5m 내려가 있다
			else:
				out[z * n + x] = low - 3.0
	return out

## 지도 끝의 물에서 이어지는 바깥의 물: 1이면 물
static func _outer_water(n: int, step: float, half: float) -> PackedByteArray:
	var wet := PackedByteArray()
	wet.resize(n * n)
	var todo: Array[int] = []
	for z: int in n:
		for x: int in n:
			var at := Vector2(x * step - half, z * step - half)
			if absf(maxf(absf(at.x), absf(at.y)) - 1024.0) < 0.5 and cover_at(at) in [WATER, FLOAT]:
				wet[z * n + x] = 1
				todo.append(z * n + x)
	while not todo.is_empty():
		var i: int = todo.pop_back()
		for side: int in [-1, 1, -n, n]:
			var j: int = i + side
			if j < 0 or j >= n * n or wet[j] == 1 or absi(j % n - i % n) > 1:
				continue
			var at := Vector2((j % n) * step - half, (j / n) * step - half)
			if maxf(absf(at.x), absf(at.y)) > 1024.5 and absf(_far[j] - WATER_Y) < 0.35:
				wet[j] = 1
				todo.append(j)
	return wet

## 바깥 언덕의 나무: 먼 숲(render/far_forest.gd)과 같은 그림. spacing 간격으로 지도 가운데에서 reach 까지만 세우고 그 밖은 땅의 얼룩이 잇는다
static func _outer_trees(n: int, step: float, half: float, heights: PackedFloat32Array, woods: PackedFloat32Array, spacing: float, reach: float, tile: float) -> Node3D:
	var root := Node3D.new()
	var paint: ShaderMaterial = FarForest.material(-60.0, -40.0)  # 늘 다 자라 있다
	var mesh: ArrayMesh = FarForest.tree_mesh()
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026 * 61 + int(spacing)
	var per: int = int(step / spacing)
	var gap: float = step / per
	var tiles: Dictionary = {}
	for z: int in n - 1:
		for x: int in n - 1:
			var corner := Vector2(x * step - half, z * step - half)
			var out_m: float = maxf(absf(corner.x + step * 0.5), absf(corner.y + step * 0.5))
			var i: int = z * n + x
			if out_m < 1024.0 or out_m > reach or maxf(maxf(woods[i], woods[i + 1]), maxf(woods[i + n], woods[i + n + 1])) < 0.45:
				continue
			var key := Vector2i(floori(corner.x / tile), floori(corner.y / tile))
			if not tiles.has(key):
				tiles[key] = []
			for k: int in per * per:
				var f := Vector2((k % per + rng.randf()) * gap, (k / per + rng.randf()) * gap) / step
				var dice: float = rng.randf()
				if lerpf(lerpf(woods[i], woods[i + 1], f.x), lerpf(woods[i + n], woods[i + n + 1], f.x), f.y) < 0.30 + 0.40 * dice:
					continue
				# 그린 세모와 같은 높이
				var y: float = heights[i] + (heights[i + 1] - heights[i]) * f.x + (heights[i + n] - heights[i]) * f.y if f.x + f.y <= 1.0 else heights[i + n + 1] + (heights[i + n] - heights[i + n + 1]) * (1.0 - f.x) + (heights[i + 1] - heights[i + n + 1]) * (1.0 - f.y)
				(tiles[key] as Array).append([Vector3(corner.x + f.x * step, y - 0.3, corner.y + f.y * step), 9.0 + 5.0 * rng.randf(), dice])
	var total := 0
	for key: Vector2i in tiles:
		var list: Array = tiles[key]
		if list.is_empty():
			continue
		var center := Vector3((key.x + 0.5) * tile, 0.0, (key.y + 0.5) * tile)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = list.size()
		for k: int in list.size():
			FarForest.plant(mm, k, (list[k][0] as Vector3) - center, list[k][1], 0.45, list[k][2])
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.material_override = paint
		node.position = center
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(node)
		total += list.size()
	root.set_meta("count", total)
	return root
