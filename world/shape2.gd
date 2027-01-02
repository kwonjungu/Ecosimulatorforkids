extends RefCounted
# 섬 모양 2: 산에서 바다까지의 새 강. 땅, 물길, 군계, 다리, 2 m 물 메시. 자료는 shape2_data.gd (forge/island_shape/export.py)
const Data := preload("res://world/shape2_data.gd")
const Water := preload("res://world/water.gd")
const BUCKET := 16.0
const TIDAL := 0.86
const V := 513
static var _h := PackedFloat32Array()
static var _delta := PackedFloat32Array()
static var _core := PackedFloat32Array()
static var _channel := PackedFloat32Array()
static var _near: Dictionary = {}
static var _lagoon := PackedByteArray()
static var _pools: Dictionary = {}  # 석호 칸과 그 둘레 낮은 칸: 16 m 사각형 대신 2 m 물 그림이 덮는다
const LOW_S := -0.85

static func _unpack(text: String, size: int) -> PackedByteArray:
	return Marshalls.base64_to_raw(text).decompress(size, 1)  # 1 = deflate

static func _metres(text: String) -> PackedFloat32Array:
	var raw: PackedByteArray = _unpack(text, V * V * 2)
	var out := PackedFloat32Array()
	out.resize(V * V)
	for i: int in V * V:
		out[i] = raw.decode_s16(i * 2) * 0.01
	return out

static func _load() -> void:
	if not _h.is_empty():
		return
	_channel = Marshalls.base64_to_raw(Data.CHANNEL).to_float32_array()
	for k: int in _channel.size() / 6:
		var at := Vector2i(floori(_channel[k * 6] / BUCKET), floori(_channel[k * 6 + 1] / BUCKET))
		for dy: int in range(-2, 3):
			for dx: int in range(-2, 3):
				var key: Vector2i = at + Vector2i(dx, dy)
				if not _near.has(key):
					_near[key] = []
				(_near[key] as Array).append(k)  # Packed 배열은 값이라 사본에 더해진다
	_lagoon = _unpack(Data.LAGOON, 128 * 128)
	_delta = _metres(Data.DELTA)
	var raw: PackedByteArray = _unpack(Data.CORE, V * V)
	_core.resize(V * V)
	for i: int in V * V:
		_core[i] = raw[i] / 255.0
	_h = _metres(Data.HEIGHTS)

static func _sample(a: PackedFloat32Array, p: Vector2) -> float:
	var gx: float = clampf((p.x + 1024.0) / 4.0, 0.0, 511.999)
	var gz: float = clampf((p.y + 1024.0) / 4.0, 0.0, 511.999)
	var ix: int = int(gx)
	var iz: int = int(gz)
	var at: int = iz * V + ix
	return lerpf(lerpf(a[at], a[at + 1], gx - ix), lerpf(a[at + V], a[at + V + 1], gx - ix), gz - iz)

## 4 m 꼭짓점의 새 높이. old 는 지금 섬의 높이. 물길에서는 새 높이를 그대로, 바깥은 지금 높이에 차이만 더한다
static func ground(p: Vector2, old: float) -> float:
	_load()
	var core: float = _sample(_core, p)
	var out: float = old + _sample(_delta, p)
	return out if core <= 0.0 else lerpf(out, _sample(_h, p), core)

static func touched(p: Vector2) -> bool:
	_load()
	return _sample(_delta, p) != 0.0 or _sample(_core, p) > 0.0

static func normal(p: Vector2, fallback: Vector3) -> Vector3:
	_load()
	var x := Vector2(2, 0)
	var z := Vector2(0, 2)
	if _sample(_core, p) > 0.5:
		return Vector3((_sample(_h, p - x) - _sample(_h, p + x)) / 4.0, 1.0, (_sample(_h, p - z) - _sample(_h, p + z)) / 4.0).normalized()
	var dx: float = (_sample(_delta, p + x) - _sample(_delta, p - x)) / 4.0
	var dz: float = (_sample(_delta, p + z) - _sample(_delta, p - z)) / 4.0
	if dx == 0.0 and dz == 0.0:
		return fallback
	return Vector3(fallback.x / fallback.y - dx, 1.0, fallback.z / fallback.y - dz).normalized()

