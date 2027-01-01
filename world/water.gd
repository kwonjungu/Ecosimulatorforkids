# file: world/water.gd
extends RefCounted

const TIDE_PERIOD_MIN := 720.0
const TIDE_AMPLITUDE_M := 0.85

## 화면 쪽은 하루 안의 분(0~1439)을 넘긴다. 달 위상을 시뮬레이션과 맞추려고 오늘이 시작한 분을 더한다(main이 적는다)
static var day_start: int = 0

static func tide_height(minute: int) -> float:
	var amplitude: float = TIDE_AMPLITUDE_M - 0.02 * pow(sin(PI * lunar_phase(float(minute + day_start if minute < 1440 else minute))), 2.0)
	return amplitude * sin(TAU * float(posmod(minute, 720)) / TIDE_PERIOD_MIN)

static func water_at_cell(cell_id: int, minute: int, weather: Dictionary, waterways: Dictionary) -> Dictionary:
	if not waterways.has("size") or not waterways.has("heights") or not waterways.has("ocean_mask") or not waterways.has("coast_mask") or not waterways.has("lake_mask") or not waterways.has("river_mask") or not waterways.has("wetland_mask") or not waterways.has("river_surface") or not waterways.has("flow"):
		return {"kind": "DRY", "surface_y": 0.0, "depth": 0.0, "flow": Vector2.ZERO}
	var n: int = int(waterways["size"])
	if cell_id < 0 or cell_id >= n * n:
		return {"kind": "DRY", "surface_y": 0.0, "depth": 0.0, "flow": Vector2.ZERO}
	var heights: PackedFloat32Array = waterways["heights"]
	var ocean_mask: PackedByteArray = waterways["ocean_mask"]
	var coast_mask: PackedByteArray = waterways["coast_mask"]
	var lake_mask: PackedByteArray = waterways["lake_mask"]
	var river_mask: PackedByteArray = waterways["river_mask"]
	var wetland_mask: PackedByteArray = waterways["wetland_mask"]
	var river_surface: PackedFloat32Array = waterways["river_surface"]
	var flow_arr: PackedVector2Array = waterways["flow"]
	if cell_id >= heights.size() or cell_id >= ocean_mask.size() or cell_id >= coast_mask.size() or cell_id >= lake_mask.size() or cell_id >= river_mask.size() or cell_id >= wetland_mask.size() or cell_id >= river_surface.size() or cell_id >= flow_arr.size():
		return {"kind": "DRY", "surface_y": 0.0, "depth": 0.0, "flow": Vector2.ZERO}
	if (waterways.get("shape2_corners", {}) as Dictionary).has(cell_id):  # 섬 모양 2의 새 강 칸: Rust 의 at_cell 과 같은 값
		var mid: float = surface_at((Vector2(cell_id % n, cell_id / n) + Vector2(0.5, 0.5) - Vector2(n, n) * 0.5) * float(waterways.get("cell_size", 16.0)), minute, weather, waterways)["y"]
		var bed: float = heights[cell_id]
		var ground: Variant = waterways.get("ground")  # 칸 가운데의 땅(Rust 의 cell_floors 와 같다). heights 는 꼭짓점 값이라 둔덕일 수 있다
		if ground is Callable and (ground as Callable).is_valid():
			bed = float((ground as Callable).call((Vector2(cell_id % n, cell_id / n) + Vector2(0.5, 0.5) - Vector2(n, n) * 0.5) * float(waterways.get("cell_size", 16.0))))
		if mid <= bed:
			return {"kind": "DRY", "surface_y": bed, "depth": 0.0, "flow": Vector2.ZERO}
		var kind: String = "LAKE" if lake_mask[cell_id] == 1 else "RIVER" if river_mask[cell_id] == 1 else "WETLAND" if wetland_mask[cell_id] == 1 else "OCEAN"
		return {"kind": kind, "surface_y": mid, "depth": mid - bed, "flow": flow_arr[cell_id] if kind == "RIVER" else Vector2.ZERO}
	var h: float = heights[cell_id]
	var tide_y: float = tide_height(minute)
	var rain: float = maxf(0.0, float(weather.get("rain_mm_h", 0.0)))
	if not is_finite(rain):
		rain = 0.0
	if ocean_mask[cell_id] == 1:
		if tide_y > h:
			return {"kind": "OCEAN", "surface_y": tide_y, "depth": tide_y - h, "flow": Vector2.ZERO}
		return {"kind": "DRY", "surface_y": h, "depth": 0.0, "flow": Vector2.ZERO}
	if lake_mask[cell_id] == 1:
		var surf: float = river_surface[cell_id]
		if surf > h:
			return {"kind": "LAKE", "surface_y": surf, "depth": surf - h, "flow": Vector2.ZERO}
		return {"kind": "DRY", "surface_y": h, "depth": 0.0, "flow": Vector2.ZERO}
	if river_mask[cell_id] == 1:
		var surf: float = river_surface[cell_id]
		if surf > h:
			return {"kind": "RIVER", "surface_y": surf, "depth": surf - h, "flow": flow_arr[cell_id]}
		return {"kind": "DRY", "surface_y": h, "depth": 0.0, "flow": Vector2.ZERO}
	if coast_mask[cell_id] == 1 and tide_y > h:
		return {"kind": "OCEAN", "surface_y": tide_y, "depth": tide_y - h, "flow": Vector2.ZERO}
	if wetland_mask[cell_id] == 1:
		var rain_boost: float = clampf(rain * 0.015, 0.0, 0.35)
		var wet_surf: float = 0.25 + rain_boost
		if wet_surf > h:
			return {"kind": "WETLAND", "surface_y": wet_surf, "depth": wet_surf - h, "flow": Vector2.ZERO}
		return {"kind": "DRY", "surface_y": h, "depth": 0.0, "flow": Vector2.ZERO}
	if waterways.has("intertidal_mask") and waterways["intertidal_mask"] is PackedByteArray:
		var intertidal_mask_arr: PackedByteArray = waterways["intertidal_mask"]
		if cell_id < intertidal_mask_arr.size() and intertidal_mask_arr[cell_id] == 1 and tide_y > h:
			return {"kind": "OCEAN", "surface_y": tide_y, "depth": tide_y - h, "flow": Vector2.ZERO}
	return {"kind": "DRY", "surface_y": h, "depth": 0.0, "flow": Vector2.ZERO}

