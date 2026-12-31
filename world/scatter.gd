# file: world/scatter.gd
extends RefCounted

const Rules := preload("res://world/scatter_rules.gd")

const GameData := preload("res://core/game_data.gd")

const Patches := preload("res://world/scatter_patches.gd")

## 바닷물이 드나드는 자리에 있어도 되는 것. 나머지 뭍 식물은 만조선 위에만 난다
const SHORE: PackedStringArray = ["clump", "lichen_rock", "standing_stone", "shells", "wrack_line", "driftwood_log", "driftwood_small", "log", "reed", "reed_bed", "marsh_plant"]
const REEDS: PackedStringArray = ["reed", "reed_bed", "cattail"]
const HIGH_TIDE_MIN := 180
const FRESH_M: Array[float] = [15.0, 35.0, 60.0]

## 갈대는 민물이 가까운 하구까지, 부들은 소금물이 닿지 않는 곳에만 난다
static func _reed_fits(world: RefCounted, kind: String, pos: Vector2, biome: String, dirs: Array[Vector2]) -> bool:
	if biome == "BEACH" or biome == "ROCKY_SHORE":
		return false
	var salt: bool = false
	for reach: float in [4.0, 8.0]:
		for dir: Vector2 in dirs:
			salt = salt or String((world.water_at(pos + dir * reach, HIGH_TIDE_MIN, {}) as Dictionary).get("kind", "")) == "OCEAN"
	if not salt:
		return true
	if kind == "cattail":
		return false
	for reach: float in FRESH_M:
		for dir: Vector2 in dirs:
			if String((world.water_at(pos + dir * reach, 720, {}) as Dictionary).get("kind", "")) in ["RIVER", "LAKE"]:
				return true
	return false

## 수련과 개구리밥이 뜰 수 있는 물인가: 만조에도 바닷물이 아니고, 보이는 바닥 위로 물이 있다(12-31: 바다와 모래 위에 수련 잎이 깔려 있었다)
static func _fresh_pool(world: RefCounted, pos: Vector2, now: Dictionary) -> bool:
	if String(now.get("kind", "")) == "OCEAN" or String((world.water_at(pos, HIGH_TIDE_MIN, {}) as Dictionary).get("kind", "")) == "OCEAN":
		return false
	return float(now.get("surface_y", 0.0)) - float(world.height_at(pos)) > 0.05 and not near_sea(world, pos)

## 만조에 바닷물이 45m 안까지 드는가. 하구와 갯고랑의 민물은 소금기가 있어 수련이 살지 못한다
static func near_sea(world: RefCounted, pos: Vector2) -> bool:
	for reach: float in [15.0, 30.0, 45.0]:
		for i: int in 8:
			if String((world.water_at(pos + Vector2.from_angle(TAU * i / 8.0) * reach, HIGH_TIDE_MIN, {}) as Dictionary).get("kind", "")) == "OCEAN":
				return true
	return false

## 돌의 밑면 둘레가 땅 위로 뜨는 만큼(미터). 이만큼 더 묻는다
static func _stone_gap(world: RefCounted, pos: Vector2, y: float, tilt: Basis, reach: float) -> float:
	var gap: float = 0.0
	for i: int in 8:
		var rim: Vector3 = tilt * (Vector3(cos(TAU * i / 8.0), 0.0, sin(TAU * i / 8.0)) * reach)
		gap = maxf(gap, y + rim.y - float(world.height_at(pos + Vector2(rim.x, rim.z))))
	return gap

