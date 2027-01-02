extends RefCounted
const Grid := preload("res://core/grid.gd")
const WorldShape := preload("res://world/world_shape.gd")
const Shape2 := preload("res://world/shape2.gd")
const Region := preload("res://world/region.gd")
const LeveePath := preload("res://world/levee_path.gd")
const UpoPlaces := preload("res://world/upo_places.gd")
const Terrain := preload("res://world/terrain.gd")
const Hydrology := preload("res://world/hydrology.gd")
const Biomes := preload("res://world/biomes.gd")
const Water := preload("res://world/water.gd")
const Landmarks := preload("res://world/landmarks.gd")
const ChunkStream := preload("res://world/chunk_stream.gd")
const TerrainMesh := preload("res://render/terrain_mesh.gd")
const WaterView := preload("res://render/water_view.gd")

# 시설 카드가 합격하기 전에도 월드는 열려야 하므로 있을 때만 불러온다
var Structures: Variant = load("res://world/structures.gd") if ResourceLoader.exists("res://world/structures.gd") else null

signal chunk_loaded(coord: Vector2i)
signal chunk_unloaded(coord: Vector2i)

var _seed: int = 0
var _terrain: RefCounted = Terrain.new()
var _waterways: Dictionary = {}
var _biomes: Dictionary = {}
var _landmarks: Dictionary = {}
var _stream: RefCounted = ChunkStream.new()
var _water_view: RefCounted = WaterView.new()
var _terrain_mat: ShaderMaterial = null
var _terrain_root: Node3D = null
var _water_root: Node3D = null
var _settlement_root: Node3D = null
var _loaded: Dictionary = {}
var _terrain_nodes: Dictionary = {}
var _collision_nodes: Dictionary = {}
var _pending_collisions: Array[Vector2i] = []
var _landmark_nodes: Array[Node3D] = []
var _last_queue: Dictionary = {"load": [], "unload": [], "relod": []}
var _has_world: bool = false
# 곧 필요할 땅 메시는 작업 스레드에서 미리 만든다. 키는 [칸, LOD]
const STEADY_CHUNKS: int = 9
var _meshes: Dictionary = {}
var _mesh_task: int = -1
var _mesh_key: Array = []
var _mesh_box: Dictionary = {}

const TidePools := preload("res://render/tide_pools.gd")

const GameData := preload("res://core/game_data.gd")

const CliffTalus := preload("res://render/cliff_talus_view.gd")

var _talus_assets: Dictionary = {}

var _relief_cache: PackedFloat32Array = _new_relief_cache()
# 4m 꼭짓점 높이의 기억. 높이와 생물군계는 generate_world 안에서만 바뀌므로 거기서 지운다. 값이 같으려면 f64여야 한다.
# 작업 스레드가 함께 쓰므로 크기를 다시 바꾸지 않고, 다른 변수에 담아 두지도 않는다(담으면 쓸 때 복사된다)
var _vh: PackedFloat64Array = _new_height_cache()

func generate_world(seed_value: int, step_m: float = 16.0, shape: int = 0) -> Dictionary:
	_vh.fill(NAN)
	var made: int = shape if shape > 0 else WorldShape.wanted
	_seed = seed_value
	_terrain = Terrain.new()
	_terrain.setup(seed_value)
	Region.here = Region.known(made)
	if Region.here:  # 다른 동네: 땅과 물을 지어내지 않고 자료에서 받는다
		return _generate_region(made)
	var hgrid: PackedFloat32Array = _terrain.sample_height_grid(step_m)
	if hgrid.is_empty():
		return {"ok": false}
	_waterways = Hydrology.new().build_waterways(hgrid, seed_value, step_m)
	if _waterways.is_empty():
		return {"ok": false}
	_waterways["ground"] = height_at  # 물 높이를 정할 때 그려지는 땅을 잰다(world/water.gd)
	preload("res://world/stream_bed.gd").new().apply(_waterways, seed_value)
	var old_marks: Dictionary = {}
	if made == 2:  # 지금 섬을 끝까지 만든 값(땅 높이, 자리)을 먼저 얻는다: 물길 밖과 시작·오두막·선착장은 그대로 둔다
		var old_ways: Dictionary = _waterways.duplicate()
		old_marks = Landmarks.new().generate(old_ways, Biomes.new().classify(old_ways), seed_value)
		if old_marks.is_empty():
			return {"ok": false}
		Shape2.apply_water(_waterways, old_ways)
	var bio_gen: RefCounted = Biomes.new()
	_biomes = bio_gen.classify(_waterways)
	if _biomes.is_empty():
		return {"ok": false}
	if made == 2:
		preload("res://world/woods2.gd").apply(_biomes, _waterways)
	var lm_gen: RefCounted = Landmarks.new()
	_landmarks = lm_gen.generate(_waterways, _biomes, seed_value)
	if _landmarks.is_empty():
		return {"ok": false}
	if made == 2:
		_landmarks["landmarks"] = old_marks["landmarks"]
		Shape2.apply_bridges(_landmarks)
	_vh.fill(NAN)
	_has_world = true
	if made == 2:
		Shape2.finish_water(_waterways)
	# 새 물의 모서리 표는 처음 쓸 때 만들면 게임이 1.9초 멈춘다. 땅과 물길이 다 정해진 여기(불러오는 중)에서 만든다
	if Water.unified:
		_waterways["water_corners"] = Water.corner_field(_waterways)
	return {
		"ok": true, "seed": _seed, "width": int(_waterways["size"]),
		"biome_ids": _biomes["biome_ids"], "terrain": _terrain,
		"waterways": _waterways, "biomes": _biomes, "landmarks": _landmarks,
	}

