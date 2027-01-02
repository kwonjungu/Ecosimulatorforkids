# file: world/scatter.gd
extends RefCounted

const Rules := preload("res://world/scatter_rules.gd")

const GameData := preload("res://core/game_data.gd")

const Patches := preload("res://world/scatter_patches.gd")
const Story := preload("res://world/scatter_story.gd")
const Woods := preload("res://world/woods2.gd")
const Water := preload("res://world/water.gd")

## 새 물이 켜진 판에서 뭍과 물가 식물이 묻는 창: 물만 옛 물이고 땅은 그대로다
class OldWater extends RefCounted:
	var w: RefCounted
	func _init(world: RefCounted) -> void:
		w = world
	func water_at(xz: Vector2, minute: int, weather: Dictionary = {}) -> Dictionary:
		return w.classic_water_at(xz, minute, weather)
	func height_at(xz: Vector2) -> float:
		return w.height_at(xz)

static func old_water(world: RefCounted) -> RefCounted:
	return OldWater.new(world) if Water.unified and world.has_method("classic_water_at") else world

## 바닷물이 드나드는 자리에 있어도 되는 것. 나머지 뭍 식물은 만조선 위에만 난다
const SHORE: PackedStringArray = ["clump", "lichen_rock", "standing_stone", "shells", "wrack_line", "driftwood_log", "driftwood_small", "log", "reed", "reed_bed", "cattail", "marsh_plant"]
const Ground := preload("res://render/terrain_mesh.gd")
const Footing := preload("res://render/step_ground.gd")
const REEDS: PackedStringArray = ["reed", "reed_bed", "cattail"]
const HIGH_TIDE_MIN := 180
const FRESH_M: Array[float] = [15.0, 35.0, 60.0]

## 갈대밭은 한 덩어리 벽이 아니다: 11 m 잡음의 낮은 곳은 빈틈, 34 m 마다 굽은 짐승길(폭 3 m).
## 돌려주는 값은 키 배율. 0 이면 나지 않고, 틈 가장자리는 낮다
static func reed_stand(pos: Vector2) -> float:
	var along: float = pos.x * 0.8 + pos.y * 0.6
	var across: float = pos.y * 0.8 - pos.x * 0.6 + 5.0 * sin(along / 13.0) + 2.0 * sin(along / 5.0)
	if absf(fposmod(across, 34.0) - 17.0) < 1.5:
		return 0.0
	var n: float = Ground._value_noise(pos.x, pos.y, 11.0, 61.7)
	if n < 0.36:
		return 0.0
	return lerpf(0.6, 1.0, smoothstep(0.36, 0.64, n))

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

## 갈대와 부들이 나는 물가: 물에서 이 거리(m) 안. 규칙 표의 거리가 더 멀어도 여기서 자른다 (판정 01-01 20:50)
const REED_REACH := 2.0

