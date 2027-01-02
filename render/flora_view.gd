# file: render/flora_view.gd
extends RefCounted

const Grid = preload("res://core/grid.gd")
const CAP: float = 50.0
const WET_FEET_M: float = 0.1
const START_CLEAR_M: float = 14.0  # 새 게임의 첫 눈길을 키 큰 떨기나무가 막지 않는다
const SPECIES: Array[String] = ["P04", "P05", "P06", "P02", "P03", "P03_fruit"]

const Footprints = preload("res://world/footprints.gd")
const Region = preload("res://world/region.gd")
const Patches = preload("res://world/scatter_patches.gd")
const KIN := 3  # 강아지풀은 한 포기씩 나지 않고 몇 포기가 모여 난다(m81)

func update(host: Node3D, sim: RefCounted, world: RefCounted, player_xz: Vector2, time_sec: float, assets: Dictionary = {}) -> Dictionary:
	var spread: bool = host != null and host.has_meta("flora_spread")  # 나눠 쓰기는 게임만 켠다
	if host == null or sim == null or world == null:
		return {"ok": false}
	if not is_finite(player_xz.x) or not is_finite(player_xz.y) or not is_finite(time_sec):
		return {"ok": false}
	if not sim.has_method("get_plant_biomass_map") or not sim.has_method("get_state_view") or not sim.has_method("get_weather"):
		return {"ok": false}
	if not world.has_method("height_at"):
		return {"ok": false}
	# 판 번호 하나를 보려고 섬 전체 요약(1~2ms)을 만들게 하지 않는다
	var version: int = int(sim.get_plant_version()) if sim.has_method("get_plant_version") else _version_of(sim.get_state_view())
	var weather: Dictionary = sim.get_weather()
	if typeof(weather) != TYPE_DICTIONARY:
		return {"ok": false}
	var wind: float = 0.0
	var wind_raw: Variant = weather.get("wind_mps", 0.0)
	if typeof(wind_raw) == TYPE_FLOAT or typeof(wind_raw) == TYPE_INT:
		wind = float(wind_raw)
		if not is_finite(wind) or wind < 0.0:
			wind = 0.0
	var lean_max: float = 0.05 * (wind / 10.0)
	var tilt_rad: float = sin(time_sec * 1.6) * lean_max  # 자리 위상이 없는 기준값. 다발별 기울기는 _lean
	var kind_of: Dictionary = {"P04": "grass_seed", "P05": "flower_bell", "P06": "flower_daisy", "P02": "shrub", "P03": "shrub"}
	var usable: Dictionary = {}
	var any_usable: bool = false
	for sid: String in ["P04", "P05", "P06", "P02", "P03"]:
		var found: bool = false
		var kind: String = String(kind_of.get(sid, ""))
		var variants: Variant = assets.get(kind, [])
		if typeof(variants) == TYPE_ARRAY:
			for v: Variant in variants:
				if typeof(v) != TYPE_DICTIONARY:
					continue
				var variant: Dictionary = v
				var lods: Variant = variant.get("lods", [])
				if typeof(lods) == TYPE_ARRAY and not (lods as Array).is_empty() and (lods as Array)[0] is Mesh:
					found = true
					break
		usable[sid] = found
		if found:
			any_usable = true
	if assets.is_empty() or not any_usable:
		return {"ok": false}
	var player_cell: Vector2i = Grid.world_to_cell(player_xz)
	var has_state: bool = host.has_meta("flora_view_state")
	var state: Dictionary = (host.get_meta("flora_view_state") if has_state else {"placements": _empty_placements(), "plant_version": -1, "cell": Vector2i(-999, -999)})
	if not has_state:
		host.set_meta("flora_view_state", state)
	if player_cell.x < 0 or player_cell.y < 0:
		state["placements"] = _empty_placements()
		if version >= 0:
			state["plant_version"] = version
		state["cell"] = player_cell
		host.set_meta("flora_view_state", state)
		_clear_root(host)
		return {"ok": true, "count": 0, "tilt_rad": tilt_rad}
	var version_valid: bool = version >= 0
	# 캐거나 먹힌 직후(판이 바뀜)와 순간 이동(두 칸 넘게)은 나누지 않고 그 프레임에 모두 쓴다
	if spread and has_state:
		var from_cell: Vector2i = state.get("cell", Vector2i(-999, -999))
		if int(state.get("plant_version", -1)) != version or maxi(absi(from_cell.x - player_cell.x), absi(from_cell.y - player_cell.y)) > 1:
			spread = false
	var rooms: Array = Footprints.of(host)  # 다리, 데크, 선착장 위에도 덤불이 나지 않는다
	if int(state.get("rooms", 0)) != rooms.size():  # 시설이 생기거나 없어지면 모두 다시 놓는다
		state["rooms"] = rooms.size()
		state.erase("cells")
		state["plant_version"] = -1
		spread = false
	var need_recompute: bool = not has_state or not version_valid or int(state.get("plant_version", -1)) != version or state.get("cell", Vector2i(-999, -999)) != player_cell
	var placements: Dictionary = {}
	if need_recompute:
		var biomass: Dictionary = sim.get_plant_biomass_map()
		if typeof(biomass) != TYPE_DICTIONARY:
			return {"ok": false}
		var kept: Dictionary = state.get("cells", {})
		if int(state.get("cells_of", 0)) != world.get_instance_id():
			kept = {}
		state["cells_of"] = world.get_instance_id()
		placements = _compute_placements(biomass, world, player_cell, kept, rooms)
		state["cells"] = kept
		if host.has_meta("start_xz"):
			start_at = host.get_meta("start_xz")
			for sid: String in ["P02", "P03"]:
				placements[sid] = (placements[sid] as Array).filter(func(p: Dictionary) -> bool: return Vector2(p["origin"].x, p["origin"].z).distance_to(start_at) > START_CLEAR_M)
		state["placements"] = placements
		state["plant_version"] = (version if version_valid else -1)
		state["cell"] = player_cell
		host.set_meta("flora_view_state", state)
	else:
		placements = state.get("placements", {})
	var count: int = 0
	for sid: String in ["P04", "P05", "P06", "P02", "P03"]:
		if bool(usable.get(sid, false)):
			count += int(placements.get(sid, []).size())
	_render(host, state, placements, lean_max, time_sec, _wind_dir(host), assets, spread)
	return {"ok": true, "count": count, "tilt_rad": tilt_rad}

