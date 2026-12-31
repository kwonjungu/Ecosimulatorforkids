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

static func water_at(world_xz: Vector2, minute: int, weather: Dictionary, waterways: Dictionary) -> Dictionary:
	var cell_size: float = float(waterways.get("cell_size", 16.0))
	var n: int = int(waterways.get("size", 128))
	var half: float = float(n) * cell_size * 0.5
	var gx: int = floori((world_xz.x + half) / cell_size)
	var gy: int = floori((world_xz.y + half) / cell_size)
	if gx < 0 or gy < 0 or gx >= n or gy >= n:
		var tide_y: float = tide_height(minute)
		return {"kind": "OCEAN", "surface_y": tide_y, "depth": maxf(0.0, tide_y + 26.0), "flow": Vector2.ZERO}
	return water_at_cell(gy * n + gx, minute, weather, waterways)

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
				best_dist = dist
				best_level = float(w.get("surface_y", 0.0))
	if is_inf(best_dist):
		return NAN
	return best_level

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
