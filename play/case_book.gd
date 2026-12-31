# file: play/case_book.gd
extends RefCounted

const CaseScript := preload("res://play/case.gd")

const WEATHER_LABELS := {
	"CLEAR": "맑음",
	"CLOUDY": "흐림",
	"RAIN": "비",
	"FOG": "짙은 안개",
	"GUST": "돌풍",
}

var _active: RefCounted = null
var _records: Array = []
var _closed: bool = false


func get_case() -> RefCounted:
	if _active == null:
		_active = CaseScript.new()
	return _active


func finish(seen_minute: int, weather: Dictionary) -> Dictionary:
	if _closed:
		return {"ok": false}
	if seen_minute < 0:
		return {"ok": false}
	if not weather.has("kind"):
		return {"ok": false}
	var kind: Variant = weather["kind"]
	if typeof(kind) != TYPE_STRING:
		return {"ok": false}
	if not WEATHER_LABELS.has(kind):
		return {"ok": false}
	var state: Dictionary = get_case().get_state()
	if not bool(state.get("solved", false)):
		return {"ok": false}
	if str(state.get("name", "")) != "밤송꼬리":
		return {"ok": false}
	var count: int = int(state.get("count", 0))
	var marks: Array = _marks_for(count)
	var seen_time: String = _time_string(seen_minute)
	var weather_name: String = str(WEATHER_LABELS[kind])
	var page: Dictionary = {
		"page": 5 + _records.size(),
		"sketch": "A06",
		"sentence": _sentence_for(marks, seen_time, weather_name),
		"unknown": [],
	}
	var record: Dictionary = {
		"actor": str(state.get("actor", "")),
		"marks": marks.duplicate(),
		"seen_minute": seen_minute,
		"seen_time": seen_time,
		"weather_kind": str(kind),
		"weather": weather_name,
		"state": state.duplicate(true),
		"page": page.duplicate(true),
	}
	_records.append(record)
	_closed = true
	return {
		"ok": true,
		"record": record.duplicate(true),
		"page": page.duplicate(true),
		"count": _records.size(),
	}


func start_next() -> RefCounted:
	_active = CaseScript.new()
	_closed = false
	return _active


func get_pages() -> Array:
	var out: Array = []
	for record: Variant in _records:
		var rec: Dictionary = record
		out.append(rec["page"].duplicate(true))
	return out


func get_records() -> Array:
	var out: Array = []
	for record: Variant in _records:
		out.append(record.duplicate(true))
	return out


func get_state() -> Dictionary:
	return {
		"version": 1,
		"case": get_case().get_state().duplicate(true),
		"records": get_records(),
		"closed": _closed,
	}


func restore(data: Dictionary) -> bool:
	if data.is_empty():
		return false
	if not data.has("version") or not data.has("case") or not data.has("records") or not data.has("closed"):
		return false
	var version: Variant = data["version"]
	if not _is_int_value(version) or int(version) != 1:
		return false
	var case_data: Variant = data["case"]
	if typeof(case_data) != TYPE_DICTIONARY:
		return false
	var case_dict: Dictionary = case_data
	var case_state: Dictionary = _normalized_case_state(case_dict)
	if case_state.is_empty():
		return false
	var records_data: Variant = data["records"]
	if typeof(records_data) != TYPE_ARRAY:
		return false
	var records_arr: Array = records_data
	var closed: Variant = data["closed"]
	if typeof(closed) != TYPE_BOOL:
		return false
	var closed_bool: bool = closed
	var normalized_records: Array = []
	for index: int in range(records_arr.size()):
		var element: Variant = records_arr[index]
		if typeof(element) != TYPE_DICTIONARY:
			return false
		var normalized: Dictionary = _normalized_record(element, index)
		if normalized.is_empty():
			return false
		normalized_records.append(normalized)
	if closed_bool:
		if normalized_records.is_empty():
			return false
		var last_record: Dictionary = normalized_records[normalized_records.size() - 1]
		var last_state: Dictionary = last_record["state"]
		var previous: Array = last_state["seen"]
		var current: Array = case_state["seen"]
		if current.slice(0, previous.size()) != previous:
			return false
		var expected: Dictionary = last_state.duplicate()
		expected["seen"] = current
		if not _dict_equal(expected, case_state):
			return false
	var new_case: RefCounted = CaseScript.new()
	if not new_case.restore(case_dict):
		return false
	_active = new_case
	_records = normalized_records
	_closed = closed_bool
	return true

