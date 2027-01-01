# file: ecology/activation.gd
extends RefCounted
const Grid := preload("res://core/grid.gd")
const ACTIVATE_RADIUS_M := 100.0
const DEACTIVATE_RADIUS_M := 125.0
const MAX_ACTIVE := 200

var _active := {} # agent_id(int) -> Dictionary
var _active_order: Array[int] = []
var _captured_ids := {} # agent_id(int) -> true
var _counts := {} # species_id -> 활성 수(비어 있으면 다시 센다)
var list_agents := true # activate/deactivate가 200마리 사본 목록도 돌려주는가. 게임 화면은 쓰지 않아 끈다
var _pool: Array = []
var _next_id := 1
var _eco: RefCounted = null
var _unsettled := {} # species_id -> 생태계에 아직 알리지 못한 포획 수
var _offsets: Array[Vector2i] = [] # 가까운 순서의 칸 오프셋
var _grid_width := Grid.SIZE
var _grid_origin := Vector2(-1024.0, -1024.0)

func _init() -> void:
	_near_offsets()

func _alloc_slot(aid: int, sid: String, cid: int, pos: Vector2) -> Dictionary:
	var rec: Dictionary = _pool.pop_back() if not _pool.is_empty() else {}
	rec["agent_id"] = aid
	rec["species_id"] = sid
	rec["home_cell_id"] = cid
	rec["position"] = pos
	rec["active"] = true
	return rec

func _free_slot(rec: Dictionary) -> void:
	rec["active"] = false
	_pool.append(rec)

func _copy_agent(rec: Dictionary) -> Dictionary:
	return rec.duplicate()

func _spawn_offset(cid: int, aid: int) -> Vector2:
	# 해바라기 씨 꼴: 간격은 지키면서 한 원 위에 줄 서지 않는다. 가장 먼 자리도 16m 칸 안이다
	var k: float = float(posmod(aid, 16))
	var angle: float = k * 2.399963 + float(posmod(hash(cid), 4096)) * TAU / 4096.0
	return Vector2.from_angle(angle) * 7.0 * sqrt((k + 0.5) / 16.0)

func _cell_center_w(cx: int, cy: int) -> Vector2:
	return Vector2(_grid_origin.x + (float(cx) + 0.5) * Grid.CELL, _grid_origin.y + (float(cy) + 0.5) * Grid.CELL)

func _near_offsets() -> Array[Vector2i]:
	if _offsets.is_empty():
		var reach: int = ceili(ACTIVATE_RADIUS_M / Grid.CELL) + 1
		for dy in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				_offsets.append(Vector2i(dx, dy))
		_offsets.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			var la: int = a.length_squared()
			var lb: int = b.length_squared()
			if la != lb:
				return la < lb
			return a.y < b.y if a.y != b.y else a.x < b.x)
	return _offsets

func _attach(ecosystem: RefCounted) -> void:
	_eco = ecosystem
	_grid_width = int(ecosystem.get_width())
	for sid in _unsettled.keys():
		ecosystem.commit_checkout(sid, int(_unsettled[sid]))
	_unsettled.clear()

func activate(player_pos: Vector2, ecosystem: RefCounted, species_ids: Array = []) -> Dictionary:
	_attach(ecosystem)
	var sp_list: Array[String] = []
	var source: Array = species_ids if not species_ids.is_empty() else ecosystem.get_all_totals().keys()
	for raw in source:
		sp_list.append(str(raw))
	sp_list.sort()
	var activated: Array = []
	var delta := {}
	var r_sq: float = ACTIVATE_RADIUS_M * ACTIVATE_RADIUS_M
	var pcx: int = floori((player_pos.x - _grid_origin.x) / Grid.CELL)
	var pcy: int = floori((player_pos.y - _grid_origin.y) / Grid.CELL)
	for off in _near_offsets():
		if _active.size() >= MAX_ACTIVE:
			break
		var cx: int = pcx + off.x
		var cy: int = pcy + off.y
		if cx < 0 or cy < 0 or cx >= _grid_width or cy >= _grid_width:
			continue
		var center: Vector2 = _cell_center_w(cx, cy)
		if center.distance_squared_to(player_pos) > r_sq:
			continue
		var cid: int = cy * _grid_width + cx
		for sid in sp_list:
			var room: int = MAX_ACTIVE - _active.size()
			if room <= 0:
				break
			var avail: int = int(ecosystem.get_cell_count(cid, sid))
			if avail <= 0:
				continue
			var taken: int = int(ecosystem.checkout(cid, sid, mini(avail, room)))
			if taken <= 0:
				continue
			delta[sid] = int(delta.get(sid, 0)) - taken
			for _i in taken:
				var aid: int = _next_id
				_next_id += 1
				var rec: Dictionary = _alloc_slot(aid, sid, cid, center + _spawn_offset(cid, aid))
				_active[aid] = rec
				_counts.clear()
				_active_order.append(aid)
				activated.append(_copy_agent(rec))
	return {
		"activated": activated,
		"active_agents": get_active_agents() if list_agents else [],
		"aggregate_delta": delta,
		"activated_count": activated.size(),
		"active_total": _active.size(),
	}

func _cell_at(pos: Vector2) -> int:
	var cx: int = floori((pos.x - _grid_origin.x) / Grid.CELL)
	var cy: int = floori((pos.y - _grid_origin.y) / Grid.CELL)
	if cx < 0 or cy < 0 or cx >= _grid_width or cy >= _grid_width:
		return -1
	return cy * _grid_width + cx

func update_agent_position(agent_id: int, pos: Vector2) -> bool:
	if not _active.has(agent_id) or not pos.is_finite():
		return false
	_active[agent_id]["position"] = pos
	return true