func _generate_region(shape: int) -> Dictionary:
	_has_world = false
	var got: Array = Region.make(shape, height_at)
	if got.is_empty():
		return {"ok": false}
	_waterways = got[0]
	_biomes = got[1]
	_landmarks = got[2]
	_vh.fill(NAN)
	_has_world = true
	if Water.unified:
		_waterways["water_corners"] = Water.corner_field(_waterways)
	return {
		"ok": true, "seed": _seed, "width": int(_waterways["size"]),
		"biome_ids": _biomes["biome_ids"], "terrain": _terrain,
		"waterways": _waterways, "biomes": _biomes, "landmarks": _landmarks,
	}

func _clear_landmarks() -> void:
	for n in _landmark_nodes:
		if is_instance_valid(n):
			var p: Node = n.get_parent()
			if p != null:
				p.remove_child(n)
			n.free()
	_landmark_nodes.clear()

func _build_landmark_markers() -> void:
	_clear_landmarks()
	if Structures == null or _settlement_root == null or _landmarks.is_empty():
		return
	if Structures is Script:
		Structures.use_ground(_waterways, _biomes)
	var lm_map: Dictionary = _landmarks.get("landmarks", {})
	for key in lm_map.keys():
		var k_str: String = str(key)
		var cell: Vector2i = lm_map[key]
		var xz: Vector2 = Grid.cell_center(cell)
		var y: float = height_at(xz)
		var node: Node3D = null
		var what: String = UpoPlaces.what(_waterways, k_str)
		if what != k_str:  # 다른 동네: 표대로. 빈 글이면 아무것도 세우지 않는다(불, 잠, 잔교 낚시가 함께 없어진다)
			if what == "boats":
				_landmark_nodes.append(UpoPlaces.build_boats(xz, _waterways, _settlement_root))
			elif what == "blind":
				_landmark_nodes.append(UpoPlaces.build_blind(xz, _waterways, _settlement_root))
			continue
		if k_str == "dock":
			node = Structures.build_dock(cell, _waterways, _settlement_root)
			if node != null:
				preload("res://render/shore_gulls.gd").build(node)
		elif k_str == "settlement":
			node = Structures.build_cabin(Vector3(xz.x, y, xz.y), 0.0, _settlement_root)
			if node != null:
				preload("res://render/chimney_smoke.gd").build(node)
		elif k_str == "lookout":
			node = Structures.build_lookout(Vector3(xz.x, y, xz.y), _lookout_yaw(xz), _settlement_root)
			if node != null:
				preload("res://render/lookout_model.gd").dress(node)
		elif k_str == "camp":
			node = Structures.build_camp(Vector3(xz.x, y, xz.y), 0.0, _settlement_root)
			if node != null:
				preload("res://world/camp_gear.gd").build(node)
		elif k_str == "wetland_view":
			node = Structures.build_wetland_deck(Vector3(xz.x, y, xz.y), 0.0, _settlement_root, _waterways)
		elif k_str == "farmland":
			for dx: float in [-2.45, -1.225, 0.0, 1.225, 2.45]:
				for dz: float in [-1.85, 0.0, 1.85]:
					y = maxf(y, height_at(xz + Vector2(dx, dz)))
			node = Structures.build_farmland(Vector3(xz.x, y, xz.y), _settlement_root)
		else:
			node = Structures.build_camp(Vector3(xz.x, y, xz.y), 0.0, _settlement_root)
		if node != null:
			node.name = "LM_" + k_str
			_landmark_nodes.append(node)
	var bridges: Array = _landmarks.get("bridges", [])
	if _waterways.has("shape2"):  # 새 다리 둘: 칸이 아니라 물길 위 자리, 물길을 가로지른다
		bridges = []
		for i: int in Shape2.Data.BRIDGES.size():
			var row: Array = Shape2.Data.BRIDGES[i]
			var at := Vector2(row[0], row[1])
			var span: Node3D = Structures.build_bridge(Vector3(at.x, maxf(1.15, height_at(at + Vector2(-row[3], row[2]) * row[4] * 0.5)), at.y), Vector2(row[2], row[3]), row[4], _settlement_root, _waterways)
			if span != null:
				span.name = "Bridge_%d" % i  # 옛 섬과 같은 이름: 걷기, 소리, 시험이 이 이름으로 찾는다
				_landmark_nodes.append(span)
	var flow_arr: PackedVector2Array = _waterways.get("flow", PackedVector2Array())
	var gsize: int = int(_waterways.get("size", 128))
	for i in bridges.size():
		var bcell: Vector2i = bridges[i]
		var bxz: Vector2 = Grid.cell_center(bcell)
		var by: float = maxf(0.6, height_at(bxz))
		var cid: int = bcell.y * gsize + bcell.x
		var fl: Vector2 = flow_arr[cid] if (cid >= 0 and cid < flow_arr.size()) else Vector2(0.0, 1.0)
		var bnode: Node3D = Structures.build_bridge(Vector3(bxz.x, by, bxz.y), fl, 16.0, _settlement_root, _waterways)
		if bnode != null:
			bnode.name = "Bridge_%d" % i
			_landmark_nodes.append(bnode)

