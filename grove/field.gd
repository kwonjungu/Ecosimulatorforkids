# file: grove/field.gd
extends RefCounted

var _macro: FastNoiseLite
var _mid: FastNoiseLite
var _micro: FastNoiseLite
var _clump_noise: FastNoiseLite
var _patch_noise: FastNoiseLite
var _mounds: Dictionary = {}

func _make_noise(seed_value: int, frequency: float) -> FastNoiseLite:
	var n: FastNoiseLite = FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.fractal_type = FastNoiseLite.FRACTAL_NONE
	n.seed = seed_value
	n.frequency = frequency
	return n

func _init(seed_value: int = 7) -> void:
	_macro = _make_noise(seed_value, 1.0 / 22.0)
	_mid = _make_noise(seed_value + 101, 1.0 / 5.5)
	_micro = _make_noise(seed_value + 202, 1.0 / 1.2)
	_clump_noise = _make_noise(seed_value + 303, 1.0 / 4.0)
	_patch_noise = _make_noise(seed_value + 404, 1.0 / 11.0)

func path_x(z: float) -> float:
	return 2.6 * sin(0.17 * z + 0.6) + 0.9 * sin(0.43 * z)

func path_dist(x: float, z: float) -> float:
	var deriv: float = 0.442 * cos(0.17 * z + 0.6) + 0.387 * cos(0.43 * z)
	return absf(x - path_x(z)) / sqrt(1.0 + deriv * deriv)

func edge_z(x: float) -> float:
	return 18.0 + 2.8 * sin(0.13 * x) + 1.4 * sin(0.37 * x + 2.0)

func forest(x: float, z: float) -> float:
	return smoothstep(-2.0, 12.0, edge_z(x) - z)

func clump(x: float, z: float, k: float = 0.0) -> float:
	return clampf(_clump_noise.get_noise_2d(x + 37.0 * k, z - 53.0 * k) * 0.8 + 0.5, 0.0, 1.0)

func patch(x: float, z: float, k: float = 0.0) -> float:
	return clampf(_patch_noise.get_noise_2d(x + 71.0 * k, z + 29.0 * k) * 0.8 + 0.5, 0.0, 1.0)

func add_mound(p: Vector2, h: float, r: float) -> void:
	var key: Vector2i = Vector2i(int(floor(p.x / 4.0)), int(floor(p.y / 4.0)))
	var arr: PackedFloat32Array
	if _mounds.has(key):
		arr = _mounds[key]
	else:
		arr = PackedFloat32Array()
		_mounds[key] = arr
	var base: int = arr.size()
	arr.resize(base + 4)
	arr[base] = p.x
	arr[base + 1] = p.y
	arr[base + 2] = h
	arr[base + 3] = r

func height(x: float, z: float) -> float:
	var h: float = _macro.get_noise_2d(x, z) * 1.1
	h += _mid.get_noise_2d(x, z) * 0.28
	h += _micro.get_noise_2d(x, z) * 0.055
	h -= 0.06 * (1.0 - smoothstep(0.5, 1.5, path_dist(x, z)))
	var cx: int = int(floor(x / 4.0))
	var cz: int = int(floor(z / 4.0))
	for dx: int in range(-1, 2):
		for dz: int in range(-1, 2):
			var key: Vector2i = Vector2i(cx + dx, cz + dz)
			if not _mounds.has(key):
				continue
			var arr: PackedFloat32Array = _mounds[key]
			var i: int = 0
			while i + 3 < arr.size():
				var mx: float = arr[i]
				var mz: float = arr[i + 1]
				var mh: float = arr[i + 2]
				var mr: float = arr[i + 3]
				var d: float = sqrt((x - mx) * (x - mx) + (z - mz) * (z - mz))
				if d < mr:
					var t: float = 1.0 - d / mr
					h += mh * t * t
				i += 4
	return h
