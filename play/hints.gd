# file: play/hints.gd
extends RefCounted

const STALL_MINUTES: int = 60

var _initialized: bool = false
var _last_minute: int = -1
var _anchor_minute: int = -1
var _last_count: int = 0
var _last_name: String = ""
var _last_solved: bool = false
var _used: Array = []

func _is_int_like(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	if typeof(v) == TYPE_FLOAT:
		return is_finite(float(v)) and floor(float(v)) == float(v)
	return false

func _int_of(v: Variant) -> int:
	if typeof(v) == TYPE_INT:
		return int(v)
	return int(float(v))

func _is_raining(weather: Dictionary) -> bool:
	if weather.has("kind") and typeof(weather["kind"]) == TYPE_STRING and weather["kind"] == "RAIN":
		return true
	if weather.has("rain_mm_h"):
		var r: Variant = weather["rain_mm_h"]
		if typeof(r) == TYPE_INT and int(r) > 0:
			return true
		if typeof(r) == TYPE_FLOAT and is_finite(float(r)) and float(r) > 0.0:
			return true
	return false

func _candidates(count: int, name: String, raining: bool, clock_minute: int = -1) -> Array:
	var list: Array = []
	if count == 0:
		if clock_minute >= 0:
			var m: int = posmod(clock_minute, 1440)
			if m >= 240 and m < 1140 and _used.is_empty():
				list.append("덤불의 주인은 지금 자는 모양이다. 해가 기울면 다시 와 보자.")
		list.append("익은 보리수 열매 아래에 부스러기가 떨어져 있다.")
		list.append("풀밭과 숲 경계의 덤불 가지가 유독 흔들렸다.")
		list.append("해 질 녘이면 덤불 근처가 유독 소란스럽다.")
	elif count == 1 or count == 2:
		if raining:
			list.append("빗물에 오래된 발자국이 빠르게 흐려지고 있다.")
		list.append("또렷한 발자국이 더 최근에 남긴 흔적이다.")
		list.append("발자국 끝쪽 풀잎이 같은 결로 눌려 있다.")
		list.append("길이 끊기면 한 걸음 물러나 주변을 살핀다.")
	elif count >= 3 and name == "":
		list.append("발소리가 크면 덤불 기척이 금세 멎는다.")
		list.append("열매 남은 덤불 곁에 가만히 서 있어 본다.")
		list.append("어스름이 깔리면 숲 가장자리가 깨어난다.")
	return list

func _next_page(pages: Array) -> int:
	var best: int = 0
	var found: bool = false
	for p: Variant in pages:
		if typeof(p) == TYPE_DICTIONARY:
			var d: Dictionary = p
			if d.has("page") and _is_int_like(d["page"]):
				var v: int = _int_of(d["page"])
				if not found or v > best:
					best = v
					found = true
	if not found:
		return 1
	return best + 1

func update(state: Dictionary, minute: int, pages: Array, weather: Dictionary = {}, clock_minute: int = -1) -> Dictionary:
	if state.is_empty():
		return {"ok": false}
	if not state.has("count") or not state.has("name") or not state.has("solved"):
		return {"ok": false}
	if not _is_int_like(state["count"]):
		return {"ok": false}
	if typeof(state["name"]) != TYPE_STRING:
		return {"ok": false}
	if typeof(state["solved"]) != TYPE_BOOL:
		return {"ok": false}
	var count: int = _int_of(state["count"])
	var name: String = state["name"]
	var solved: bool = state["solved"]
	if count < 0 or minute < 0:
		return {"ok": false}
	if _initialized and minute < _last_minute:
		return {"ok": false}
	var pages_copy: Array = pages.duplicate(true)
	if not _initialized:
		_initialized = true
		_last_minute = minute
		_anchor_minute = minute
		_last_count = count
		_last_name = name
		_last_solved = solved
		return {"ok": true, "added": false, "sentence": "", "page": {}, "pages": pages_copy}
	_last_minute = minute
	if solved:
		_anchor_minute = minute
		_last_count = count
		_last_name = name
		_last_solved = solved
		return {"ok": true, "added": false, "sentence": "", "page": {}, "pages": pages_copy}
	if count != _last_count or name != _last_name:
		_anchor_minute = minute
		_last_count = count
		_last_name = name
		_last_solved = solved
		return {"ok": true, "added": false, "sentence": "", "page": {}, "pages": pages_copy}
	_last_solved = solved
	if minute - _anchor_minute < STALL_MINUTES:
		return {"ok": true, "added": false, "sentence": "", "page": {}, "pages": pages_copy}
	var raining: bool = _is_raining(weather)
	var clock: int = posmod(clock_minute, 1440) if clock_minute >= 0 else posmod(minute, 1440)
	var picked: String = ""
	for cand: Variant in _candidates(count, name, raining, clock):
		var s: String = cand
		if not _used.has(s):
			picked = s
			break
	if picked == "":
		return {"ok": true, "added": false, "sentence": "", "page": {}, "pages": pages_copy}
	_used.append(picked)
	_anchor_minute = minute
	var new_page: Dictionary = {
		"page": _next_page(pages),
		"sketch": "",
		"sentence": picked,
		"unknown": ["이름", "스케치"],
	}
	var out_pages: Array = pages_copy.duplicate(true)
	out_pages.append(new_page.duplicate(true))
	return {"ok": true, "added": true, "sentence": picked, "page": new_page.duplicate(true), "pages": out_pages}

func get_notes() -> Array:
	return _used.duplicate()

func get_state() -> Dictionary:
	return {
		"initialized": _initialized,
		"last_minute": _last_minute,
		"anchor_minute": _anchor_minute,
		"last_count": _last_count,
		"last_name": _last_name,
		"last_solved": _last_solved,
		"used": _used.duplicate(),
	}

func restore(data: Dictionary) -> bool:
	if data.size() != 7:
		return false
	for k: String in ["initialized", "last_minute", "anchor_minute", "last_count", "last_name", "last_solved", "used"]:
		if not data.has(k):
			return false
	if typeof(data["initialized"]) != TYPE_BOOL:
		return false
	if not _is_int_like(data["last_minute"]) or not _is_int_like(data["anchor_minute"]):
		return false
	if not _is_int_like(data["last_count"]):
		return false
	if typeof(data["last_name"]) != TYPE_STRING:
		return false
	if typeof(data["last_solved"]) != TYPE_BOOL:
		return false
	if typeof(data["used"]) != TYPE_ARRAY:
		return false
	var last_minute: int = _int_of(data["last_minute"])
	var anchor_minute: int = _int_of(data["anchor_minute"])
	var last_count: int = _int_of(data["last_count"])
	if last_count < 0:
		return false
	var used: Array = data["used"]
	var seen: Array = []
	for u: Variant in used:
		if typeof(u) != TYPE_STRING or u == "":
			return false
		if seen.has(u):
			return false
		seen.append(u)
	var initialized: bool = data["initialized"]
	if not initialized:
		if last_minute != -1 or anchor_minute != -1 or not used.is_empty():
			return false
	else:
		if last_minute < 0 or anchor_minute < 0 or anchor_minute > last_minute:
			return false
	_initialized = initialized
	_last_minute = last_minute
	_anchor_minute = anchor_minute
	_last_count = last_count
	_last_name = data["last_name"]
	_last_solved = data["last_solved"]
	_used = used.duplicate()
	return true
