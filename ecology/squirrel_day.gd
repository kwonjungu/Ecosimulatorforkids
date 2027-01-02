# file: ecology/squirrel_day.gd
extends RefCounted

const Soundscape := preload("res://audio/soundscape.gd")

var _state: String = "nest"
var _last_threat: int = -10000
var _state_since: int = -10000
var _last_flee: int = -10000  # 달아난 때(squirrel_tracker가 적는다). 저장하지 않는다

const HIDE_EARLY := 9  # 달아난 뒤의 쉬기는 보통 쉬기(23~25분)보다 이만큼 짧다: 14~16분(21~24초) 숨어서 꼼짝 않는다


func _is_active(minute: int) -> bool:
	# 낮 동물: 5~11시와 15~19시에 움직이고 밤에는 둥지에 있다. 소리 시간표와 같은 표를 본다
	var hour: float = float(posmod(minute, 1440)) / 60.0
	for window: Array in Soundscape.ACTIVITY_WINDOWS.get("A06", []):
		if float(window[0]) <= hour and hour < float(window[1]):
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
		return _result("eat", "", 0.0)
	if _state == "call":
		return _result("call", "", 0.0)
	if _state == "rest":
		return _result("rest", "", 0.0)
	return _result(_state, "", 0.0)

## bush_gap: 고른 덤불 가운데까지(m). 덤불 곁(1.6m)이 아니면 먹지 않고, 시간이 차도 8분까지 더 간다
func step(minute: int, distance: float, approach: float, berries: float, bush_gap: float = 0.0) -> Dictionary:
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
	# 거리를 모르는 때(이동 계산이 알아챔을 맡음)는 숨기가 먼저다. 뒤에 두면 위협 시각 때문에 바로 길을 떠난다
	if not is_finite(distance) and (_state == "alert" or _state == "flee") and minute - _last_flee < 12:
		_state = "rest"
		_state_since = minute - HIDE_EARLY
		return _result("rest", "", 0.0)
	if minute - _last_threat < 5:
		if distance <= 12.0:
			_state = "alert"
			return _result("alert", "", 0.0)
		if _state != "travel":
			_state_since = minute
		_state = "travel"
		return _result("travel", "move", 0.0)
	if (_state == "alert" or _state == "flee") and minute - _last_flee < 12:
		# 달아나 숨은 동물은 위험이 지나갔다고 바로 길을 떠나지 않는다. 그래야 뒤쫓아 가 다시 볼 수도 있다
		_state = "rest"
		_state_since = minute - HIDE_EARLY
		return _result("rest", "", 0.0)
	if _state == "nest" or _state == "alert" or _state == "flee":
		_state = "travel"
		_state_since = minute
		return _result("travel", "move", 0.0)
	if _state == "eat" and berries <= 0.0:  # 먹던 열매가 다 없어지면 빈 가지를 붙들고 있지 않는다
		_state = "call"
		_state_since = minute
		return _result("call", "", 0.0)
	if minute - _state_since >= _dwell(_state, _state_since):
		if _state == "travel" and bush_gap > 1.6 and minute - _state_since < _dwell(_state, _state_since) + 8:
			return _state_result(minute, berries)
		if _state == "travel":
			_state = "eat" if berries > 0.0 and bush_gap <= 1.6 else "rest"
		elif _state == "eat":
			_state = "call"
		elif _state == "call":
			_state = "rest"
		else:
			_state = "travel"
		_state_since = minute
		if _state == "eat":
			return _result("eat", "forage", min(max(berries, 0.0), 0.3))
	return _state_result(minute, berries)