static func water_within(world: RefCounted, pos: Vector2, minute: int = 720, weather: Dictionary = {}) -> bool:
	for reach: float in [1.0, REED_REACH]:
		for i: int in 8:
			if float((world.water_at(pos + Vector2.from_angle(TAU * i / 8.0) * reach, minute, weather) as Dictionary).get("depth", 0.0)) > 0.05:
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
	var ways_r: Variant = world.get("_waterways")  # 다른 동네는 덮개로 놓는다(U5). 강화도에서는 지나간다
	if ways_r is Dictionary and (ways_r as Dictionary).has("region"):
		return preload("res://world/region_scatter.gd").new().place(world, chunk, assets, seed_value, keep_out)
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
	var ways: Variant = world.get("_waterways")  # 섬 모양 2의 숲 가장자리 띠. 1에는 없다
	var edge: PackedByteArray = (ways as Dictionary).get("woods_edge", PackedByteArray()) if ways is Dictionary else PackedByteArray()
	var thickets: bool = false
	var biome_counts: Dictionary = {}
	for gy in range(8):
		for gx in range(8):
			var sample_pos: Vector2 = origin + Vector2((float(gx) + 0.5) * 8.0, (float(gy) + 0.5) * 8.0)
			var sample_biome: String = world.biome_at(sample_pos)
			var prev_count: int = int(biome_counts.get(sample_biome, 0))
			biome_counts[sample_biome] = prev_count + 1
			thickets = thickets or Woods.edge_at(edge, sample_pos) == Woods.SHRUB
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
		var rows: Array = Rules.rules(biome_name) + bank_rows(biome_name)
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
			var is_adult: bool = kind == "tree_conifer" or kind == "tree_broad" or kind == "wind_pine" or kind == "willow_old" or kind == "willow_young"
			var per: float = float(row.get("per_100m2", 0.0))
			var mult: float = 1.6 if is_adult else 3.0
			var thicket: bool = thickets and kind == "shrub" and biome_name == "MEADOW"
			if thicket:
				mult *= 3.0  # 덤불 띠에서는 숲만큼 빽빽하고, 띠 밖은 아래에서 솎아 지금과 같다
			if edge.size() > 0 and kind.begins_with("flower") and origin.distance_to(Vector2(-62.0, -536.0)) < 100.0:
				mult *= 1.4  # 새 섬의 시작 꽃밭: 화면에서 지금보다 옅어 보였다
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
				var shake: Vector2 = Woods.warp(edge, pos)  # 땅색(render/terrain_mesh.gd)과 같은 흔들림: 16 m 계단 경계를 섞는다
				if thicket and Woods.edge_at(edge, pos) != Woods.SHRUB and rng.randf() * 3.0 >= 1.0:
					continue
				if kind == "tree_conifer" and Woods.edge_at(edge, pos + shake) >= Woods.RIPARIAN and assets.has("tree_broad"):
					continue  # 강가 숲은 넓은잎(버들·오리나무 자리)
				if not seeds_by_kind.has(kind):
					seeds_by_kind[kind] = []
				(seeds_by_kind[kind] as Array).append(pos)
				if not is_adult and rng.randf() * 3.0 >= Patches.weight(kind, pos, seed_value):
					continue
				var cand_biome: String = world.biome_at(pos + shake)
				if cand_biome != biome_name:
					if is_adult and cand_biome != "LOWLAND_FOREST" and cand_biome != "MEADOW":
						continue
					var boundary_found: bool = false
					for bd in bound_dists:
						for dir_v in dirs:
							if world.biome_at(pos + shake + dir_v * bd) == biome_name:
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
				var ask: RefCounted = world if place_kind == "float" else old_water(world)
				var w: Dictionary = ask.water_at(pos, 720, {})
				var depth: float = float(w.get("depth", 0.0))
				if place_kind == "ground":
					if depth > 0.05:
						continue
				elif place_kind == "float":
					if depth <= 0.05 or not _fresh_pool(ask, pos, w):
						continue
				elif place_kind == "bed":  # 칸마다 한 값인 수심 대신 보이는 바닥과 썰물(540분)의 물낯으로 잰다. 마른 모래에 다시마가 서 있었다
					var ebb: Dictionary = ask.water_at(pos, 540, {})
					depth = minf(depth, minf(float(w.get("surface_y", 0.0)), float(ebb.get("surface_y", 0.0))) - float(world.height_at(pos))) if float(ebb.get("depth", 0.0)) > 0.0 else 0.0
					if depth < 0.3 or depth > 4.0 or (kind == "pond_weed" and not _fresh_pool(ask, pos, w)) or (kind == "kelp" and String(w.get("kind", "")) in ["RIVER", "LAKE", "WETLAND"]):
						continue
				if place_kind == "ground" and not SHORE.has(kind) and not Patches.STONE.has(kind) and float((ask.water_at(pos, HIGH_TIDE_MIN, {}) as Dictionary).get("depth", 0.0)) > 0.0:
					continue
				if (kind == "dune_grass" or kind == "driftwood_root") and [0, 360, 540].any(func(tm: int) -> bool: return float((ask.water_at(pos, tm, {}) as Dictionary).get("depth", 0.0)) > 0.05):
					continue
				if kind == "cattail" and float(w.get("depth", 0.0)) > 0.5:  # 부들은 얕은 물까지만
					continue
				var near_top: float = -INF  # 가까운 물의 수면. 물칸 옆의 마른 칸도 땅이 이보다 낮으면 물에 잠겨 보인다
				if has_near or REEDS.has(kind):
					var near_found: bool = false
					var offsets: Array = []  # 갈대와 부들은 규칙 표의 거리 대신 물 2 m 안 (판정 01-01 20:50)
					for reach: float in ([0.0, 1.0, REED_REACH] if REEDS.has(kind) else [near_max]):
						offsets.append_array(dirs.map(func(v: Vector2) -> Vector2: return v * reach))
					for offset: Vector2 in offsets:
						var nw_pos: Vector2 = pos + offset
						var w2: Dictionary = ask.water_at(nw_pos, 720, {})
						if float(w2.get("depth", 0.0)) > 0.05:
							near_found = true
							near_top = float(w2.get("surface_y", -INF))
							break
					if not near_found:
						continue
				if REEDS.has(kind) and (reed_stand(pos) <= 0.0 or not _reed_fits(ask, kind, pos, cand_biome, dirs)):
					continue
				var h: float = world.height_at(pos)
				if kind == "marsh_plant" and (near_top - h > 0.15 or Footing.before_t100(world, pos) in ["mud", "sand"]):  # 펄과 모래에는 안 난다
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
								if world.biome_at(pos + shake + dir_v3 * ed) != "LOWLAND_FOREST":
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
				if REEDS.has(kind):
					s *= reed_stand(pos)
				if is_adult and Woods.edge_at(edge, pos) == Woods.YOUNG:
					s *= 0.55  # 어린 나무 띠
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
				var out_kind: String = kind
				# 6_t25 물가로 떠밀려 온 나무는 껍질이 벗겨져 바랬다: 펄과 모래의 이끼 통나무는 떠밀린 나무로 바꿔 3분의 1 묻는다
				if kind == "log" and (cand_biome == "ESTUARY" or cand_biome == "FRESHWATER") and assets.has("driftwood_log") and Footing.at(world, pos) in ["mud", "sand"]:
					var drift: Array = assets["driftwood_log"]
					var piece: Dictionary = drift[variant % drift.size()]
					out_kind = "driftwood_log"
					variant = variant % drift.size()
					y = h - float(piece.get("height", 0.0)) * s / 3.0
				var xform: Transform3D = Transform3D(basis, Vector3(pos.x, y, pos.y))
				var custom: Color = Color(rng.randf(), rng.randf(), rng.randf(), range_m_v / 100.0)
				if kind == "marsh_plant" and Footing.at(world, pos) in ["mud", "sand"]:  # t100: 화면에서 펄·모래인 자리. 난수를 다 뽑은 뒤에 빼야 뒤의 나무와 바위가 그대로다
					continue
				if not result.has(out_kind):
					result[out_kind] = []
				if not placed_by_kind.has(kind):
					placed_by_kind[kind] = []
				var out_list: Array = result[out_kind]
				out_list.append({"variant": variant, "xform": xform, "custom": custom})
				result[out_kind] = out_list
				var pos_list: Array = placed_by_kind[kind]
				pos_list.append(pos)
				placed_by_kind[kind] = pos_list
				if is_adult:
					adult_positions.append(pos)
	Story.new().add(world, chunk, result, assets, seed_value, near_keep)
	_clear_camp_rocks(world, result)
	if not edge.is_empty():
		preload("res://world/scatter_flowers.gd").dress(world, chunk, result, assets, seed_value, near_keep)  # 들꽃 1판
		_cluster(world, result, edge, near_keep, (assets["sward_low"] as Array).size() if assets.has("sward_low") else 0)
		_herb_kinds(world, result, (assets["herb"] as Array).size() if assets.has("herb") else 0)
	preload("res://world/silver_grass.gd").add(world, chunk, assets, seed_value, near_keep, result)  # t114
	_rock_foot(world, result, assets, seed_value, near_keep)
	return result

