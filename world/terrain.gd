# file: world/terrain.gd
extends RefCounted

const _RX := 1100.0
const _RY := 1040.0
const _TARGET_MAX := 105.0
const _POWER := 2.3
const _LAND_FRACTION := 0.4769230769

var _seed := 0
var _main: FastNoiseLite = null
var _detail: FastNoiseLite = null
var _sea := 0.0
var _span := 1.0


var _mound: FastNoiseLite = null

func setup(seed_value: int) -> void:
	_seed = seed_value
	_main = FastNoiseLite.new()
	_main.seed = seed_value
	_main.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_main.frequency = 0.0018
	_main.fractal_octaves = 1
	_detail = FastNoiseLite.new()
	_detail.seed = seed_value + 99991
	_detail.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_detail.frequency = 0.008
	_detail.fractal_octaves = 1
	_mound = FastNoiseLite.new()
	_mound.seed = seed_value + 424243
	_mound.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_mound.frequency = 1.0 / 45.0
	_mound.fractal_octaves = 1
	var n := 128
	var vals := PackedFloat32Array()
	vals.resize(n * n)
	var max_raw := -1.0e30
	for gy in range(n):
		var y: float = -1024.0 + (gy + 0.5) * 16.0
		var row: int = gy * n
		for gx in range(n):
			var v: float = _raw_height(Vector2(-1024.0 + (gx + 0.5) * 16.0, y))
			vals[row + gx] = v
			if v > max_raw:
				max_raw = v
	vals.sort()
	var land_count: int = int(round(_LAND_FRACTION * float(n * n)))
	var idx: int = clamp(n * n - 1 - land_count, 0, n * n - 1)
	_sea = vals[idx]
	_span = max_raw - _sea
	if _span <= 0.0:
		_span = 1.0

func _raw_height(p: Vector2) -> float:
	var nx: float = p.x / _RX
	var ny: float = p.y / _RY
	var r: float = sqrt(nx * nx + ny * ny)
	var base: float = clamp(1.0 - r * r, -1.0, 1.0)
	var f: float = clamp(1.0 - r * r, 0.0, 1.0)
	var mask: float = f * sqrt(f)
	var h: float = base + 0.35 * mask * _main.get_noise_2d(p.x, p.y)
	h += 0.03 * mask * _detail.get_noise_2d(p.x, p.y)
	var low: float = clamp((0.95 - h) / 0.15, 0.0, 1.0)
	h += 0.03 * mask * low * _mound.get_noise_2d(p.x, p.y)
	return h

func height_at(p: Vector2) -> float:
	if _main == null:
		setup(_seed)
	var nx: float = p.x / _RX
	var ny: float = p.y / _RY
	var r: float = sqrt(nx * nx + ny * ny)
	if r > 0.92:
		return -1.0
	var u: float = _raw_height(p)
	if u <= _sea:
		return (u - _sea) * 30.0
	var t: float = clamp((u - _sea) / _span, 0.0, 1.0)
	return _TARGET_MAX * pow(t, _POWER)


func sample_height_grid(step: float) -> PackedFloat32Array:
	if not is_finite(step) or step <= 0.0:
		return PackedFloat32Array()
	var n: int = int(round(2048.0 / step))
	if n <= 0:
		return PackedFloat32Array()
	var out := PackedFloat32Array()
	out.resize(n * n)
	for gy in range(n):
		var y: float = -1024.0 + (gy + 0.5) * step
		var row: int = gy * n
		for gx in range(n):
			out[row + gx] = height_at(Vector2(-1024.0 + (gx + 0.5) * step, y))
	return out
