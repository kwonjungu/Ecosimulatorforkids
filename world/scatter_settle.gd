# 흩뿌린 뒤의 마지막 손질(6_t13). 난수를 쓰지 않아 남는 것의 자리는 그대로다.
# 나무를 뚫은 돌, 절반 넘게 묻힌 돌, 바닷물 곁의 민물 풀, 그리는 물에 잠긴 뭍 풀은 뺀다. 비탈의 큰 나무는 뿌리목이 뜨는 만큼 내린다.
extends RefCounted

const STONES: PackedStringArray = ["stone", "rock", "boulder", "cliff_rock", "stream_stones", "scree", "rock_slab", "lichen_rock"]
const SAPLINGS: PackedStringArray = ["sapling_conifer", "sapling_broad"]
const FLOWERS: PackedStringArray = ["flower_white", "flower_daisy", "flower_buttercup", "flower_bell", "flower_blue", "flower_mixed"]
const WIDE: PackedStringArray = ["forest_patch", "sward_low", "sward_dry", "bracket_log", "reed_bed", "sapling_conifer"]  # 넓게 퍼진 것: 낮은 쪽에 맞춘다
const TREES: PackedStringArray = ["tree_conifer", "tree_broad", "wind_pine", "willow_old", "willow_young"]
const FRESH: PackedStringArray = ["cattail", "reed", "reed_bed", "marsh_plant", "marsh_marigold"]
const WET_OK: PackedStringArray = ["lily_pads", "lily_flower", "duckweed", "pond_weed", "kelp", "reed", "reed_bed", "cattail", "marsh_plant", "sea_stack", "stepping_stones", "sunken_log", "drift_posts", "shells", "wrack_line", "kelp_heap", "pebble_band", "driftwood_log", "driftwood_small", "driftwood_root", "log", "stone", "rock", "boulder", "cliff_rock", "stream_stones", "scree", "rock_slab", "lichen_rock", "sea_rock", "tide_pool_rock", "beach_stones", "mussel_rock", "standing_stone", "meadow_stones", "clump"]
const ROOT_M := 0.45  # 크기 1 인 나무의 뿌리목 반지름


static func apply(world: Object, origin: Vector2, result: Dictionary, assets: Dictionary) -> void:
	var trunks := PackedVector2Array()
	for kind: String in TREES:
		for row: Dictionary in result.get(kind, []):
			var xf: Transform3D = row["xform"]
			var at := Vector2(xf.origin.x, xf.origin.z)
			trunks.append(at)
			var reach: float = ROOT_M * xf.basis.x.length()
			var drop: float = 0.0
			for i: int in 4:
				var rim: Vector2 = at + Vector2.from_angle(TAU * i / 4.0) * reach
				drop = maxf(drop, xf.origin.y - float(world.height_at(rim)))
			xf.origin.y -= minf(drop, 0.35)
			row["xform"] = xf
	for kind: String in ["scree", "stream_stones"]:  # 비탈의 자갈은 땅 기울기를 따라 눕고 절반 넘게 묻히지 않는다
		for row: Dictionary in result.get(kind, []):
			_lay(world, row, assets.get(kind, []), kind == "scree")
	for kind: String in STONES:
		if result.has(kind):
			result[kind] = (result[kind] as Array).filter(func(row: Dictionary) -> bool: return _stone_fits(world, row, assets.get(kind, []), trunks))
	for kind: String in FRESH:
		if result.has(kind):
			result[kind] = (result[kind] as Array).filter(func(row: Dictionary) -> bool: return not _sea_within(world, _at(row), 20.0))
	for kind: String in SAPLINGS:  # 큰 나무나 앞선 어린나무와 한 줄기처럼 겹친 것
		if result.has(kind):
			var kept: Array = []
			for row: Dictionary in result[kind]:
				var at: Vector2 = _at(row)
				if not _near(trunks, at, 0.4):
					trunks.append(at)
					kept.append(row)
			result[kind] = kept
	var adults := PackedVector2Array()
	for kind: String in TREES:
		for row: Dictionary in result.get(kind, []):
			adults.append(_at(row))
	for kind: String in FLOWERS:  # 줄기 밑 깊은 그늘
		if result.has(kind):
			result[kind] = (result[kind] as Array).filter(func(row: Dictionary) -> bool: return not _near(adults, _at(row), 1.5))
	for kind: String in WIDE:
		for row: Dictionary in result.get(kind, []):
			_lower(world, row, assets.get(kind, []))
	_slabs(world, result, assets.get("rock_slab", []))
	_tussocks(world, result, assets)
	result.erase("lily_flower")  # m88: 섬은 10월 초다. 수련 꽃은 9월에 지고 잎만 남는다. 다 놓은 뒤에 걷어 다른 것의 자리는 그대로다
	if not _any_water(world, origin):
		return
	for kind: String in result.keys():
		if not WET_OK.has(kind):
			result[kind] = (result[kind] as Array).filter(func(row: Dictionary) -> bool: return _depth(world, _at(row)) <= 0.1)