func attach(terrain_root: Node3D, water_root: Node3D, settlement_root: Node3D = null, max_loaded: int = 81, view_radius: int = 4) -> void:
	clear_chunks()
	_terrain_root = terrain_root
	_water_root = water_root
	_settlement_root = settlement_root
	if _terrain_mat == null:
		_terrain_mat = TerrainMesh.make_material()
	_stream.setup(maxi(1, max_loaded), maxi(0, view_radius), 1, 2)
	if _water_root != null:
		_water_root.position = Vector3.ZERO
	if Structures != null:
		Structures.set_textures(preload("res://core/game_data.gd").structure_textures())
	_build_landmark_markers()
	_add_worn_ground()
	if _terrain_root != null and _waterways.has("region"):
		Region.build_outside(_terrain_root, _waterways)
		LeveePath.build(_terrain_root, TerrainMesh._photo_textures)
	if _water_root != null and _waterways.has("shape2"):
		var old_mesh: Node = _water_root.get_node_or_null("Water_shape2")
		if old_mesh != null:
			old_mesh.free()
		Shape2.build_water(_water_root, _water_view.get_material_for_kind("RIVER"), height_at, _waterways["ocean_mask"], _waterways)

func _chunk_world_origin(coord: Vector2i) -> Vector3:
	return Vector3(-1024.0 + float(coord.x) * TerrainMesh.CHUNK_SIZE, 0.0, -1024.0 + float(coord.y) * TerrainMesh.CHUNK_SIZE)

func _build_chunk_node(coord: Vector2i, lod: int, minute: int, weather: Dictionary) -> void:
	if _terrain_root == null or not _has_world:
		return
	var mesh: ArrayMesh = _take_mesh(coord, lod)
	if mesh == null:
		return
	var origin: Vector3 = _chunk_world_origin(coord)
	var mi := MeshInstance3D.new()
	mi.name = "Terrain_%d_%d" % [coord.x, coord.y]
	mi.mesh = mesh
	mi.material_override = _terrain_mat
	mi.position = origin
	_terrain_root.add_child(mi)
	_terrain_nodes[coord] = mi
	if _talus_assets.is_empty():
		_talus_assets = GameData.scenery_assets()
	CliffTalus.new().build_chunk(mi, coord, _waterways, _biomes, _talus_assets)
	var talus: Node3D = mi.get_node_or_null("CliffTalus_%d_%d" % [coord.x, coord.y]) as Node3D
	if talus != null:
		talus.position = Vector3.ZERO
	var tide: Dictionary = TidePools.build_chunk(mi, coord, _waterways, _biomes, _water_view.get_material_for_kind("LAKE"))
	var local_pools: Array = []
	for value: Variant in tide.get("pools", []):
		var pool: Dictionary = (value as Dictionary).duplicate()
		var at: Vector3 = pool["position"]
		pool["position"] = Vector3(at.x - origin.x, at.y, at.z - origin.z)
		local_pools.append(pool)
	preload("res://render/pool_life.gd").build(mi, local_pools)
	if not _pending_collisions.has(coord):
		_pending_collisions.append(coord)
	if _water_root != null:
		_water_view.attach_chunk(_water_root, coord, minute, weather, _waterways)

## LOD만 바뀐 칸: 땅 메시만 갈아 끼운다. 물, 웅덩이, 생물, 돌무더기 노드는 LOD와 상관없어 그대로 둔다
func _swap_chunk_mesh(coord: Vector2i, lod: int, minute: int, weather: Dictionary) -> void:
	var mi: MeshInstance3D = _terrain_nodes.get(coord) as MeshInstance3D
	if mi == null or not is_instance_valid(mi):
		_remove_chunk_node(coord)
		_build_chunk_node(coord, lod, minute, weather)
		return
	var mesh: ArrayMesh = _take_mesh(coord, lod)
	if mesh == null:
		return
	mi.mesh = mesh
	if not _pending_collisions.has(coord):
		_pending_collisions.append(coord)

