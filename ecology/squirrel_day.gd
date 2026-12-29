# file: ecology/squirrel_day.gd
extends RefCounted

const Soundscape := preload("res://audio/soundscape.gd")

var _state: String = "nest"
var _last_threat: int = -10000
var _state_since: int = -10000


func _is_active(minute: int) -> bool:
	var windows: Dictionary = Soundscape.ACTIVITY_WINDOWS
	if not windows.has("A06"):
		return false
	var list: Array = windows["A06"]
	if list.is_empty():
		return false
	var hour: float = float(posmod(minute, 1440)) / 60.0
	for w in list:
		var start: float = float(w[0])
		var end: float = float(w[1])
		if start <= hour and hour < end:
			return true
	return false


func _dwell(state: String, since: int) -> int:
	if state == "travel":
		return 18 + posmod(int(float(since) / 3.0), 3)
	if state == "rest":
		return 23 + posmod(int(float(since) / 3.0), 3)
	if state == "eat":
		return 4
	return 2


func _result(state: String, kind: String, loss: float) -> Dictionary:
	return {"state": state, "kind": kind, "species_id": "A06", "plant_id": "P03", "loss": loss}


func _state_result(minute: int, berries: float) -> Dictionary:
	if _state == "travel":
		return _result("travel", "move", 0.0)
	if _state == "eat":
		if minute == _state_since:
			return _result("eat", "forage", min(max(berries, 0.0), 0.3))
		return _result("eat", "", 0.0)
	if _state == "call":
		return _result("call", "", 0.0)
	if _state == "rest":
		return _result("rest", "", 0.0)
	return _result(_state, "", 0.0)


func step(minute: int, distance: float, approach: float, berries: float) -> Dictionary:
	if not _is_active(minute):
		_state = "nest"
		_last_threat = -10000
		_state_since = -10000
		return _result("nest", "", 0.0)
	if distance <= 2.0 or (distance <= 6.0 and approach >= 2.0):
		_state = "flee"
		_last_threat = minute
		_state_since = -10000
		return _result("flee", "move", 0.0)
	if distance <= 6.0 and approach >= 0.5:
		_state = "alert"
		_last_threat = minute
		_state_since = -10000
		return _result("alert", "", 0.0)
	if minute - _last_threat < 5:
		if distance <= 12.0:
			_state = "alert"
			return _result("alert", "", 0.0)
		_state = "travel"
		_state_since = minute
		return _result("travel", "move", 0.0)
	if _state == "nest" or _state == "alert" or _state == "flee":
		_state = "travel"
		_state_since = minute
		return _result("travel", "move", 0.0)
	if minute - _state_since >= _dwell(_state, _state_since):
		if _state == "travel":
			_state = "eat" if berries > 0.0 else "rest"
		elif _state == "eat":
			_state = "call"
		elif _state == "call":
			_state = "rest"
		else:
			_state = "travel"
		_state_since = minute
	return _state_result(minute, berries)

