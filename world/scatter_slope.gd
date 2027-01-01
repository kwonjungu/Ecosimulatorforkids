# 4_t32 산비탈 채우기: 비탈에 박힌 바위 턱, 그 아래로 흘러내려 퍼진 돌무더기, 턱 위 틈의 마른 풀, 옆의 낮은 관목을 한 무리로 둔다.
# 난수를 따로 써서 흩뿌림의 앞자리는 그대로다. 조각(64m)마다 많아야 SITES 무리
extends RefCounted

const SITES := 9
const TRIES := 70
const HIGH_MIN := 180


static func add(world: Object, origin: Vector2, result: Dictionary, assets: Dictionary, seed_value: int, keep: Array) -> void:
	if not world.has_method("biome_at"):
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = absi(seed_value) * 48271 + int(origin.x) * 733 + int(origin.y) * 137 + 32
	var sites: Array[Vector2] = []
	for i: int in TRIES:
		var at: Vector2 = origin + Vector2(rng.randf_range(2.0, 62.0), rng.randf_range(2.0, 62.0))
		if sites.size() >= SITES:
			break
		if String(world.biome_at(at)) != "RIDGE":
			continue
		var normal: Vector3 = _normal(world, at, 3.0)
		if normal.y > 0.96 or normal.y < 0.68 or sites.any(func(s: Vector2) -> bool: return s.distance_to(at) < 8.5):
			continue
		if keep.any(func(r: Variant) -> bool: return r is Rect2 and (r as Rect2).grow(5.0).has_point(at)):
			continue
		var foot: Vector2 = at + Vector2(normal.x, normal.z).normalized() * 9.0  # 돌무더기 끝까지 뭍인지(칸마다 물 묻기는 두 번만)
		if float(world.height_at(foot)) < 3.0 or [at, foot].any(func(p: Vector2) -> bool: return float((world.water_at(p, HIGH_MIN, {}) as Dictionary).get("depth", 0.0)) > 0.0):
			continue
		sites.append(at)
		_cluster(world, at, Vector2(normal.x, normal.z).normalized(), rng, result, assets, keep)


static func _cluster(world: Object, at: Vector2, down: Vector2, rng: RandomNumberGenerator, result: Dictionary, assets: Dictionary, keep: Array) -> void:
	var side: Vector2 = down.orthogonal()
	# 턱: 등고선을 따라 어깨를 맞댄 바위 셋에서 다섯. 가운데가 크다. 모델 밑동이 이미 땅속이라 더 묻는 것은 조금만(깊이 묻으면 납작한 판으로 보인다)
	var count: int = rng.randi_range(3, 5)
	for i: int in count:
		var off: float = (i - (count - 1) * 0.5) * rng.randf_range(2.0, 2.7)
		var big: float = 1.0 - 0.35 * absf(off) / (count * 0.8)
		var pos: Vector2 = at + side * off + down * rng.randf_range(-0.5, 0.5)
		var s: float = rng.randf_range(1.3, 2.0) * big  # 턱 바위 하나의 반지름(m). 모델마다 크기가 달라 반지름으로 맞춘다
		_put(world, result, assets, keep, rng, "boulder", pos, Vector3(s * rng.randf_range(1.0, 1.25), s * rng.randf_range(0.9, 1.15), s * 0.85), side.angle(), 0.12, true)
	# 돌무더기: 턱에서 멀수록 작아지고 넓게 퍼진다. 서로 겹치지 않게 자리를 고른다
	var taken: Array = []
	for i: int in 40:
		var far: float = pow(rng.randf(), 1.4)
		var pos: Vector2 = at + down * (1.4 + far * 8.0) + side * rng.randf_range(-1.0, 1.0) * (2.4 + far * 3.0)
		var kind: String = "rock" if i < 14 else "stone"
		var s: float = rng.randf_range(0.8, 1.7) * (1.0 - 0.5 * far) if kind == "rock" else rng.randf_range(2.0, 5.0) * (1.0 - 0.4 * far)
		var room: float = 0.45 * s if kind == "rock" else 0.06 * s
		if taken.any(func(t: Array) -> bool: return pos.distance_to(t[0]) < room + float(t[1])):
			continue
		taken.append([pos, room])
		_put(world, result, assets, keep, rng, kind, pos, Vector3(s, s * 0.8, s), rng.randf() * TAU, 0.3)
	# 둘레에 고르게 흩어진 잔돌 더미는 턱 밑으로 모은다(수는 늘리지 않는다)
	var loose: Array = []
	var rest: Array = []
	for row: Dictionary in result.get("scree", []):
		var o: Vector3 = (row["xform"] as Transform3D).origin
		if loose.size() < 7 and (row["custom"] as Color).a < 1.5 and Vector2(o.x, o.z).distance_to(at) < 18.0:
			loose.append(row)
		else:
			rest.append(row)
	if not loose.is_empty():
		result["scree"] = rest
	for row: Dictionary in loose:
		var far: float = rng.randf()
		_put(world, result, assets, keep, rng, "scree", at + down * (1.8 + far * 5.0) + side * rng.randf_range(-1.0, 1.0) * (1.5 + far * 2.5), Vector3.ONE * (row["xform"] as Transform3D).basis.x.length() * (1.35 - 0.5 * far), rng.randf() * TAU, 0.25)
	# 틈의 풀: 턱 위쪽 가와 돌 사이
	for i: int in 18:
		var above: bool = i < 9
		var pos: Vector2 = at + down * (rng.randf_range(-2.4, -1.2) if above else rng.randf_range(1.4, 5.0)) + side * rng.randf_range(-4.5, 4.5)
		var lie: Vector2 = (down + Vector2(0.8, 0.6) * 0.35).normalized()
		_put(world, result, assets, keep, rng, "low_heath", pos, Vector3.ONE * rng.randf_range(1.6, 2.4), lie.angle() + rng.randf_range(-0.3, 0.3), 0.05)
	# 낮은 관목: 턱 양 끝, 흙이 쌓이는 쪽
	for i: int in rng.randi_range(6, 8):
		var end: float = (1.0 if i % 2 == 0 else -1.0) * rng.randf_range(3.5, 6.5)
		var pos: Vector2 = at + side * end + down * rng.randf_range(-1.0, 2.5)
		var s: float = rng.randf_range(1.0, 1.7)
		_put(world, result, assets, keep, rng, "shrub", pos, Vector3(s, s * 0.8, s), rng.randf() * TAU, 0.08)


