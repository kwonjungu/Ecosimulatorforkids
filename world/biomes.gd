# file: world/biomes.gd
extends RefCounted

const BIOMES := ["BEACH", "ROCKY_SHORE", "ESTUARY", "MEADOW", "LOWLAND_FOREST", "RIDGE", "FRESHWATER"]
const OCEAN := "OCEAN"
const OCEAN_ID := 255

static func biome_id_of(biome: String) -> int:
	for i in range(BIOMES.size()):
		if BIOMES[i] == biome:
			return i
	return OCEAN_ID

static func biome_name_of(id: int) -> String:
	if id >= 0 and id < BIOMES.size():
		return BIOMES[id]
	return OCEAN

static func biome_at(height: float, slope: float, moisture: float, is_ocean: bool, is_coast: bool, is_freshwater: bool, is_wetland: bool, coastal_rocky: bool = false) -> String:
	if is_ocean:
		return OCEAN
	if is_wetland:
		return "ESTUARY"
	if is_freshwater:
		return "FRESHWATER"
	if is_coast:
		if coastal_rocky or slope >= 0.14:
			return "ROCKY_SHORE"
		return "BEACH"
	if height >= 36.0 or (height >= 22.0 and slope >= 0.35):
		return "RIDGE"
	if moisture >= 0.52:
		return "LOWLAND_FOREST"
	return "MEADOW"

static func _bfs_sources(sources: PackedByteArray, n: int, cap: int) -> PackedInt32Array:
	var dist := PackedInt32Array()
	dist.resize(n * n)
	var beyond := cap + 1
	for i in range(n * n):
		dist[i] = beyond
	var queue := PackedInt32Array()
	for i in range(n * n):
		if sources[i] == 1:
			dist[i] = 0
			queue.append(i)
	var head := 0
	while head < queue.size():
		var id := queue[head]
		head += 1
		var d := dist[id]
		if d >= cap:
			continue
		var x := id % n
		var y := id / n
		if x > 0:
			var nb := id - 1
			if dist[nb] > d + 1:
				dist[nb] = d + 1
				queue.append(nb)
		if x + 1 < n:
			var nb := id + 1
			if dist[nb] > d + 1:
				dist[nb] = d + 1
				queue.append(nb)
		if y > 0:
			var nb := id - n
			if dist[nb] > d + 1:
				dist[nb] = d + 1
				queue.append(nb)
		if y + 1 < n:
			var nb := id + n
			if dist[nb] > d + 1:
				dist[nb] = d + 1
				queue.append(nb)
	return dist

static func _pseudo_noise(x: int, y: int) -> float:
	var h := int(x * 374761393 + y * 668265263) & 0x7FFFFFFF
	h = int(h * 3266489917) & 0x7FFFFFFF
	return float(h & 0xFFFF) / 65535.0