func deactivate(player_pos: Vector2, ecosystem: RefCounted) -> Dictionary:
	_attach(ecosystem)
	var deactivated_ids: Array[int] = []
	var delta := {}
	var keep: Array[int] = []
	var r_sq: float = DEACTIVATE_RADIUS_M * DEACTIVATE_RADIUS_M
	for aid in _active_order:
		if not _active.has(aid):
			continue
		var rec: Dictionary = _active[aid]
		var pos: Vector2 = rec["position"]
		if pos.distance_squared_to(player_pos) <= r_sq:
			keep.append(aid)
			continue
		var sid: String = str(rec["species_id"])
		# 마지막 위치의 칸으로 돌려놓고, 살 수 없는 칸이면 원래 칸으로 돌려놓는다.
		var back: int = int(ecosystem.checkin(_cell_at(pos), sid, 1))
		if back == 0:
			back = int(ecosystem.checkin(int(rec["home_cell_id"]), sid, 1))
		if back == 0:
			keep.append(aid)
			continue
		delta[sid] = int(delta.get(sid, 0)) + 1
		_active.erase(aid)
		_counts.clear()
		_free_slot(rec)
		deactivated_ids.append(aid)
	_active_order = keep
	deactivated_ids.sort()
	return {
		"deactivated_ids": deactivated_ids,
		"active_agents": get_active_agents() if list_agents else [],
		"aggregate_delta": delta,
		"deactivated_count": deactivated_ids.size(),
		"active_total": _active.size(),
	}

func capture_agent(agent_id: int, ecosystem: RefCounted = null) -> Dictionary:
	if _captured_ids.has(agent_id) or not _active.has(agent_id):
		return {"ok": false}
	var rec: Dictionary = _active[agent_id]
	var sid: String = str(rec["species_id"])
	var cid: int = int(rec["home_cell_id"])
	_active.erase(agent_id)
	_counts.clear()
	_active_order.erase(agent_id)
	_captured_ids[agent_id] = true
	_free_slot(rec)
	var eco: RefCounted = ecosystem if ecosystem != null else _eco
	if eco != null:
		eco.commit_checkout(sid, 1)
	else:
		_unsettled[sid] = int(_unsettled.get(sid, 0)) + 1
	return {"ok": true, "agent_id": agent_id, "species_id": sid, "cell_id": cid}

func get_active_agents() -> Array:
	var out: Array = []
	for aid in _active_order:
		if _active.has(aid):
			out.append(_copy_agent(_active[aid]))
	return out

func get_active_ids() -> Array[int]:
	var out: Array[int] = []
	for aid in _active_order:
		if _active.has(aid):
			out.append(aid)
	return out

func get_active_count(species_id: String = "") -> int:
	if species_id == "":
		return _active.size()
	# 종마다 200마리를 다시 세지 않는다(get_all_live_totals가 18종을 묻는다). 드나들 때만 비운다
	if _counts.is_empty():
		for aid in _active_order:
			if _active.has(aid):
				var sid: String = str(_active[aid]["species_id"])
				_counts[sid] = int(_counts.get(sid, 0)) + 1
	return int(_counts.get(species_id, 0))

func is_captured(agent_id: int) -> bool:
	return _captured_ids.has(agent_id)

func get_pool_size() -> int:
	return _pool.size()

func get_total_live(ecosystem: RefCounted, species_id: String) -> int:
	return int(ecosystem.get_total_count(species_id)) + get_active_count(species_id)

func get_state() -> Dictionary:
	var act_list: Array = []
	for aid in _active_order:
		if _active.has(aid):
			var r: Dictionary = _active[aid]
			var p: Vector2 = r["position"]
			act_list.append({
				"agent_id": int(r["agent_id"]),
				"species_id": str(r["species_id"]),
				"home_cell_id": int(r["home_cell_id"]),
				"position": [p.x, p.y],
				"active": bool(r["active"]),
			})
	var caps: Array = []
	for k in _captured_ids.keys():
		caps.append(int(k))
	caps.sort()
	return {"next_id": _next_id, "active": act_list, "captured_ids": caps, "unsettled": _unsettled.duplicate()}

func restore(state: Dictionary) -> bool:
	for k in ["next_id", "active", "captured_ids"]:
		if not state.has(k):
			return false
	if not (state["active"] is Array) or not (state["captured_ids"] is Array):
		return false
	var next_i: int = int(state["next_id"])
	if next_i < 1:
		return false
	var new_active := {}
	var new_order: Array[int] = []
	for item_v in state["active"]:
		if not (item_v is Dictionary): return false
		var item: Dictionary = item_v
		for fk in ["agent_id", "species_id", "home_cell_id", "position"]:
			if not item.has(fk): return false
		var aid: int = int(item["agent_id"])
		if new_active.has(aid): return false
		var pa: Array = item["position"]
		if pa.size() != 2: return false
		new_active[aid] = {
			"agent_id": aid, "species_id": str(item["species_id"]),
			"home_cell_id": int(item["home_cell_id"]),
			"position": Vector2(float(pa[0]), float(pa[1])), "active": true,
		}
		new_order.append(aid)
	var new_caps := {}
	for cid_v in state["captured_ids"]:
		new_caps[int(cid_v)] = true
	_next_id = next_i
	_active = new_active
	_counts.clear()
	_active_order = new_order
	_captured_ids = new_caps
	_pool.clear()
	_eco = null
	_unsettled = {}
	var pending: Variant = state.get("unsettled", {})
	if pending is Dictionary:
		for sid in pending:
			_unsettled[str(sid)] = int(pending[sid])
	return true