static func water_at(world_xz: Vector2, minute: int, weather: Dictionary, waterways: Dictionary, old: bool = false) -> Dictionary:
	var cell_size: float = float(waterways.get("cell_size", 16.0))
	var n: int = int(waterways.get("size", 128))
	var half: float = float(n) * cell_size * 0.5
	var gx: int = floori((world_xz.x + half) / cell_size)
	var gy: int = floori((world_xz.y + half) / cell_size)
	if gx < 0 or gy < 0 or gx >= n or gy >= n:
		var tide_y: float = tide_height(minute)
		return {"kind": "OCEAN", "surface_y": tide_y, "depth": maxf(0.0, tide_y + 26.0), "flow": Vector2.ZERO}
	if unified and not old and waterways.has("size") and waterways.has("heights"):
		return _water_at_drawn(world_xz, gy * n + gx, minute, weather, waterways)
	return water_at_cell(gy * n + gx, minute, weather, waterways)

## 새 물: 그려지는 물낯에서 그 자리의 땅을 뺀 것이 깊이다. 그림, 걷기, 동물, 배치가 모두 이것을 읽는다
static func _water_at_drawn(xz: Vector2, cell_id: int, minute: int, weather: Dictionary, waterways: Dictionary) -> Dictionary:
	var ground: Variant = waterways.get("ground")
	var floor_y: float = float((ground as Callable).call(xz)) if ground is Callable and (ground as Callable).is_valid() else float((waterways["heights"] as PackedFloat32Array)[cell_id])
	var drawn: Dictionary = surface_at(xz, minute, weather, waterways)
	if drawn.is_empty() or float(drawn["y"]) <= floor_y:
		return {"kind": "DRY", "surface_y": floor_y, "depth": 0.0, "flow": Vector2.ZERO}
	var flow: Vector2 = Vector2.ZERO
	var flows: Variant = waterways.get("flow")
	if flows is PackedVector2Array and cell_id < (flows as PackedVector2Array).size() and drawn["kind"] == "RIVER":
		flow = (flows as PackedVector2Array)[cell_id]
	return {"kind": drawn["kind"], "surface_y": float(drawn["y"]), "depth": float(drawn["y"]) - floor_y, "flow": flow}

