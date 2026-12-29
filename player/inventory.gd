# file: player/inventory.gd
extends RefCounted

var size: int = 0
var limits: Dictionary = {}
var _slots: Array = []


func setup(slot_count: int, stack_limits: Dictionary) -> void:
	size = slot_count
	limits = stack_limits.duplicate()
	_slots = []


func _is_known(id: String) -> bool:
	return limits.has(id)


func _stack_limit(id: String) -> int:
	return int(limits[id])


func add_item(id: String, count: int) -> int:
	if count <= 0 or not _is_known(id):
		return 0
	var limit: int = _stack_limit(id)
	if limit <= 0:
		return 0
	var remaining: int = count
	var added: int = 0
	for slot in _slots:
		if remaining <= 0:
			break
		if String(slot["id"]) == id and int(slot["count"]) < limit:
			var room: int = limit - int(slot["count"])
			var put: int = mini(remaining, room)
			slot["count"] = int(slot["count"]) + put
			remaining -= put
			added += put
	while remaining > 0 and _slots.size() < size:
		var put: int = mini(remaining, limit)
		_slots.append({"id": id, "count": put})
		remaining -= put
		added += put
	return added

func remove_item(id: String, count: int) -> int:
	if count <= 0 or not _is_known(id):
		return 0
	var remaining: int = count
	var removed: int = 0
	var i: int = _slots.size() - 1
	while i >= 0 and remaining > 0:
		var slot: Dictionary = _slots[i]
		if String(slot["id"]) == id:
			var take: int = mini(remaining, int(slot["count"]))
			slot["count"] = int(slot["count"]) - take
			remaining -= take
			removed += take
			if int(slot["count"]) <= 0:
				_slots.remove_at(i)
		i -= 1
	return removed


func count_item(id: String) -> int:
	var total: int = 0
	for slot in _slots:
		if String(slot["id"]) == id:
			total += int(slot["count"])
	return total


func get_state() -> Array:
	var result: Array = []
	for slot in _slots:
		result.append({"id": String(slot["id"]), "count": int(slot["count"])})
	return result


func _as_integer(value: Variant) -> int:
	if value is bool:
		return -1
	if value is int:
		return value
	if value is float:
		var f: float = value
		if f != f or f == INF or f == -INF:
			return -1
		if f != floor(f):
			return -1
		return int(f)
	return -1


func restore(state: Array) -> bool:
	if state.size() > size:
		return false
	var new_slots: Array = []
	for entry in state:
		if not (entry is Dictionary):
			return false
		var dict: Dictionary = entry
		if not dict.has("id") or not dict.has("count"):
			return false
		if not (dict["id"] is String):
			return false
		var id: String = dict["id"]
		if not _is_known(id):
			return false
		var count: int = _as_integer(dict["count"])
		if count < 1 or count > _stack_limit(id):
			return false
		new_slots.append({"id": id, "count": count})
	_slots = new_slots
	return true
