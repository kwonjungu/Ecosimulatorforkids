# file: world/scatter_patches.gd
extends RefCounted

const FLOWERS: PackedStringArray = ["flower_white", "flower_daisy", "flower_buttercup", "flower_bell", "flower_blue", "flower_mixed"]

const SWARD: PackedStringArray = ["sward_meadow", "sward_tall", "sward_dry", "sward_low"]
const STONE: PackedStringArray = ["stone", "rock", "boulder", "beach_stones", "sea_rock", "tide_pool_rock", "scree", "rock_slab", "stream_stones", "cliff_rock"]
const COVER: PackedStringArray = ["clover_patch", "rosette_leaf", "grass_seed", "grass_short", "grass_mid", "grass_tall", "grass_dry", "herb", "dune_grass"]

static func weight(kind: String, xz: Vector2, seed_value: int) -> float:
	if kind.is_empty() or not is_finite(xz.x) or not is_finite(xz.y):
		return 1.0
	var flower_index: int = _index_of(FLOWERS, kind)
	if flower_index >= 0:
		return _flower_weight(flower_index, xz, seed_value)
	var sward_index: int = _index_of(SWARD, kind)
	if sward_index >= 0:
		return _sward_weight(sward_index, xz, seed_value)
	if _index_of(STONE, kind) >= 0:
		var stone_noise: FastNoiseLite = _make_noise(seed_value + 404, 1.0 / 28.0)
		return 2.5 if stone_noise.get_noise_2d(xz.x, xz.y) > 0.55 else 0.86
	if _index_of(COVER, kind) >= 0:
		var bare_noise: FastNoiseLite = _make_noise(seed_value + 303, 1.0 / 32.0)
		return 0.085 if bare_noise.get_noise_2d(xz.x, xz.y) > 0.50 else 1.06
	return 1.0

## 풀밭은 한결같지 않다. 짐승이 드나드는 열매 덤불(칸마다 한가운데) 둘레와 그 사이로 이어진 빈터는 뜯겨 짧다.
## 온통 60cm 이삭이면 28cm 짐승은 어디 서 있어도 앞의 풀에 묻힌다(12-31). 심는 자리와 수는 그대로 두고 키만 준다
const TURF: PackedStringArray = ["sward_meadow", "sward_tall", "sward_dry", "sward_low", "grass_seed", "grass_mid", "grass_tall", "grass_dry"]
const TURF_LOW := 0.25
const SHORT_LOW := 0.5  # 본디 짧은 풀(sward_low)은 덜 줄인다. 4분의 1 이면 4cm 라 땅에 묻힌다(m72)
const TURF_SEED := 505
const _CELL := 16.0

## t115: 눈에 보이는 경계는 잡음으로 구불거리고, 경계 띠에는 중간 키 무더기가 섞인다. lawn() 의 값과 심는 수는 그대로다
## 청설모가 가림을 셀 때 한 걸음에 수백 번 부르므로 잡음은 한 번만 찾아 두고, 띠 밖에서는 더 셈하지 않는다
const EDGE_WARP_M := 1.6
static var _turf_noise: Array = []  # 굽힘, 무더기, 덤불 둘레 너비, 넓은 빈터

static func _turf() -> Array:
	if _turf_noise.is_empty():
		_turf_noise = [_make_noise(TURF_SEED + 2, 1.0 / 8.0), _make_noise(TURF_SEED + 3, 1.0 / 2.2), _make_noise(TURF_SEED, 1.0 / 20.0), _make_noise(TURF_SEED + 1, 1.0 / 34.0)]
	return _turf_noise

static func height_share(kind: String, xz: Vector2) -> float:
	if not TURF.has(kind):
		return 1.0
	var noise: Array = _turf()
	var middle: Vector2 = (xz / _CELL).floor() * _CELL + Vector2.ONE * _CELL * 0.5
	var at: Vector2 = xz
	var far: float = xz.distance_to(middle)
	if far > 1.5:  # 덤불 둘레 빈터는 그대로
		var warp: FastNoiseLite = noise[0]
		at += Vector2(warp.get_noise_2d(xz.x, xz.y), warp.get_noise_2d(xz.x + 71.0, xz.y + 37.0)) * EDGE_WARP_M * smoothstep(1.5, 4.5, far)
	var l: float = lawn(at, 0.7)  # 그림의 경계 띠는 조금 넓게(약 5m)
	var share: float = lerpf(1.0, SHORT_LOW if kind == "sward_low" else TURF_LOW, l)
	if kind == "sward_low" or l <= 0.0 or l >= 1.0:
		return share
	var clump: float = (noise[1] as FastNoiseLite).get_noise_2d(xz.x, xz.y)  # 포기 무더기마다 중간 키
	return clampf(share + clump * 0.35 * minf(1.0, 5.0 * l * (1.0 - l)), TURF_LOW, 1.0)

## 청설모의 가림 셈(ecology/squirrel_bush.gd)이 쓰는 굽힘 없는 키. 한 걸음에 수백 번 불러 가볍게 둔다
static func plain_share(kind: String, xz: Vector2) -> float:
	return lerpf(1.0, SHORT_LOW if kind == "sward_low" else TURF_LOW, lawn(xz)) if TURF.has(kind) else 1.0

