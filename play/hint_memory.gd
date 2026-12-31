# file: play/hint_memory.gd
extends RefCounted

const Hints := preload("res://play/hints.gd")


func capture(host: Variant) -> Dictionary:
	if host == null or not (host is Object):
		return {"ok": false}
	var state: Dictionary
	var hints_obj: Variant = null
	if host.has_meta("hints"):
		hints_obj = host.get_meta("hints")
	if hints_obj is RefCounted and hints_obj.has_method("get_state"):
		var raw_state: Dictionary = hints_obj.get_state()
		state = raw_state.duplicate(true)
	else:
		var fresh: Dictionary = Hints.new().get_state()
		state = fresh.duplicate(true)
	var pages: Array = []
	if host.has_meta("hint_pages"):
		var raw_pages: Variant = host.get_meta("hint_pages")
		if raw_pages is Array:
			pages = (raw_pages as Array).duplicate(true)
	return {"state": state, "pages": pages}


func apply(host: Variant, data: Variant) -> bool:
	if host == null or not (host is Object):
		return false
	host.remove_meta("idle_hint_key")
	host.set_meta("hint_walk_seconds", 0.0)
	var case_obj: Variant = null
	var has_case: bool = false
	if host.has_meta("case"):
		case_obj = host.get_meta("case")
		if case_obj is RefCounted:
			has_case = true
	if data is Dictionary:
		var state_v: Variant = (data as Dictionary).get("state")
		var pages_v: Variant = (data as Dictionary).get("pages")
		if state_v is Dictionary and pages_v is Array:
			var restored: RefCounted = Hints.new()
			var ok: bool = restored.restore((state_v as Dictionary).duplicate(true))
			if ok:
				host.set_meta("hints", restored)
				host.set_meta("hint_pages", (pages_v as Array).duplicate(true))
				if has_case:
					host.set_meta("hints_case", case_obj)
				return true
	host.set_meta("hints", Hints.new())
	host.set_meta("hint_pages", [])
	if has_case:
		host.set_meta("hints_case", case_obj)
	return false