static func _near(points: PackedVector2Array, at: Vector2, reach: float) -> bool:
	for p: Vector2 in points:
		if p.distance_squared_to(at) < reach * reach:
			return true
	return false


## 밑 둘레에서 가장 낮은 땅에 맞춰 내린다(키의 0.3, 0.25 m 까지)
static func _lower(world: Object, row: Dictionary, variants: Array) -> void:
	var index: int = int(row["variant"])
	if index >= variants.size():
		return
	var xf: Transform3D = row["xform"]
	var reach: float = minf(float((variants[index] as Dictionary).get("radius", 0.0)) * xf.basis.x.length() * 0.7, 1.0)
	var tall: float = float((variants[index] as Dictionary).get("height", 0.0)) * xf.basis.y.length()
	var drop: float = 0.0
	for i: int in 4:
		var rim: Vector3 = xf.basis.orthonormalized() * (Vector3(cos(TAU * i / 4.0), 0.0, sin(TAU * i / 4.0)) * reach)
		drop = maxf(drop, xf.origin.y + rim.y - float(world.height_at(Vector2(xf.origin.x + rim.x, xf.origin.z + rim.z))))
	xf.origin.y -= minf(drop, minf(0.25, tall * 0.3))
	row["xform"] = xf


static func _lay(world: Object, row: Dictionary, variants: Array, fan: bool = false) -> void:
	var index: int = int(row["variant"])
	if index >= variants.size():
		return
	var entry: Dictionary = variants[index]
	var tip := Vector3(0.0, float(entry.get("height", 0.0)), 0.0)  # 윗면 가운데(기울면 이 자리의 높이가 달라진다)
	var lods: Array = entry.get("lods", [])
	if not lods.is_empty() and lods[0] is Mesh:
		var box: AABB = (lods[0] as Mesh).get_aabb()
		tip = Vector3(box.get_center().x, box.end.y, box.get_center().z)
	var xf: Transform3D = row["xform"]
	var at := Vector2(xf.origin.x, xf.origin.z)
	var ground: float = world.height_at(at)
	var tall: float = tip.y * xf.basis.y.length()
	if tall <= 0.0:
		return
	var normal := Vector3(ground - float(world.height_at(at + Vector2(0.5, 0.0))), 0.5, ground - float(world.height_at(at + Vector2(0.0, 0.5)))).normalized()
	# 비탈에서 수평인 무더기는 위쪽이 묻혀 돌 머리 한 줄(염주)만 남는다. 윗면 가운데가 보여도 눕힌다
	var sloped: bool = normal.y < 0.995
	if not sloped and (xf * tip).y - ground >= tall * 0.5:
		return
	if fan and sloped:  # 자갈 모델은 +Z 로 굴러 모인다. 그쪽을 비탈 아래로
		xf.basis = Basis(Vector3.UP, atan2(normal.x, normal.z)).scaled(xf.basis.get_scale())
	var up: Vector3 = xf.basis.y.normalized()
	if up.angle_to(normal) > 0.01:
		xf.basis = Basis(Quaternion(up, normal)) * xf.basis
	if sloped:
		xf.origin.y = ground - 0.02  # 모델 돌은 제 높이의 일부가 이미 원점 아래다
	else:
		xf.origin.y += maxf(0.0, tall * 0.55 - ((xf * tip).y - ground))
	row["xform"] = xf


