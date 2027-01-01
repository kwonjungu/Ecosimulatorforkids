# file: play/player_action.gd
extends RefCounted

const TABLE: Dictionary = {
	"pick_low": {"seconds": 1.8, "contact": 0.50},
	"pick_high": {"seconds": 1.5, "contact": 0.50},
	"inspect": {"seconds": 1.8, "contact": 0.45},
	"chop": {"seconds": 1.6, "contact": 0.55},
	"plant": {"seconds": 2.0, "contact": 0.60},
	"craft": {"seconds": 2.4, "contact": 0.85},
	"drink": {"seconds": 2.8, "contact": 0.45},
}

var _active: bool = false
var _kind: String = ""
var _target: Vector3 = Vector3.ZERO
var _payload: Dictionary = {}
var _elapsed: float = 0.0
var _seconds: float = 0.0
var _contact_ratio: float = 0.0
var _contact_done: bool = false
var _cancelled: bool = false
var _move_hold: float = 0.0
const CHOP_AGAIN_SEC: float = 1.2  # 연달아 칠 때는 준비를 줄인다
const CHOP_REST_SEC: float = 0.8  # 도끼질이 끝나고 이 안에 다시 치면 연달아 치는 것
var _since: float = INF  # 마지막 동작이 끝난 뒤 흐른 시간

func start(kind: String, target: Vector3, payload: Dictionary = {}) -> Dictionary:
	if _active or not TABLE.has(kind):
		return {"ok": false}
	var again: bool = kind == "chop" and _kind == "chop" and not _cancelled and _since < CHOP_REST_SEC
	_since = 0.0
	var entry: Dictionary = TABLE[kind]
	_kind = kind
	_target = target
	_payload = payload.duplicate(true)
	_elapsed = 0.0
	_seconds = CHOP_AGAIN_SEC if again else float(entry["seconds"])
	_contact_ratio = float(entry["contact"])
	_contact_done = false
	_cancelled = false
	_move_hold = 0.0
	_active = true
	return {"ok": true}

func tick(delta: float, wants_move: bool = false) -> Dictionary:
	if not _active:
		if is_finite(delta) and delta > 0.0:
			_since += delta
		return {
			"active": false,
			"kind": _kind,
			"phase": 0.0,
			"contact": false,
			"target": _target,
			"payload": _payload.duplicate(true),
			"cancelled": _cancelled,
		}
	var d: float = delta if is_finite(delta) and delta >= 0.0 else 0.0
	if not _contact_done or _kind == "inspect":  # 살피기는 다 읽은 뒤에도 움직이면 바로 일어선다
		if wants_move:
			_move_hold += d
			if _move_hold > 0.15:
				_active = false
				_cancelled = true
				return {
					"active": false,
					"kind": _kind,
					"phase": clampf(_elapsed / _seconds, 0.0, 1.0) if _seconds > 0.0 else 0.0,
					"contact": false,
					"target": _target,
					"payload": _payload.duplicate(true),
					"cancelled": true,
				}
		else:
			_move_hold = 0.0
	_elapsed += d
	var contact_now: bool = false
	if not _contact_done and _elapsed >= _seconds * _contact_ratio:
		_contact_done = true
		contact_now = true
	if _elapsed >= _seconds:
		_active = false
		_cancelled = false
		return {
			"active": false,
			"kind": _kind,
			"phase": 1.0,
			"contact": contact_now,
			"target": _target,
			"payload": _payload.duplicate(true),
			"cancelled": false,
		}
	return {
		"active": true,
		"kind": _kind,
		"phase": clampf(_elapsed / _seconds, 0.0, 1.0) if _seconds > 0.0 else 0.0,
		"contact": contact_now,
		"target": _target,
		"payload": _payload.duplicate(true),
		"cancelled": false,
	}

func busy() -> bool:
	return _active

func cancel() -> void:
	if not _active:
		return
	_active = false
	_cancelled = true
