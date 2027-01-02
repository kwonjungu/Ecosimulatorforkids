# file: world/scatter_story.gd
# 까닭이 있는 자리에만 놓는 배경(12-31 5_scenery_fill): 죽은 나무와 떨어진 가지, 밀물선의 다시마와 자갈, 썰물에 드러나는 홍합 바위,
# 개울의 디딤돌, 꼭대기의 돌무더기 하나, 바다 선바위 셋. 흩뿌림(scatter.gd)이 끝난 결과에 덧붙이며 난수를 따로 써서 앞의 자리는 그대로다
extends RefCounted

const EBB_MIN := 540
const HIGH_MIN := 180
const DAY_MIN := 720

static var _lock := Mutex.new()
static var _marks: Dictionary = {}  # 세계 -> {"summit": Vector2, "stacks": [Vector2]}

var _world: RefCounted
var _assets: Dictionary
var _result: Dictionary
var _keep: Array
var _rng := RandomNumberGenerator.new()
var _turn: Dictionary = {}  # 종류 -> 다음 조각 번호. 곁에 놓인 것끼리 같은 조각이 되지 않는다
var _origin: Vector2

func add(world: RefCounted, chunk: Vector2i, result: Dictionary, assets: Dictionary, seed_value: int, keep: Array) -> void:
	_world = world
	_assets = assets
	_result = result
	_keep = keep
	_turn = {}
	_rng.seed = absi(seed_value) * 7919 + chunk.x * 613 + chunk.y * 101 + 5
	_origin = Vector2(-1024.0 + float(chunk.x) * 64.0, -1024.0 + float(chunk.y) * 64.0)
	var here: Dictionary = {}
	for gy in 4:
		for gx in 4:
			here[String(world.biome_at(_origin + Vector2(gx * 16.0 + 8.0, gy * 16.0 + 8.0)))] = true
	if here.has("LOWLAND_FOREST"):
		_forest()
	if here.has("MEADOW"):
		_meadow()
	if here.has("BEACH"):
		_beach()
	if here.has("ROCKY_SHORE"):
		_mussels()
	if here.has("FRESHWATER") or here.has("ESTUARY") or result.has("reed_bed"):
		_fresh()
	if here.has("LOWLAND_FOREST"):
		preload("res://world/scatter_slope.gd").edge(world, _origin, result, assets, seed_value, keep)
	_landmarks()
	preload("res://world/scatter_settle.gd").apply(world, _origin, result, assets)
	if here.has("RIDGE"):
		preload("res://world/scatter_slope.gd").add(world, _origin, result, assets, seed_value, keep)

func _has(kind: String) -> bool:
	return _assets.get(kind) is Array and not (_assets[kind] as Array).is_empty()

func _random() -> Vector2:
	return _origin + Vector2(_rng.randf_range(0.0, 64.0), _rng.randf_range(0.0, 64.0))

## 보이는 바닥 위의 물 깊이. 물이 없으면 0 아래
func _water(pos: Vector2, minute: int) -> float:
	var w: Dictionary = _world.water_at(pos, minute, {})
	if float(w.get("depth", 0.0)) <= 0.0 or not w.has("surface_y"):
		return -1.0
	return float(w["surface_y"]) - float(_world.height_at(pos))

func _wet(pos: Vector2, minute: int) -> bool:
	return _water(pos, minute) > 0.05

func _grad(pos: Vector2) -> Vector2:
	var h: float = _world.height_at(pos)
	return Vector2(float(_world.height_at(pos + Vector2(1, 0))) - h, float(_world.height_at(pos + Vector2(0, 1))) - h)

func _blocked(pos: Vector2) -> bool:
	for ko: Variant in _keep:
		if ko is Rect2 and (ko as Rect2).has_point(pos):
			return true
	return false