func _wind_dir(host: Node3D) -> Vector2:
	var now: Variant = host.get_meta("wind_now") if host.has_meta("wind_now") else null
	if now is Dictionary:
		var dir: Variant = (now as Dictionary).get("dir")
		if dir is Vector2 and (dir as Vector2).is_finite() and (dir as Vector2).length() > 0.0001:
			return (dir as Vector2).normalized()
	return Vector2(0.0, 1.0)

func _version_of(view: Dictionary) -> int:
	if not view.has("plant_version"):
		return -1
	var v: Variant = view.get("plant_version")
	if typeof(v) == TYPE_INT:
		return int(v)
	if typeof(v) == TYPE_FLOAT and is_finite(float(v)) and float(v) == floorf(float(v)):
		return int(v)
	return -1

func _empty_placements() -> Dictionary:
	var d: Dictionary = {}
	for sid: String in SPECIES:
		d[sid] = []
	return d

func _make_state() -> Dictionary:
	var mats: Dictionary = {}
	mats["P04"] = _make_material(Color(0.35, 0.6, 0.25))
	mats["P05"] = _make_material(Color(0.85, 0.45, 0.65))
	mats["P06"] = _make_material(Color(0.95, 0.85, 0.45))
	mats["P02"] = _make_material(Color(0.2, 0.5, 0.45))
	mats["P03"] = _make_material(Color(0.45, 0.55, 0.25))
	mats["P03_fruit"] = _make_material(Color(0.9, 0.3, 0.25))
	return {"placements": _empty_placements(), "plant_version": -1, "cell": Vector2i(-999, -999), "mesh": _make_mesh(), "materials": mats}

func _make_material(col: Color) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = col
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

func _make_mesh() -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 0.0, 0.0), Vector3(0.5, 0.0, 0.0), Vector3(0.5, 1.0, 0.0), Vector3(-0.5, 1.0, 0.0), Vector3(0.0, 0.0, -0.5), Vector3(0.0, 0.0, 0.5), Vector3(0.0, 1.0, 0.5), Vector3(0.0, 1.0, -0.5)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, 1.0), Vector3(1.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0)])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0), Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7])
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _height_of(sid: String) -> float:
	match sid:
		"P04": return 0.6  # 강아지풀 20~70cm
		"P05": return 0.65  # 개망초 30~100cm
		"P06": return 0.32  # 닭의장풀 15~50cm
		"P02": return 1.8
		"P03": return 2.0
	return 0.0

