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