## 하나 놓는다. yaw가 NAN이면 아무 쪽. 놓았으면 참
func _put(kind: String, pos: Vector2, scale_min: float, scale_max: float, sink: float, lean: float, range_m: float, yaw: float = NAN, slope_max: float = 35.0) -> bool:
	if not _has(kind) or _blocked(pos):
		return false
	var grad: Vector2 = _grad(pos)
	if rad_to_deg(atan(grad.length())) > slope_max:
		return false
	var variants: Array = _assets[kind]
	var index: int = int(_turn.get(kind, _rng.randi_range(0, variants.size() - 1)))
	_turn[kind] = (index + 1) % variants.size()
	var s: float = _rng.randf_range(scale_min, scale_max)
	if is_nan(yaw):
		yaw = _rng.randf_range(0.0, TAU)
	var tilt := Basis()
	if grad.length() > 0.001 and lean > 0.0:
		tilt = Basis(Vector3(-grad.y, 0.0, grad.x).normalized(), atan(grad.length()) * lean)
	var height: float = float((variants[index] as Dictionary).get("height", 0.0))
	var at := Vector3(pos.x, float(_world.height_at(pos)) - height * s * sink, pos.y)
	if not _result.has(kind):
		_result[kind] = []
	(_result[kind] as Array).append({"variant": index, "xform": Transform3D(tilt * Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3.ONE * s), at), "custom": Color(_rng.randf(), _rng.randf(), _rng.randf(), range_m / 100.0)})
	return true

## 이미 놓인 것의 자리
func _spots(kind: String) -> Array:
	return (_result.get(kind, []) as Array).map(func(row: Dictionary) -> Vector2:
		var o: Vector3 = (row["xform"] as Transform3D).origin
		return Vector2(o.x, o.z))

func _beside(at: Vector2, near: float, far: float) -> Vector2:
	return at + Vector2.from_angle(_rng.randf_range(0.0, TAU)) * _rng.randf_range(near, far)

func _land(pos: Vector2, biome: String) -> bool:
	return String(_world.biome_at(pos)) == biome and not _wet(pos, HIGH_MIN)

## 숲: 선 채로 죽은 나무 둘레에 떨어진 가지, 소나무 밑의 솔방울, 큰 나무 밑의 삭정이. 1 m 짜리 솔잎 봉분과 거미 다리 같은 뿌리 더미는 우리 숲에 없어 뺐다(m83)
func _forest() -> void:
	# 낙엽, 솔잎, 잔가지는 나무 밑부터 짙게: 줄기마다 한 장, 셋에 하나는 곁에 한 장 더
	var litter := 0
	for trunk: String in ["tree_conifer", "tree_broad"]:
		for stem: Vector2 in _spots(trunk):
			if litter >= 90:
				break
			for k in (2 if _rng.randf() < 0.35 else 1):
				var at: Vector2 = _beside(stem, 0.0 if k == 0 else 1.2, 0.5 if k == 0 else 2.6)
				if _land(at, "LOWLAND_FOREST") and _put("litter_patch", at, 0.8, 1.25, 0.0, 1.0, 40.0):
					litter += 1
	for i in 2:
		var at: Vector2 = _random()
		if _rng.randf() < 0.6 and _land(at, "LOWLAND_FOREST") and _put("dead_snag", at, 0.85, 1.2, 0.04, 0.15, 260.0, NAN, 28.0):
			for k in 3:
				_put("fallen_branches", _beside(at, 1.2, 3.2), 0.8, 1.25, 0.1, 0.9, 50.0)
	for stem: Array in [["tree_conifer", "cones_acorns", 3, 0.7, 2.4], ["tree_broad", "fallen_branches", 3, 1.0, 2.6], ["mossy_stump", "fallen_branches", 3, 0.8, 1.8]]:
		var from: Array = _spots(stem[0])
		for i in mini(stem[2], from.size()):
			var at: Vector2 = _beside(from[_rng.randi_range(0, from.size() - 1)], stem[3], stem[4])
			if _land(at, "LOWLAND_FOREST"):
				_put(stem[1], at, 0.75, 1.2, 0.12, 0.85, 60.0)

