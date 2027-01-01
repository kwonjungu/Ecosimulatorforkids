# file: play/trail.gd
extends RefCounted

const MAX_DIST: float = 2.5
const COS_45: float = 0.7071067811865476
const LEVEL_M: float = 0.75  # 높이 차이가 이 안이면 같은 땅의 자국으로 보고 앞쪽 각도를 눕혀 잰다

## 자국의 나이를 말하는 말. 지난 시간과 바랜 정도(비에 씻기면 빨리 바랜다) 가운데 더 오래된 쪽을 쓴다.
## 바랜 정도만 보면 여섯 시간 넘은 먹은 자국도 "방금"이 되어 거짓 단서가 된다
static func age_word(e: Dictionary) -> String:
	var age: int = int(e.get("age", 0))
	var step: int = 0 if age < 60 else (1 if age < 360 else 2)
	if e.has("freshness"):
		var value: float = float(e["freshness"])
		step = maxi(step, 0 if value >= 0.7 else (1 if value >= 0.35 else 2))
	return ["방금", "몇 시간 전", "오래됨"][step]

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
		# 발밑 자국은 높이 차이만으로 시선에서 벗어나므로 눕혀 잰다. 머리 위나 한참 아래는 눈에 보이는 각 그대로
		var level: bool = absf(to.y) <= LEVEL_M
		var seen: Vector3 = Vector3(to.x, 0.0, to.z) if level else to
		var ahead: Vector3 = Vector3(facing.x, 0.0, facing.z) if level else facing
		if seen.length() > 0.001:
			if ahead.length() <= 0.0:
				continue
			var dot: float = seen.normalized().dot(ahead.normalized())
			if dot < COS_45 - 0.000001:
				continue
		if not have_best or dist < best_dist:
			var fresh: String = age_word(e)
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
		if picked.get("position") is Vector3 and e.get("position") is Vector3 and (e["position"] as Vector3).distance_squared_to(picked["position"]) > 0.0025:
			continue  # 꺾어 달아난 짐승은 같은 분에 여러 줄을 남긴다
		var d: Variant = e.get("direction", Vector2.ZERO)
		if d is Vector2:
			direction = d
		freshness = float(e.get("freshness", 1.0))
		found = true
		if not has_wet:
			wet = bool(e.get("wet", false))
			if wet or int(e.get("wash", 0)) > 0:
				fresh = age_word(e)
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
		fresh = age_word(e)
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