func place(world: RefCounted, chunk: Vector2i, assets: Dictionary, seed_value: int, keep_out: Array = []) -> Dictionary:
	if world == null or assets.is_empty():
		return {}
	if chunk.x < 0 or chunk.x > 31 or chunk.y < 0 or chunk.y > 31:
		return {}
	var chunk_rect: Rect2 = Rect2(Vector2(-1024.0 + float(chunk.x) * 64.0, -1024.0 + float(chunk.y) * 64.0), Vector2(64.0, 64.0)).grow(0.1)
	# 이 청크에 닿는 것만 추린다. 비울 곳이 이천 개를 넘어, 심을 때마다 전부 훑으면 청크 하나가 1초 넘게 걸린다
	var near_keep: Array = []
	for ko_b in keep_out:
		if ko_b is Rect2 and chunk_rect.intersects(ko_b):
			near_keep.append(ko_b)
	if near_keep.is_empty():
		var reader: Object = GameData.bake_reader()
		if reader != null:
			var baked: Variant = reader.call("scatter_chunk", world, chunk, assets, seed_value)
			if baked is Dictionary:
				return baked
	var origin: Vector2 = Vector2(-1024.0 + float(chunk.x) * 64.0, -1024.0 + float(chunk.y) * 64.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = absi(seed_value) * 1000003 + chunk.x * 4099 + chunk.y * 257 + 11
	var biome_order: Array[String] = ["BEACH", "ROCKY_SHORE", "ESTUARY", "MEADOW", "LOWLAND_FOREST", "RIDGE", "FRESHWATER"]
	var dirs: Array[Vector2] = []
	dirs.append(Vector2(1.0, 0.0))
	dirs.append(Vector2(1.0, 1.0).normalized())
	dirs.append(Vector2(0.0, 1.0))
	dirs.append(Vector2(-1.0, 1.0).normalized())
	dirs.append(Vector2(-1.0, 0.0))
	dirs.append(Vector2(-1.0, -1.0).normalized())
	dirs.append(Vector2(0.0, -1.0))
	dirs.append(Vector2(1.0, -1.0).normalized())
	var biome_counts: Dictionary = {}
	for gy in range(8):
		for gx in range(8):
			var sample_pos: Vector2 = origin + Vector2((float(gx) + 0.5) * 8.0, (float(gy) + 0.5) * 8.0)
			var sample_biome: String = world.biome_at(sample_pos)
			var prev_count: int = int(biome_counts.get(sample_biome, 0))
			biome_counts[sample_biome] = prev_count + 1
	var result: Dictionary = {}
	var placed_by_kind: Dictionary = {}
	var seeds_by_kind: Dictionary = {}
	var adult_positions: Array[Vector2] = []
	var edge_dists: Array[float] = [5.0, 12.0, 20.0]
	var bound_dists: Array[float] = [6.0, 12.0]
	for biome_name in biome_order:
		var ratio: float = float(int(biome_counts.get(biome_name, 0))) / 64.0
		if ratio <= 0.0:
			continue
		var rows: Array = Rules.rules(biome_name)
		for row_v in rows:
			if not (row_v is Dictionary):
				continue
			var row: Dictionary = row_v
			var kind: String = String(row.get("kind", ""))
			if kind.is_empty():
				continue
			if not assets.has(kind):
				continue
			var variants_v: Variant = assets.get(kind, [])
			if not (variants_v is Array):
				continue
			var variants: Array = variants_v
			if variants.is_empty():
				continue
			var is_adult: bool = kind == "tree_conifer" or kind == "tree_broad" or kind == "wind_pine"
			var per: float = float(row.get("per_100m2", 0.0))
			var mult: float = 1.6 if is_adult else 3.0
			var expected: float = per * 40.96 * ratio * mult
			var attempts: int = int(round(expected))
			if expected > 0.0 and expected < 1.0:
				var hash_value: int = hash(str(seed_value) + "|" + str(chunk.x) + "|" + str(chunk.y) + "|" + biome_name + "|" + kind)
				attempts = 1 if float(absi(hash_value) % 10000) / 10000.0 < expected else 0
			if attempts <= 0:
				continue
			var clump: float = float(row.get("clump", 0.0))
			var place_kind: String = String(row.get("place", "ground"))
			var slope_max: float = float(row.get("slope_max", 90.0))
			var sink_v: float = float(row.get("sink", 0.0))
			var tilt_v: float = float(row.get("tilt", 0.0))
			var range_m_v: float = float(row.get("range_m", 0.0))
			var scale_min: float = 1.0
			var scale_max: float = 1.0
			var scale_v: Variant = row.get("scale", [])
			if scale_v is Array:
				var scale_arr: Array = scale_v
				if scale_arr.size() >= 1:
					scale_min = float(scale_arr[0])
					scale_max = scale_min
				if scale_arr.size() >= 2:
					scale_max = float(scale_arr[1])
			var has_near: bool = false
			var near_max: float = 0.0
			var near_v: Variant = row.get("near_water_m", [])
			if near_v is Array:
				var near_arr: Array = near_v
				if near_arr.size() >= 2:
					has_near = true
					near_max = float(near_arr[1])
				elif near_arr.size() == 1:
					has_near = true
					near_max = float(near_arr[0])
			for _attempt in range(attempts):
				var pos: Vector2
				var placed_same: Array = []
				if seeds_by_kind.has(kind):
					var ps_v: Variant = seeds_by_kind.get(kind, [])
					if ps_v is Array:
						placed_same = ps_v
				# 자갈은 이 청크에 놓인 바위 둘레 6m에 모은다
				var near_rocks: Array = []
				if kind == "scree":
					for rock_kind: String in ["cliff_rock", "boulder", "rock"]:
						near_rocks.append_array(placed_by_kind.get(rock_kind, []))
				if not near_rocks.is_empty():
					var rock_at: Vector2 = near_rocks[rng.randi_range(0, near_rocks.size() - 1)]
					pos = rock_at + Vector2.from_angle(rng.randf_range(0.0, TAU)) * rng.randf_range(0.8, 6.0)
					if pos.x < origin.x or pos.x > origin.x + 64.0 or pos.y < origin.y or pos.y > origin.y + 64.0:
						continue
				elif not placed_same.is_empty() and rng.randf() < clump:
					var pick: int = rng.randi_range(0, placed_same.size() - 1)
					var center: Vector2 = placed_same[pick]
					pos = center + Vector2(rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0))
					if pos.x < origin.x or pos.x > origin.x + 64.0 or pos.y < origin.y or pos.y > origin.y + 64.0:
						continue
				else:
					pos = origin + Vector2(rng.randf_range(0.0, 64.0), rng.randf_range(0.0, 64.0))
				var blocked: bool = false
				for ko_v in near_keep:
					if ko_v is Rect2:
						var ko: Rect2 = ko_v
						# 96x96은 숲 무대 네모다. 무대가 직접 놓는 나무와 풀만 막고 고사리·통나무·버섯은 놓는다
						if ko.has_point(pos) and (ko.size != Vector2(96.0, 96.0) or kind in ["tree_conifer", "tree_broad", "grass_short", "grass_mid", "grass_tall", "grass_dry"]):
							blocked = true
							break
				if blocked:
					continue
				if not seeds_by_kind.has(kind):
					seeds_by_kind[kind] = []
				(seeds_by_kind[kind] as Array).append(pos)
				if not is_adult and rng.randf() * 3.0 >= Patches.weight(kind, pos, seed_value):
					continue
				var cand_biome: String = world.biome_at(pos)
				if cand_biome != biome_name:
					if is_adult and cand_biome != "LOWLAND_FOREST" and cand_biome != "MEADOW":
						continue
					var boundary_found: bool = false
					for bd in bound_dists:
						for dir_v in dirs:
							if world.biome_at(pos + dir_v * bd) == biome_name:
								boundary_found = true
								break
						if boundary_found:
							break
					if not boundary_found:
						continue
					if rng.randf() >= 0.4:
						continue
					# 흰 모래에 고사리, 이끼, 그루터기가 번져 떠 보였다. 풀 무더기는 그대로 번진다
					if cand_biome == "BEACH" and kind in ["forest_patch", "fern", "moss", "moss_cushion", "mushrooms", "mossy_stump", "bracket_log"]:
						continue
				var w: Dictionary = world.water_at(pos, 720, {})
				var depth: float = float(w.get("depth", 0.0))
				if place_kind == "ground":
					if depth > 0.05:
						continue
				elif place_kind == "float":
					if depth <= 0.05 or not _fresh_pool(world, pos, w):
						continue
				elif place_kind == "bed":  # 칸마다 한 값인 수심 대신 보이는 바닥과 썰물(540분)의 물낯으로 잰다. 마른 모래에 다시마가 서 있었다
					var ebb: Dictionary = world.water_at(pos, 540, {})
					depth = minf(depth, minf(float(w.get("surface_y", 0.0)), float(ebb.get("surface_y", 0.0))) - float(world.height_at(pos))) if float(ebb.get("depth", 0.0)) > 0.0 else 0.0
					if depth < 0.3 or depth > 4.0 or (kind == "pond_weed" and not _fresh_pool(world, pos, w)) or (kind == "kelp" and String(w.get("kind", "")) in ["RIVER", "LAKE", "WETLAND"]):
						continue
				if place_kind == "ground" and not SHORE.has(kind) and not Patches.STONE.has(kind) and float((world.water_at(pos, HIGH_TIDE_MIN, {}) as Dictionary).get("depth", 0.0)) > 0.0:
					continue
				if (kind == "dune_grass" or kind == "driftwood_root") and [0, 360, 540].any(func(tm: int) -> bool: return float((world.water_at(pos, tm, {}) as Dictionary).get("depth", 0.0)) > 0.05):
					continue
				var near_top: float = -INF  # 가까운 물의 수면. 물칸 옆의 마른 칸도 땅이 이보다 낮으면 물에 잠겨 보인다
				if has_near:
					var near_found: bool = false
					for dir_v2 in dirs:
						var nw_pos: Vector2 = pos + dir_v2 * near_max
						var w2: Dictionary = world.water_at(nw_pos, 720, {})
						if float(w2.get("depth", 0.0)) > 0.05:
							near_found = true
							near_top = float(w2.get("surface_y", -INF))
							break
					if not near_found:
						continue
				if REEDS.has(kind) and not _reed_fits(world, kind, pos, cand_biome, dirs):
					continue
				var h: float = world.height_at(pos)
				if kind == "marsh_plant" and near_top - h > 0.15:
					continue
				var hx: float = world.height_at(pos + Vector2(1.0, 0.0))
				var hz: float = world.height_at(pos + Vector2(0.0, 1.0))
				var grad: Vector2 = Vector2(hx - h, hz - h)
				var grad_len: float = grad.length()
				var slope_deg: float = rad_to_deg(atan(grad_len))
				if slope_deg > slope_max:
					continue
				if is_adult:
					var too_close: bool = false
					for ap in adult_positions:
						if pos.distance_squared_to(ap) < 9.0:
							too_close = true
							break
					if too_close:
						continue
				var edge_factor: float = 1.0
				if is_adult:
					if cand_biome == "LOWLAND_FOREST":
						var edge_dist: float = 20.0
						for ed in edge_dists:
							var non_forest: bool = false
							for dir_v3 in dirs:
								if world.biome_at(pos + dir_v3 * ed) != "LOWLAND_FOREST":
									non_forest = true
									break
							if non_forest:
								edge_dist = ed
								break
						edge_factor = clampf(0.35 + 0.65 * clampf(edge_dist / 20.0, 0.0, 1.0), 0.35, 1.0)
					elif cand_biome == "MEADOW":
						edge_factor = 0.85
				var variant: int = rng.randi_range(0, variants.size() - 1)
				var asset_height: float = 0.0
				var variant_entry_v: Variant = variants[variant]
				if variant_entry_v is Dictionary:
					var variant_entry: Dictionary = variant_entry_v
					asset_height = float(variant_entry.get("height", 0.0))
				var s: float = rng.randf_range(scale_min, scale_max) * edge_factor
				if place_kind == "bed" and asset_height > 0.0:
					s = minf(s, depth / asset_height)
				var yaw: float = 0.0
				if (kind == "driftwood_log" or kind == "wrack_line") and grad_len > 0.001:
					var tangent: Vector2 = Vector2(-grad.y, grad.x)
					yaw = -atan2(tangent.y, tangent.x) + rng.randf_range(-0.35, 0.35)
				else:
					yaw = rng.randf_range(0.0, TAU)
				var fixed_yaw: float = Patches.yaw(kind, pos, world)
				if not is_nan(fixed_yaw):
					yaw = fixed_yaw
				var is_stone: bool = place_kind == "ground" and kind != "standing_stone" and (Patches.STONE.has(kind) or kind == "clump" or kind == "lichen_rock")
				if is_stone:
					tilt_v = maxf(tilt_v, 0.75)  # 돌은 비탈에 누워 있다
				var tilt_basis: Basis
				if grad_len > 0.001:
					tilt_basis = Basis(Vector3(-grad.y, 0.0, grad.x).normalized(), atan(grad_len) * tilt_v)
				else:
					tilt_basis = Basis()
				var basis: Basis = tilt_basis * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT * s, Vector3.UP * s, Vector3.BACK * s)
				var y: float
				if place_kind == "float":
					y = float(w.get("surface_y", h)) - asset_height * s * sink_v
				else:
					y = h - asset_height * s * sink_v
				if is_stone and variant_entry_v is Dictionary:
					var stone_r: float = float((variant_entry_v as Dictionary).get("radius", 0.0)) * s
					if stone_r > 0.0:
						var gap: float = _stone_gap(world, pos, y, tilt_basis, stone_r * 0.8)
						if gap > asset_height * s * 0.6 + 0.03:  # 벼랑에는 묻어도 뜬다. 놓지 않는다
							continue
						y -= gap
				var xform: Transform3D = Transform3D(basis, Vector3(pos.x, y, pos.y))
				var custom: Color = Color(rng.randf(), rng.randf(), rng.randf(), range_m_v / 100.0)
				if not result.has(kind):
					result[kind] = []
					placed_by_kind[kind] = []
				var out_list: Array = result[kind]
				out_list.append({"variant": variant, "xform": xform, "custom": custom})
				result[kind] = out_list
				var pos_list: Array = placed_by_kind[kind]
				pos_list.append(pos)
				placed_by_kind[kind] = pos_list
				if is_adult:
					adult_positions.append(pos)
	return result