static func _at(row: Dictionary) -> Vector2:
	var o: Vector3 = (row["xform"] as Transform3D).origin
	return Vector2(o.x, o.z)


## 그리는 물이 보이는 땅 위로 덮는 깊이
static func _depth(world: Object, at: Vector2) -> float:
	var w: Dictionary = world.water_at(at, 720, {})
	if float(w.get("depth", 0.0)) <= 0.05 or not w.has("surface_y"):
		return 0.0
	return float(w["surface_y"]) - float(world.height_at(at))


static func _any_water(world: Object, origin: Vector2) -> bool:
	for gy in 9:
		for gx in 9:
			if float((world.water_at(origin + Vector2(gx, gy) * 8.0, 720, {}) as Dictionary).get("depth", 0.0)) > 0.05:
				return true
	return false


static func _sea_within(world: Object, at: Vector2, reach: float) -> bool:
	for far: float in [0.0, reach * 0.5, reach]:
		for i: int in 8:
			var w: Dictionary = world.water_at(at + Vector2.from_angle(TAU * i / 8.0) * far, 720, {})
			if String(w.get("kind", "")) == "OCEAN" and float(w.get("depth", 0.0)) > 0.0:
				return true
	return false


static func _stone_fits(world: Object, row: Dictionary, variants: Array, trunks: PackedVector2Array) -> bool:
	var index: int = int(row["variant"])
	if index >= variants.size():
		return true
	var xf: Transform3D = row["xform"]
	var at := Vector2(xf.origin.x, xf.origin.z)
	var radius: float = float((variants[index] as Dictionary).get("radius", 0.0)) * xf.basis.x.length()
	if radius > 0.25:
		for trunk: Vector2 in trunks:
			if at.distance_to(trunk) < radius * 0.8:
				return false
	var tall: float = float((variants[index] as Dictionary).get("height", 0.0)) * xf.basis.y.length()
	return tall <= 0.0 or xf.origin.y + tall - float(world.height_at(at)) >= tall * 0.45


## 4_t32. 판 바위는 비탈에 박힌 박리면이다: 결(+X)은 내리막, 면은 비탈과 나란히, 가장자리가 뜨면 그만큼 묻는다
static func _slabs(world: Object, result: Dictionary, variants: Array) -> void:
	if not result.has("rock_slab"):
		return
	var kept: Array = []
	for row: Dictionary in result["rock_slab"]:
		var index: int = int(row["variant"])
		if index >= variants.size():
			kept.append(row)
			continue
		var xf: Transform3D = row["xform"]
		var at := Vector2(xf.origin.x, xf.origin.z)
		var size: float = xf.basis.x.length()
		var radius: float = float((variants[index] as Dictionary).get("radius", 0.0))
		var normal: Vector3 = _normal(world, at, 1.5)
		var down := Vector2(normal.x, normal.z)
		if down.length() > 0.08:  # 평지에서는 놓인 방향 그대로
			var ahead := Vector3(down.x, 0.0, down.y).normalized()
			ahead = (ahead - normal * ahead.dot(normal)).normalized()
			xf.basis = Basis(ahead, normal, ahead.cross(normal)).scaled_local(Vector3.ONE * size)
		# 판의 밑변(땅 밑 34cm까지)과 아래로 떨어진 조각 자리. 목록의 radius는 판의 반지름(조각은 뺌)
		xf.origin.y = float(world.height_at(at)) - 0.03 * size
		var gap: float = -INF
		for p: Vector3 in [Vector3(0.9, -0.12, 0.0), Vector3(-0.9, -0.12, 0.0), Vector3(0.0, -0.12, 0.7), Vector3(0.0, -0.12, -0.7), Vector3(0.65, -0.12, 0.5), Vector3(0.65, -0.12, -0.5), Vector3(-0.65, -0.12, 0.5), Vector3(-0.65, -0.12, -0.5), Vector3(1.3, -0.05, 0.3), Vector3(1.3, -0.05, -0.3)]:
			var rim: Vector3 = xf * Vector3(p.x * radius, p.y, p.z * radius)
			gap = maxf(gap, rim.y - float(world.height_at(Vector2(rim.x, rim.z))))
		if gap > 0.0:
			if gap > 0.55:  # 벼랑 끝: 묻어도 뜬다
				continue
			xf.origin.y -= gap
		row["xform"] = xf
		kept.append(row)
	result["rock_slab"] = kept