## Rust 동물에게 넘기는 칸마다 모서리 넷의 물높이 값 (칸 n*n 개 x 모서리 4 x rgba). a 가 0 이면 물 몸이 없다
static func corner_field(waterways: Dictionary) -> PackedFloat32Array:
	var n: int = int(waterways.get("size", 128))
	var out := PackedFloat32Array()
	out.resize(n * n * 16)
	for id: int in n * n:
		var body: Dictionary = cell_body(id, waterways)
		if body.is_empty():
			continue
		var gx: int = id % n
		var gz: int = id / n
		var k: int = id * 16
		for c: Array in [[gx, gz], [gx + 1, gz], [gx + 1, gz + 1], [gx, gz + 1]]:
			var p: Color = corner_profile(c[0], c[1], waterways, body)
			out[k] = p.r
			out[k + 1] = p.g
			out[k + 2] = p.b
			out[k + 3] = p.a
			k += 4
	var fresh: Dictionary = waterways.get("shape2_corners", {})  # 섬 모양 2의 새 강(world/shape2.gd)
	for id: int in fresh:
		for i: int in 16:
			out[id * 16 + i] = fresh[id][i]
	return out

static func _corner_cell_ids(cx: int, cz: int, n: int) -> PackedInt32Array:
	var ids: PackedInt32Array = PackedInt32Array()
	for dx in [-1, 0]:
		for dy in [-1, 0]:
			var gx: int = cx + dx
			var gy: int = cz + dy
			if gx >= 0 and gy >= 0 and gx < n and gy < n:
				ids.append(gy * n + gx)
	return ids

static func corner_ground(cx: int, cz: int, waterways: Dictionary) -> float:
	if not waterways.has("size") or not waterways.has("heights"):
		return 0.0
	var n: int = int(waterways["size"])
	var heights: PackedFloat32Array = waterways["heights"]
	if n < 1 or heights.is_empty():
		return 0.0
	var gx: int = clampi(cx, 0, n - 1)
	var gz: int = clampi(cz, 0, n - 1)
	var index: int = gz * n + gx
	if index >= heights.size():
		return 0.0
	return heights[index]

static func corner_level(cx: int, cz: int, fallback: float, minute: int, weather: Dictionary, waterways: Dictionary) -> float:
	if not waterways.has("size"):
		return fallback
	var n: int = int(waterways["size"])
	var ids: PackedInt32Array = _corner_cell_ids(cx, cz, n)
	var still_sum: float = 0.0
	var still_count: int = 0
	var flow_sum: float = 0.0
	var flow_count: int = 0
	for id in ids:
		var w: Dictionary = water_at_cell(id, minute, weather, waterways)
		var kind: String = String(w.get("kind", "DRY"))
		if kind == "OCEAN" or kind == "LAKE":
			still_sum += float(w.get("surface_y", 0.0))
			still_count += 1
		elif kind == "RIVER" or kind == "WETLAND":
			flow_sum += float(w.get("surface_y", 0.0))
			flow_count += 1
	if still_count > 0:
		return still_sum / float(still_count)
	if flow_count > 0:
		return flow_sum / float(flow_count)
	return fallback