## 0이면 키 큰 풀, 1이면 짧은 잔디
static func lawn(xz: Vector2, soft: float = 0.0) -> float:
	var middle: Vector2 = (xz / _CELL).floor() * _CELL + Vector2.ONE * _CELL * 0.5
	var noise: Array = _turf()
	var reach: float = 5.0 + 3.0 * (noise[2] as FastNoiseLite).get_noise_2d(xz.x, xz.y)
	var around: float = 1.0 - smoothstep(reach - 1.5 - soft, reach + 2.0 + soft, xz.distance_to(middle))
	if around >= 1.0:
		return 1.0
	return maxf(around, smoothstep(0.15 - soft * 0.07, 0.45 + soft * 0.07, (noise[3] as FastNoiseLite).get_noise_2d(xz.x, xz.y)))

static func yaw(kind: String, xz: Vector2, world: RefCounted) -> float:
	if kind != "wrack_line" or world == null or not is_finite(xz.x) or not is_finite(xz.y) or not world.has_method("height_at"):
		return NAN
	var e: float = 2.0
	var east: float = world.call("height_at", xz + Vector2(e, 0.0))
	var west: float = world.call("height_at", xz + Vector2(-e, 0.0))
	var south: float = world.call("height_at", xz + Vector2(0.0, e))
	var north: float = world.call("height_at", xz + Vector2(0.0, -e))
	var grad: Vector2 = Vector2(east - west, south - north)
	if not is_finite(grad.x) or not is_finite(grad.y) or grad.length() <= 0.000001:
		return NAN
	var tangent: Vector2 = Vector2(-grad.y, grad.x)
	return atan2(-tangent.y, tangent.x)

static func _flower_weight(flower_index: int, xz: Vector2, seed_value: int) -> float:
	var center: Vector2 = _zone_center(xz, seed_value, 101)
	var noise: FastNoiseLite = _make_noise(seed_value + 101, 1.0 / 24.0)
	var best_index: int = -1
	var best_value: float = -2.0
	var second_index: int = -1
	var second_value: float = -2.0
	for i: int in range(FLOWERS.size()):
		var sample: Vector2 = center + Vector2(131.0 * float(i), 89.0 * float(i))
		var value: float = noise.get_noise_2d(sample.x, sample.y)
		if value > best_value:
			second_index = best_index
			second_value = best_value
			best_index = i
			best_value = value
		elif value > second_value:
			second_index = i
			second_value = value
	var result: float = 3.4 if flower_index == best_index else (1.9 if flower_index == second_index else 0.26)
	if _is_bare(xz, seed_value):
		result *= 0.08
	return result

static func _sward_weight(sward_index: int, xz: Vector2, seed_value: int) -> float:
	var center: Vector2 = _zone_center(xz, seed_value, 202)
	var noise: FastNoiseLite = _make_noise(seed_value + 202, 1.0 / 24.0)
	var best_index: int = -1
	var best_value: float = -2.0
	for i: int in range(SWARD.size()):
		var sample: Vector2 = center + Vector2(131.0 * float(i), 89.0 * float(i))
		var value: float = noise.get_noise_2d(sample.x, sample.y)
		if value > best_value:
			best_index = i
			best_value = value
	var result: float = 3.4 if sward_index == best_index else 0.28
	if _is_bare(xz, seed_value):
		result *= 0.08
	return result

static func _is_bare(xz: Vector2, seed_value: int) -> bool:
	var noise: FastNoiseLite = _make_noise(seed_value + 303, 1.0 / 32.0)
	return noise.get_noise_2d(xz.x, xz.y) > 0.50

static func _zone_center(xz: Vector2, seed_value: int, salt: int) -> Vector2:
	var warp: FastNoiseLite = _make_noise(seed_value + salt + 404, 1.0 / 48.0)
	var wx: float = xz.x + 10.0 * warp.get_noise_2d(xz.x, xz.y)
	var wz: float = xz.y + 10.0 * warp.get_noise_2d(xz.x + 317.0, xz.y + 291.0)
	return Vector2(floorf(wx / 28.0) * 28.0 + 14.0, floorf(wz / 28.0) * 28.0 + 14.0)

# 흩뿌림은 작업 스레드 여럿이 함께 계산하므로 기억장은 잠그고 읽고 쓴다. 만든 노이즈는 다시 고치지 않는다
static var _made: Dictionary = {}
static var _made_lock: Mutex = Mutex.new()

static func _make_noise(seed_value: int, frequency: float) -> FastNoiseLite:
	# 노이즈 씨앗은 32비트라 Vector2i에 담아도 구별이 줄지 않는다
	var key := Vector2i(seed_value, roundi(frequency * 1.0e9))
	_made_lock.lock()
	var noise: FastNoiseLite = _made.get(key)
	if noise == null:
		noise = FastNoiseLite.new()
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.fractal_type = FastNoiseLite.FRACTAL_NONE
		noise.seed = seed_value
		noise.frequency = frequency
		_made[key] = noise
	_made_lock.unlock()
	return noise

static func _index_of(values: PackedStringArray, kind: String) -> int:
	for i: int in range(values.size()):
		if values[i] == kind:
			return i
	return -1