func classify(waterways: Dictionary, moisture: PackedFloat32Array = PackedFloat32Array()) -> Dictionary:
	if not waterways.has("size") or not waterways.has("cell_size") or not waterways.has("heights") or not waterways.has("ocean_mask") or not waterways.has("lake_mask") or not waterways.has("river_mask") or not waterways.has("wetland_mask"):
		return {}
	var n := int(waterways["size"])
	var cell_size := float(waterways["cell_size"])
	if n < 1 or not is_finite(cell_size) or cell_size <= 0.0:
		return {}
	var heights: PackedFloat32Array = waterways["heights"]
	var ocean_mask: PackedByteArray = waterways["ocean_mask"]
	var lake_mask: PackedByteArray = waterways["lake_mask"]
	var river_mask: PackedByteArray = waterways["river_mask"]
	var wetland_mask: PackedByteArray = waterways["wetland_mask"]
	var total := n * n
	if heights.size() != total or ocean_mask.size() != total or lake_mask.size() != total or river_mask.size() != total or wetland_mask.size() != total:
		return {}
	for i in range(total):
		if not is_finite(heights[i]):
			return {}
	var slope := PackedFloat32Array()
	slope.resize(total)
	for y in range(n):
		for x in range(n):
			var dhx: float
			if x == 0:
				dhx = (heights[y * n + 1] - heights[y * n]) / cell_size
			elif x == n - 1:
				dhx = (heights[y * n + x] - heights[y * n + x - 1]) / cell_size
			else:
				dhx = (heights[y * n + x + 1] - heights[y * n + x - 1]) / (2.0 * cell_size)
			var dhz: float
			if y == 0:
				dhz = (heights[n + x] - heights[x]) / cell_size
			elif y == n - 1:
				dhz = (heights[y * n + x] - heights[(y - 1) * n + x]) / cell_size
			else:
				dhz = (heights[(y + 1) * n + x] - heights[(y - 1) * n + x]) / (2.0 * cell_size)
			slope[y * n + x] = sqrt(dhx * dhx + dhz * dhz)
	var dist_ocean := _bfs_sources(ocean_mask, n, 24)
	var fw_sources := PackedByteArray()
	fw_sources.resize(total)
	for i in range(total):
		fw_sources[i] = 1 if (lake_mask[i] == 1 or river_mask[i] == 1) else 0
	var dist_fw := _bfs_sources(fw_sources, n, 24)
	var out_moisture := PackedFloat32Array()
	out_moisture.resize(total)
	if moisture.size() == total:
		for i in range(total):
			var m := moisture[i]
			if not is_finite(m):
				out_moisture[i] = 0.5
			else:
				out_moisture[i] = clampf(m, 0.0, 1.0)
	else:
		for y in range(n):
			for x in range(n):
				var i := y * n + x
				if ocean_mask[i] == 1:
					out_moisture[i] = 0.85
					continue
				var d_fw := dist_fw[i]
				var fw_bonus := 0.0
				if d_fw == 0:
					fw_bonus = 0.15
				elif d_fw == 1:
					fw_bonus = 0.09
				elif d_fw == 2:
					fw_bonus = 0.05
				elif d_fw <= 5:
					fw_bonus = 0.02
				var h_factor := clampf(heights[i] / 100.0, 0.0, 1.0)
				var m := 0.34 + 0.46 * _pseudo_noise(x, y) + fw_bonus - 0.04 * h_factor
				if dist_ocean[i] <= 2:
					m += 0.04
				out_moisture[i] = clampf(m, 0.0, 1.0)
	var biomes: Array[String] = []
	biomes.resize(total)
	var biome_ids := PackedByteArray()
	biome_ids.resize(total)
	var counts := {}
	for b in BIOMES:
		counts[b] = 0
	counts[OCEAN] = 0
	var land_count := 0
	for y in range(n):
		for x in range(n):
			var i := y * n + x
			var h := heights[i]
			var s := slope[i]
			var is_ocean := ocean_mask[i] == 1
			var is_coast := (not is_ocean) and dist_ocean[i] <= 2
			var coastal_rocky := float(x) < float(n) * 0.5 or s >= 0.14
			var is_freshwater := (not is_ocean) and (lake_mask[i] == 1 or river_mask[i] == 1 or dist_fw[i] <= 1)
			var is_wetland := wetland_mask[i] == 1
			var name := biome_at(h, s, out_moisture[i], is_ocean, is_coast, is_freshwater, is_wetland, coastal_rocky)
			biomes[i] = name
			biome_ids[i] = biome_id_of(name)
			counts[name] = int(counts[name]) + 1
			if not is_ocean:
				land_count += 1
	return {
		"size": n,
		"cell_size": cell_size,
		"biomes": biomes,
		"biome_ids": biome_ids,
		"slope": slope,
		"moisture": out_moisture,
		"counts": counts,
		"land_count": land_count,
	}

static func suitability(biome: String, species_habitats: Array, moisture: float = 0.5, slope: float = 0.1) -> float:
	if biome == OCEAN or species_habitats.is_empty():
		return 0.0
	var base := 0.15
	if species_habitats.size() > 0 and String(species_habitats[0]) == biome:
		base = 1.0
	elif species_habitats.has(biome):
		base = 0.85
	var result := base
	if is_finite(slope) and slope > 0.7:
		result *= 0.75
	var m := 0.5
	if is_finite(moisture):
		m = clampf(moisture, 0.0, 1.0)
	result *= 0.9 + 0.1 * m
	return clampf(result, 0.0, 1.0)