## 풀밭: 흙에서 솟은 돌무리, 땅 파는 짐승이 쌓은 흙더미 두셋
func _meadow() -> void:
	for i in 3:
		var at: Vector2 = _random()
		if _land(at, "MEADOW"):
			_put("meadow_stones", at, 0.75, 1.35, 0.25, 0.8, 70.0)
	if _rng.randf() < 0.45:
		var nest: Vector2 = _random()
		if _land(nest, "MEADOW"):
			for i in _rng.randi_range(2, 4):
				_put("earth_mound", _beside(nest, 0.3, 2.2), 0.7, 1.3, 0.12, 0.9, 55.0)

## 바닷가 밀물선. 이 섬의 모래밭은 만조에 다 잠기므로, 낮에 마른 모래의 윗자락(바다가 마지막에 닿는 높이)을 따라 밀려온 것이 남는다
const STRAND_LOW := 0.08
const STRAND_HIGH := 0.45

func _beach() -> void:
	var placed := {"kelp_heap": 0, "pebble_band": 0}
	for i in 220:
		var at: Vector2 = _random()
		var h: float = _world.height_at(at)
		if h < STRAND_LOW or h > STRAND_HIGH or String(_world.biome_at(at)) != "BEACH" or _wet(at, DAY_MIN):
			continue
		var grad: Vector2 = _grad(at)
		var along: float = -atan2(grad.x, -grad.y) + _rng.randf_range(-0.3, 0.3) if grad.length() > 0.001 else NAN
		var kind: String = "kelp_heap" if placed["kelp_heap"] <= placed["pebble_band"] else "pebble_band"
		if int(placed[kind]) < 5 and not _spots(kind).any(func(p: Vector2) -> bool: return p.distance_squared_to(at) < 9.0):
			if _put(kind, at, 0.8, 1.3, 0.15, 0.9, 60.0, along, 18.0):
				placed[kind] = int(placed[kind]) + 1
	if _rng.randf() < 0.25:
		for i in 30:
			var at: Vector2 = _random()
			if _world.height_at(at) > STRAND_LOW and _wet(at, HIGH_MIN) and not _wet(at, DAY_MIN) and String(_world.biome_at(at)) == "BEACH" and _put("drift_posts", at, 0.85, 1.15, 0.1, 0.2, 130.0, NAN, 12.0):
				break

## 썰물(540분)에 드러나고 만조(180분)에 잠기는 바위 자리
func _mussels() -> void:
	var count := 0
	for i in 160:
		var at: Vector2 = _random()
		if count >= 4:
			return
		if String(_world.biome_at(at)) == "ROCKY_SHORE" and _wet(at, HIGH_MIN) and not _wet(at, EBB_MIN):
			if not _spots("mussel_rock").any(func(p: Vector2) -> bool: return p.distance_squared_to(at) < 6.0):
				if _put("mussel_rock", at, 0.7, 1.3, 0.25, 0.6, 90.0, NAN, 50.0):
					count += 1

func _sea(pos: Vector2) -> bool:
	return String((_world.water_at(pos, HIGH_MIN, {}) as Dictionary).get("kind", "")) == "OCEAN"

