# file: ecology/squirrel_tracker.gd
extends RefCounted

const Grid = preload("res://core/grid.gd")
const SquirrelDay = preload("res://ecology/squirrel_day.gd")
const TraceLog = preload("res://ecology/trace_log.gd")

const BEND_RAD := 0.6  # 달아나다 이만큼(약 35도) 꺾으면 발자국 줄을 하나 끊는다
const BEND_STEP_M := 0.8


static func get_trace_log(store: Dictionary) -> RefCounted:
	if not store.has("log") or not store["log"] is RefCounted:
		store["log"] = TraceLog.new()
	if not store.has("agents") or not store["agents"] is Dictionary:
		store["agents"] = {}
	return store["log"] as RefCounted


static func tick(store: Dictionary, before: Dictionary, after: Dictionary, dt: float, minute: int, player_pos: Vector2, ecosystem: RefCounted, plant_biomass_map: Dictionary) -> Dictionary:
	if dt <= 0.0 or not is_finite(dt) or minute < 0 or not player_pos.is_finite() or ecosystem == null:
		return {"ok": false}
	if str(before.get("species_id", "")) != "A06" or str(after.get("species_id", "")) != "A06":
		return {"ok": false}
	var before_id: Variant = before.get("agent_id", -1)
	var after_id: Variant = after.get("agent_id", -1)
	if typeof(before_id) != TYPE_INT or typeof(after_id) != TYPE_INT:
		return {"ok": false}
	var agent_id: int = before_id
	if agent_id < 0 or agent_id != after_id:
		return {"ok": false}
	var start: Variant = before.get("position", null)
	if not start is Vector2 or not (start as Vector2).is_finite():
		return {"ok": false}
	var end_3d: Variant = after.get("position_3d", null)
	if not end_3d is Vector3 or not (end_3d as Vector3).is_finite():
		return {"ok": false}
	var start_pos: Vector2 = start
	var end_pos: Vector2 = Vector2((end_3d as Vector3).x, (end_3d as Vector3).z)
	var cell_id: int = Grid.cell_id(Grid.world_to_cell(end_pos))
	var biomass: PackedFloat32Array
	if plant_biomass_map.has("P03") and plant_biomass_map["P03"] is PackedFloat32Array:
		biomass = plant_biomass_map["P03"]
	else:
		biomass = ecosystem.get_plant_biomass("P03")
	var berries: float = float(biomass[cell_id]) if cell_id >= 0 and cell_id < biomass.size() else 0.0
	if not store.has("agents") or not store["agents"] is Dictionary:
		store["agents"] = {}
	var agents_state: Dictionary = store["agents"]
	var start_distance: float = player_pos.distance_to(start_pos)
	var current_distance: float = player_pos.distance_to(end_pos)
	var trace_start: Vector2 = start_pos
	var approach: float = 0.0
	var day_obj: RefCounted = null
	var had_s: float = dt  # 이번 게임 분에 실제로 움직인 시간(초). 게임에서는 1.5초쯤
	if agents_state.has(agent_id) and agents_state[agent_id] is Dictionary and (agents_state[agent_id] as Dictionary).has("minute"):
		var state: Dictionary = agents_state[agent_id]
		var stored_minute: int = int(state.get("minute", minute))
		if minute == stored_minute:
			# 같은 분 안에 알아채도 먹던 상태로 남지 않는다
			var mode: String = str(after.get("mind", ""))
			var current: Variant = state.get("day", null)
			if current is RefCounted and (mode == "flee" or mode == "look"):
				current.set("_state", "flee" if mode == "flee" else "alert")
				current.set("_last_threat", minute)
			state["elapsed"] = float(state.get("elapsed", 0.0)) + dt
			_bend(store, state, after, end_3d, cell_id, minute, agent_id)
			return {"ok": false}
		if minute < stored_minute:
			return {"ok": false}
		var stored_pos: Variant = state.get("pos", start_pos)
		_bend(store, state, after, end_3d, cell_id, minute, agent_id)
		stored_pos = state.get("pos", stored_pos)
		trace_start = stored_pos if stored_pos is Vector2 else start_pos
		state["leg"] = end_3d
		state.erase("leg_dir")
		had_s = float(state.get("elapsed", 0.0)) + dt
		approach = (float(state.get("distance", start_distance)) - current_distance) / had_s
		var stored_day: Variant = state.get("day", null)
		day_obj = stored_day if stored_day is RefCounted else SquirrelDay.new()
		state["minute"] = minute
		state["distance"] = current_distance
		state["elapsed"] = 0.0
		state["pos"] = end_pos
		state["day"] = day_obj
	else:
		trace_start = start_pos
		approach = (start_distance - current_distance) / dt
		day_obj = SquirrelDay.new()
		agents_state[agent_id] = {"minute": minute, "distance": current_distance, "elapsed": 0.0, "pos": end_pos, "day": day_obj}
	var log_obj: RefCounted = get_trace_log(store)
	log_obj.advance(minute)
	if day_obj.get("_state") == "travel":
		biomass = ecosystem.get_plant_biomass("P03")
		berries = float(biomass[cell_id]) if cell_id >= 0 and cell_id < biomass.size() else 0.0
	# 이동 계산이 알아챔을 맡으면(mind) 일과표는 거리로 따로 판단하지 않는다
	var mind: String = str(after.get("mind", ""))
	var gap: float = 0.0  # 덤불을 고르는 쪽이 없으면(이동 없이 일과만 도는 곳) 예전대로
	if store.has("bush"):
		var bush: Dictionary = (store["bush"] as Dictionary).get(agent_id, {})
		if bush.has("since"):  # 먹이 목록이 아직 없으면 고를 수 없다: 예전대로
			gap = end_pos.distance_to(bush["at"]) if bush.has("at") else INF
			# 고른 덤불이 아니어도 지금 선 칸의 덤불 곁이면 거기서 먹는다
			if gap > 1.6 and (store.get("bush_dry", {}) as Dictionary).get(cell_id, false):
				gap = end_pos.distance_to(Grid.cell_center(Grid.id_to_cell(cell_id)))
	if had_s < 0.75:  # 시계만 뛰어 걸어갈 시간이 없었다(건너뛴 시간): 선 자리에서 먹는 예전대로
		gap = 0.0
	var result: Dictionary
	if mind == "flee" or mind == "look":
		var seen: String = "flee" if mind == "flee" else "alert"
		day_obj.set("_state", seen)
		if mind == "flee":
			day_obj.set("_last_flee", minute)
		result = {"state": seen, "kind": "move" if mind == "flee" else "", "species_id": "A06", "plant_id": "P03", "loss": 0.0}
	elif after.has("mind"):
		result = day_obj.step(minute, INF, 0.0, berries, gap)
	else:
		result = day_obj.step(minute, current_distance, approach, berries, gap)
	if bool(after.get("wet", false)) and result["state"] == "eat":  # 물속에서는 따지도, 이어 먹지도 않는다
		day_obj.set("_state", "travel")
		day_obj.set("_state_since", minute)
		result = day_obj._result("travel", "move", 0.0)
	var kind: String = str(result.get("kind", ""))
	var walked: bool = end_pos.distance_to(trace_start) > 0.5 if after.has("mind") else kind == "move" and end_pos != trace_start
	if walked and not bool(after.get("wet", false)):  # 물속 발자국은 남기지 않는다
		log_obj.record("move", "A06", cell_id, minute, end_3d, end_pos - trace_start, Vector3.UP, agent_id)
	var plant_changed: bool = false
	if kind == "forage" and float(result.get("loss", 0.0)) > 0.0:
		var requested_loss: float = minf(1.0, float(result["loss"]))
		var changed: float = ecosystem.change_plant(cell_id, "P03", -requested_loss)
		if changed < 0.0:
			result["loss"] = -changed
			log_obj.record("forage", "A06", cell_id, minute, end_3d, Vector2.ZERO, Vector3.UP, agent_id)
			plant_biomass_map["P03"] = ecosystem.get_plant_biomass("P03")
			plant_changed = true
		elif changed == 0.0:
			day_obj.set("_state", "rest")
			result["state"] = "rest"
			result["kind"] = ""
			result["loss"] = 0.0
	result["plant_changed"] = plant_changed
	result["ok"] = true
	return result