static func shore_water(cell_id: int, minute: int, weather: Dictionary, waterways: Dictionary) -> Dictionary:
	if not waterways.has("size") or not waterways.has("heights"):
		return {}
	var n: int = int(waterways["size"])
	if cell_id < 0 or cell_id >= n * n:
		return {}
	var center: Dictionary = water_at_cell(cell_id, minute, weather, waterways)
	if String(center.get("kind", "DRY")) != "DRY":
		return {}
	var heights: PackedFloat32Array = waterways["heights"]
	if cell_id >= heights.size():
		return {}
	var h: float = heights[cell_id]
	var gx: int = cell_id % n
	var gy: int = cell_id / n
	var corners: Array = [[gx, gy], [gx + 1, gy], [gx, gy + 1], [gx + 1, gy + 1]]
	var best_kind: String = ""
	var best_level: float = 0.0
	var found: bool = false
	for dx in [-1, 0, 1]:
		for dy in [-1, 0, 1]:
			if dx == 0 and dy == 0:
				continue
			var nx: int = gx + dx
			var ny: int = gy + dy
			if nx < 0 or ny < 0 or nx >= n or ny >= n:
				continue
			var w: Dictionary = water_at_cell(ny * n + nx, minute, weather, waterways)
			var kind: String = String(w.get("kind", "DRY"))
			if kind != "OCEAN" and kind != "LAKE" and kind != "RIVER" and kind != "WETLAND":
				continue
			var level: float = float(w.get("surface_y", 0.0))
			if h < level:
				continue
			for c in corners:
				var cg: float = corner_ground(int(c[0]), int(c[1]), waterways)
				if cg < level and (not found or level < best_level):
					found = true
					best_kind = kind
					best_level = level
	if found:
		return {"kind": best_kind, "surface_y": best_level}
	return {}

static func nearest_still_level(xz: Vector2, minute: int, weather: Dictionary, waterways: Dictionary, radius_m: float = 120.0) -> float:
	if not waterways.has("size"):
		return NAN
	var n: int = int(waterways["size"])
	var cell_size: float = float(waterways.get("cell_size", 16.0))
	if cell_size <= 0.0 or not is_finite(cell_size):
		return NAN
	# 새 물: 반사 평면은 그려지는 물낯에 둔다. 칸 값(호수 0.58)과 그려진 값(0.0)이 어긋나면 물그림자가 1 m 넘게 밀린다
	if unified and waterways.has("heights"):
		var here: Dictionary = surface_at(xz, minute, weather, waterways)
		var floor_at: Variant = waterways.get("ground")
		if not here.is_empty() and (not (floor_at is Callable) or not (floor_at as Callable).is_valid() or float(here["y"]) > float((floor_at as Callable).call(xz))):
			return float(here["y"])
	var half: float = float(n) * cell_size * 0.5
	var gx0: int = floori((xz.x + half) / cell_size)
	var gy0: int = floori((xz.y + half) / cell_size)
	var reach: int = int(ceil(radius_m / cell_size))
	var best_dist: float = INF
	var best_level: float = NAN
	for dy in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			var gx: int = gx0 + dx
			var gy: int = gy0 + dy
			if gx < 0 or gy < 0 or gx >= n or gy >= n:
				continue
			var center_xz: Vector2 = Vector2((float(gx) + 0.5) * cell_size - half, (float(gy) + 0.5) * cell_size - half)
			var dist: float = xz.distance_to(center_xz)
			if dist > radius_m or dist >= best_dist:
				continue
			var w: Dictionary = water_at_cell(gy * n + gx, minute, weather, waterways)
			var kind: String = String(w.get("kind", "DRY"))
			if kind == "LAKE" or kind == "WETLAND":
				var drawn: Dictionary = surface_at(center_xz, minute, weather, waterways) if unified and waterways.has("heights") else {}
				best_dist = dist
				best_level = float(drawn["y"]) if not drawn.is_empty() else float(w.get("surface_y", 0.0))
	if is_inf(best_dist):
		return NAN
	return best_level