func _build_one_pending_collision() -> int:
	while not _pending_collisions.is_empty():
		var coord: Vector2i = _pending_collisions.pop_front()
		if not _terrain_nodes.has(coord):
			continue
		var mi: MeshInstance3D = _terrain_nodes[coord] as MeshInstance3D
		if not is_instance_valid(mi) or not (mi.mesh is ArrayMesh):
			continue
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(mi.mesh.get_meta("faces"))
		# LOD가 바뀐 칸은 옛 몸을 두고 모양만 바꾼다
		if _collision_nodes.has(coord):
			((_collision_nodes[coord] as Node).get_child(0) as CollisionShape3D).shape = shape
			return 1
		var body := StaticBody3D.new()
		body.name = "Col_%d_%d" % [coord.x, coord.y]
		body.position = mi.position
		var col := CollisionShape3D.new()
		col.shape = shape
		body.add_child(col)
		_terrain_root.add_child(body)
		_collision_nodes[coord] = body
		return 1
	return 0

func _remove_chunk_node(coord: Vector2i) -> void:
	_pending_collisions.erase(coord)
	if _terrain_nodes.has(coord):
		var mi: Node = _terrain_nodes[coord]
		_terrain_nodes.erase(coord)
		if is_instance_valid(mi):
			var p: Node = mi.get_parent()
			if p != null:
				p.remove_child(mi)
			mi.free()
	if _collision_nodes.has(coord):
		var body: Node = _collision_nodes[coord]
		_collision_nodes.erase(coord)
		if is_instance_valid(body):
			var p2: Node = body.get_parent()
			if p2 != null:
				p2.remove_child(body)
			body.free()
	_water_view.detach_chunk(coord)

func update_stream(cam_pos_xz: Vector2, minute: int, weather: Dictionary, chunk_budget: int = 2) -> Dictionary:
	if not _has_world or _terrain_root == null:
		return {"applied": 0, "loaded_count": 0, "unloaded_now": [], "loaded_now": [], "reloded_now": [], "remaining_count": 0, "collisions_built_now": 0, "pending_collisions": 0}
	var queue: Dictionary = _stream.plan(cam_pos_xz, _loaded)
	var budget: int = 0 if chunk_budget == 1 and _wait_for_mesh(queue) else chunk_budget
	var step: Dictionary = _stream.update_budget(queue, _loaded, budget)
	var unloaded_now: Array = step["unloaded_now"]
	var loaded_now: Array = step["loaded_now"]
	var reloded_now: Array = step["reloded_now"]
	for c_v in unloaded_now:
		var c: Vector2i = c_v
		_remove_chunk_node(c)
		_loaded.erase(c)
		chunk_unloaded.emit(c)
	for entry_v in loaded_now:
		var entry: Dictionary = entry_v
		var c: Vector2i = entry["coord"]
		var lod: int = int(entry["lod"])
		_build_chunk_node(c, lod, minute, weather)
		_loaded[c] = lod
		chunk_loaded.emit(c)
	for entry_v in reloded_now:
		var entry: Dictionary = entry_v
		var c: Vector2i = entry["coord"]
		var to_lod: int = int(entry["to_lod"])
		_swap_chunk_mesh(c, to_lod, minute, weather)
		_loaded[c] = to_lod
	var col_built: int = _build_one_pending_collision()
	_last_queue = step["remaining"]
	var rem_q: Dictionary = _last_queue
	var rem_cnt: int = (rem_q["load"] as Array).size() + (rem_q["unload"] as Array).size() + (rem_q["relod"] as Array).size()
	return {
		"applied": int(step["applied"]),
		"loaded_count": _loaded.size(),
		"unloaded_now": unloaded_now,
		"loaded_now": loaded_now,
		"reloded_now": reloded_now,
		"remaining_count": rem_cnt,
		"collisions_built_now": col_built,
		"pending_collisions": _pending_collisions.size(),
	}

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _mesh_task != -1:
		WorkerThreadPool.wait_for_task_completion(_mesh_task)

## 앞으로 붙일 칸의 메시를 미리 만들게 하고, 이번 프레임에 붙일 것이 아직이면 true.
## 처음 읽는 중이거나 발밑 칸이면 기다리지 않는다(그 자리에서 만든다)
func _wait_for_mesh(queue: Dictionary) -> bool:
	_finish_mesh(false)
	var wanted: Array = []
	for entry: Dictionary in (queue.get("load", []) as Array).slice(0, 4):
		wanted.append([entry["coord"], int(entry["lod"])])
	for entry: Dictionary in (queue.get("relod", []) as Array).slice(0, 4):
		wanted.append([entry["coord"], int(entry["to_lod"])])
	for key: Array in _meshes.keys():
		if not wanted.has(key):
			_meshes.erase(key)
	if _mesh_task == -1:
		for key: Array in wanted:
			if not _meshes.has(key):
				_mesh_key = key
				_mesh_box = {}
				_mesh_task = WorkerThreadPool.add_task(_make_mesh.bind(_mesh_box, key[0], _waterways, _biomes, key[1]))
				break
	if wanted.is_empty() or _loaded.size() < STEADY_CHUNKS or not (queue.get("unload", []) as Array).is_empty():
		return false
	var next: Array = wanted[0]
	return next[0] != queue.get("center") and not _meshes.has(next)

static func _make_mesh(box: Dictionary, coord: Vector2i, waterways: Dictionary, biomes: Dictionary, lod: int) -> void:
	box["mesh"] = TerrainMesh.build_mesh(coord, waterways, biomes, lod)