## 들풀 한 포기의 크기 몫. 양이 줄면 포기가 하나씩 사라지고, 남은 포기는 제 크기의 절반 아래로 작아지지 않는다(m73).
## 예전에는 네 포기가 모두 6cm 로 줄어 미니어처처럼 보였다. 0 이면 그 포기는 없다
static func herb_size(share: float, k: int, count: int) -> float:
	var left: float = float(count) * minf(share * 1.5, 1.0) - float(k)
	return 0.0 if left <= 0.0 else lerpf(0.60, 1.0, minf(left, 1.0)) * lerpf(0.85, 1.0, share)

## 키 큰 풀밭에 난 들풀은 빛을 좇아 더 높이 자란다(가을강아지풀과 개망초는 1 m 까지). 짧은 풀밭에서는 제 키 그대로다.
## 그대로 두면 이삭이 풀잎 속에 묻혀 강아지풀을 알아볼 수 없었다(m81)
static func stretch(sid: String, at: Vector2) -> float:
	if sid != "P04" and sid != "P05":
		return 1.0
	return lerpf(1.55 if sid == "P04" else 1.4, 1.0, clampf(Patches.lawn(at), 0.0, 1.0))

## 한 포기 곁의 포기들: 자리, 키, 방향. 높이는 그 자리의 기울기로 셈한다
static func kin_of(world: RefCounted, rng: RandomNumberGenerator, origin: Vector3, h: float, w: float, sink: float) -> Array:
	var east: float = (float(world.height_at(Vector2(origin.x + 0.6, origin.z))) - origin.y) / 0.6
	var south: float = (float(world.height_at(Vector2(origin.x, origin.z + 0.6))) - origin.y) / 0.6
	var out: Array = []
	if not is_finite(east) or not is_finite(south):
		return out
	var turn: float = rng.randf() * TAU
	for i: int in KIN:
		var off: Vector2 = Vector2.from_angle(turn + TAU * i / KIN + rng.randf_range(-0.6, 0.6)) * rng.randf_range(0.22, 0.75)
		var share: float = rng.randf_range(0.70, 1.0)
		out.append({"origin": origin + Vector3(off.x, off.x * east + off.y * south, off.y), "height": h * share, "width": w * share, "yaw": rng.randf() * TAU, "sink": sink})
	return out

func _width_of(sid: String) -> float:
	match sid:
		"P04": return 1.2
		"P05": return 0.8
		"P06": return 0.8
		"P02": return 2.4
		"P03": return 2.4
	return 0.0

func _offsets_of(sid: String) -> Array:
	match sid:
		"P04": return [Vector2(-4.0, -4.0), Vector2(4.0, -4.0), Vector2(-4.0, 4.0), Vector2(4.0, 4.0)]
		"P05": return [Vector2(-4.0, 0.0), Vector2(4.0, 0.0)]
		"P06": return [Vector2(0.0, -4.0), Vector2(0.0, 4.0)]
		"P02": return [Vector2(0.0, 0.0)]
		"P03": return [Vector2(0.0, 0.0)]
	return []

static var start_at: Vector2 = Vector2.INF  # 새 게임의 시작 자리(host의 start_xz)

## 다른 동네의 논, 밭, 길에는 들풀과 떨기가 나지 않는다: 해마다 갈고 날마다 밟는 땅이다. 섬에서는 어디나 참
static func grows(at: Vector2) -> bool:
	return not Region.here or not (Region.cover_at(at) in [Region.PADDY, Region.FIELD, Region.PATH])

## 칸의 떨기나무(P03)가 서는 자리(물가에서 옮긴 것은 빼고). 시작 자리 곁이라 안 그리면 INF. 짐승이 눈길을 셀 때 쓴다
static func shrub_spot(cell_id: int) -> Vector2:
	if not _spots.has(cell_id):
		_spots[cell_id] = _shrub_roll(cell_id)
	var spot: Vector2 = _spots[cell_id]
	return Vector2.INF if spot.distance_to(start_at) <= START_CLEAR_M or not grows(spot) else spot

