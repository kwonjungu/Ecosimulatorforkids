# file: world/weather.gd
extends RefCounted

signal weather_changed(previous: String, current: String)

const KINDS := ["CLEAR", "CLOUDY", "RAIN", "FOG", "GUST"]
const SeedRNG := preload("res://core/seed_rng.gd")

var _rng: RefCounted = null
var _minute: int = 0
var _kind: String = "CLEAR"
var _minutes_since_rain: int = -1
var _has_rained: bool = false
var _rain_mm_h: float = 0.0
var _wind_mps: float = 2.0
var _visibility_m: float = 25000.0


func setup(seed_value: int) -> void:
	_rng = SeedRNG.new()
	_rng.setup(seed_value, &"weather")
	_minute = 0
	_kind = "CLEAR"
	_minutes_since_rain = -1
	_has_rained = false
	_generate_params("CLEAR")


func advance(minutes: int) -> Dictionary:
	if minutes <= 0:
		return sample()
	var target: int = _minute + minutes
	var cursor: int = _minute
	var boundary: int = ((cursor / 60) + 1) * 60
	while boundary <= target:
		_update_msr(boundary - cursor)
		_transition()
		cursor = boundary
		boundary += 60
	_update_msr(target - cursor)
	_minute = target
	return sample()


func sample() -> Dictionary:
	return {
		"kind": _kind,
		"rain_mm_h": _rain_mm_h,
		"wind_mps": _wind_mps,
		"visibility_m": _visibility_m,
		"minute": _minute,
		"minutes_since_rain": _minutes_since_rain,
	}


func get_state() -> Dictionary:
	return {
		"minute": _minute,
		"kind": _kind,
		"minutes_since_rain": _minutes_since_rain,
		"has_rained": _has_rained,
		"rain_mm_h": _rain_mm_h,
		"wind_mps": _wind_mps,
		"visibility_m": _visibility_m,
		"rng": _rng.export_state(),
	}


func restore(state: Dictionary) -> bool:
	if not state.has("minute") or not state.has("kind") or not state.has("minutes_since_rain"):
		return false
	if not state.has("has_rained") or not state.has("rain_mm_h") or not state.has("wind_mps"):
		return false
	if not state.has("visibility_m") or not state.has("rng"):
		return false
	var minute: int = int(state["minute"])
	var kind: String = String(state["kind"])
	var msr: int = int(state["minutes_since_rain"])
	var has_rained: bool = bool(state["has_rained"])
	var rain_mm_h: float = float(state["rain_mm_h"])
	var wind_mps: float = float(state["wind_mps"])
	var visibility_m: float = float(state["visibility_m"])
	var rng_state: Dictionary = state["rng"] as Dictionary
	if rng_state == null or rng_state.is_empty():
		return false
	if minute < 0 or msr < -1 or wind_mps < 0.0 or visibility_m <= 0.0:
		return false
	if not KINDS.has(kind):
		return false
	if kind == "RAIN" and rain_mm_h <= 0.0:
		return false
	if kind != "RAIN" and rain_mm_h != 0.0:
		return false
	if kind == "RAIN" and msr != 0:
		return false
	if msr == -1 and has_rained:
		return false
	if msr >= 0 and not has_rained:
		return false
	_rng = SeedRNG.new()
	_rng.import_state(rng_state)
	_minute = minute
	_kind = kind
	_minutes_since_rain = msr
	_has_rained = has_rained
	_rain_mm_h = rain_mm_h
	_wind_mps = wind_mps
	_visibility_m = visibility_m
	return true


func _update_msr(delta: int) -> void:
	if delta <= 0:
		return
	if _kind == "RAIN":
		_has_rained = true
		_minutes_since_rain = 0
	elif _has_rained:
		_minutes_since_rain += delta
	else:
		_minutes_since_rain = -1


func _transition() -> void:
	var next_kind: String = _pick_next(_kind)
	var previous: String = _kind
	_kind = next_kind
	if next_kind == "RAIN":
		_has_rained = true
		_minutes_since_rain = 0
	_generate_params(next_kind)
	if next_kind != previous:
		weather_changed.emit(previous, next_kind)


func _pick_next(current: String) -> String:
	var options: Array = []
	var weights: Array = []
	match current:
		"CLEAR":
			options = ["CLEAR", "CLOUDY", "FOG"]
			weights = [0.5, 0.35, 0.15]
		"CLOUDY":
			options = ["CLEAR", "CLOUDY", "RAIN", "FOG", "GUST"]
			weights = [0.2, 0.3, 0.25, 0.1, 0.15]
		"RAIN":
			options = ["CLOUDY", "RAIN", "FOG", "GUST"]
			weights = [0.35, 0.35, 0.15, 0.15]
		"FOG":
			options = ["CLEAR", "CLOUDY", "FOG", "RAIN"]
			weights = [0.25, 0.35, 0.25, 0.15]
		"GUST":
			options = ["CLOUDY", "GUST", "RAIN"]
			weights = [0.4, 0.35, 0.25]
		_:
			options = ["CLEAR"]
			weights = [1.0]
	var roll: float = _rng.next_float()
	var cumulative: float = 0.0
	for i in range(options.size()):
		cumulative += float(weights[i])
		if roll < cumulative:
			return String(options[i])
	return String(options[options.size() - 1])


func _generate_params(kind: String) -> void:
	match kind:
		"CLEAR":
			_rain_mm_h = 0.0
			_wind_mps = 1.0 + _rng.next_float() * 3.0
			_visibility_m = 20000.0 + _rng.next_float() * 10000.0
		"CLOUDY":
			_rain_mm_h = 0.0
			_wind_mps = 2.0 + _rng.next_float() * 4.0
			_visibility_m = 8000.0 + _rng.next_float() * 7000.0
		"RAIN":
			_rain_mm_h = 1.0 + _rng.next_float() * 11.0
			_wind_mps = 3.0 + _rng.next_float() * 5.0
			_visibility_m = 3000.0 + _rng.next_float() * 4000.0
		"FOG":
			_rain_mm_h = 0.0
			_wind_mps = 0.5 + _rng.next_float() * 1.5
			_visibility_m = 100.0 + _rng.next_float() * 700.0
		"GUST":
			_rain_mm_h = 0.0
			_wind_mps = 12.0 + _rng.next_float() * 10.0
			_visibility_m = 6000.0 + _rng.next_float() * 6000.0
		_:
			_rain_mm_h = 0.0
			_wind_mps = 2.0
			_visibility_m = 25000.0
