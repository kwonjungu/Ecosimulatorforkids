# file: world/chunk_stream.gd
extends RefCounted

const CHUNK_SIZE := 64.0
const CHUNKS_PER_AXIS := 32
const MAX_LOD := 2

var _max_loaded_chunks: int = 81
var _view_radius_chunks: int = 4
var _lod0_radius: int = 1
var _lod1_radius: int = 2
var _target_for: Array = []
var _target: Dictionary = {}
var _idle_for: Array = []
var _idle_plan: Dictionary = {}
var _idle_step: Dictionary = {}


func setup(max_loaded_chunks: int = 81, view_radius_chunks: int = 4, lod0_radius: int = 1, lod1_radius: int = 2) -> void:
	_max_loaded_chunks = max_loaded_chunks
	_view_radius_chunks = view_radius_chunks
	_lod0_radius = lod0_radius
	_lod1_radius = lod1_radius


static func world_to_chunk(p: Vector2) -> Vector2i:
	var cx: int = clampi(floori((p.x + 1024.0) / CHUNK_SIZE), 0, CHUNKS_PER_AXIS - 1)
	var cy: int = clampi(floori((p.y + 1024.0) / CHUNK_SIZE), 0, CHUNKS_PER_AXIS - 1)
	return Vector2i(cx, cy)


func _sort_key(coord: Vector2i, center: Vector2i) -> Array:
	var dx: int = coord.x - center.x
	var dy: int = coord.y - center.y
	return [dx * dx + dy * dy, maxi(absi(dx), absi(dy)), coord.y, coord.x]


func _key_less(a: Array, b: Array) -> bool:
	for i: int in range(4):
		if a[i] != b[i]:
			return a[i] < b[i]
	return false


func _sort_near_coords(coords: Array, center: Vector2i) -> void:
	coords.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _key_less(_sort_key(a, center), _sort_key(b, center))
	)


func _sort_far_coords(coords: Array, center: Vector2i) -> void:
	coords.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _key_less(_sort_key(b, center), _sort_key(a, center))
	)


func _sort_near_entries(entries: Array, center: Vector2i) -> void:
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _key_less(_sort_key(a["coord"], center), _sort_key(b["coord"], center))
	)


func plan(cam_pos: Vector2, loaded: Dictionary) -> Dictionary:
	var center: Vector2i = world_to_chunk(cam_pos)
	var target_key: Array = [center, _max_loaded_chunks, _view_radius_chunks, _lod0_radius, _lod1_radius]
	var target_now: Dictionary = _target
	if target_key != _target_for:
		target_now = _target_at(center)
	if loaded == target_now:
		var can_reuse: bool = target_key == _idle_for and not _idle_plan.is_empty() and _idle_plan.size() == 5
		if can_reuse:
			can_reuse = _idle_plan.get("center") == center and _idle_plan.get("target") == target_now
			can_reuse = can_reuse and _idle_plan.get("load") is Array and (_idle_plan.get("load") as Array).is_empty()
			can_reuse = can_reuse and _idle_plan.get("unload") is Array and (_idle_plan.get("unload") as Array).is_empty()
			can_reuse = can_reuse and _idle_plan.get("relod") is Array and (_idle_plan.get("relod") as Array).is_empty()
		if can_reuse:
			return _idle_plan
		_idle_for = target_key
		_idle_plan = {
			"center": center,
			"load": [],
			"unload": [],
			"relod": [],
			"target": target_now.duplicate(),
		}
		return _idle_plan
	var target: Dictionary = target_now.duplicate()
	var load_list: Array = []
	for coord: Vector2i in target.keys():
		if not loaded.has(coord):
			load_list.append({"coord": coord, "lod": target[coord]})
	_sort_near_entries(load_list, center)
	var unload_list: Array = []
	for coord: Vector2i in loaded.keys():
		if not target.has(coord):
			unload_list.append(coord)
	_sort_far_coords(unload_list, center)
	var relod_list: Array = []
	for coord: Vector2i in target.keys():
		if loaded.has(coord) and loaded[coord] != target[coord]:
			relod_list.append({"coord": coord, "from_lod": loaded[coord], "to_lod": target[coord]})
	_sort_near_entries(relod_list, center)
	return {
		"center": center,
		"load": load_list,
		"unload": unload_list,
		"relod": relod_list,
		"target": target,
	}


func _target_at(center: Vector2i) -> Dictionary:
	# 가운데 조각이 바뀔 때만 다시 고른다. 같은 조각 안에서 걷는 동안에는 답이 늘 같다.
	var key: Array = [center, _max_loaded_chunks, _view_radius_chunks, _lod0_radius, _lod1_radius]
	if key == _target_for:
		return _target
	var candidates: Array = []
	for y: int in range(CHUNKS_PER_AXIS):
		for x: int in range(CHUNKS_PER_AXIS):
			var coord: Vector2i = Vector2i(x, y)
			var cheby: int = maxi(absi(x - center.x), absi(y - center.y))
			if cheby <= _view_radius_chunks:
				candidates.append(coord)
	_sort_near_coords(candidates, center)
	if candidates.size() > _max_loaded_chunks and _max_loaded_chunks >= 0:
		candidates = candidates.slice(0, _max_loaded_chunks)
	var target: Dictionary = {}
	for coord: Vector2i in candidates:
		var cheby: int = maxi(absi(coord.x - center.x), absi(coord.y - center.y))
		var lod: int = 2
		if cheby <= _lod0_radius:
			lod = 0
		elif cheby <= _lod1_radius:
			lod = 1
		target[coord] = lod
	var changed: bool = true
	while changed:
		changed = false
		var keys: Array = target.keys()
		for coord: Vector2i in keys:
			var dirs: Array = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
			for d: Vector2i in dirs:
				var ncoord: Vector2i = coord + d
				if not target.has(ncoord):
					continue
				var a: int = target[coord]
				var b: int = target[ncoord]
				if absi(a - b) > 1:
					if a > b:
						target[coord] = b + 1
					else:
						target[ncoord] = a + 1
					changed = true
	_target_for = key
	_target = target
	return target


