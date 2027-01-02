# file: play/case.gd
extends RefCounted

const MAX_COUNT: int = 3
const PLANT_FIRST: String = "P03"
const SPECIES_TARGET: String = "A06"
const NAME_TARGET: String = "청설모"
const MAX_DISTANCE: float = 8.0
const BAD_INT: int = -1000000

var _actor: String = ""
var _count: int = 0
var _last: int = -1
var _seen: Array = []


func _int_value(v: Variant) -> int:
	if typeof(v) == TYPE_INT:
		return v
	if typeof(v) == TYPE_FLOAT:
		var f: float = v
		if is_finite(f) and f == floor(f):
			return int(f)
	return BAD_INT


func _mark_int(mark: Dictionary, key: String) -> int:
	if not mark.has(key):
		return BAD_INT
	return _int_value(mark[key])


func inspect(mark: Dictionary, plant_id: String) -> bool:
	if mark.is_empty() or _count >= MAX_COUNT:
		return false
	if not mark.has("actor") or not mark.has("kind") or not mark.has("minute"):
		return false
	var actor_value: Variant = mark["actor"]
	var kind_value: Variant = mark["kind"]
	if typeof(actor_value) != TYPE_STRING or typeof(kind_value) != TYPE_STRING:
		return false
	var actor: String = actor_value
	var kind: String = kind_value
	if actor.is_empty():
		return false
	var minute: int = _mark_int(mark, "minute")
	if minute == BAD_INT or minute < 0:
		return false
	if _count == 0:
		if plant_id != PLANT_FIRST or kind != "forage":
			return false
		_actor = actor
		_count = 1
		_last = minute
		return true
	if kind != "move" or actor != _actor or minute <= _last:
		return false
	_count += 1
	_last = minute
	return true

func sight(actor: String, species_id: String, distance: float, in_view: bool, minute: int, position: Vector2, journal: RefCounted) -> bool:
	if actor.is_empty() or not in_view or not is_finite(distance) or distance < 0.0 or distance > MAX_DISTANCE:
		return false
	if journal == null or not journal.has_method("observe"):
		return false
	var result: Dictionary = journal.observe(species_id, minute, position)
	if not result.get("ok", false):
		return false
	if species_id != SPECIES_TARGET:
		return false
	if not _seen.has(actor):
		_seen.append(actor)
	return true

func get_state() -> Dictionary:
	var name: String = ""
	if not _actor.is_empty() and _seen.has(_actor):
		name = NAME_TARGET
	return {
		"actor": _actor,
		"count": _count,
		"last": _last,
		"seen": _seen.duplicate(),
		"name": name,
		"solved": name != "" and _count == MAX_COUNT,
	}


# 01-01 전의 저장에는 옛 이름이 적혀 있다. 불러온 것을 저장된 글과 견주기 전에 새 이름으로 맞춘다
const OLD_NAME := "밤송꼬리"

static func renamed(state: Dictionary) -> Dictionary:
	var incident: Variant = state.get("incident")
	if incident is Dictionary and (incident as Dictionary).get("name") == OLD_NAME:
		(incident as Dictionary)["name"] = NAME_TARGET
	return state


func restore(data: Dictionary) -> bool:
	if data.is_empty():
		return false
	for key: String in ["actor", "count", "last", "seen", "name", "solved"]:
		if not data.has(key):
			return false
	var actor_value: Variant = data["actor"]
	var name_value: Variant = data["name"]
	var seen_value: Variant = data["seen"]
	var solved_value: Variant = data["solved"]
	if typeof(actor_value) != TYPE_STRING or typeof(name_value) != TYPE_STRING:
		return false
	if typeof(seen_value) != TYPE_ARRAY or typeof(solved_value) != TYPE_BOOL:
		return false
	var actor: String = actor_value
	var name: String = name_value
	if name == OLD_NAME:
		name = NAME_TARGET
	var seen: Array = seen_value
	var solved: bool = solved_value
	if name != "" and name != NAME_TARGET:
		return false
	var count: int = _int_value(data["count"])
	var last: int = _int_value(data["last"])
	if count == BAD_INT or last == BAD_INT:
		return false
	if count < 0 or count > MAX_COUNT or last < -1:
		return false
	if (count == 0 and last != -1) or (count > 0 and last < 0):
		return false
	if (count == 0 and actor != "") or (count > 0 and actor.is_empty()):
		return false
	for v: Variant in seen:
		if typeof(v) != TYPE_STRING:
			return false
		var seen_string: String = v
		if seen_string.is_empty():
			return false
	if _has_duplicate(seen):
		return false
	var expected_name: String = ""
	if not actor.is_empty() and seen.has(actor):
		expected_name = NAME_TARGET
	if name != expected_name:
		return false
	if solved != (name != "" and count == MAX_COUNT):
		return false
	_actor = actor
	_count = count
	_last = last
	_seen = seen.duplicate()
	return true

func _has_duplicate(values: Array) -> bool:
	for i: int in range(values.size()):
		for j: int in range(i + 1, values.size()):
			if values[i] == values[j]:
				return true
	return false