## t115: 바위 밑 30cm 에 낙엽과 짧은 풀이 모인다. 바위마다 자기 난수라 다른 놓기의 차례는 그대로다
const FOOT_ROCKS: PackedStringArray = ["rock", "boulder"]
const FOOT_KINDS: Array = [["leaf", 5, 55.0], ["grass_short", 6, 55.0]]  # 종류, 바위 하나에, 끝거리 m

static func _rock_foot(world: RefCounted, result: Dictionary, assets: Dictionary, seed_value: int, keep: Array) -> void:
	var rng := RandomNumberGenerator.new()
	for rock: String in FOOT_ROCKS:
		for item: Dictionary in result.get(rock, []):
			var xform: Transform3D = item["xform"]
			var at := Vector2(xform.origin.x, xform.origin.z)
			if not String(world.biome_at(at)) in ["MEADOW", "LOWLAND_FOREST", "RIDGE"]:
				continue
			var radius: float = float((assets[rock][int(item["variant"])] as Dictionary).get("radius", 0.0)) * xform.basis.x.length()
			if radius < 0.15:
				continue
			rng.seed = hash(Vector3i(roundi(at.x * 100.0), roundi(at.y * 100.0), seed_value))
			for row: Array in FOOT_KINDS:
				if not assets.has(row[0]) or (assets[row[0]] as Array).is_empty():
					continue
				var side: float = rng.randf() * TAU  # 한쪽에 몰려 모인다
				for k: int in int(row[1]):
					var turn: float = side + rng.randfn(0.0, 1.4)
					var p: Vector2 = at + Vector2.from_angle(turn) * (radius * rng.randf_range(0.85, 1.0) + rng.randf_range(0.0, 0.25))
					var size: float = rng.randf_range(1.4, 2.4) if row[0] == "grass_short" else rng.randf_range(1.2, 1.8)  # 풀 10~25cm
					var yaw: float = rng.randf() * TAU
					var variant: int = rng.randi_range(0, (assets[row[0]] as Array).size() - 1)
					var custom := Color(rng.randf(), rng.randf(), rng.randf(), float(row[2]) / 100.0)
					var blocked := false
					for rect: Rect2 in keep:
						blocked = blocked or rect.has_point(p)
					if blocked:
						continue
					if not result.has(row[0]):
						result[row[0]] = []
					(result[row[0]] as Array).append({"variant": variant, "xform": Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * size), Vector3(p.x, float(world.height_at(p)) - 0.005, p.y)), "custom": custom})

