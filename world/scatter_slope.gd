# 4_t32 산비탈 채우기: 비탈에 박힌 바위 턱, 그 아래로 흘러내려 퍼진 돌무더기, 턱 위 틈의 마른 풀, 옆의 낮은 관목을 한 무리로 둔다.
# 난수를 따로 써서 흩뿌림의 앞자리는 그대로다. 조각(64m)마다 많아야 SITES 무리
extends RefCounted

const SITES := 9
const TRIES := 70
const HIGH_MIN := 180
const TerrainMesh := preload("res://render/terrain_mesh.gd")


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
	lanes(world, origin, result, assets, seed_value, keep)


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
		_put(world, result, assets, keep, rng, "low_heath", pos, Vector3.ONE * rng.randf_range(1.0, 1.6), lie.angle() + rng.randf_range(-0.3, 0.3), 0.05)
	# 낮은 관목: 턱 양 끝, 흙이 쌓이는 쪽
	for i: int in rng.randi_range(6, 8):
		var end: float = (1.0 if i % 2 == 0 else -1.0) * rng.randf_range(3.5, 6.5)
		var pos: Vector2 = at + side * end + down * rng.randf_range(-1.0, 2.5)
		var s: float = rng.randf_range(1.0, 1.7)
		_put(world, result, assets, keep, rng, "shrub", pos, Vector3(s, s * 0.8, s), rng.randf() * TAU, 0.08)


## 숲 바닥과 풀밭이 섞이는 띠(땅 메시의 숲 몫 0.1~0.9)에 낮은 풀 포기와 낙엽 무더기를 성기게 놓아 경계를 가린다
static func edge(world: Object, origin: Vector2, result: Dictionary, assets: Dictionary, seed_value: int, keep: Array) -> void:
	var biomes: Variant = world.get("_biomes")
	var ways: Variant = world.get("_waterways")
	if not (biomes is Dictionary) or not (ways is Dictionary):
		return
	var ids: PackedByteArray = (biomes as Dictionary).get("biome_ids", PackedByteArray())
	var woods: PackedByteArray = (ways as Dictionary).get("woods_edge", PackedByteArray())
	var n: int = roundi(sqrt(float(ids.size())))
	if n < 2 or n * n != ids.size():
		return
	var cell: float = 2048.0 / n
	var rng := RandomNumberGenerator.new()
	rng.seed = absi(seed_value) * 69621 + int(origin.x) * 911 + int(origin.y) * 173 + 33
	for gz: int in 32:
		for gx: int in 32:
			var at: Vector2 = origin + Vector2(gx * 2.0 + rng.randf() * 2.0, gz * 2.0 + rng.randf() * 2.0)
			var pick: float = rng.randf()
			if pick > 0.65 or not _mixed(ids, n, cell, at):
				continue
			var share: float = TerrainMesh.forest_share(at, ids, n, cell, woods)
			if share < 0.08 or share > 0.92 or float(world.height_at(at)) < 2.6:
				continue
			if float((world.water_at(at, HIGH_MIN, {}) as Dictionary).get("depth", 0.0)) > 0.0:
				continue
			# 풀밭 쪽에는 낙엽 무더기가, 숲 쪽에는 풀 포기가 더 드물게 넘어간다
			var litter: float = 0.65 * (0.05 + 0.2 * (1.0 - share))
			var leaf: bool = pick < litter
			if not leaf and pick > litter + 0.65 * (0.4 + 0.3 * (1.0 - share)):
				continue
			var s: float = rng.randf_range(0.4, 0.8) if leaf else rng.randf_range(0.35, 0.65)  # 모델이 2.5 m 너비라 포기만 하게
			_put(world, result, assets, keep, rng, "litter_patch" if leaf else ("sward_low" if rng.randf() < 0.65 else "sward_dry"), at, Vector3.ONE * s, rng.randf() * TAU, 0.02, false, 55.0)


## 둘레 3x3 칸에 숲과 숲 아닌 땅이 함께 있는가(숲 몫을 재기 전에 거른다)
static func _mixed(ids: PackedByteArray, n: int, cell: float, at: Vector2) -> bool:
	var x: int = floori((at.x + 1024.0) / cell)
	var z: int = floori((at.y + 1024.0) / cell)
	var wood := 0
	for k: int in 9:
		if ids[clampi(z + k / 3 - 1, 0, n - 1) * n + clampi(x + k % 3 - 1, 0, n - 1)] == 4:
			wood += 1
	return wood > 0 and wood < 9