## 성긴 먼 땅(8, 16 m)은 2~4 m 물길을 메워 버린다. 물길 둘레 꼭짓점은 바닥값까지 내린다
static func far_ground(p: Vector2, h: float, step: float) -> float:
	_load()
	var rows: Variant = _near.get(Vector2i(floori(p.x / BUCKET), floori(p.y / BUCKET)))
	if rows == null:
		return h
	var out: float = h
	for k: int in rows as Array:
		var half: float = maxf(_channel[k * 6 + 3] * 0.5, step * 1.42)
		var d: float = Vector2(_channel[k * 6], _channel[k * 6 + 1]).distance_to(p)
		if d <= half:
			var depth: float = _channel[k * 6 + 4]
			out = minf(out, _channel[k * 6 + 2] - 0.12 - (depth - 0.12) * clampf(1.0 - pow(d / half, 2.4), 0.0, 1.0))
	return out

## 가장 가까운 물길 점: {"gap": 물 가장자리까지(음수면 안), "level": 평소 수면, "flow"} 또는 {}
static func nearest(p: Vector2) -> Dictionary:
	_load()
	var rows: Variant = _near.get(Vector2i(floori(p.x / BUCKET), floori(p.y / BUCKET)))
	if rows == null:
		return {}
	var best := 1.0e9
	var found := -1
	for k: int in rows as Array:
		var d: float = Vector2(_channel[k * 6], _channel[k * 6 + 1]).distance_to(p) - maxf(_channel[k * 6 + 3] * 0.5, 5.7)
		if d < best:
			best = d
			found = k
	if found < 0:
		return {}
	var other: int = found + 1 if (found + 1) * 6 < _channel.size() and _channel[(found + 1) * 6 + 5] == _channel[found * 6 + 5] else found - 1
	var flow := Vector2(_channel[other * 6] - _channel[found * 6], _channel[other * 6 + 1] - _channel[found * 6 + 1]).normalized() * (1.0 if other > found else -1.0)
	return {"gap": best, "level": _level_at(p, found), "flow": flow}

## 점 사이 선분에 내려 이어 잰 수면. 가장 가까운 점 하나의 값을 쓰면 바위턱에서 물낯이 톱니가 된다
static func _level_at(p: Vector2, k: int) -> float:
	var level: float = _channel[k * 6 + 2]
	var at := Vector2(_channel[k * 6], _channel[k * 6 + 1])
	for other: int in [k - 1, k + 1]:
		if other < 0 or (other + 1) * 6 > _channel.size() or _channel[other * 6 + 5] != _channel[k * 6 + 5]:
			continue
		var along: Vector2 = Vector2(_channel[other * 6], _channel[other * 6 + 1]) - at
		var t: float = (p - at).dot(along) / maxf(along.length_squared(), 0.01)
		if t > 0.0:
			return lerpf(level, _channel[other * 6 + 2], minf(t, 1.0))
	return level

static func _reach(level: float) -> float:
	return 14.0 if level < TIDAL else 1.5

## 석호와 물때 물길 둘레의 만조에 잠기는 칸(바다 칸은 뺀다): 2 m 물 그림이 잠기는 땅을 끝까지 덮는다
static func _find_pools(floor_at: Callable, ocean: PackedByteArray) -> void:
	_load()
	_pools.clear()
	var seeds: Dictionary = {}  # 칸 → 둘레 몇 칸까지
	for id: int in 128 * 128:
		if _lagoon[id] != 0:
			seeds[id] = 1
	for k: int in _channel.size() / 6:
		if _channel[k * 6 + 2] < TIDAL:
			var cell: int = _cell(Vector2(_channel[k * 6], _channel[k * 6 + 1]))
			seeds[cell] = 2
	for id: int in seeds:
		var ring: int = seeds[id]
		for dz: int in range(-ring, ring + 1):
			for dx: int in range(-ring, ring + 1):
				var near: int = clampi(id / 128 + dz, 0, 127) * 128 + clampi(id % 128 + dx, 0, 127)
				if _pools.has(near) or ocean[near] != 0:
					continue
				var from := Vector2(near % 128, near / 128) * 16.0 - Vector2(1024, 1024)
				for k: int in 25:
					if float(floor_at.call(from + Vector2(k % 5, k / 5) * 4.0)) < TIDAL:
						_pools[near] = true
						break

