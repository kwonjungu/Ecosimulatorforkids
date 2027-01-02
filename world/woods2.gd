extends RefCounted
# 섬 모양 2의 숲과 초원. 물기 45 + 같은 골짜기의 물가 30 + 비탈 방향 15 + 바람막이 10 점수로 나눈 것(forge/island_shape/proto.py).
# 가장자리는 풀, 덤불 띠, 어린 나무 띠, 큰 나무 차례다. 띠는 waterways["woods_edge"] 에 두고 world/scatter.gd 가 읽는다.
const Data := preload("res://world/woods2_data.gd")
const Region := preload("res://world/region.gd")
const Biomes := preload("res://world/biomes.gd")
const SHRUB := 1
const YOUNG := 2
const RIPARIAN := 3  # 강가 넓은잎 숲
const GROVE := 4  # 진흙 벌이던 자리의 버들 무리. 바닥은 풀빛 그대로
const KEEP := 255  # MUD: 새 물길 바닥과 가장자리. 손대지 않는다
const MUD_M := 10.0  # 물때가 닿는 곳에서 이만큼은 펄, MUD_FADE 에 걸쳐 풀로
const MUD_FADE := 8.0
const _V := 513
static var _mud: PackedByteArray = _unpack(Data.MUD, _V * _V)  # 4 m 꼭짓점: 물때가 닿는 곳까지 m
static var _noise: FastNoiseLite = _make_noise()
const _SIZE := 16384
static var _marsh: PackedByteArray = _unpack(preload("res://world/shape2_data.gd").MARSH, _SIZE)  # 16 m 칸: 염습지

static func _unpack(text: String, size: int) -> PackedByteArray:
	return Marshalls.base64_to_raw(text).decompress(size, 1)  # 1 = zlib(deflate)

static func _make_noise() -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = 2027
	n.frequency = 1.0 / 30.0
	n.fractal_octaves = 3
	return n

## Biomes.classify 뒤, 거점을 고르기 전에 부른다. 바다와, 새 물가에 생긴 모래·갯바위는 게임이 가른 대로 둔다
static func apply(biomes: Dictionary, waterways: Dictionary) -> void:
	var ids: PackedByteArray = biomes["biome_ids"]
	if ids.size() != _SIZE:
		return
	var names: Array[String] = biomes["biomes"]
	var fresh: PackedByteArray = _unpack(Data.IDS, _SIZE)
	var edge: PackedByteArray = _unpack(Data.EDGE, _SIZE)
	for i: int in _SIZE:
		var want: int = fresh[i]
		if ids[i] == 255 or want == 255 or (ids[i] <= 1 and (want == 3 or want == 4)):
			edge[i] = 0
			continue
		ids[i] = want
		names[i] = Biomes.biome_name_of(want)
	_dry_banks(ids, names, edge, waterways)
	_salt_marsh(ids, names, edge)
	biomes["biome_ids"] = ids
	var counts: Dictionary = biomes["counts"]
	for name: String in counts:
		counts[name] = names.count(name)
	waterways["woods_edge"] = edge

## 밀물이 드는 낮은 숲과 풀밭은 염습지다(t59, forge/island_shape/tide.py). 바다 칸은 그대로
static func _salt_marsh(ids: PackedByteArray, names: Array[String], edge: PackedByteArray) -> void:
	var marsh: PackedByteArray = _unpack(preload("res://world/shape2_data.gd").MARSH, _SIZE)
	for i: int in _SIZE:
		if marsh[i] != 0 and ids[i] != 255:
			ids[i] = 2
			names[i] = Biomes.biome_name_of(2)
			edge[i] = 0

## 하구·강가 군계(진흙과 갈대 규칙)는 물가에만 남긴다. 물에서 24 m 넘게 떨어진 칸은 풀밭과 버들 무리.
## 석호 안 칸은 거리 0 이라 남는다(숲으로 바꾸면 먼 섬 그림이 물 위에 9 m 언덕을 세운다)
static func _dry_banks(ids: PackedByteArray, names: Array[String], edge: PackedByteArray, waterways: Dictionary) -> void:
	var water := PackedByteArray()
	water.resize(_SIZE)
	for key: String in ["river_mask", "intertidal_mask", "ocean_mask"]:
		var mask: PackedByteArray = waterways.get(key, PackedByteArray())
		for i: int in mini(mask.size(), _SIZE):
			water[i] |= mask[i]
	for i: int in _SIZE:
		if ids[i] == 2 or ids[i] == 6:
			var far: int = _mud_m(Vector2((i % 128) * 16.0 - 1016.0, (i / 128) * 16.0 - 1016.0))
			if water[i] != 0 or far == KEEP or far < 24:
				continue
			var grove: bool = _noise.get_noise_2d((i % 128) * 40.0, (i / 128) * 40.0) > 0.12
			ids[i] = 4 if grove else 3
			names[i] = Biomes.biome_name_of(ids[i])
			edge[i] = GROVE if grove else 0
		elif ids[i] == 4 and edge[i] == 0:
			for d: int in [-129, -128, -127, -1, 1, 127, 128, 129]:
				var j: int = clampi(i + d, 0, _SIZE - 1)
				if water[j] != 0:
					edge[i] = RIPARIAN
					break

## 섬 모양 2인가(띠 자료가 있는가)
static func _ours(waterways: Dictionary) -> bool:
	return waterways.has("woods_edge")