static var _spots: Dictionary = {}  # 칸 -> 자리(칸 번호로만 정해져 바뀌지 않는다)

static func _shrub_roll(cell_id: int) -> Vector2:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = cell_id * 9176 + 4 * 131 + 12345  # P03은 다섯째 종, 한 포기
	return Grid.cell_center(Grid.id_to_cell(cell_id)) + Vector2(rng.randf_range(-2.5, 2.5), rng.randf_range(-2.5, 2.5))

## 이 칸에 물이 가장 많이 찼을 때(만조)의 수면. 물이 없으면 -INF. depth는 칸마다 한 값이라 쓰지 않는다
func _water_top(world: RefCounted, center: Vector2) -> float:
	if not world.has_method("water_at"):
		return -INF
	var w: Dictionary = world.water_at(center, 180, {})
	if String(w.get("kind", "DRY")) != "DRY":
		return float(w.get("surface_y", -INF))
	# 마른 칸도 이웃 물칸의 수면보다 낮은 땅은 잠겨 보인다. 강은 비탈져 있으니 이웃 가운데 가장 낮은 수면을 쓴다
	var low: float = INF
	for side: Vector2 in [Vector2(16, 0), Vector2(-16, 0), Vector2(0, 16), Vector2(0, -16)]:
		w = world.water_at(center + side, 180, {})
		if String(w.get("kind", "DRY")) != "DRY":
			low = minf(low, float(w.get("surface_y", INF)))
	return low if low < INF else -INF

func _dry_spots(world: RefCounted, center: Vector2, top: float, rooms: Array) -> Array:
	var found: Array = []
	for i: int in range(8):
		var at: Vector2 = center + Vector2.from_angle(TAU * i / 8.0) * 6.0
		if top - float(world.height_at(at)) <= 0.0 and (rooms.is_empty() or not Footprints.inside(rooms, at, 0.5)):
			found.append(at)
	return found

## kept: 칸 -> [그 칸의 양, 종마다의 자리]. 한 칸을 옮기면 새로 들어온 칸과 양이 바뀐 칸만 다시 잰다
func _compute_placements(biomass: Dictionary, world: RefCounted, player_cell: Vector2i, kept: Dictionary = {}, rooms: Array = []) -> Dictionary:
	var placements: Dictionary = _empty_placements()
	var species: Array[String] = ["P04", "P05", "P06", "P02", "P03"]
	var used: Dictionary = {}
	for dy: int in range(-3, 4):
		for dx: int in range(-3, 4):
			if dx * dx + dy * dy > 9:
				continue
			var cell: Vector2i = Vector2i(player_cell.x + dx, player_cell.y + dy)
			var cell_id: int = Grid.cell_id(cell)
			if cell_id < 0:
				continue
			var center: Vector2 = Grid.cell_center(cell)
			used[cell_id] = true
			var amounts: Array = []
			for sid: String in species:
				var known: Variant = biomass.get(sid)
				amounts.append(known[cell_id] if typeof(known) == TYPE_PACKED_FLOAT32_ARRAY and cell_id < known.size() else 0.0)
			var before: Variant = kept.get(cell_id)
			if before != null and before[0] == amounts:
				for sid: String in species:
					(placements[sid] as Array).append_array(before[1][sid])
				continue
			var mine: Dictionary = {"P04": [], "P05": [], "P06": [], "P02": [], "P03": []}
			var top: float = _water_top(world, center)
			var shore: Variant = null  # 물에 잠긴 자리가 처음 나왔을 때만 잰다
			for sidx: int in range(species.size()):
				var sid: String = species[sidx]
				if not biomass.has(sid):
					continue
				var arr: Variant = biomass.get(sid)
				if typeof(arr) != TYPE_PACKED_FLOAT32_ARRAY:
					continue
				var data: PackedFloat32Array = arr
				if cell_id >= data.size():
					continue
				var b: float = data[cell_id]
				if b <= 0.0 or not is_finite(b):
					continue
				var scale: float = clampf(b / CAP, 0.1, 1.0)
				var herb: bool = sid == "P04" or sid == "P05" or sid == "P06"
				var offsets: Array = _offsets_of(sid)
				var k: int = 0
				for off: Vector2 in offsets:
					var size: float = herb_size(scale, k, offsets.size()) if herb else scale
					if size <= 0.0:
						break
					var h: float = _height_of(sid) * size
					var w: float = _width_of(sid) * size
					var rng: RandomNumberGenerator = RandomNumberGenerator.new()
					rng.seed = cell_id * 9176 + sidx * 131 + k * 17 + 12345
					var dxj: float = rng.randf_range(-2.5, 2.5)
					var dzj: float = rng.randf_range(-2.5, 2.5)
					var yaw: float = rng.randf_range(0.0, TAU)
					k += 1
					var gxz: Vector2 = center + off + Vector2(dxj, dzj)
					if not rooms.is_empty() and Footprints.inside(rooms, gxz, 0.5):
						continue
					var y: float = float(world.height_at(gxz))
					if not is_finite(y):
						continue
					if top - y > WET_FEET_M:  # 물속이면 같은 칸의 뭍으로 옮긴다. 뭍이 없으면 놓지 않는다
						if shore == null:
							shore = _dry_spots(world, center, top, rooms)
						if (shore as Array).is_empty():
							continue
						gxz = shore[(sidx + k) % (shore as Array).size()] + Vector2(dxj, dzj) * 0.2
						y = float(world.height_at(gxz))
						if not is_finite(y) or top - y > WET_FEET_M:
							continue
					if not grows(gxz):
						continue
					var origin: Vector3 = Vector3(gxz.x, y, gxz.y)
					h *= stretch(sid, gxz)
					var one: Dictionary = {"origin": origin, "height": h, "width": w, "yaw": yaw, "sink": _sink_of(world, gxz, y, h, w)}
					if sid == "P04":
						one["kin"] = kin_of(world, rng, origin, h, w, one["sink"])
					mine[sid].append(one)
			kept[cell_id] = [amounts, mine]
			for sid: String in species:
				(placements[sid] as Array).append_array(mine[sid])
	for old_id: int in kept.keys():
		if not used.has(old_id):
			kept.erase(old_id)
	return placements