## 그 자리 물낯의 평소 높이. 물이 없는 자리면 NAN. 석호에서는 강 수면이 바다 쪽 높이로 이어진다
static func _still(p: Vector2, near: Dictionary) -> float:
	var channel: bool = not near.is_empty() and float(near["gap"]) <= _reach(near["level"])
	if not _pools.has(_cell(p)):
		return float(near["level"]) if channel else NAN
	if near.is_empty():
		return LOW_S
	var level: float = near["level"]
	return lerpf(level, LOW_S, clampf(float(near["gap"]) / 8.0, 0.0, 1.0)) if level < TIDAL else level

## 그 자리의 새 강물: {"kind", "surface_y", "depth", "flow"} 또는 {} (물길 밖이거나 땅이 더 높다).
## 바닷물이 드는 때·자리는 OCEAN 이라 수련 같은 민물 것이 살지 않는다(world/scatter.gd near_sea)
static func water_at(p: Vector2, tide: float, floor_y: float) -> Dictionary:
	var near: Dictionary = nearest(p)
	var level: float = _still(p, near)
	if is_nan(level):
		return {}
	var salt: bool = level < TIDAL and tide > level
	var y: float = tide if salt else level
	if y <= floor_y:
		return {}
	return {"kind": "OCEAN" if salt else "RIVER", "surface_y": y, "depth": y - floor_y, "flow": near.get("flow", Vector2.ZERO)}

static func _cell(p: Vector2) -> int:
	return clampi(floori((p.y + 1024.0) / 16.0), 0, 127) * 128 + clampi(floori((p.x + 1024.0) / 16.0), 0, 127)

## 새 강만이 물을 정하는 칸(여기서 water_at 이 비면 마른 곳이다)
static func covers(waterways: Dictionary, p: Vector2) -> bool:
	return (waterways.get("shape2_corners", {}) as Dictionary).has(_cell(p))

## 지형 자료를 바꾼다: 16 m 높이, 옛 강·호수 지우기, 새 물길 칸. old 는 지금 섬 그대로 끝까지 만든 물 자료다
static func apply_water(waterways: Dictionary, old: Dictionary) -> void:
	_load()
	waterways["shape"] = 2
	waterways["shape2"] = true
	# 4 m 땅의 '지금 높이'는 옛 값에서 읽는다(render/terrain_mesh.gd ground_base)
	waterways["base"] = {"size": old["size"], "cell_size": old["cell_size"], "heights": old["heights"], "wetland_mask": old.get("wetland_mask")}
	var n: int = int(waterways["size"])
	var heights: PackedFloat32Array = (old["heights"] as PackedFloat32Array).duplicate()
	var surface: PackedFloat32Array = (waterways["river_surface"] as PackedFloat32Array).duplicate()
	var flow: PackedVector2Array = (waterways["flow"] as PackedVector2Array).duplicate()
	var ocean: PackedByteArray = waterways["ocean_mask"]
	var masks: Dictionary = {}
	for key: String in ["river_mask", "tributary_mask", "lake_mask", "wetland_mask", "coast_mask", "intertidal_mask"]:
		var bytes: PackedByteArray = (waterways.get(key, PackedByteArray()) as PackedByteArray).duplicate()
		bytes.resize(n * n)
		masks[key] = bytes
	# 사전에서 꺼낸 Packed 배열을 as 로 바로 고치면 복사본만 바뀐다. 변수에 받아 고치고 다시 넣는다
	var river: PackedByteArray = masks["river_mask"]
	river.fill(0)
	var no_trib := PackedByteArray()
	no_trib.resize(n * n)
	masks["tributary_mask"] = no_trib
	masks["lake_mask"] = no_trib.duplicate()
	var tidal: PackedByteArray = masks["intertidal_mask"]
	var marsh: PackedByteArray = masks["wetland_mask"]
	for id: int in n * n:
		var cx: int = id % n
		var cz: int = id / n
		# 16 m 값은 꼭짓점(16x-1024)의 높이로 읽힌다(TerrainMesh.sample_grid_bilinear). 땅 메시가 base 에 얹는 자리와 같은 곳에서 잰다
		var at := Vector2(cx * 16.0 - 1024.0, cz * 16.0 - 1024.0)
		if touched(at):
			heights[id] = ground(at, heights[id])
		if _lagoon[id] != 0 and ocean[id] == 0:
			tidal[id] = 1
			marsh[id] = 0
	var cells := PackedInt32Array()
	var main := PackedInt32Array()
	for k: int in _channel.size() / 6:
		var id: int = _cell(Vector2(_channel[k * 6], _channel[k * 6 + 1]))
		if _channel[k * 6 + 5] == 0.0 and not main.has(id):
			main.append(id)
		if ocean[id] != 0 or cells.has(id):
			continue
		cells.append(id)
		river[id] = 1
		marsh[id] = 0
		surface[id] = _channel[k * 6 + 2]
		flow[id] = nearest(Vector2(_channel[k * 6], _channel[k * 6 + 1]))["flow"]
	masks["river_mask"] = river
	masks["intertidal_mask"] = tidal
	masks["wetland_mask"] = marsh
	for key: String in masks:
		waterways[key] = masks[key]
	waterways["heights"] = heights
	waterways["river_surface"] = surface
	waterways["flow"] = flow
	waterways["main_river"] = main
	waterways["river_length_m"] = main.size() * 16.0
	waterways["lakes"] = []
	waterways["tributaries"] = []
	waterways["tributary_cell_count"] = 0
	waterways["shape2_river"] = cells