## 그려지는 물, 걷기, 카메라가 함께 읽는 물 높이. water_at_cell 은 16m 칸 가운데 높이 하나로 정하고 시뮬레이션이 쓴다.
## 화면의 땅은 4m 격자라서, 칸 안의 가장 낮은 땅(waterways["ground"] 로 잰다)이 옆 물보다 낮으면 그 칸에도 물이 든다.
static func low_ground(cell_id: int, waterways: Dictionary) -> float:
	var heights: PackedFloat32Array = waterways["heights"]
	var ground: Variant = waterways.get("ground")
	if not (ground is Callable) or not (ground as Callable).is_valid():
		var cn: int = int(waterways["size"])
		var least: float = heights[cell_id]
		for i: int in 4:
			least = minf(least, corner_ground(cell_id % cn + (i & 1), cell_id / cn + (i >> 1), waterways))
		return least
	var cache: Dictionary = waterways.get_or_add("low_cache", {})
	if not cache.has(cell_id):
		var n: int = int(waterways["size"])
		var cs: float = float(waterways.get("cell_size", 16.0))
		var from := Vector2(float(cell_id % n), float(cell_id / n)) * cs - Vector2.ONE * (float(n) * cs * 0.5)
		var low: float = INF
		for i: int in 5:
			for j: int in 5:
				low = minf(low, float((ground as Callable).call(from + Vector2(i, j) * (cs * 0.25))))
		cache[cell_id] = low
	return cache[cell_id]

## 새 물높이 한 벌(그림, 걷기, 헤엄, 동물, 수련)을 함께 켜는 설정. 꺼져 있으면 예전 그대로다
static var unified := true
const NO_LEVEL := -1000.0
const TIDE_MAX := 0.86
const WET_MAX := 0.6

static func wet_level(weather: Dictionary) -> float:
	var rain: float = float(weather.get("rain_mm_h", 0.0))
	return 0.25 + clampf(maxf(0.0, rain) * 0.015, 0.0, 0.35) if is_finite(rain) else 0.25

## 칸 자체의 물 몸. 물때와 비에 따라 바뀌지 않는다: {"kind", "fixed", "tide", "wet", "top"} 또는 {}
static func _own_body(cell_id: int, waterways: Dictionary) -> Dictionary:
	var n: int = int(waterways["size"])
	if cell_id < 0 or cell_id >= n * n or cell_id >= (waterways["heights"] as PackedFloat32Array).size():
		return {}
	var body := {"kind": "", "fixed": NO_LEVEL, "tide": false, "wet": false, "top": NO_LEVEL}
	var mask := func(key: String) -> bool:
		var bytes: PackedByteArray = waterways.get(key, PackedByteArray())
		return cell_id < bytes.size() and bytes[cell_id] == 1
	if mask.call("ocean_mask"):
		body.merge({"kind": "OCEAN", "tide": true, "top": TIDE_MAX}, true)
		return body
	for pair: Array in [["lake_mask", "LAKE"], ["river_mask", "RIVER"]]:
		if mask.call(pair[0]):
			var surf: float = (waterways["river_surface"] as PackedFloat32Array)[cell_id]
			if surf <= low_ground(cell_id, waterways):
				return {}
			body.merge({"kind": pair[1], "fixed": surf, "top": surf}, true)
			return body
	var low: float = low_ground(cell_id, waterways)
	if (mask.call("coast_mask") or mask.call("intertidal_mask")) and low < TIDE_MAX:
		body.merge({"kind": "OCEAN", "tide": true, "top": TIDE_MAX}, true)
	if mask.call("wetland_mask") and low < WET_MAX:
		body["wet"] = true
		body["coast"] = mask.call("coast_mask")
		body["marsh"] = true
		if body["kind"] == "":
			body.merge({"kind": "WETLAND", "top": WET_MAX}, true)
	return body if body["kind"] != "" else {}