## 비탈에서 낮은 쪽 밑동이 뜨는 만큼 그릴 때 내린다(키의 0.4, 0.5 m 까지). 자리(origin)는 그대로다
static func _sink_of(world: RefCounted, at: Vector2, y: float, tall: float, wide: float) -> float:
	var reach: float = minf(wide * 0.35, 1.0)
	var drop: float = 0.0
	for side: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		var low: float = float(world.height_at(at + side * reach))
		if is_finite(low):
			drop = maxf(drop, y - low)
	return clampf(drop - 0.02, 0.0, minf(0.5, tall * 0.4)) if drop > 0.03 else 0.0

func _find_child(parent: Node, name: String) -> Node:
	for child: Node in parent.get_children():
		if child.name == name:
			return child
	return null

func _clear_root(host: Node3D) -> void:
	var root: Node = _find_child(host, "FloraView")
	if root != null:
		for child: Node in root.get_children():
			root.remove_child(child)
			child.queue_free()

func _render(host: Node3D, state: Dictionary, placements: Dictionary, lean_max: float, time_sec: float, wind_dir: Vector2, assets: Dictionary, spread: bool = false) -> void:
	# 흔들림은 초당 20번이면 눈에 같다. 심은 것과 바람이 그대로면 그 사이 프레임은 아무것도 다시 쓰지 않는다
	var seen: Variant = state.get("drawn")
	if not spread and seen is Array and is_same(seen[0], placements) and absf(time_sec - float(seen[1])) < 0.05 and seen[2] == lean_max and seen[3] == wind_dir and is_same(seen[4], assets) and is_instance_valid(seen[5]) and host.get_node_or_null("FloraView") == seen[5]:
		return
	var root: Node3D = _find_child(host, "FloraView") as Node3D
	var turns: Array = ["P04", "P05", "P06", "P02", "P03"]
	if spread and root != null:
		turns = _turns(state, placements, time_sec, assets)
		if turns.is_empty():
			return
	if root == null:
		root = Node3D.new()
		root.name = "FloraView"
		root.transform = Transform3D.IDENTITY
		host.add_child(root)
	else:
		root.transform = Transform3D.IDENTITY
	var packed: Dictionary = state.get("packed", {})
	var kind_of: Dictionary = {"P04": "grass_seed", "P05": "flower_bell", "P06": "flower_daisy", "P02": "shrub", "P03": "shrub"}
	var turn_at: Dictionary = state.get("turn_at", {})
	state["turn_at"] = turn_at
	for sid: String in turns:
		var all: Array = placements.get(sid, [])
		turn_at[sid] = [all, time_sec, assets]
		var meshes: Array[Mesh] = []
		var heights: Array[float] = []
		var kind: String = String(kind_of.get(sid, ""))
		var variants: Variant = assets.get(kind, [])
		if typeof(variants) == TYPE_ARRAY:
			for v: Variant in variants:
				if typeof(v) != TYPE_DICTIONARY:
					continue
				var candidate: Dictionary = v
				var lods: Variant = candidate.get("lods", [])
				if typeof(lods) == TYPE_ARRAY and not (lods as Array).is_empty() and (lods as Array)[0] is Mesh:
					meshes.append((lods as Array)[0] as Mesh)
					var h_raw: Variant = candidate.get("height", 1.0)
					if (typeof(h_raw) == TYPE_FLOAT or typeof(h_raw) == TYPE_INT) and is_finite(float(h_raw)) and float(h_raw) > 0.0:
						heights.append(float(h_raw))
					else:
						heights.append(1.0)
		var groups: Array = []
		for n: int in meshes.size():
			groups.append([])
		if not meshes.is_empty():
			var start: int = 1 if sid == "P03" else 0
			for p: Dictionary in all:
				var at: Vector3 = p.get("origin")
				var cell_id: int = Grid.cell_id(Grid.world_to_cell(Vector2(at.x, at.z)))
				groups[posmod(cell_id + start, meshes.size())].append(p)
				var near: Array = p.get("kin", [])
				for i: int in near.size():  # 곁의 포기는 다른 모양으로
					groups[posmod(cell_id + start + i + 1, meshes.size())].append(near[i])
		for child: Node in root.get_children():
			var label: String = String(child.name)
			if label.begins_with(sid + "_") and label.trim_prefix(sid + "_").is_valid_int() and int(label.trim_prefix(sid + "_")) >= meshes.size():
				root.remove_child(child)
				child.queue_free()
				if packed.erase(label):
					state["packed"] = packed
		if meshes.is_empty():
			var stale: Node = _find_child(root, sid)
			if stale != null:
				root.remove_child(stale)
				stale.queue_free()
				if packed.erase(sid):
					state["packed"] = packed
		for n: int in meshes.size():
			var list: Array = groups[n]
			var variant_mesh: Mesh = meshes[n]
			var variant_height: float = heights[n]
			var node_name: String = sid if n == 0 else sid + "_" + str(n)
			var node: Node = _find_child(root, node_name)
			if list.is_empty():
				if node != null:
					root.remove_child(node)
					node.queue_free()
				if packed.erase(node_name):
					state["packed"] = packed
				continue
			var mmi: MultiMeshInstance3D = node as MultiMeshInstance3D
			if mmi == null:
				mmi = MultiMeshInstance3D.new()
				mmi.name = node_name
				mmi.transform = Transform3D.IDENTITY
				root.add_child(mmi)
			else:
				mmi.transform = Transform3D.IDENTITY
			# 자리와 크기는 심은 것이 바뀔 때만 다시 만들고, 매 프레임에는 바람에 기우는 값만 고친다.
			var kept: Dictionary = packed.get(node_name, {})
			var fresh: bool = kept.is_empty() or mmi.multimesh == null or not is_same(kept.get("source"), all) or int(kept.get("variants", -1)) != meshes.size() or kept["mesh"] != variant_mesh or kept["mm"] != mmi.multimesh or float(kept["tall"]) != variant_height
			if fresh:
				kept = _pack(list, variant_mesh, variant_height)
				kept["source"] = all
				kept["variants"] = meshes.size()
				packed[node_name] = kept
				state["packed"] = packed
			elif lean_max < 0.0003 and float(kept["lean"]) < 0.0003:
				continue  # 바람이 없고 이미 서 있으면 다시 쓰지 않는다
			kept["lean"] = lean_max
			var data: PackedFloat32Array = _lean(kept, lean_max, time_sec, wind_dir)
			var mm: MultiMesh = kept["mm"]
			mm.buffer = data
			mm.set_meta("trace_buffer", data)
			if fresh:
				mmi.multimesh = mm
				mmi.material_override = null
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	state["drawn"] = [placements, time_sec, lean_max, wind_dir, assets, root]