## 땅이 다 정해진 뒤(물 높이는 그려지는 땅으로 잰다): 새 강 칸의 16 m 물 사각형을 없애고,
## 동물(world/water.gd surface_at, Rust)이 읽는 칸 모서리에 새 강의 수면을 적는다
static func finish_water(waterways: Dictionary) -> void:
	_load()
	var n: int = int(waterways["size"])
	var cells: PackedInt32Array = waterways["shape2_river"]
	var river: PackedByteArray = waterways["river_mask"]
	var wet: Dictionary = {}  # 새 물길이 닿는 칸
	for k: int in _channel.size() / 6:
		var p := Vector2(_channel[k * 6], _channel[k * 6 + 1])
		var half: float = maxf(_channel[k * 6 + 3] * 0.5, 2.0)
		for dx: float in [-half, 0.0, half]:
			for dz: float in [-half, 0.0, half]:
				var id: int = _cell(p + Vector2(dx, dz))
				if _lagoon[id] == 0 and (waterways["ocean_mask"] as PackedByteArray)[id] == 0:
					wet[id] = true
	_find_pools(waterways["ground"], waterways["ocean_mask"])
	var tidal_mask: PackedByteArray = waterways["intertidal_mask"]
	var coast: PackedByteArray = waterways["coast_mask"]
	var kept_tidal: PackedByteArray = tidal_mask.duplicate()
	var kept_coast: PackedByteArray = coast.duplicate()
	for id: int in _pools:
		wet[id] = true
		tidal_mask[id] = 0
		coast[id] = 0
	waterways["intertidal_mask"] = tidal_mask
	waterways["coast_mask"] = coast
	for id: int in cells:  # 16 m 물이 새 강 칸에서 둘레로 번지지 않게 잠시 끈다
		river[id] = 0
	waterways["river_mask"] = river
	for key: String in ["body_cache", "low_cache", "corner_cache"]:
		waterways.erase(key)
	for id: int in wet:
		for dz: int in range(-2, 3):
			for dx: int in range(-2, 3):
				var near: int = clampi(id / n + dz, 0, n - 1) * n + clampi(id % n + dx, 0, n - 1)
				Water.cell_body(near, waterways)
	var cache: Dictionary = waterways.get_or_add("body_cache", {})
	for id: int in wet:
		cache[id] = {}
	for id: int in cells:
		river[id] = 1
	waterways["river_mask"] = river
	waterways["intertidal_mask"] = kept_tidal
	waterways["coast_mask"] = kept_coast
	var ground_at: Callable = waterways["ground"]
	var corners: Dictionary = {}
	for id: int in wet:
		var values := PackedFloat32Array()
		for c: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
			var p := Vector2((id % n + c.x) * 16.0 - 1024.0, (id / n + c.y) * 16.0 - 1024.0)
			var near: Dictionary = nearest(p)
			if near.is_empty() and not _pools.has(id):
				near = nearest(Vector2((id % n) * 16.0 - 1016.0, (id / n) * 16.0 - 1016.0))
			var level: float = LOW_S
			if not near.is_empty():
				var still: float = _still(p, near)
				level = float(near["level"]) if is_nan(still) else still
			values.append_array(PackedFloat32Array([level, 1000.0, float(ground_at.call(p)), 5.0 if level < TIDAL else 4.0]))
		corners[id] = values
	waterways["shape2_corners"] = corners
	# 2 m 물 그림이 잇는 물때 칸(바다, 갯가) 모서리는 땅 밑으로 막지 않는다: 막으면 만조에 그 물의 옆면이 선다
	for id: int in wet:
		for c: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
			var at := Vector2i(id % n, id / n) + c
			for off: Vector2i in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(0, 0)]:
				var cell: Vector2i = at + off
				if cell.x < 0 or cell.y < 0 or cell.x >= n or cell.y >= n or wet.has(cell.y * n + cell.x):
					continue
				if not bool(Water.cell_body(cell.y * n + cell.x, waterways).get("tide", false)):
					continue
				var profile: Color = Water.corner_profile(at.x, at.y, waterways)
				profile.g = -Water.NO_LEVEL
				(waterways["corner_cache"] as Dictionary)[Vector3(at.x, at.y, Water.NO_LEVEL)] = profile
				break