## 이 칸까지 닿는 물 몸. 칸 안의 가장 낮은 땅이 옆 물보다 낮으면 함께 젖는다(바다와 호수는 두 칸까지)
static func cell_body(cell_id: int, waterways: Dictionary) -> Dictionary:
	if not waterways.has("size") or not waterways.has("heights"):
		return {}
	var cache: Dictionary = waterways.get_or_add("body_cache", {})
	if cache.has(cell_id):
		return cache[cell_id]
	var n: int = int(waterways["size"])
	var found: Dictionary = _own_body(cell_id, waterways)
	if found.is_empty() and cell_id >= 0 and cell_id < n * n:
		for ring: int in [1, 2]:
			for dy: int in range(-ring, ring + 1):
				for dx: int in range(-ring, ring + 1):
					var x: int = cell_id % n + dx
					var y: int = cell_id / n + dy
					if maxi(absi(dx), absi(dy)) != ring or x < 0 or y < 0 or x >= n or y >= n:
						continue
					var near: Dictionary = _own_body(y * n + x, waterways)
					if near.is_empty() or (ring == 2 and near["kind"] != "OCEAN" and near["kind"] != "LAKE"):
						continue
					if float(near["top"]) <= low_ground(cell_id, waterways) + 0.02:
						continue
					if found.is_empty():
						found = near.duplicate()
					else:
						found["tide"] = found["tide"] or near["tide"]
						found["wet"] = found["wet"] or near["wet"]
						if near["fixed"] > NO_LEVEL and (found["fixed"] <= NO_LEVEL or near["fixed"] < found["fixed"]):
							found["fixed"] = near["fixed"]
			if not found.is_empty():
				found["borrowed"] = true
				break
	cache[cell_id] = found
	return found

## 칸 모서리의 물 높이를 정하는 값 (x 고인 높이, y 땅이 막는 높이, z 땅, w 표지 4+물때1+습지2). 이웃과 함께 써서 어긋나지 않는다.
## 마른 칸에 닿은 모서리는 땅 밑으로 막아 벽이 서지 않는다. 셰이더의 vertex()가 같은 식을 쓴다
static func corner_profile(cx: int, cz: int, waterways: Dictionary, own: Dictionary = {}) -> Color:
	var cache: Dictionary = waterways.get_or_add("corner_cache", {})
	var lake: float = float(own.get("fixed", NO_LEVEL)) if own.get("kind", "") == "LAKE" else NO_LEVEL
	var river: bool = own.get("kind", "") == "RIVER"
	var key := Vector3(cx, cz, -2000.0 if river else lake)
	if cache.has(key):
		return cache[key]
	var n: int = int(waterways.get("size", 128))
	var fixed: float = 0.0
	var fixed_count: int = 0
	var flags: int = 4
	var dry: bool = false
	var bodies: Array[Dictionary] = []
	var any_own: bool = false
	for id: int in _corner_cell_ids(cx, cz, n):
		var body: Dictionary = cell_body(id, waterways)
		if body.is_empty():
			dry = true
			continue
		bodies.append(body)
		any_own = any_own or not body.has("borrowed")
	# 제 물이 있는 칸이 닿으면 그것만 따른다. 빌려 온 물의 표지까지 섞으면 높은 강이 바다 높이로 내려가 사라진다
	for body: Dictionary in bodies:
		if any_own and body.has("borrowed"):
			continue
		if body["fixed"] > NO_LEVEL:
			fixed += float(body["fixed"])
			fixed_count += 1
		if body["tide"]:
			flags |= 1
		if body["wet"]:
			flags |= 2
	var cs: float = float(waterways.get("cell_size", 16.0))
	var at := Vector2(float(cx), float(cz)) * cs - Vector2.ONE * (float(n) * cs * 0.5)
	var ground: Variant = waterways.get("ground")
	var floor_y: float = float((ground as Callable).call(at)) if ground is Callable and (ground as Callable).is_valid() else corner_ground(cx, cz, waterways)
	# 바다나 습지와 만나는 모서리는 물때와 습지 수위를 따른다. 강물은 그 칸 안에서 비탈져 내려온다
	var still: float = fixed / float(fixed_count) if fixed_count > 0 and (flags & 3) == 0 else NO_LEVEL
	# 호수는 높이가 크게 다른 물(반 미터 이상)과 닿을 때만 제 높이를 지킨다. 물때와 습지 물의 평소 높이는 0.25 m로 친다
	var other: float = still if still > NO_LEVEL else (0.25 if (flags & 3) != 0 else NO_LEVEL)
	# 강 칸: 옆이 습지나 바다여도 강물이 0.3 m 넘게 높으면 강물끼리만 평균한다. 따라가면 다리 밑 강이 6 cm 가 됐다
	if river and (flags & 3) != 0:
		var sum: float = 0.0
		var count: int = 0
		for body: Dictionary in bodies:
			if body["kind"] == "RIVER" and body["fixed"] > NO_LEVEL and not body.has("borrowed"):
				sum += float(body["fixed"])
				count += 1
		if count > 0 and sum / float(count) - 0.25 >= 0.3:
			still = sum / float(count)
			other = still
			flags = 4
	var out := Color(lake if lake > NO_LEVEL and (other <= NO_LEVEL or absf(other - lake) >= 0.5) else still, floor_y - 0.05 if dry and (fixed_count > 0 or (flags & 3) != 0) else -NO_LEVEL, floor_y, float(flags))
	cache[key] = out
	return out