# 발자국은 1분에 한 줄, 시작과 끝을 잇는 직선이다. 달아나는 동물은 덤불을 돌아 꺾으므로 꺾은 자리에서 줄을 끊어
# 실제로 달린 길이 남게 한다(그러지 않으면 자국이 덤불을 뚫고 지나간다). 저장 모양은 그대로다
static func _bend(store: Dictionary, state: Dictionary, after: Dictionary, at: Vector3, cell_id: int, minute: int, agent_id: int) -> void:
	if not state.has("leg"):
		state["leg"] = at
		return
	var last: Vector3 = state["leg"]
	var step := Vector2(at.x - last.x, at.z - last.z)
	if step.length() < BEND_STEP_M:
		return
	var dir: Vector2 = step.normalized()
	state["leg"] = at
	if not state.has("leg_dir"):
		state["leg_dir"] = dir
		return
	if absf(dir.angle_to(state["leg_dir"])) <= BEND_RAD:
		return
	state["leg_dir"] = dir
	var from: Variant = state.get("pos", null)
	if str(after.get("mind", "")) != "flee" or not from is Vector2:
		return
	var knee := Vector2(last.x, last.z)
	if knee.distance_to(from) <= 0.5:
		return
	state["pos"] = knee
	if not bool(after.get("wet", false)):
		get_trace_log(store).record("move", "A06", cell_id, minute, last, knee - from, Vector3.UP, agent_id)