## 4_t32. 산등성이의 마른 풀은 바위 틈(바위 위쪽 가)과 흙이 고이는 우묵한 곳, 완만한 곳에만. 내리막으로 눕고 바람 쪽으로 쏠린다
static func _tussocks(world: Object, result: Dictionary, assets: Dictionary) -> void:
	if not result.has("low_heath"):
		return
	var rocks: Array = []  # [가운데, 닿는 반지름, 거기 붙은 수]
	for kind: String in ["rock_slab", "rock", "boulder", "cliff_rock"]:
		var variants: Array = assets.get(kind, [])
		for row: Dictionary in result.get(kind, []):
			var index: int = int(row["variant"])
			if index < variants.size():
				var reach: float = float((variants[index] as Dictionary).get("radius", 0.0)) * (row["xform"] as Transform3D).basis.x.length()
				rocks.append([_at(row), reach * (0.9 if kind == "rock_slab" else 0.85), 0])
	var variants: Array = assets.get("low_heath", [])
	var kept: Array = []
	for row: Dictionary in result["low_heath"]:
		var index: int = int(row["variant"])
		if index >= variants.size():
			kept.append(row)
			continue
		var xf: Transform3D = row["xform"]
		var at: Vector2 = _at(row)
		var size: float = xf.basis.x.length()
		var luck: float = (row.get("custom", Color()) as Color).r
		var normal: Vector3 = _normal(world, at, 0.6)
		var down := Vector2(normal.x, normal.z)
		var flat: bool = normal.y > 0.97
		var ring := 0.0
		for i: int in 4:
			ring += float(world.height_at(at + Vector2.from_angle(PI * 0.5 * i) * 2.5))
		if not flat and ring * 0.25 - float(world.height_at(at)) < 0.1:  # 맨 비탈: 6m 안의 바위 틈으로 모은다
			var best: Array = []
			var best_d := 6.0
			for r: Array in rocks:
				var d: float = at.distance_to(r[0]) - float(r[1])
				if d < best_d and int(r[2]) < 4:
					best = r
					best_d = d
			if best.is_empty():
				continue
			best[2] = int(best[2]) + 1
			var centre: Vector2 = best[0]
			var slope: Vector3 = _normal(world, centre, 1.5)
			var uphill: float = Vector2(-slope.x, -slope.z).angle()
			at = centre + Vector2.from_angle(uphill + (luck - 0.5) * 2.6) * (float(best[1]) + 0.12 * int(best[2]))
			normal = _normal(world, at, 0.6)
			down = Vector2(normal.x, normal.z)
		var lie := Vector2(0.8, 0.6)  # 늘 부는 바람
		if down.length() > 0.08:
			lie = (down.normalized() + lie * 0.35).normalized()
		var ahead := Vector3(lie.x, 0.0, lie.y).rotated(Vector3.UP, (luck - 0.5) * 0.6)
		ahead = (ahead - normal * ahead.dot(normal)).normalized()
		var up: Vector3 = normal
		if down.length() > 0.08:  # 둥근 공으로 서지 않게: 내리막으로 쓰러뜨리고 길고 납작하게
			up = (normal + Vector3(down.x, 0.0, down.y).normalized() * 0.45).normalized()
			ahead = (ahead - up * ahead.dot(up)).normalized()
		xf.basis = Basis(ahead, up, ahead.cross(up)).scaled_local(Vector3(1.3, 0.55, 0.9) * size)
		xf.origin = Vector3(at.x, float(world.height_at(at)) - 0.03 * size, at.y)
		row["xform"] = xf
		kept.append(row)
	result["low_heath"] = kept


static func _normal(world: Object, at: Vector2, e: float) -> Vector3:
	return Vector3(float(world.height_at(at - Vector2(e, 0.0))) - float(world.height_at(at + Vector2(e, 0.0))), 2.0 * e, float(world.height_at(at - Vector2(0.0, e))) - float(world.height_at(at + Vector2(0.0, e)))).normalized()