## 새 놀이의 시작 자리는 지금 섬과 같다: 그 덤불 칸에 청설모가 없으면 가장 가까운 집에서 한 마리를 옮긴다

const START_HOME := 4156

static func settle(eco: RefCounted) -> int:
	if eco.get_cell_count(START_HOME, "A06") > 0:
		return START_HOME
	var near := -1
	var best := INF
	for id: int in eco.get_land_cells():
		if eco.get_cell_count(id, "A06") > 0:
			var far: float = Vector2(id % 128 - START_HOME % 128, id / 128 - START_HOME / 128).length_squared()
			if far < best:
				near = id
				best = far
	return START_HOME if near >= 0 and eco.transfer(near, START_HOME, "A06", 1) > 0 else -1

static func apply_biomes(biomes: Dictionary) -> void:
	var ids: PackedByteArray = biomes["biome_ids"]
	var fresh: PackedByteArray = _unpack(Data.BIOMES, 128 * 128)
	for id: int in 128 * 128:
		if ids[id] != 255 and fresh[id] != 255:
			ids[id] = fresh[id]
	biomes["biome_ids"] = ids

## 새 다리: 지나다닐 수 있는 칸으로 적고, 다리 칸 목록을 바꾼다
static func apply_bridges(landmarks: Dictionary) -> void:
	var passable: PackedByteArray = landmarks["passable"]
	var found: Array[Vector2i] = []
	for cell: Vector2i in landmarks.get("bridges", []):  # 옛 방식이 새 강 위에 열어 둔 다리 칸: 거기에는 다리를 짓지 않는다
		passable[cell.y * 128 + cell.x] = 0
	for row: Array in Data.BRIDGES:
		var across := Vector2(row[2], row[3])
		for t: int in range(-4, 5):
			var p: Vector2 = Vector2(row[0], row[1]) + Vector2(-across.y, across.x) * float(t) * float(row[4]) / 8.0
			var id: int = _cell(p)
			passable[id] = 1
			var cell := Vector2i(id % 128, id / 128)
			if not found.has(cell):
				found.append(cell)
	landmarks["passable"] = passable
	landmarks["bridges"] = found