static func pack_save(store: Dictionary) -> Dictionary:
	if store.is_empty():
		return {}
	var squirrel_state: Dictionary = {}
	if store.has("log") and store["log"] is RefCounted:
		squirrel_state["log"] = (store["log"] as RefCounted).get_state()
	var agents_state: Dictionary = {}
	var agents_source: Variant = store.get("agents", {})
	if agents_source is Dictionary:
		for key: Variant in (agents_source as Dictionary).keys():
			if typeof(key) != TYPE_INT:
				continue
			var entry: Variant = (agents_source as Dictionary)[key]
			if not entry is Dictionary:
				continue
			var state: Dictionary = entry
			var day_state: String = ""
			var last_threat: int = 0
			var state_since: int = int(state.get("minute", 0))
			var day: Variant = state.get("day", null)
			if day is RefCounted:
				day_state = str((day as RefCounted).get("_state"))
				last_threat = int((day as RefCounted).get("_last_threat"))
				state_since = int((day as RefCounted).get("_state_since"))
			var saved_entry: Dictionary = {
				"minute": int(state.get("minute", 0)),
				"distance": float(state.get("distance", 0.0)),
				"elapsed": float(state.get("elapsed", 0.0)),
				"state": day_state,
				"last_threat": last_threat,
				"state_since": state_since,
			}
			var pos: Variant = state.get("pos", null)
			if pos is Vector2:
				saved_entry["pos"] = [(pos as Vector2).x, (pos as Vector2).y]
			agents_state[key] = saved_entry
	squirrel_state["agents"] = agents_state
	return squirrel_state

static func restore_save(store: Dictionary, saved_squirrel: Dictionary) -> void:
	store.clear()
	var fresh_log: RefCounted = get_trace_log(store)
	if saved_squirrel.is_empty():
		return
	var saved: Dictionary = saved_squirrel.duplicate(true)
	if saved.has("log") and saved["log"] is Dictionary:
		fresh_log.restore(saved["log"])
	if saved.has("agents") and saved["agents"] is Dictionary:
		var restored_agents: Dictionary = {}
		for key: Variant in (saved["agents"] as Dictionary).keys():
			if typeof(key) != TYPE_INT:
				continue
			var entry: Variant = (saved["agents"] as Dictionary)[key]
			if not entry is Dictionary:
				continue
			var d: Dictionary = entry
			var day_obj: RefCounted = SquirrelDay.new()
			day_obj.set("_state", str(d.get("state", "")))
			day_obj.set("_last_threat", int(d.get("last_threat", 0)))
			day_obj.set("_state_since", int(d.get("state_since", int(d.get("minute", 0)))))
			var restored: Dictionary = {
				"minute": int(d.get("minute", 0)),
				"distance": float(d.get("distance", 0.0)),
				"elapsed": float(d.get("elapsed", 0.0)),
				"day": day_obj,
			}
			var pos: Variant = d.get("pos", null)
			if pos is Array and (pos as Array).size() == 2:
				restored["pos"] = Vector2(float((pos as Array)[0]), float((pos as Array)[1]))
			restored_agents[key] = restored
		store["agents"] = restored_agents
		return
	if not saved.has("agents") and saved.has("id") and saved.has("inputs"):
		var day_obj: RefCounted = SquirrelDay.new()
		var inputs: Variant = saved.get("inputs", null)
		if inputs is Array:
			for row: Variant in (inputs as Array):
				if row is Array and (row as Array).size() >= 4:
					day_obj.step(int((row as Array)[0]), float((row as Array)[1]), float((row as Array)[2]), float((row as Array)[3]))
		store["agents"] = {int(saved.get("id", 0)): {"minute": int(saved.get("minute", 0)), "distance": float(saved.get("distance", 0.0)), "elapsed": 0.0, "day": day_obj}}