static func profile_level(profile: Color, tide_y: float, wet_y: float) -> float:
	var flags: int = int(profile.a)
	var level: float = profile.r
	if flags & 1:
		level = maxf(level, tide_y)
	if flags & 2:
		level = maxf(level, wet_y)
	return minf(level, profile.g)

static func corner_surface(cx: int, cz: int, minute: int, weather: Dictionary, waterways: Dictionary, own: Dictionary = {}) -> float:
	return profile_level(corner_profile(cx, cz, waterways, own), tide_height(minute), wet_level(weather))

## 그 자리에 그려지는 물낯(그려지는 사각형의 두 삼각형과 같다): {"kind", "y"} 또는 {}
static func surface_at(xz: Vector2, minute: int, weather: Dictionary, waterways: Dictionary) -> Dictionary:
	var cs: float = float(waterways.get("cell_size", 16.0))
	var n: int = int(waterways.get("size", 128))
	var g: Vector2 = (xz + Vector2.ONE * (float(n) * cs * 0.5)) / cs
	var gx: int = floori(g.x)
	var gz: int = floori(g.y)
	if gx < 0 or gz < 0 or gx >= n or gz >= n:
		return {}
	var fresh: Dictionary = waterways.get("shape2_corners", {})  # 섬 모양 2의 새 강 칸: Rust 와 같은 식
	if fresh.has(gz * n + gx):
		var v: PackedFloat32Array = fresh[gz * n + gx]
		var at: Vector2 = g - Vector2(gx, gz)
		var level := func(i: int) -> float:
			return profile_level(Color(v[i * 4], v[i * 4 + 1], v[i * 4 + 2], v[i * 4 + 3]), tide_height(minute), wet_level(weather))
		var first: float = level.call(0)
		var far: float = level.call(2)
		var side: float = level.call(1) if at.x >= at.y else level.call(3)
		var at_y: float = first + (side - first) * at.x + (far - side) * at.y if at.x >= at.y else first + (far - side) * at.x + (side - first) * at.y
		var salt: bool = (int(v[3]) & 1) == 1 and tide_height(minute) > (v[0] + v[8]) * 0.5  # Shape2.water_at 과 같은 뜻
		return {"kind": "OCEAN" if salt else "RIVER", "y": at_y}
	var body: Dictionary = cell_body(gz * n + gx, waterways)
	if body.is_empty():
		return {}
	var f: Vector2 = g - Vector2(gx, gz)
	var a: float = corner_surface(gx, gz, minute, weather, waterways, body)
	var c: float = corner_surface(gx + 1, gz + 1, minute, weather, waterways, body)
	var y: float
	if f.x >= f.y:
		var b: float = corner_surface(gx + 1, gz, minute, weather, waterways, body)
		y = a + (b - a) * f.x + (c - b) * f.y
	else:
		var d: float = corner_surface(gx, gz + 1, minute, weather, waterways, body)
		y = a + (c - d) * f.x + (d - a) * f.y
	# 갯가 습지 칸은 물 몸이 바다라도, 옛 물처럼 바닷물이 습지 수위를 넘어 덮는 해안 칸만 바다로 읽는다
	var kind: String = body["kind"]
	if kind == "OCEAN" and body.has("marsh") and (not body["coast"] or tide_height(minute) <= wet_level(weather)):
		kind = "WETLAND"
	return {"kind": kind, "y": y}