func update_budget(queue: Dictionary, loaded: Dictionary, budget: int) -> Dictionary:
	var q_load: Variant = queue.get("load")
	var q_unload: Variant = queue.get("unload")
	var q_relod: Variant = queue.get("relod")
	var queue_idle: bool = (not (q_load is Array) or (q_load as Array).is_empty()) and (not (q_unload is Array) or (q_unload as Array).is_empty()) and (not (q_relod is Array) or (q_relod as Array).is_empty())
	if queue_idle:
		var can_reuse: bool = not _idle_step.is_empty() and _idle_step.size() == 6
		if can_reuse:
			var rem: Variant = _idle_step.get("remaining")
			can_reuse = _idle_step.get("applied") == 0 and _idle_step.get("loaded") == loaded
			can_reuse = can_reuse and _idle_step.get("loaded_now") is Array and (_idle_step.get("loaded_now") as Array).is_empty()
			can_reuse = can_reuse and _idle_step.get("unloaded_now") is Array and (_idle_step.get("unloaded_now") as Array).is_empty()
			can_reuse = can_reuse and _idle_step.get("reloded_now") is Array and (_idle_step.get("reloded_now") as Array).is_empty()
			can_reuse = can_reuse and rem is Dictionary and (rem as Dictionary).size() == 3
			if can_reuse:
				var rd: Dictionary = rem
				can_reuse = rd.get("load") is Array and (rd.get("load") as Array).is_empty()
				can_reuse = can_reuse and rd.get("unload") is Array and (rd.get("unload") as Array).is_empty()
				can_reuse = can_reuse and rd.get("relod") is Array and (rd.get("relod") as Array).is_empty()
		if can_reuse:
			return _idle_step
		_idle_step = {
			"loaded": loaded.duplicate(),
			"applied": 0,
			"loaded_now": [],
			"unloaded_now": [],
			"reloded_now": [],
			"remaining": {"load": [], "unload": [], "relod": []},
		}
		return _idle_step
	var new_loaded: Dictionary = loaded.duplicate()
	var load_q: Array = []
	var unload_q: Array = []
	var relod_q: Array = []
	if queue.has("load") and queue["load"] is Array:
		load_q = (queue["load"] as Array).duplicate()
	if queue.has("unload") and queue["unload"] is Array:
		unload_q = (queue["unload"] as Array).duplicate()
	if queue.has("relod") and queue["relod"] is Array:
		relod_q = (queue["relod"] as Array).duplicate()
	var applied: int = 0
	var loaded_now: Array = []
	var unloaded_now: Array = []
	var reloded_now: Array = []
	var remaining_load: Array = []
	var remaining_unload: Array = []
	var remaining_relod: Array = []
	var exhausted: bool = budget <= 0
	var limit: int = maxi(0, budget)
	for i: int in range(unload_q.size()):
		if exhausted or applied >= limit:
			exhausted = true
			remaining_unload.append(unload_q[i])
			continue
		var coord: Vector2i = unload_q[i]
		if new_loaded.has(coord):
			new_loaded.erase(coord)
			unloaded_now.append(coord)
			applied += 1
	for i: int in range(load_q.size()):
		if exhausted or applied >= limit:
			exhausted = true
			remaining_load.append(load_q[i])
			continue
		var entry: Dictionary = load_q[i]
		var coord: Vector2i = entry["coord"]
		if new_loaded.has(coord):
			continue
		if new_loaded.size() >= _max_loaded_chunks:
			remaining_load.append(entry)
			continue
		new_loaded[coord] = entry["lod"]
		loaded_now.append(entry)
		applied += 1
	for i: int in range(relod_q.size()):
		if exhausted or applied >= limit:
			exhausted = true
			remaining_relod.append(relod_q[i])
			continue
		var entry: Dictionary = relod_q[i]
		var coord: Vector2i = entry["coord"]
		if not new_loaded.has(coord) or new_loaded[coord] == entry["to_lod"]:
			continue
		new_loaded[coord] = entry["to_lod"]
		reloded_now.append(entry)
		applied += 1
	return {
		"loaded": new_loaded,
		"applied": applied,
		"loaded_now": loaded_now,
		"unloaded_now": unloaded_now,
		"reloded_now": reloded_now,
		"remaining": {"load": remaining_load, "unload": remaining_unload, "relod": remaining_relod},
	}
