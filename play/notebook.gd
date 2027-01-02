# file: play/notebook.gd
extends RefCounted


func page(state: Dictionary, entries: Dictionary) -> Dictionary:
	var name: String = str(state.get("name", ""))
	var count: int = int(state.get("count", 0))
	var solved: bool = bool(state.get("solved", false))
	var result: Dictionary = {}
	var p: int = 1
	if solved:
		p = 4
	elif count >= 3:
		p = 3
	elif count >= 1:
		p = 2
	else:
		p = 1
	result["page"] = p
	if name == "청설모":
		result["sketch"] = "A06"
		result["unknown"] = []
		if solved:
			result["sentence"] = "보리수 열매를 먹은 건 청설모였다."
		else:
			var seen_count: int = 0
			var raw_entry: Variant = entries.get("A06", {})
			if raw_entry is Dictionary:
				var entry_dict: Dictionary = raw_entry as Dictionary
				var raw_count: Variant = entry_dict.get("count", null)
				if raw_count is int:
					seen_count = raw_count
				elif raw_count is float and is_finite(raw_count):
					seen_count = int(raw_count)
			result["sentence"] = "청설모를 %d번 봤다." % seen_count
	elif name == "":
		result["sketch"] = ""
		result["unknown"] = ["이름", "스케치"]
		result["sentence"] = _sentence_for(p, count)
	else:
		result["sketch"] = ""
		result["unknown"] = ["스케치"]
		result["sentence"] = _sentence_for(p, count)
	var note: String = String(get_meta("trace_note", ""))
	var stored: Variant = get_meta("trace_notes", [])
	var lines: Array = []
	if stored is Array:
		for raw_line: Variant in stored:
			if raw_line is String:
				lines.append(String(raw_line))
	if lines.size() > 3:
		lines = lines.slice(lines.size() - 3, lines.size())
	if note != "" and p >= 2:
		var minute: int = int(state.get("last", 0))
		var day_minute: int = posmod(minute, 1440)
		var line: String = "%02d:%02d %s" % [day_minute / 60, day_minute % 60, note]
		if lines.is_empty() or String(lines[lines.size() - 1]) != line:
			lines.append(line)
			if lines.size() > 3:
				lines.remove_at(0)
			set_meta("trace_notes", lines)
	if not solved and p >= 2:
		for stored_line: String in lines:
			result["sentence"] = String(result["sentence"]) + "\n" + String(stored_line)
	return result

## 화면 글은 첫 줄과 이번에 읽은 자국만. 지난 기록은 공책에 있다
static func short_line(s: String) -> String:
	return s if not s.contains("\n") else s.get_slice("\n", 0) + " " + s.get_slice("\n", s.get_slice_count("\n") - 1)

func _sentence_for(p: int, count: int) -> String:
	if p == 2:
		return "자국을 %d개 살폈다." % count
	if p >= 3:
		return "발자국 주인을 찾아보자."
	return "보리수나무 덤불을 살펴보자."

func book_pages(book: RefCounted, entries: Dictionary) -> Array:
	if book == null or not book.has_method("get_case") or not book.has_method("get_pages"):
		return []
	var case_obj: Variant = book.get_case()
	if case_obj == null or not (case_obj is RefCounted) or not case_obj.has_method("get_state"):
		return []
	var state: Variant = case_obj.get_state()
	if not (state is Dictionary):
		return []
	var result: Array = []
	var first: Dictionary = page(state as Dictionary, entries).duplicate(true) as Dictionary
	result.append(first)
	var pages_result: Variant = book.get_pages()
	if pages_result is Array:
		for raw_page: Variant in pages_result as Array:
			if raw_page is Dictionary:
				result.append((raw_page as Dictionary).duplicate(true))
	return result