## 이번 프레임에 다시 쓸 종. 다섯 종을 한 프레임에 몰아 쓰지 않고, 저마다 초당 20번이 되게 나눠 맡는다.
## 심은 것이 바뀐 종이 먼저다(그동안은 앞의 것이 그대로 보인다)
func _turns(state: Dictionary, placements: Dictionary, time_sec: float, assets: Dictionary) -> Array:
	var turn_at: Dictionary = state.get("turn_at", {})
	var passed: float = absf(time_sec - float(state.get("turn_clock", time_sec)))
	state["turn_clock"] = time_sec
	var rows: Array = []
	for sid: String in ["P04", "P05", "P06", "P02", "P03"]:
		var last: Variant = turn_at.get(sid)
		var fresh: bool = last == null or not is_same(last[0], placements.get(sid)) or not is_same(last[2], assets)
		if fresh or absf(time_sec - float(last[1])) >= 0.04:
			rows.append([0 if fresh else 1, 0.0 if last == null else float(last[1]), sid])
	rows.sort()
	return rows.slice(0, clampi(ceili(passed * 5.0 / 0.05), 1, 5)).map(func(row: Array) -> String: return row[2])


func _pack(list: Array, mesh: Mesh, tall: float) -> Dictionary:
	var data: PackedFloat32Array = PackedFloat32Array()
	data.resize(list.size() * 12)
	var turn: PackedVector3Array = PackedVector3Array()
	for p: Dictionary in list:
		var origin: Vector3 = p.get("origin")
		var high: Variant = p.get("height", 0.0)
		var yaw_raw: Variant = p.get("yaw", 0.0)
		var s: float = 0.0
		if (high is float or high is int) and is_finite(float(high)):
			s = float(high) / tall
		var yaw: float = 0.0
		if (yaw_raw is float or yaw_raw is int) and is_finite(float(yaw_raw)):
			yaw = float(yaw_raw)
		var k: int = turn.size() * 12
		turn.append(Vector3(sin(yaw) * s, cos(yaw) * s, s))
		data[k] = cos(yaw) * s
		data[k + 3] = origin.x
		data[k + 7] = origin.y - float(p.get("sink", 0.0))
		data[k + 8] = -sin(yaw) * s
		data[k + 11] = origin.z
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = false
	mm.use_custom_data = false
	mm.instance_count = list.size()
	mm.mesh = mesh
	return {"list": list, "mesh": mesh, "tall": tall, "mm": mm, "data": data, "turn": turn, "lean": 0.0}