## 바위는 비탈 면에 눕히고 밑둘레가 뜨면 그만큼 더 묻는다. 풀과 관목은 관목만 바로 세운다
static func _put(world: Object, result: Dictionary, assets: Dictionary, keep: Array, rng: RandomNumberGenerator, kind: String, pos: Vector2, size: Vector3, yaw: float, sink: float, by_radius: bool = false) -> void:
	var variants: Array = assets.get(kind, [])
	var index: int = rng.randi_range(0, maxi(variants.size() - 1, 0))
	var luck := Color(rng.randf(), rng.randf(), rng.randf(), 1.6)
	var wide: float = size.x if by_radius else 0.0  # 턱 바위는 반지름만큼 길과 시설에서 비킨다
	if variants.is_empty() or keep.any(func(r: Variant) -> bool: return r is Rect2 and (r as Rect2).grow(wide).has_point(pos)):
		return
	var entry: Dictionary = variants[index]
	if by_radius:
		size /= maxf(float(entry.get("radius", 1.0)), 0.5)
	var normal: Vector3 = _normal(world, pos, 1.0) if kind != "shrub" else Vector3.UP
	var ahead := Vector3(cos(yaw), 0.0, sin(yaw))
	ahead = (ahead - normal * ahead.dot(normal)).normalized()
	var basis: Basis = Basis(ahead, normal, ahead.cross(normal)).scaled_local(size)
	var y: float = float(world.height_at(pos)) - float(entry.get("height", 0.0)) * size.y * sink
	if kind == "boulder" or kind == "rock":
		var reach: float = float(entry.get("radius", 0.0)) * 0.7
		var gap := 0.0
		for i: int in 8:
			var rim: Vector3 = basis * (Vector3(cos(TAU * i / 8.0), 0.0, sin(TAU * i / 8.0)) * reach)
			gap = maxf(gap, y + rim.y - float(world.height_at(pos + Vector2(rim.x, rim.z))))
		y -= minf(gap, float(entry.get("height", 0.0)) * size.y * (0.18 if kind == "boulder" else 0.3))
	if not result.has(kind):
		result[kind] = []
	(result[kind] as Array).append({"variant": index, "custom": luck, "xform": Transform3D(basis, Vector3(pos.x, y, pos.y))})


static func _normal(world: Object, at: Vector2, e: float) -> Vector3:
	return Vector3(float(world.height_at(at - Vector2(e, 0.0))) - float(world.height_at(at + Vector2(e, 0.0))), 2.0 * e, float(world.height_at(at - Vector2(0.0, e))) - float(world.height_at(at + Vector2(0.0, e)))).normalized()