static func submerged_ceiling(cell_id: int, waterways: Dictionary) -> float:
	if not waterways.has("size"):
		return NAN
	var n: int = int(waterways["size"])
	if cell_id < 0 or cell_id >= n * n:
		return NAN
	if waterways.has("ocean_mask") and cell_id < (waterways["ocean_mask"] as PackedByteArray).size() and (waterways["ocean_mask"] as PackedByteArray)[cell_id] == 1:
		return -0.95
	if waterways.has("coast_mask") and cell_id < (waterways["coast_mask"] as PackedByteArray).size() and (waterways["coast_mask"] as PackedByteArray)[cell_id] == 1:
		return -0.95
	if waterways.has("river_surface") and cell_id < (waterways["river_surface"] as PackedFloat32Array).size():
		if waterways.has("lake_mask") and cell_id < (waterways["lake_mask"] as PackedByteArray).size() and (waterways["lake_mask"] as PackedByteArray)[cell_id] == 1:
			return float((waterways["river_surface"] as PackedFloat32Array)[cell_id]) - 0.2
		if waterways.has("river_mask") and cell_id < (waterways["river_mask"] as PackedByteArray).size() and (waterways["river_mask"] as PackedByteArray)[cell_id] == 1:
			return float((waterways["river_surface"] as PackedFloat32Array)[cell_id]) - 0.2
	if waterways.has("wetland_mask") and cell_id < (waterways["wetland_mask"] as PackedByteArray).size() and (waterways["wetland_mask"] as PackedByteArray)[cell_id] == 1:
		return 0.05
	if waterways.has("heights") and cell_id < (waterways["heights"] as PackedFloat32Array).size():
		return float((waterways["heights"] as PackedFloat32Array)[cell_id])
	return NAN

static func hover_points(center: Vector2, count: int, minute: int, waterways: Dictionary) -> PackedVector3Array:
	var result: PackedVector3Array = PackedVector3Array()
	if count <= 0:
		return result
	for i in range(count):
		var frac: float = float((i * 7919) % 100) / 100.0
		var radius: float = 2.0 + 12.0 * frac
		var angle: float = TAU * float(i) / float(count) + 0.37 * float(i % 3)
		var offset: Vector2 = Vector2(cos(angle), sin(angle)) * radius
		var xz: Vector2 = center + offset
		var w: Dictionary = water_at(xz, minute, {}, waterways)
		var base: float = float(w.get("surface_y", 0.0))
		var lift: float = 0.3 + 0.8 * float((i * 37) % 10) / 9.0
		result.append(Vector3(xz.x, base + lift, xz.y))
	return result

static func lunar_phase(minute: float) -> float:
	if not is_finite(minute):
		return 0.0
	return fposmod(minute, 42480.0) / 42480.0
