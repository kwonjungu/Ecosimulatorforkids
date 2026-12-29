# file: core/seed_rng.gd
extends RefCounted

var _seed_value: int = 0
var _stream: StringName = &""
var _state: int = 0


func setup(seed_value: int, stream: StringName) -> void:
	_seed_value = seed_value
	_stream = stream
	_state = _derive_state(seed_value, stream)


func next_int(lo: int, hi: int) -> int:
	if lo > hi:
		return lo
	var span: int = hi - lo + 1
	var value: int = _next_u64() & 0xFFFFFFFFFFFF
	return lo + (value % span)


func next_float() -> float:
	var value: int = _next_u64() & 0x1FFFFFFFFFFFFF
	return float(value) / 9007199254740992.0


func export_state() -> Dictionary:
	return {
		"seed": str(_seed_value),
		"stream": str(_stream),
		"state": str(_state),
	}


func import_state(state: Dictionary) -> void:
	_seed_value = int(str(state.get("seed", "0")))
	_stream = StringName(str(state.get("stream", "")))
	_state = int(str(state.get("state", "0")))


func _derive_state(seed_value: int, stream: StringName) -> int:
	var mixed: int = seed_value ^ 0x5DEECE66D
	mixed = _mix64(mixed)
	var text: String = str(stream)
	var hash_value: int = 1469598103934665603
	for i: int in text.length():
		hash_value ^= text.unicode_at(i)
		hash_value *= 1099511628211
	mixed ^= _mix64(hash_value)
	return mixed


func _next_u64() -> int:
	_state += -7046029254386353131 # 0x9E3779B97F4A7C15
	return _mix64(_state)


func _mix64(value: int) -> int:
	var z: int = value
	# 64비트를 넘는 16진 상수는 GDScript에서 읽히지 않으므로 같은 비트의 음수로 적는다.
	z = (z ^ _shr(z, 30)) * -4658895280553007687 # 0xBF58476D1CE4E5B9
	z = (z ^ _shr(z, 27)) * -7723592293110705685 # 0x94D049BB133111EB
	return z ^ _shr(z, 31)


# GDScript는 음수를 밀 수 없으므로 부호 없는 오른쪽 밀기를 직접 한다.
func _shr(value: int, bits: int) -> int:
	if value >= 0:
		return value >> bits
	return ((value & 0x7FFFFFFFFFFFFFFF) >> bits) | (1 << (63 - bits))