func _finish_mesh(block: bool) -> void:
	if _mesh_task == -1 or not (block or WorkerThreadPool.is_task_completed(_mesh_task)):
		return
	WorkerThreadPool.wait_for_task_completion(_mesh_task)
	_mesh_task = -1
	if _mesh_box.get("mesh") != null:
		_meshes[_mesh_key] = _mesh_box["mesh"]

func _take_mesh(coord: Vector2i, lod: int) -> ArrayMesh:
	var key: Array = [coord, lod]
	if _mesh_task != -1 and _mesh_key == key:
		_finish_mesh(true)
	if _meshes.has(key):
		var ready: ArrayMesh = _meshes[key]
		_meshes.erase(key)
		return ready
	return TerrainMesh.build_mesh(coord, _waterways, _biomes, lod)

func update_water_params(minute: int, weather: Dictionary, wind_vec: Vector2 = Vector2(1.0, 0.3), planar_tex: Texture2D = null, reflection_strength: float = 0.0, time_sec: float = -1.0) -> Dictionary:
	if wind_vec == Vector2(1.0, 0.3) and has_meta("wind_now"):
		var wind_meta: Variant = get_meta("wind_now")
		if typeof(wind_meta) == TYPE_DICTIONARY:
			var meta_dict: Dictionary = wind_meta
			var dir_val: Variant = meta_dict.get("dir")
			var speed_val: Variant = meta_dict.get("speed_mps")
			var dir_ok: bool = typeof(dir_val) == TYPE_VECTOR2
			var speed_type: int = typeof(speed_val)
			var speed_ok: bool = speed_type == TYPE_FLOAT or speed_type == TYPE_INT
			if dir_ok and speed_ok:
				var d: Vector2 = dir_val
				var speed_f: float = float(speed_val)
				if d != Vector2.ZERO and is_finite(d.x) and is_finite(d.y) and is_finite(speed_f):
					wind_vec = d.normalized() * (maxf(0.0, speed_f) / 4.0)
	var sky_blend: Dictionary = {}
	if has_meta("sky_now"):
		var sky_value: Variant = get_meta("sky_now")
		if sky_value is Dictionary:
			sky_blend = sky_value
	_water_view.refresh_tide(_water_root, minute, weather, _waterways, 0.04 if Water.unified else 0.12)
	var params: Dictionary = WaterView.compute_shader_params(minute, weather, wind_vec, planar_tex, reflection_strength, time_sec, sky_blend)
	_water_view.apply_params(params, planar_tex)
	var now_sec: float = time_sec if time_sec >= 0.0 else float(Time.get_ticks_msec()) / 1000.0
	var wave_dt: float = clampf(now_sec - float(get_meta("wave_clock", now_sec)), 0.0, 0.5)
	set_meta("wave_clock", now_sec)
	var wind: float = float(params.get("wind_strength", 0.25))
	var push: float = (0.5 + wind) * clampf(wind / 0.25, 0.05, 1.0)  # 바람 없는 날은 거의 멈춘다
	var materials: Dictionary = _water_view._materials
	var sides: Array[String] = ["a", "b"]
	for side: String in sides:
		var dir_vec: Vector2 = params["wind_dir_" + side]
		var step: Vector2 = dir_vec * float(params["wave_speed_" + side]) * push * wave_dt
		# 조금씩 더해 쌓고 무늬 주기 20에서 접는다(셰이더가 쓰는 1배와 0.65배가 모두 정수 바퀴). 호수는 느리게
		for slow: String in ["", "_lake"]:
			var offset: Vector2 = get_meta("wave_offset_" + side + slow, Vector2.ZERO) + step * (0.45 if slow != "" else 1.0)
			offset = Vector2(wrapf(offset.x, -10.0, 10.0), wrapf(offset.y, -10.0, 10.0))
			set_meta("wave_offset_" + side + slow, offset)
		params["wave_offset_" + side] = get_meta("wave_offset_" + side)
		for kind: Variant in materials:
			if materials[kind] is ShaderMaterial:
				(materials[kind] as ShaderMaterial).set_shader_parameter("wave_offset_" + side, get_meta("wave_offset_" + side + ("_lake" if str(kind) == "LAKE" else "")))
	var wet_res: Dictionary = terrain_rain_wetness(weather)
	var wet: float = clampf(float(wet_res.get("wet", 0.0)), 0.0, 1.0) if bool(wet_res.get("ok", false)) else 0.0
	params["terrain_wet"] = wet
	params["terrain_rain_mm_h"] = float(wet_res.get("rain_mm_h", 0.0))
	params["terrain_minutes_since_rain"] = int(wet_res.get("minutes_since_rain", -1))
	if _terrain_mat != null and is_instance_valid(_terrain_mat):
		_terrain_mat.set_shader_parameter("wetness_darken", wet * 0.8)
		_terrain_mat.set_shader_parameter("roughness_wet", lerpf(0.22, 0.08, wet))
	return params

