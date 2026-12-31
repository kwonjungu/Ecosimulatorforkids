# "지금 볼 것" 하나를 고른다. 사람과 동물이 같은 자료 모양을 쓴다:
# 후보 {"id": String, "pos": Vector3 (또는 "yaw": 라디안), "reason": String, "score": float, "urgent": bool}
extends RefCounted

const HOLD: Dictionary = {"hand": 0.4, "pick": 0.8, "sound": 1.2, "move": 1.0, "notice": 1.0, "book": 0.4, "heading": 0.0, "glance": 1.2}
const SWITCH: float = 1.2  # 새것이 20% 넘게 셀 때만 바꾼다

var current: Dictionary = {}
var held: float = 0.0


func choose(candidates: Array, delta: float) -> Dictionary:
	held += delta
	var best: Dictionary = {}
	var same: Dictionary = {}
	for c: Dictionary in candidates:
		if best.is_empty() or float(c["score"]) > float(best["score"]):
			best = c
		if not current.is_empty() and c["id"] == current["id"]:
			same = c
	var kept: bool = held < float(HOLD.get(current.get("reason", ""), 0.4))  # heading은 0: 직접 조작
	if not same.is_empty():
		current = same  # 자리는 새 값을 따른다
		if best["id"] == same["id"] or (not bool(best.get("urgent", false)) and (kept or float(best["score"]) <= float(same["score"]) * SWITCH)):
			return current
	elif not current.is_empty() and kept and not bool(best.get("urgent", false)) and float(best.get("score", 0.0)) <= float(current["score"]) * SWITCH:
		return current  # 잠깐 안 보여도 유지 시간까지는 마지막 자리를 본다
	current = best
	held = 0.0
	return current
