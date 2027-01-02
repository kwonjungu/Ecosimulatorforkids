# 곁의 동물을 알아챔: 뼈는 만지지 않고 "볼 것" 후보만 낸다. 갑자기 빨리 움직이면 소리·움직임(급함), 가까우면 눈길.
extends RefCounted

const EVERY: float = 0.1
const SUDDEN_M: float = 9.0
const NEAR_M: float = 5.0
const SUDDEN_SPEED: float = 2.0

var _wait: float = 0.0
var _last: Dictionary = {}


## 불러온 뒤: 옛 자리와 견주면 모든 동물이 갑자기 움직인 것이 된다
func reset(host: Variant) -> void:
	_wait = 0.0
	_last.clear()
	if host is Object and (host as Object).has_meta("gaze_notice"):
		(host as Object).remove_meta("gaze_notice")


func tick(host: Variant, delta: float) -> Dictionary:
	if not (host is Object) or delta <= 0.0:
		return {"ok": false}
	_wait += delta
	if _wait < EVERY:
		return {"ok": true}
	var dt: float = _wait
	_wait = 0.0
	var player: Variant = (host as Object).get("_player")
	var views: Variant = ((host as Object).get_meta("animal_views") if (host as Object).has_meta("animal_views") else null)
	if not (player is Node3D) or not (views is Dictionary):
		return {"ok": false}
	var here: Vector3 = (player as Node3D).position
	var best: Dictionary = {}
	for key: Variant in (views as Dictionary):
		var node: Variant = (views as Dictionary)[key]
		if not (node is Node3D) or not is_instance_valid(node) or not (node as Node3D).visible:
			continue
		var pos: Vector3 = (node as Node3D).position
		var far: float = pos.distance_to(here)
		if far > SUDDEN_M:
			continue
		var was: Vector3 = _last.get(key, pos)
		_last[key] = pos
		var fast: float = was.distance_to(pos) / dt
		var found: Dictionary = {}
		if fast > SUDDEN_SPEED and fast < 30.0:
			found = {"id": "move%s" % key, "pos": pos, "reason": "move", "score": 60.0 - far}
		elif far < NEAR_M:
			found = {"id": "near%s" % key, "pos": pos, "reason": "notice", "score": 45.0 - 3.0 * far}
		if not found.is_empty() and (best.is_empty() or float(found["score"]) > float(best["score"])):
			best = found
	if _last.size() > 64:
		_last.clear()
	(host as Object).set_meta("gaze_notice", best)
	return {"ok": true, "reason": best.get("reason", "")}