## 물길을 따라 2 m 로 나눈 물 메시(64 m 조각). 모서리마다 가장 가까운 물길의 수면을 쓰므로 굽이가 겹치지 않는다.
## CUSTOM0 = (평소 수면, 막는 높이, 땅, 표지): water.gdshader 의 vertex() 가 물때를 올린다
static func build_water(parent: Node3D, material: Material, floor_at: Callable, ocean: PackedByteArray, waterways: Dictionary = {}) -> Node3D:
	_load()
	_find_pools(floor_at, ocean)
	var inside: Dictionary = {}  # 물이 덮을 수 있는 2 m 칸
	for k: int in _channel.size() / 6:
		var p := Vector2(_channel[k * 6], _channel[k * 6 + 1])
		var r: int = ceili((maxf(_channel[k * 6 + 3] * 0.5, 5.7) + _reach(_channel[k * 6 + 2]) + 2.0) / 2.0)
		var at := Vector2i(floori(p.x / 2.0), floori(p.y / 2.0))
		for dz: int in range(-r, r + 1):
			for dx: int in range(-r, r + 1):
				var square: Vector2i = at + Vector2i(dx, dz)
				if inside.has(square):
					continue
				var mid := Vector2(square) * 2.0 + Vector2(1, 1)
				var near: Dictionary = nearest(mid)
				if not near.is_empty() and float(near["gap"]) <= _reach(near["level"]) and ocean[_cell(mid)] == 0:
					inside[square] = true
	for id: int in _pools:
		var from := Vector2i((id % 128) * 8 - 512, (id / 128) * 8 - 512)
		for k: int in 64:
			inside[from + Vector2i(k % 8, k / 8)] = true
	var tiles: Dictionary = {}
	for square: Vector2i in inside:
		tiles.get_or_add(Vector2i(square.x >> 5, square.y >> 5), []).append(square)
	var root := Node3D.new()
	root.name = "Water_shape2"
	parent.add_child(root)
	for tile: Vector2i in tiles:
		var index: Dictionary = {}
		var verts := PackedVector3Array()
		var normals := PackedVector3Array()
		var uvs := PackedVector2Array()
		var uv2s := PackedVector2Array()
		var colors := PackedColorArray()
		var custom := PackedFloat32Array()
		var ids := PackedInt32Array()
		var corner := func(at: Vector2i) -> int:
			if index.has(at):
				return index[at]
			var p := Vector2(at) * 2.0
			var near: Dictionary = nearest(p)
			var level: float = _still(p, near)
			if is_nan(level):
				level = float(near.get("level", LOW_S))
			var floor_y: float = floor_at.call(p)
			var flow: Vector2 = near.get("flow", Vector2.ZERO)
			# 그림의 가장자리(곁 칸이 바다도 아닌데 비어 있다)는 땅 밑으로 넣는다: 물의 옆면이 서지 않는다
			var cap := 1000.0
			for off: Vector2i in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(0, 0)]:
				var side: Vector2i = at + off
				var cell: int = _cell(Vector2(side) * 2.0 + Vector2(1, 1))
				# 곁에 16 m 물때 물이 있으면 그 물과 같은 높이로 잇는다
				var joined: bool = ocean[cell] != 0
				if not joined and level < TIDAL and not waterways.is_empty() and not _pools.has(cell) and not (waterways.get("shape2_corners", {}) as Dictionary).has(cell):
					joined = bool(Water.cell_body(cell, waterways).get("tide", false))
				if not inside.has(side) and not joined:
					cap = floor_y - 0.05
			index[at] = verts.size()
			verts.append(Vector3(p.x, level, p.y))
			normals.append(Vector3.UP)
			uvs.append(flow)
			uv2s.append(Vector2(maxf(level - floor_y, 0.0), 1.0))
			colors.append(Color(flow.x, flow.y, maxf(level - floor_y, 0.0), 1.0))
			custom.append_array(PackedFloat32Array([level, cap, floor_y, 5.0 if level < TIDAL else 4.0]))
			return index[at]
		for square: Vector2i in tiles[tile]:
			var p := Vector2(square) * 2.0
			var top: float = maxf(float(_still(p + Vector2(1, 1), nearest(p + Vector2(1, 1)))), TIDAL)
			var dry := true
			for off: Vector2 in [Vector2(0, 0), Vector2(2, 0), Vector2(0, 2), Vector2(2, 2)]:
				dry = dry and float(floor_at.call(p + off)) >= top + 0.2  # 칸 안의 비탈만큼 여유
			if dry:
				continue
			var a: int = corner.call(square)
			var b: int = corner.call(square + Vector2i(1, 0))
			var c: int = corner.call(square + Vector2i(1, 1))
			var d: int = corner.call(square + Vector2i(0, 1))
			ids.append_array(PackedInt32Array([a, b, c, a, c, d]))
		if ids.is_empty():
			continue
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_TEX_UV2] = uv2s
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_CUSTOM0] = custom
		arrays[Mesh.ARRAY_INDEX] = ids
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
		mesh.custom_aabb = mesh.get_aabb().grow(2.0)
		var inst := MeshInstance3D.new()
		inst.mesh = mesh
		inst.material_override = material
		inst.layers = 1 << 19
		root.add_child(inst)
	return root

## 저장 뒤에 땅이 높아진 자리(t59 염습지 둘레의 숲)에서는 땅 위로 올린다. 다리, 마루처럼 땅보다 높은 저장 자리는 그대로
static func above_ground(world: Variant, pos: Vector3) -> Vector3:
	if world != null and world.has_method("height_at"):
		var ground: float = float(world.height_at(Vector2(pos.x, pos.z)))
		if is_finite(ground) and pos.y < ground - 0.05:
			pos.y = ground + 0.3
	return pos