## m76: 들풀의 종을 자리에 맞춘다. 변종 0~2 는 볕드는 풀밭(질경이, 쑥), 3~4 는 나무 밑(주름조개풀, 그늘사초). 자리로 셈하므로 난수 차례가 그대로다
static func _herb_kinds(world: RefCounted, result: Dictionary, count: int) -> void:
	if count < 5:
		return
	for item: Dictionary in result.get("herb", []):
		var at: Vector3 = (item["xform"] as Transform3D).origin
		var roll: int = absi(hash(Vector2i(roundi(at.x * 100.0), roundi(at.z * 100.0))))
		var shade: bool = String(world.biome_at(Vector2(at.x, at.z))) in ["LOWLAND_FOREST", "RIDGE"]
		item["variant"] = 3 + roll % 2 if shade else roll % 3

const TREE_KINDS: PackedStringArray = ["tree_conifer", "tree_broad", "wind_pine", "sapling_conifer", "sapling_broad"]

## 01-02 판정 3번: 풀은 무리 지고(0.25~1.6배) 풀과 나무 크기는 자리마다 다르다. 셈은 Rust(cluster.rs, 2판: 구운 자료는 이 파일로만 새로 굽는다). 나무는 자리와 차례가 그대로다
## m72: 짐승이 뜯은 짧은 풀밭에는 키 큰 풀을 눌러 눕히지 않고 짧은 풀 무리를 놓으며 솎지도 않는다.
## 그 밖의 솎은 자리도 다섯에 셋은 짧은 풀이다. 자리로 셈하므로 난수 차례가 바뀌지 않는다
const SHORT_FILL := 0.6