func update_structures(minute_of_day: float, time_sec: float = 0.0) -> void:
	if Structures == null or _settlement_root == null:
		return
	var m: float = fposmod(minute_of_day, 24.0) * 60.0 if is_finite(minute_of_day) else 720.0
	var night: float = 0.0
	if m >= 1170.0 or m <= 300.0:
		night = 1.0
	elif m > 1080.0:
		night = clampf((m - 1080.0) / 90.0, 0.0, 1.0)
	elif m < 390.0:
		night = clampf((390.0 - m) / 90.0, 0.0, 1.0)
	Structures.set_night_state(_settlement_root, night, time_sec)
	var boat_minute: int = int(fposmod(minute_of_day, 24.0) * 60.0) if is_finite(minute_of_day) else 720
	preload("res://world/moored_boat.gd").update(_settlement_root, Water.tide_height(boat_minute), time_sec)

func height_at(xz: Vector2) -> float:
	if not _has_world:
		return 0.0
	var heights: PackedFloat32Array = _waterways.get("heights", PackedFloat32Array())
	var gsize: int = int(_waterways.get("size", 128))
	var csize: float = float(_waterways.get("cell_size", 16.0))
	if heights.size() == gsize * gsize and csize > 0.0:
		return _surface_at(xz)
	return float(_terrain.height_at(xz))

## 가까운 땅 메시의 삼각형 위 높이(대각선도 메시와 같다)

func biome_at(xz: Vector2) -> String:
	if not _has_world:
		return Biomes.OCEAN
	var cell: Vector2i = Grid.world_to_cell(xz)
	var cid: int = Grid.cell_id(cell)
	var bids: PackedByteArray = _biomes.get("biome_ids", PackedByteArray())
	if cid < 0 or cid >= bids.size():
		return Biomes.OCEAN
	return Biomes.biome_name_of(int(bids[cid]))

func water_at(xz: Vector2, minute: int, weather: Dictionary = {}) -> Dictionary:
	if not _has_world:
		return {"kind": "DRY", "surface_y": 0.0, "depth": 0.0, "flow": Vector2.ZERO}
	var fresh: Dictionary = _shape2_water(xz, minute)
	return fresh if not fresh.is_empty() else Water.water_at(xz, minute, weather, _waterways)

## 섬 모양 2의 새 강(물길을 따라 잰 수면). 다른 자리면 {}
func _shape2_water(xz: Vector2, minute: int) -> Dictionary:
	if not _waterways.has("shape2"):
		return {}
	var ground: float = height_at(xz)
	var found: Dictionary = Shape2.water_at(xz, Water.tide_height(minute), ground)
	if found.is_empty() and Shape2.covers(_waterways, xz):
		return {"kind": "DRY", "surface_y": ground, "depth": 0.0, "flow": Vector2.ZERO}
	return found

## 새 물이 켜져도 칸마다의 옛 물. 뭍과 물가 식물은 이것으로 놓아 자리가 바뀌지 않는다
func classic_water_at(xz: Vector2, minute: int, weather: Dictionary = {}) -> Dictionary:
	if not _has_world:
		return {"kind": "DRY", "surface_y": 0.0, "depth": 0.0, "flow": Vector2.ZERO}
	var fresh: Dictionary = _shape2_water(xz, minute)
	return fresh if not fresh.is_empty() else Water.water_at(xz, minute, weather, _waterways, true)

## 주인공이 밟는 물. 칸마다 한 값인 수심은 발밑과 1m 넘게 어긋나므로 습지와 바다는 보이는 땅에서 잰다.
## 식물 배치는 옮겨지지 않게 water_at을 그대로 쓴다
func wade_water_at(xz: Vector2, minute: int, weather: Dictionary = {}) -> Dictionary:
	var fresh: Dictionary = _shape2_water(xz, minute) if _has_world else {}
	if not fresh.is_empty():
		return fresh
	if Water.unified:
		return _wade_unified(xz, minute, weather)
	var found: Dictionary = water_at(xz, minute, weather)
	if not String(found.get("kind", "")) in ["WETLAND", "OCEAN"]:
		return found
	var ground: float = height_at(xz)
	var depth: float = float(found["surface_y"]) - ground
	if depth <= 0.0:
		return {"kind": "DRY", "surface_y": ground, "depth": 0.0, "flow": Vector2.ZERO}
	found["depth"] = depth
	return found

func _wade_unified(xz: Vector2, minute: int, weather: Dictionary = {}) -> Dictionary:
	var found: Dictionary = water_at(xz, minute, weather)
	if not _has_world:
		return found
	var ground: float = height_at(xz)
	var drawn: Dictionary = Water.surface_at(xz, minute, weather, _waterways)
	if drawn.is_empty() and maxf(absf(xz.x), absf(xz.y)) >= 1024.0:  # 섬 격자 밖 깊은 바다는 그리는 칸이 없다
		return found
	var depth: float = float(drawn["y"]) - ground if not drawn.is_empty() else 0.0
	if depth <= 0.0:
		return {"kind": "DRY", "surface_y": ground, "depth": 0.0, "flow": Vector2.ZERO}
	return {"kind": drawn["kind"], "surface_y": float(drawn["y"]), "depth": depth, "flow": found.get("flow", Vector2.ZERO) if String(found.get("kind", "")) == String(drawn["kind"]) else Vector2.ZERO}

