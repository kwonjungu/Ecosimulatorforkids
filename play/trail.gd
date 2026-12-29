# file: play/trail.gd
extends RefCounted

const MAX_DIST: float = 2.5
const COS_45: float = 0.7071067811865476

func pick(events: Array, actors: Array, origin: Vector3, facing: Vector3) -> Dictionary:
	if actors.size() != events.size():
		return {}
	var best: Dictionary = {}
	var best_dist: float = 0.0
	var have_best: bool = false
	for i: int in range(events.size()):
		var ev: Variant = events[i]
		if not (ev is Dictionary):
			continue
		var e: Dictionary = ev
		var kind: String = String(e.get("kind", ""))
		if kind != "forage" and kind != "move":
			continue
		var actor: String = String(actors[i])
		if actor == "":
			continue
		var pos: Vector3 = e.get("position", Vector3.ZERO)
		if not (pos is Vector3):
			continue
		var to: Vector3 = pos - origin
		var dist: float = to.length()
		if dist > MAX_DIST:
			continue
		if dist > 0.0:
			if facing.length() <= 0.0:
				continue
			var dot: float = (to.normalized().dot(facing.normalized()))
			if dot < COS_45 - 0.000001:
				continue
		if not have_best or dist < best_dist:
			var age: int = int(e.get("age", 0))
			var fresh: String = "방금" if age < 60 else ("몇 시간 전" if age < 360 else "오래됨")
			var shape: String = "베어 먹은 자국" if kind == "forage" else "작은 발자국"
			best = {
				"actor": actor,
				"minute": int(e.get("minute", 0)),
				"cell": int(e.get("cell", 0)),
				"kind": kind,
				"shape": shape,
				"fresh": fresh,
			}
			best_dist = dist
			have_best = true
	return best

func follows(first: Dictionary, second: Dictionary) -> bool:
	if first.is_empty() or second.is_empty():
		return false
	if String(first.get("actor", "")) != String(second.get("actor", "")):
		return false
	if String(second.get("kind", "")) != "move":
		return false
	return int(second.get("minute", 0)) > int(first.get("minute", 0))

func describe(picked: Dictionary, events: Array) -> String:
	if picked.is_empty():
		return ""
	var kind: String = String(picked.get("kind", ""))
	var minute: int = int(picked.get("minute", 0))
	var actor: String = String(picked.get("actor", ""))
	var fresh: String = String(picked.get("fresh", ""))
	var has_wet: bool = picked.has("wet")
	var wet: bool = bool(picked.get("wet", false))
	var found: bool = false
	var direction: Vector2 = Vector2.ZERO
	var freshness: float = 1.0
	for i: int in range(events.size()):
		var ev: Variant = events[i]
		if not (ev is Dictionary):
			continue
		var e: Dictionary = ev
		if String(e.get("kind", "")) != kind:
			continue
		if int(e.get("minute", 0)) != minute:
			continue
		if str(int(e.get("actor", 0))) != actor:
			continue
		if picked.has("cell") and e.has("cell") and int(e.get("cell", 0)) != int(picked.get("cell", 0)):
			continue
		var d: Variant = e.get("direction", Vector2.ZERO)
		if d is Vector2:
			direction = d
		freshness = float(e.get("freshness", 1.0))
		found = true
		if not has_wet:
			wet = bool(e.get("wet", false))
			if wet or int(e.get("wash", 0)) > 0:
				if freshness >= 0.7:
					fresh = "방금"
				elif freshness >= 0.35:
					fresh = "몇 시간 전"
				else:
					fresh = "오래됨"
		break
	var fresh_sentence: String = ""
	if fresh == "방금":
		fresh_sentence = "방금 생긴 것 같다."
	elif fresh == "몇 시간 전":
		fresh_sentence = "생긴 지 몇 시간 된 것 같다."
	else:
		fresh_sentence = "생긴 지 오래되었다."
	var shape_sentence: String = ""
	if kind == "forage":
		shape_sentence = "작게 베어 먹은 자국이다."
	elif kind == "move":
		if found and direction.length() > 0.0 and freshness >= 0.5:
			var angle: float = atan2(direction.x, -direction.y)
			var index: int = posmod(roundi(angle / (PI / 4.0)), 8)
			var names: Array[String] = ["북", "북동", "동", "남동", "남", "남서", "서", "북서"]
			shape_sentence = "%s쪽으로 간 작은 발자국이다." % names[index]
		else:
			shape_sentence = "간 쪽을 알 수 없는 작은 발자국이다."
	var result: String = shape_sentence + " " + fresh_sentence
	if wet:
		result += " 빗물에 번져 흐릿하다."
	return result

func read(events: Array, actors: Array, origin: Vector3, facing: Vector3) -> Dictionary:
	var picked: Dictionary = pick(events, actors, origin, facing)
	if picked.is_empty():
		return {}
	var kind: String = String(picked.get("kind", ""))
	var minute: int = int(picked.get("minute", 0))
	var actor: String = String(picked.get("actor", ""))
	var fresh: String = String(picked.get("fresh", ""))
	var wet: bool = false
	for i: int in range(events.size()):
		var ev: Variant = events[i]
		if not (ev is Dictionary):
			continue
		var e: Dictionary = ev
		if String(e.get("kind", "")) != kind:
			continue
		if int(e.get("minute", 0)) != minute:
			continue
		if str(int(e.get("actor", 0))) != actor:
			continue
		if picked.has("cell") and e.has("cell") and int(e.get("cell", 0)) != int(picked.get("cell", 0)):
			continue
		var freshness: float = float(e.get("freshness", 1.0))
		if freshness >= 0.7:
			fresh = "방금"
		elif freshness >= 0.35:
			fresh = "몇 시간 전"
		else:
			fresh = "오래됨"
		wet = bool(e.get("wet", false))
		break
	var shape: String = "베어 먹은 자국" if kind == "forage" else "작은 발자국"
	return {
		"actor": actor,
		"minute": minute,
		"cell": int(picked.get("cell", 0)),
		"kind": kind,
		"shape": shape,
		"fresh": fresh,
		"wet": wet,
	}

