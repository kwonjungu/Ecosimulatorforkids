# file: core/clock.gd
extends RefCounted

signal day_passed(day: int)

var paused: bool = false
var speed: float = 1.0

const _SECONDS_PER_MINUTE: float = 1.5
const _MINUTES_PER_DAY: int = 1440

var _total_minutes: int = 0
var _carry_seconds: float = 0.0


func advance_seconds(real_seconds: float) -> int:
	if paused or real_seconds <= 0.0:
		return 0
	_carry_seconds += real_seconds * speed
	var whole_minutes: int = int(_carry_seconds / _SECONDS_PER_MINUTE)
	if whole_minutes <= 0:
		return 0
	_carry_seconds -= float(whole_minutes) * _SECONDS_PER_MINUTE
	_advance(whole_minutes)
	return whole_minutes


func advance_minutes(minutes: int) -> void:
	if minutes <= 0:
		return
	_advance(minutes)


func total_minutes() -> int:
	return _total_minutes


func day() -> int:
	return _total_minutes / _MINUTES_PER_DAY


func minute_of_day() -> int:
	return _total_minutes % _MINUTES_PER_DAY


func get_state() -> Dictionary:
	return {
		"total_minutes": _total_minutes,
		"remainder_seconds": _carry_seconds,
		"paused": paused,
		"speed": speed,
	}


func restore(state: Dictionary) -> void:
	_total_minutes = int(state.get("total_minutes", 0))
	_carry_seconds = float(state.get("remainder_seconds", 0.0))
	paused = bool(state.get("paused", false))
	speed = float(state.get("speed", 1.0))


func _advance(minutes: int) -> void:
	var old_day: int = day()
	_total_minutes += minutes
	var new_day: int = day()
	for d in range(old_day + 1, new_day + 1):
		day_passed.emit(d)

func minute_fraction() -> float:
	return clampf(_carry_seconds / _SECONDS_PER_MINUTE, 0.0, 0.999)