func is_walkable(cell: Vector2i) -> bool:
	if not _has_world:
		return false
	var cid: int = Grid.cell_id(cell)
	var passable: PackedByteArray = _landmarks.get("passable", PackedByteArray())
	if cid < 0 or cid >= passable.size():
		return false
	return passable[cid] != 0

func get_loaded_chunks() -> Dictionary: return _loaded.duplicate()
func get_loaded_chunk_count() -> int: return _loaded.size()
func get_collision_chunk_count() -> int: return _collision_nodes.size()
func get_pending_collision_count() -> int: return _pending_collisions.size()
func get_water_view() -> RefCounted: return _water_view
func get_terrain_material() -> ShaderMaterial: return _terrain_mat
func get_world_data() -> Dictionary:
	return {"seed": _seed, "waterways": _waterways, "biomes": _biomes, "landmarks": _landmarks}

func clear_chunks() -> void:
	_finish_mesh(true)
	_meshes.clear()
	var keys: Array = _loaded.keys()
	for k in keys:
		_remove_chunk_node(k)
	_loaded.clear()
	_pending_collisions.clear()
	_water_view.clear_all()

func dispose() -> void:
	clear_chunks()
	if Structures is Script and not Structures._ground.is_empty() and is_same(Structures._ground[0], _waterways):
		Structures._ground = []  # 버린 세계의 땅 사전: 다음 세계의 야영지가 옛 높이를 읽지 않게
	_waterways.erase("ground")  # 자기 함수를 자기 사전에 넣어 두면 풀리지 않는다
	_clear_landmarks()
	_terrain_root = null
	_water_root = null
	_settlement_root = null

func terrain_rain_wetness(weather: Dictionary) -> Dictionary:
	if weather.is_empty():
		return {"ok": false, "wet": 0.0, "rain_mm_h": 0.0, "minutes_since_rain": -1}
	var rain_value: Variant = weather.get("rain_mm_h", 0.0)
	var minutes_value: Variant = weather.get("minutes_since_rain", -1)
	var rain_type: int = typeof(rain_value)
	var minutes_type: int = typeof(minutes_value)
	var rain_is_number: bool = rain_type == TYPE_FLOAT or rain_type == TYPE_INT
	var minutes_is_number: bool = minutes_type == TYPE_FLOAT or minutes_type == TYPE_INT
	if not rain_is_number or not minutes_is_number:
		return {"ok": false, "wet": 0.0, "rain_mm_h": 0.0, "minutes_since_rain": -1}
	var rain_is_finite: bool = true
	var minutes_is_finite: bool = true
	if rain_type == TYPE_FLOAT:
		rain_is_finite = not is_nan(float(rain_value)) and not is_inf(float(rain_value))
	if minutes_type == TYPE_FLOAT:
		minutes_is_finite = not is_nan(float(minutes_value)) and not is_inf(float(minutes_value))
	if not rain_is_finite or not minutes_is_finite:
		return {"ok": false, "wet": 0.0, "rain_mm_h": 0.0, "minutes_since_rain": -1}
	var rain_mm_h: float = maxf(0.0, float(rain_value))
	var minutes_since_rain: int = -1 if float(minutes_value) < 0.0 else int(minutes_value)
	var wet: float = 0.0
	if rain_mm_h > 0.0:
		wet = clampf(rain_mm_h / 12.0, 0.0, 1.0)
	elif rain_mm_h == 0.0 and minutes_since_rain >= 0:
		wet = exp(-float(minutes_since_rain) / 40.0)
	else:
		wet = 0.0
	return {"ok": true, "wet": wet, "rain_mm_h": rain_mm_h, "minutes_since_rain": minutes_since_rain}