## 땅 종류를 물을 자리를 흔드는 양(±11 m). 1에서는 0
static func warp(edge: PackedByteArray, xz: Vector2) -> Vector2:
	if edge.size() != _SIZE:
		return Vector2.ZERO
	return Vector2(_noise.get_noise_2d(xz.x, xz.y), _noise.get_noise_2d(xz.x + 517.0, xz.y - 233.0)) * 22.0

static func ground_warp(waterways: Dictionary, xz: Vector2) -> Vector2:
	return warp(waterways.get("woods_edge", PackedByteArray()), xz)

static func _mud_m(xz: Vector2) -> int:
	var x: int = clampi(roundi((xz.x + 1024.0) / 4.0), 0, _V - 1)
	var z: int = clampi(roundi((xz.y + 1024.0) / 4.0), 0, _V - 1)
	return _mud[z * _V + x]

## 0 = 물때가 닿는 물가(펄 그대로), 1 = 안쪽 땅
static func inland(xz: Vector2) -> float:
	var d: int = _mud_m(xz)
	if d == KEEP:
		return 0.0
	return smoothstep(MUD_M, MUD_M + MUD_FADE, float(d) + _noise.get_noise_2d(xz.x * 2.3, xz.y * 2.3) * 9.0) * (1.0 - marsh_share(xz))

## 염습지 몫(0~1): 16 m 칸 가운데 사이를 잇고, 자리를 몇 m 흔들어 펄과 풀밭의 경계가 물결친다. 섞이는 띠는 13 m 남짓(2 m 로 좁히면 이웃 꼭짓점에서 뚝 바뀐다)
static func marsh_share(xz: Vector2) -> float:
	var at: Vector2 = xz + Vector2(_noise.get_noise_2d(xz.x * 2.0 + 311.0, xz.y * 2.0), _noise.get_noise_2d(xz.x * 2.0, xz.y * 2.0 + 177.0)) * 6.0
	var g: Vector2 = (at + Vector2(1024.0, 1024.0)) / 16.0 - Vector2(0.5, 0.5)
	var c := Vector2i(floori(g.x), floori(g.y))
	var f: Vector2 = g - Vector2(c)
	var v: Array[float] = []
	for o: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		var q: Vector2i = (c + o).clamp(Vector2i.ZERO, Vector2i(127, 127))
		v.append(1.0 if _marsh[q.y * 128 + q.x] != 0 else 0.0)
	return smoothstep(0.08, 0.92, lerpf(lerpf(v[0], v[1], f.x), lerpf(v[2], v[3], f.x), f.y))

## 땅색 군계: 안쪽의 하구·강가 땅은 풀밭 빛깔(흩뿌림 군계는 그대로라 갈대는 남는다)
static func ground_bid(waterways: Dictionary, xz: Vector2, bid: int) -> int:
	if not _ours(waterways):
		return bid
	if bid == 4:  # 16 m 칸 하나짜리 버들 무리에 낙엽 바닥을 깔면 네모 갈색 조각이 된다
		var at: Vector2 = xz + ground_warp(waterways, xz)
		for dz: float in [-8.0, 0.0, 8.0]:
			for dx: float in [-8.0, 0.0, 8.0]:
				if edge_at(waterways["woods_edge"], at + Vector2(dx, dz)) == GROVE:
					return 3
		return bid
	return 3 if (bid == 2 or bid == 6) and inland(xz) > 0.5 else bid

## 그림용 안쪽 몫: inland 는 4 m 꼭짓점 하나 사이에 뒤집혀 펄과 풀밭의 경계가 계단이 된다. 둘레 7 m 를 함께 재고 얼룩으로 흩는다
static func soft_inland(xz: Vector2) -> float:
	var sum: float = inland(xz) * 2.0
	for at: Vector2 in [Vector2(7.0, 0.0), Vector2(-7.0, 0.0), Vector2(0.0, 7.0), Vector2(0.0, -7.0), Vector2(5.0, 5.0), Vector2(-5.0, 5.0), Vector2(5.0, -5.0), Vector2(-5.0, -5.0)]:
		sum += inland(xz + at)
	var share: float = sum / 10.0
	# 둘레 평균이 염습지 경계를 14 m 로 퍼뜨리지 않게 제자리 몫을 다시 곱한다
	return clampf(share + _noise.get_noise_2d(xz.x * 3.0, xz.y * 3.0) * 0.6 * minf(share, 1.0 - share), 0.0, 1.0) * (1.0 - marsh_share(xz))

## 안쪽의 하구·강가 땅(2, 6)에서 풀밭 빛깔을 섞는 몫. 섬 1이거나 다른 땅이면 -1
static func meadow_share(waterways: Dictionary, xz: Vector2, bid: int) -> float:
	return soft_inland(xz) if _ours(waterways) and (bid == 2 or bid == 6) else -1.0

## render/terrain_mesh.gd 의 uv2.y. 섬 2면 -1 - 안쪽 몫(terrain.gdshader 가 펄을 끄고 경계를 흔든다), 1이면 그대로
static func ground_mark(waterways: Dictionary, xz: Vector2, keep: float) -> float:
	if waterways.has("region"):
		return -1.0 - Region.dry_share(xz)
	return -1.0 - soft_inland(xz) if _ours(waterways) else keep

## 그 자리의 띠: 0 없음, 1 덤불, 2 어린 나무, 3 강가 숲
static func edge_at(edge: PackedByteArray, xz: Vector2) -> int:
	var x: int = floori((xz.x + 1024.0) / 16.0)
	var z: int = floori((xz.y + 1024.0) / 16.0)
	return edge[z * 128 + x] if edge.size() == _SIZE and x >= 0 and x < 128 and z >= 0 and z < 128 else 0