static func _cluster(world: RefCounted, result: Dictionary, edge: PackedByteArray, keep: Array, low_count: int = 0) -> void:
	if not ClassDB.class_exists(&"BionPlace"):
		return
	var core: Object = ClassDB.instantiate(&"BionPlace")
	if not core.has_method("cluster"):
		return
	var fill: Array = []
	for kind: String in result.keys():
		var tree: bool = TREE_KINDS.has(kind)
		if not tree and not Patches.COVER.has(kind) and not Patches.SWARD.has(kind):
			continue
		var items: Array = result[kind]
		var points := PackedVector2Array()
		var classes := PackedByteArray()
		for item: Dictionary in items:
			var at: Vector3 = (item["xform"] as Transform3D).origin
			var xz := Vector2(at.x, at.z)
			points.append(xz)
			var band: int = Woods.edge_at(edge, xz + Woods.warp(edge, xz))
			classes.append(1 if tree else (2 if band == Woods.SHRUB or band == Woods.YOUNG else 0))
		var rows: PackedFloat32Array = core.call("cluster", points, classes)
		var out: Array = []
		var grazed := PackedByteArray()
		if low_count > 0 and kind != "sward_low" and Patches.SWARD.has(kind):
			for at: Vector2 in points:
				grazed.append(1 if Patches.lawn(at) > 0.5 else 0)
		var stays := PackedByteArray()
		stays.resize(items.size())
		for i: int in range(0, rows.size(), 4):
			stays[int(rows[i])] = 1
			var item: Dictionary = items[int(rows[i])]
			var xform: Transform3D = item["xform"]
			var moved := Vector2(rows[i + 1], rows[i + 2])
			if moved != Vector2.ZERO:
				var from: Vector2 = points[int(rows[i])]
				var rise: float = float(world.height_at(from + moved)) - float(world.height_at(from))
				var blocked: bool = rise < -0.15  # 물가로 밀려 내려가지 않게
				for rect: Rect2 in keep:
					blocked = blocked or rect.has_point(from + moved)
				if blocked:
					continue
				xform.origin += Vector3(moved.x, rise, moved.y)
			xform.basis = xform.basis.scaled(Vector3.ONE * rows[i + 3])
			if grazed.size() > 0 and grazed[int(rows[i])] == 1:
				fill.append({"variant": absi(hash(Vector2i((points[int(rows[i])] * 100.0).round()))) % low_count, "xform": xform, "custom": item["custom"]})
				continue
			out.append({"variant": item["variant"], "xform": xform, "custom": item["custom"]})
		result[kind] = out
		if low_count == 0 or not Patches.SWARD.has(kind):
			continue
		for i: int in items.size():
			var roll: int = absi(hash(Vector2i((points[i] * 100.0).round())))
			if stays[i] == 1 or (roll % 1000 >= int(SHORT_FILL * 1000.0) and Patches.lawn(points[i]) <= 0.5):
				continue
			var low: Transform3D = items[i]["xform"]
			low.basis = low.basis.scaled(Vector3.ONE * (0.80 + 0.25 * float((roll / 1000) % 100) / 100.0))
			fill.append({"variant": (roll / 100000) % low_count, "xform": low, "custom": items[i]["custom"]})
	if not fill.is_empty():
		var short: Array = result.get("sward_low", [])
		short.append_array(fill)
		result["sward_low"] = short

## 6_t25 물가 선을 따라 1.5 m 안의 띠: 떠내려온 가지와 뿌리, 자갈, 조개껍데기. 규칙 파일을 바꿔 끼우는 시험이 있어 여기에 둔다
static func bank_rows(biome: String) -> Array:
	if biome != "ESTUARY" and biome != "FRESHWATER":
		return []
	var out: Array = []
	for r: Array in [["driftwood_small", 4.00, 0.75, 0.55, 1.10, 25.0, 0.25, 0.85, 140.0], ["driftwood_root", 0.25, 0.60, 0.50, 0.90, 25.0, 0.25, 0.70, 140.0],
			["beach_stones", 6.00, 0.80, 0.55, 1.00, 45.0, 0.30, 0.50, 140.0], ["shells", 5.00, 0.75, 0.70, 1.20, 15.0, 0.20, 0.80, 50.0]]:
		out.append({"kind": r[0], "per_100m2": r[1], "clump": r[2], "scale": [r[3], r[4]], "slope_max": r[5], "near_water_m": [0.0, 1.5],
				"sink": r[6], "tilt": r[7], "range_m": r[8], "place": "ground"})
	return out

# 야영지 물건(장작더미는 가운데에서 6.5 m) 둘레에는 바위를 놓지 않는다(판정 01-02). 놓은 뒤에 빼므로 나무 자리와 번호는 그대로다
const CAMP_ROCK_M := 8.5

static func _clear_camp_rocks(world: RefCounted, result: Dictionary) -> void:
	if not world.has_method("get_world_data"):
		return
	var data: Variant = world.call("get_world_data")
	var marks: Variant = (data as Dictionary).get("landmarks", {}) if data is Dictionary else {}
	var cells: Variant = (marks as Dictionary).get("landmarks", {}) if marks is Dictionary else {}
	if not (cells is Dictionary) or not ((cells as Dictionary).get("camp") is Vector2i):
		return
	var camp: Vector2 = preload("res://core/grid.gd").cell_center((cells as Dictionary)["camp"])
	for kind: Variant in result.keys():
		var name := String(kind)
		if not (name.contains("rock") or name.contains("boulder") or name.contains("scree") or name.contains("stone")) or not (result[kind] is Array):
			continue
		result[kind] = (result[kind] as Array).filter(func(e: Variant) -> bool:
			var at: Vector3 = ((e as Dictionary)["xform"] as Transform3D).origin
			return Vector2(at.x, at.z).distance_to(camp) > CAMP_ROCK_M)