# 바람 방향으로 눕히고, 위상이 along만큼 늦어 24m 파장의 결이 바람 쪽으로 흘러간다.
# 다발 변환 = 수평축(wind.y, 0, -wind.x) 둘레 기울기 * yaw * 크기
func _lean(kept: Dictionary, lean_max: float, time_sec: float, wind_dir: Vector2) -> PackedFloat32Array:
	var data: PackedFloat32Array = kept["data"]
	var ax: float = wind_dir.y
	var az: float = -wind_dir.x
	var clock: float = time_sec * 1.6
	var per_meter: float = TAU / 24.0
	var k: int = 0
	for v: Vector3 in kept["turn"]:
		var tilt: float = sin(clock - per_meter * (data[k + 3] * wind_dir.x + data[k + 11] * wind_dir.y)) * lean_max
		var c: float = cos(tilt)
		var si: float = sin(tilt)
		var t: float = 1.0 - c
		var r00: float = c + ax * ax * t
		var r02: float = ax * az * t
		var r22: float = c + az * az * t
		var ss: float = v.x
		var cs: float = v.y
		data[k] = r00 * cs - r02 * ss
		data[k + 1] = -az * si * v.z
		data[k + 2] = r00 * ss + r02 * cs
		data[k + 4] = az * si * cs + ax * si * ss
		data[k + 5] = c * v.z
		data[k + 6] = az * si * ss - ax * si * cs
		data[k + 8] = r02 * cs - r22 * ss
		data[k + 9] = ax * si * v.z
		data[k + 10] = r02 * ss + r22 * cs
		k += 12
	return data