## 땅의 자갈 길(render/terrain_mesh.gd mountain_zone) 위에 작은 돌을 몰아 놓는다. 한 자리에 두셋, 가끔 자갈 더미
static func lanes(world: Object, origin: Vector2, result: Dictionary, assets: Dictionary, seed_value: int, keep: Array) -> void:
	var ways: Variant = world.get("_waterways")
	if not (ways is Dictionary) or not (ways as Dictionary).has("heights"):
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = absi(seed_value) * 16807 + int(origin.x) * 389 + int(origin.y) * 97 + 34
	var heights: PackedFloat32Array = ways["heights"]
	var n: int = int(ways["size"])
	var cell: float = float(ways["cell_size"])
	for gz: int in 16:
		for gx: int in 16:
			var at: Vector2 = origin + Vector2(gx + rng.randf(), gz + rng.randf()) * 4.0
			if rng.randf() > 0.42 or String(world.biome_at(at)) != "RIDGE":
				continue
			var normal: Vector3 = _normal(world, at, 3.0)
			var slope: float = Vector2(normal.x, normal.z).length()
			if slope < 0.15 or slope > 0.66 or float(world.height_at(at)) < 6.0:
				continue
			if TerrainMesh.mountain_zone(heights, n, cell, at, normal, slope).x < 0.6 or float((world.water_at(at, HIGH_MIN, {}) as Dictionary).get("depth", 0.0)) > 0.0:
				continue
			var down: Vector2 = Vector2(normal.x, normal.z).normalized()
			for i: int in rng.randi_range(2, 3):
				var pos: Vector2 = at + down * (i * rng.randf_range(0.5, 1.1)) + down.orthogonal() * rng.randf_range(-0.6, 0.6)
				var s: float = rng.randf_range(2.5, 5.5)
				_put(world, result, assets, keep, rng, "stone", pos, Vector3(s, s * 0.8, s), rng.randf() * TAU, 0.25, false, 55.0)
			if rng.randf() < 0.12:
				_put(world, result, assets, keep, rng, "scree", at, Vector3.ONE * rng.randf_range(0.5, 0.85), atan2(down.y, down.x), 0.2, false, 70.0)
	collar(world, result, assets, keep, rng)


## 큰 바위 밑동이 땅과 뚝 끊기지 않게: 내리막 쪽에는 잔돌을, 흙이 걸리는 오르막 쪽에는 자갈 더미를 붙인다. 조각마다 잔돌 120 개까지
static func collar(world: Object, result: Dictionary, assets: Dictionary, keep: Array, rng: RandomNumberGenerator) -> void:
	var big: Array = []  # [가운데, 닿는 반지름]
	for kind: String in ["boulder", "cliff_rock", "rock", "rock_slab"]:
		var variants: Array = assets.get(kind, [])
		for row: Dictionary in result.get(kind, []):
			var index: int = int(row["variant"])
			if index >= variants.size():
				continue
			var xf: Transform3D = row["xform"]
			var r: float = float((variants[index] as Dictionary).get("radius", 0.0)) * xf.basis.x.length()
			if r >= 0.8 and String(world.biome_at(Vector2(xf.origin.x, xf.origin.z))) == "RIDGE":
				big.append([Vector2(xf.origin.x, xf.origin.z), r])
	big.sort_custom(func(a: Array, b: Array) -> bool: return float(a[1]) > float(b[1]))
	var left := 120
	for one: Array in big:
		if left <= 0:
			return
		var at: Vector2 = one[0]
		var r: float = one[1]
		var normal: Vector3 = _normal(world, at, 1.5)
		var down: Vector2 = Vector2(normal.x, normal.z).normalized() if Vector2(normal.x, normal.z).length() > 0.05 else Vector2(0.0, 1.0)
		var count: int = mini(clampi(int(r * 6.0), 5, 12), left)
		left -= count
		for i: int in count:
			var pos: Vector2 = at + down.rotated((float(i) / count - 0.5) * 3.6 + rng.randf_range(-0.2, 0.2)) * (r + rng.randf_range(-0.1, 0.45))  # 밑동 둘레 0.5m
			var s: float = rng.randf_range(2.5, 6.0)
			_put(world, result, assets, keep, rng, "stone", pos, Vector3(s, s * 0.8, s), rng.randf() * TAU, 0.35, false, 55.0)
		for turn: float in [-0.7, 0.7]:
			var pos: Vector2 = at - down.rotated(turn) * r * 0.85
			_put(world, result, assets, keep, rng, "scree", pos, Vector3.ONE * clampf(r * 0.4, 0.45, 1.0), atan2(down.y, down.x), 0.35, false, 70.0)


## 바위는 비탈 면에 눕히고 밑둘레가 뜨면 그만큼 더 묻는다. 풀과 관목은 관목만 바로 세운다
static func _put(world: Object, result: Dictionary, assets: Dictionary, keep: Array, rng: RandomNumberGenerator, kind: String, pos: Vector2, size: Vector3, yaw: float, sink: float, by_radius: bool = false, range_m: float = 160.0) -> void:
	var variants: Array = assets.get(kind, [])
	var index: int = rng.randi_range(0, maxi(variants.size() - 1, 0))
	var luck := Color(rng.randf(), rng.randf(), rng.randf(), range_m / 100.0)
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