func _add_worn_ground(textures: Dictionary = {}) -> void:
	var radii: Dictionary = {"LM_camp": 4.0, "LM_farmland": 3.5, "LM_lookout": 3.0}
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 1.0
	# 한 가지 색 원판은 결 없는 매끈한 동그라미로 보인다. 둘레 땅과 같은 마사토 그림(4 m 에 한 번, 없으면 모래)을 세계 좌표로 입힌다.
	# albedo_color 는 그림의 평균을 1 로 되돌리는 값이라 평균 빛깔은 꼭짓점 색 그대로다
	var grain: Dictionary = textures
	var data: Script = GameData
	if grain.is_empty() and data.get_script_method_list().any(func(m: Dictionary) -> bool: return m["name"] == "ground_textures"):
		grain = data.call("ground_textures")
	var kind: String = "ground_grus" if grain.get("ground_grus_albedo", null) is Texture2D else "ground_sand"
	if grain.get(kind + "_albedo", null) is Texture2D:
		mat.albedo_texture = grain[kind + "_albedo"]
		mat.albedo_color = Color(1.91, 2.11, 2.43) if kind == "ground_grus" else Color(1.22, 1.43, 1.83)
		mat.uv1_triplanar = true
		mat.uv1_world_triplanar = true
		mat.uv1_scale = Vector3(0.25, 0.25, 0.25)
		if grain.get(kind + "_normal", null) is Texture2D:
			mat.normal_enabled = true
			mat.normal_texture = grain[kind + "_normal"]
	for node: Node3D in _landmark_nodes:
		if not is_instance_valid(node) or not radii.has(String(node.name)):
			continue
		var old: Node = node.get_node_or_null("WornGround")
		if old != null:
			node.remove_child(old)
			old.free()
		var radius: float = radii[String(node.name)]
		var back: Transform3D = node.transform.affine_inverse()
		var verts := PackedVector3Array()
		var colors := PackedColorArray()
		var indices := PackedInt32Array()
		var rings: Array[float] = [0.0, 0.2, 0.4, 0.6, 0.75, 0.9, 1.0]
		var alphas: Array[float] = [1.0, 1.0, 1.0, 0.95, 0.75, 0.3, 0.0]
		var segments: int = 32
		for r: int in range(rings.size()):
			for s: int in range(segments):
				var angle: float = TAU * float(s) / float(segments)
				var xz: Vector2 = Vector2(node.position.x, node.position.z) + Vector2(cos(angle), sin(angle)) * radius * rings[r]
				verts.append(back * Vector3(xz.x, height_at(xz) + 0.04, xz.y))
				# 바깥 두 고리는 들쭉날쭉 옅어져 자로 그린 원이 안 보인다
				var ragged: float = 0.4 + 0.6 * fposmod(sin(float(s / 2) * 12.9898 + float(r) * 78.233) * 43758.5453, 1.0) if rings[r] > 0.7 else 1.0
				colors.append(Color(0.36, 0.27, 0.17, alphas[r] * ragged))
		for r: int in range(rings.size() - 1):
			for s: int in range(segments):
				var i0: int = r * segments + s
				var i1: int = r * segments + (s + 1) % segments
				indices.append_array([i0, i1, i1 + segments, i0, i1 + segments, i0 + segments])
		var normals := PackedVector3Array()
		normals.resize(verts.size())
		normals.fill(Vector3.UP)
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var ground := MeshInstance3D.new()
		ground.name = "WornGround"
		ground.mesh = mesh
		ground.material_override = mat
		ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(ground)

func _lookout_yaw(xz: Vector2) -> float:
	var gx: float = (height_at(xz + Vector2(8.0, 0.0)) - height_at(xz - Vector2(8.0, 0.0))) / 16.0
	var gz: float = (height_at(xz + Vector2(0.0, 8.0)) - height_at(xz - Vector2(0.0, 8.0))) / 16.0
	if Vector2(gx, gz).length() < 0.05:
		return 0.0
	return atan2(-gx, -gz)

static func _new_relief_cache() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(513 * 513)
	out.fill(NAN)
	return out

static func _new_height_cache() -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(513 * 513)
	out.fill(NAN)
	return out

# 달릴 때 프레임마다 백 번 넘게 불린다. 4m 격자 512칸(LOD 0 칸 64m를 16으로 나눈 것), 꼭짓점 513개
func _surface_at(xz: Vector2) -> float:
	var gx: float = clampf((xz.x + 1024.0) / 4.0, 0.0, 512.0)
	var gz: float = clampf((xz.y + 1024.0) / 4.0, 0.0, 512.0)
	var ix: int = mini(int(gx), 511)
	var iz: int = mini(int(gz), 511)
	var fx: float = gx - float(ix)
	var fz: float = gz - float(iz)
	var at: int = iz * 513 + ix
	var b: float = _vh[at + 1]
	if is_nan(b):
		b = _fill_height(at + 1)
	var c: float = _vh[at + 513]
	if is_nan(c):
		c = _fill_height(at + 513)
	if fx + fz <= 1.0:
		var a: float = _vh[at]
		if is_nan(a):
			a = _fill_height(at)
		return a + (b - a) * fx + (c - a) * fz
	var d: float = _vh[at + 514]
	if is_nan(d):
		d = _fill_height(at + 514)
	return d + (c - d) * (1.0 - fx) + (b - d) * (1.0 - fz)

func _fill_height(at: int) -> float:
	var h: float = _vertex(at % 513, at / 513)
	_vh[at] = h
	return h

func _vertex(ix: int, iz: int) -> float:
	# 잔기복은 자리만으로 정해지므로 저장한다(지형 높이와 생물군계는 매번 읽는다). 크기를 바꾸지 않아 작업 스레드가 함께 써도 된다
	var at: int = iz * 513 + ix
	var relief: float = _relief_cache[at]
	if is_nan(relief):
		relief = TerrainMesh.vertex_relief(ix, iz)
		_relief_cache[at] = relief
		relief = _relief_cache[at]  # 처음과 다음이 같은 값(32비트)이 되게
	return TerrainMesh.vertex_height(_waterways, _biomes, ix, iz, relief)