## 민물: 갈대 밑의 마른 줄기, 물가의 고마리와 골풀, 얕은 개울의 디딤돌, 가장자리에 가라앉은 통나무
func _fresh() -> void:
	var reeds: Array = _spots("reed_bed")
	for i in mini(5, reeds.size()):
		var at: Vector2 = _beside(reeds[_rng.randi_range(0, reeds.size() - 1)], 0.8, 2.5)
		if not _wet(at, DAY_MIN):
			_put("reed_litter", at, 0.8, 1.3, 0.1, 0.9, 50.0)
	var marigolds := 0
	var stones := false
	var log_done: bool = _rng.randf() > 0.5
	for i in 260:
		var at: Vector2 = _random()
		var biome: String = _world.biome_at(at)
		if biome == "BEACH" or biome == "ROCKY_SHORE" or _sea(at):
			continue
		var w: Dictionary = _world.water_at(at, DAY_MIN, {})
		var depth: float = _water(at, DAY_MIN)
		if depth <= 0.05:
			if marigolds < 6 and depth > -0.5 and range(4).any(func(d: int) -> bool: return _wet(at + Vector2.from_angle(TAU * d / 4.0) * 1.5, DAY_MIN) and not _sea(at + Vector2.from_angle(TAU * d / 4.0) * 1.5)):
				for k in 3:
					var by: Vector2 = _beside(at, 0.2, 0.9)
					if not _wet(by, DAY_MIN) and _put("marsh_plant", by, 0.8, 1.2, 0.08, 0.7, 45.0):
						marigolds += 1
		elif not stones and String(w.get("kind", "")) == "RIVER" and depth < 0.14 and biome != "ESTUARY" and not near_sea(at):
			var across := 0.0  # 디딤돌 줄(x축)은 가까운 마른 땅 쪽으로 놓는다
			for d in 8:
				if not _wet(at + Vector2.from_angle(TAU * d / 8.0) * 2.5, DAY_MIN):
					across = -TAU * d / 8.0
					stones = _put("stepping_stones", at, 0.95, 1.15, 0.1, 0.0, 70.0, across)
					break
		elif not log_done and depth > 0.3 and depth < 0.9 and not near_sea(at):
			log_done = _put("sunken_log", at, 0.8, 1.1, 0.12, 0.0, 120.0, NAN, 40.0)

func near_sea(pos: Vector2) -> bool:
	return range(8).any(func(d: int) -> bool: return _sea(pos + Vector2.from_angle(TAU * d / 8.0) * 30.0))

## 섬에 몇 없는 것: 가장 높은 곳의 돌무더기 하나, 바위 해안 앞 선바위 셋. 섬을 한 번만 훑는다
func _marks_of() -> Dictionary:
	var id: int = _world.get_instance_id()
	_lock.lock()
	if not _marks.has(id):
		var top := -INF
		var summit := Vector2.INF
		var coast: Array = []
		for gy in 128:
			for gx in 128:
				var at := Vector2(-1016.0 + gx * 16.0, -1016.0 + gy * 16.0)
				var h: float = _world.height_at(at)
				if h > top:
					top = h
					summit = at
				if String(_world.biome_at(at)) == "ROCKY_SHORE":
					coast.append(at)
		var best := summit
		for gy in 33:  # 가장 높은 눈금 둘레를 1m로 다시
			for gx in 33:
				var at: Vector2 = summit + Vector2(gx - 16, gy - 16)
				if float(_world.height_at(at)) > top:
					top = float(_world.height_at(at))
					best = at
		var stacks: Array = []
		for k in coast.size():
			var from: Vector2 = coast[(k * 37) % coast.size()]
			if stacks.size() >= 3:
				break
			if stacks.any(func(p: Vector2) -> bool: return p.distance_to(from) < 220.0):
				continue
			for d in 8:
				var out: Vector2 = from + Vector2.from_angle(TAU * d / 8.0) * 18.0
				var deep: float = _water(out, EBB_MIN)
				if deep > 0.3 and deep < 2.5 and _sea(out):
					stacks.append(out)
					break
		_marks[id] = {"summit": best, "stacks": stacks}
	var found: Dictionary = _marks[id]
	_lock.unlock()
	return found

func _inside(pos: Vector2) -> bool:
	return pos.x >= _origin.x and pos.x < _origin.x + 64.0 and pos.y >= _origin.y and pos.y < _origin.y + 64.0

func _landmarks() -> void:
	if not (_has("summit_cairn") or _has("sea_stack")):
		return
	var marks: Dictionary = _marks_of()
	if _inside(marks["summit"]):
		_put("summit_cairn", marks["summit"], 1.6, 1.6, 0.05, 0.0, 420.0, NAN, 80.0)
	for at: Vector2 in marks["stacks"]:
		if _inside(at):
			_put("sea_stack", at, 0.9, 1.25, 0.12, 0.0, 420.0, NAN, 80.0)
