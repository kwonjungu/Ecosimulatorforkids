# file: player/journal.gd
extends RefCounted

var _entries: Dictionary = {}
var _total_observations: int = 0


func _to_int(v: Variant) -> int:
	if typeof(v) == TYPE_INT:
		return int(v)
	if typeof(v) == TYPE_FLOAT and float(v) == float(v) and float(v) > -INF and float(v) < INF and floorf(float(v)) == float(v):
		return int(v)
	return -1


func _to_float(v: Variant) -> float:
	if typeof(v) == TYPE_INT:
		return float(v)
	if typeof(v) == TYPE_FLOAT and float(v) == float(v) and float(v) > -INF and float(v) < INF:
		return float(v)
	return NAN


func _parse_vec(v: Variant) -> Vector2:
	if typeof(v) != TYPE_ARRAY or (v as Array).size() != 2:
		return Vector2(NAN, NAN)
	var arr: Array = v
	var x: float = _to_float(arr[0])
	var y: float = _to_float(arr[1])
	if x != x or y != y:
		return Vector2(NAN, NAN)
	return Vector2(x, y)


func observe(species_id: String, minute: int, position: Vector2) -> Dictionary:
	if species_id == "" or minute < 0 or not position.is_finite():
		return {"ok": false, "is_new": false, "entry": {}}
	_total_observations += 1
	if _entries.has(species_id):
		var e: Dictionary = _entries[species_id].duplicate()
		var last_minute: int = int(e.get("last_minute", 0))
		if minute >= last_minute:
			e["last_minute"] = minute
			e["last_position"] = position
		var first_minute: int = int(e.get("first_minute", 0))
		if minute < first_minute:
			e["first_minute"] = minute
			e["first_position"] = position
		e["count"] = int(e.get("count", 0)) + 1
		_entries[species_id] = e
		return {"ok": true, "is_new": false, "entry": e.duplicate()}
	var entry: Dictionary = {
		"species_id": species_id,
		"first_minute": minute,
		"first_position": position,
		"last_minute": minute,
		"last_position": position,
		"count": 1,
	}
	_entries[species_id] = entry
	return {"ok": true, "is_new": true, "entry": entry.duplicate()}

func has_discovered(species_id: String) -> bool:
	return _entries.has(species_id)


func get_entry(species_id: String) -> Dictionary:
	if not _entries.has(species_id):
		return {}
	return (_entries[species_id] as Dictionary).duplicate()


func get_all_entries() -> Dictionary:
	var out: Dictionary = {}
	for k: Variant in _entries.keys():
		out[str(k)] = (_entries[k] as Dictionary).duplicate()
	return out


func get_discovered_count() -> int:
	return _entries.size()


func get_total_observations() -> int:
	return _total_observations


func get_state() -> Dictionary:
	var entries: Dictionary = {}
	for k: Variant in _entries.keys():
		var e: Dictionary = _entries[k]
		var fp: Vector2 = e["first_position"]
		var lp: Vector2 = e["last_position"]
		entries[str(k)] = {
			"species_id": str(e["species_id"]),
			"first_minute": int(e["first_minute"]),
			"first_position": [fp.x, fp.y],
			"last_minute": int(e["last_minute"]),
			"last_position": [lp.x, lp.y],
			"count": int(e["count"]),
		}
	return {"entries": entries, "total_observations": _total_observations}


func restore(state: Dictionary) -> bool:
	if not state.has("entries") or not state.has("total_observations"):
		return false
	var raw: Variant = state["entries"]
	var total: int = _to_int(state["total_observations"])
	if typeof(raw) != TYPE_DICTIONARY or total < 0:
		return false
	var new_entries: Dictionary = {}
	var count_sum: int = 0
	for k: Variant in (raw as Dictionary).keys():
		var id: String = str(k)
		var e: Variant = (raw as Dictionary)[k]
		if id == "" or typeof(e) != TYPE_DICTIONARY:
			return false
		var d: Dictionary = e
		if str(d.get("species_id", "")) != id:
			return false
		var first_minute: int = _to_int(d.get("first_minute", -1))
		var last_minute: int = _to_int(d.get("last_minute", -1))
		var count: int = _to_int(d.get("count", -1))
		var fp: Vector2 = _parse_vec(d.get("first_position", []))
		var lp: Vector2 = _parse_vec(d.get("last_position", []))
		if first_minute < 0 or last_minute < 0 or count < 1 or first_minute > last_minute or not fp.is_finite() or not lp.is_finite():
			return false
		count_sum += count
		new_entries[id] = {
			"species_id": id,
			"first_minute": first_minute,
			"first_position": fp,
			"last_minute": last_minute,
			"last_position": lp,
			"count": count,
		}
	if count_sum != total:
		return false
	_entries = new_entries
	_total_observations = total
	return true