func _is_int_value(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	if typeof(v) == TYPE_FLOAT:
		var f: float = v
		return is_finite(f) and floor(f) == f
	return false


func _time_string(minute: int) -> String:
	var day: int = minute / 1440 + 1
	var hh: int = (minute % 1440) / 60
	var mm: int = minute % 60
	return "%d일차 %02d:%02d" % [day, hh, mm]


func _marks_for(count: int) -> Array:
	var marks: Array = []
	for i: int in range(count):
		if i == 0:
			marks.append("베어 먹은 자국")
		else:
			marks.append("작은 발자국")
	return marks


func _sentence_for(marks: Array, seen_time: String, weather_name: String) -> String:
	return "흔적 순서: " + " → ".join(marks) + " / 본 시각: " + seen_time + " / 날씨: " + weather_name


func _normalized_case_state(case_dict: Dictionary) -> Dictionary:
	var probe: RefCounted = CaseScript.new()
	if not probe.restore(case_dict):
		return {}
	return probe.get_state().duplicate(true)


func _normalized_record(element: Dictionary, index: int) -> Dictionary:
	var keys: Array = ["actor", "marks", "seen_minute", "seen_time", "weather_kind", "weather", "state", "page"]
	for key: String in keys:
		if not element.has(key):
			return {}
	var state_data: Variant = element["state"]
	if typeof(state_data) != TYPE_DICTIONARY:
		return {}
	var state_dict: Dictionary = state_data
	var state_state: Dictionary = _normalized_case_state(state_dict)
	if state_state.is_empty():
		return {}
	if not bool(state_state.get("solved", false)):
		return {}
	if str(state_state.get("name", "")) != "밤송꼬리":
		return {}
	var actor: Variant = element["actor"]
	if typeof(actor) != TYPE_STRING or str(actor).is_empty():
		return {}
	if str(actor) != str(state_state.get("actor", "")):
		return {}
	var count: int = int(state_state.get("count", 0))
	var expected_marks: Array = _marks_for(count)
	var marks_data: Variant = element["marks"]
	if typeof(marks_data) != TYPE_ARRAY:
		return {}
	var marks_arr: Array = marks_data
	if marks_arr.size() != expected_marks.size():
		return {}
	for i: int in range(expected_marks.size()):
		var mark: Variant = marks_arr[i]
		if typeof(mark) != TYPE_STRING or str(mark) != str(expected_marks[i]):
			return {}
	var seen_minute_data: Variant = element["seen_minute"]
	if not _is_int_value(seen_minute_data) or int(seen_minute_data) < 0:
		return {}
	var seen_minute: int = int(seen_minute_data)
	var seen_time_data: Variant = element["seen_time"]
	if typeof(seen_time_data) != TYPE_STRING:
		return {}
	var expected_time: String = _time_string(seen_minute)
	if str(seen_time_data) != expected_time:
		return {}
	var kind_data: Variant = element["weather_kind"]
	if typeof(kind_data) != TYPE_STRING or not WEATHER_LABELS.has(kind_data):
		return {}
	var weather_name: String = str(WEATHER_LABELS[kind_data])
	var weather_data: Variant = element["weather"]
	if typeof(weather_data) != TYPE_STRING or str(weather_data) != weather_name:
		return {}
	var expected_sentence: String = _sentence_for(expected_marks, expected_time, weather_name)
	var page_data: Variant = element["page"]
	if typeof(page_data) != TYPE_DICTIONARY:
		return {}
	var page_dict: Dictionary = page_data
	for key: String in ["page", "sketch", "sentence", "unknown"]:
		if not page_dict.has(key):
			return {}
	var page_num: Variant = page_dict["page"]
	if not _is_int_value(page_num) or int(page_num) != 5 + index:
		return {}
	if str(page_dict.get("sketch", "")) != "A06":
		return {}
	if str(page_dict.get("sentence", "")) != expected_sentence:
		return {}
	var unknown_data: Variant = page_dict["unknown"]
	if typeof(unknown_data) != TYPE_ARRAY or Array(unknown_data).size() != 0:
		return {}
	var page: Dictionary = {
		"page": 5 + index,
		"sketch": "A06",
		"sentence": expected_sentence,
		"unknown": [],
	}
	return {
		"actor": str(actor),
		"marks": expected_marks.duplicate(),
		"seen_minute": seen_minute,
		"seen_time": expected_time,
		"weather_kind": str(kind_data),
		"weather": weather_name,
		"state": state_state,
		"page": page,
	}


func _dict_equal(a: Dictionary, b: Dictionary) -> bool:
	return a == b
