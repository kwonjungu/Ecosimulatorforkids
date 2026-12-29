# file: play/walkthrough.gd
extends RefCounted

const Simulation = preload("res://core/simulation.gd")
const WorldBuilder = preload("res://world/world_builder.gd")
const StartSpot = preload("res://play/start_spot.gd")
const Trail = preload("res://play/trail.gd")
const Case = preload("res://play/case.gd")
const Notebook = preload("res://play/notebook.gd")

const MAX_MINUTES: int = 120
const TRACE_GOAL: int = 3
const REAL_SECONDS_PER_MINUTE: float = 1.5
const WALK_METERS_PER_MINUTE: float = 4.8
const SPRINT_METERS_PER_MINUTE: float = 8.7
const ANIMAL_DT: float = 0.25
const INSPECT_RANGE: float = 2.0
const SIGHT_RANGE: float = 8.0
const ACTIVATE_MOVE: float = 8.0

func _valid_data(data: Dictionary) -> bool:
	if not data.has("plants") or not data.has("animals") or not data.has("items") or not data.has("recipes"):
		return false
	return data["plants"] is Array and data["animals"] is Array and data["items"] is Array and data["recipes"] is Array

func _move_toward(player: Vector2, target: Vector2, step: float) -> Vector2:
	var d: float = player.distance_to(target)
	if d <= step:
		return target
	return player + (target - player).normalized() * step

func _collect(case_obj: RefCounted, sim: RefCounted) -> Dictionary:
	var state: Dictionary = case_obj.get_state()
	var count: int = int(state.get("count", 0))
	var actor: String = str(state.get("actor", ""))
	var last: int = int(state.get("last", -1))
	var events: Array = []
	var actors: Array = []
	var all: Array = sim.get_trace_log().events()
	for ev in all:
		if not (ev is Dictionary):
			continue
		var evd: Dictionary = ev
		var aid: int = int(evd.get("actor", -1))
		if aid < 0 or str(evd.get("species_id", "")) != "A06":
			continue
		var aid_text: String = str(aid)
		if count == 0:
			if str(evd.get("kind", "")) != "forage":
				continue
		else:
			if aid_text != actor or str(evd.get("kind", "")) != "move" or int(evd.get("minute", -1)) <= last:
				continue
		events.append(evd)
		actors.append(aid_text)
	return {"events": events, "actors": actors}

func _row(seed_value: int, solved: bool, stage: String, reason: String, minutes: int, marks: Array, notes: Array, trace_minutes: Array, saw: bool, sight_minute: int, case_obj: RefCounted, sim: RefCounted) -> Dictionary:
	var state: Dictionary = case_obj.get_state()
	var entries: Dictionary = {}
	if sim != null:
		entries = sim.get_journal().get_all_entries()
	var page: Dictionary = Notebook.new().page(state, entries)
	return {
		"ok": true,
		"seed": seed_value,
		"solved": solved,
		"blocked": not solved,
		"stage": stage,
		"reason": reason,
		"minutes": minutes,
		"traces": trace_minutes.size(),
		"saw": saw,
		"name": str(state.get("name", "")),
		"actor": str(state.get("actor", "")),
		"trace_minutes": trace_minutes,
		"sight_minute": sight_minute,
		"marks": marks,
		"notes": notes,
		"state": state,
		"page": page,
	}

func play(seed_value: int, data: Dictionary) -> Dictionary:
	if not _valid_data(data):
		return {"ok": false}
	var case_obj: RefCounted = Case.new()
	var trail: RefCounted = Trail.new()
	var marks: Array = []
	var notes: Array = []
	var trace_minutes: Array = []
	var saw: bool = false
	var sight_minute: int = -1
	var world: Dictionary = WorldBuilder.new().generate_world(seed_value)
	if not bool(world.get("ok", false)):
		return _row(seed_value, false, "world", "세계를 만들지 못함", 0, marks, notes, trace_minutes, saw, sight_minute, case_obj, null)
	var sim: RefCounted = Simulation.new()
	var started: Dictionary = sim.new_game(seed_value, data, world)
	if not bool(started.get("ok", false)):
		return _row(seed_value, false, "new_game", "새 게임을 시작하지 못함", 0, marks, notes, trace_minutes, saw, sight_minute, case_obj, null)
	var eco: RefCounted = sim.get_ecosystem()
	var homes: PackedInt32Array = PackedInt32Array()
	for land_id in eco.get_land_cells():
		if eco.get_cell_count(int(land_id), "A06") > 0:
			homes.append(int(land_id))
	var pick: Dictionary = StartSpot.pick(world["landmarks"]["passable"], sim.get_plant_biomass_map(), homes)
	if not bool(pick.get("ok", false)) or not (pick.get("position", null) is Vector2):
		return _row(seed_value, false, "start", "A06가 있는 시작 자리를 찾지 못함", 0, marks, notes, trace_minutes, saw, sight_minute, case_obj, sim)
	var player: Vector2 = pick["position"]
	sim.update_activation(player)
	var last_activation: Vector2 = player
	for _minute in range(MAX_MINUTES):
		sim.advance_seconds(REAL_SECONDS_PER_MINUTE, 0, false)
		if player.distance_to(last_activation) >= ACTIVATE_MOVE:
			sim.update_activation(player)
			last_activation = player
		var moved: Array = sim.step_animals(ANIMAL_DT)
		var state: Dictionary = case_obj.get_state()
		var count: int = int(state.get("count", 0))
		if count < TRACE_GOAL:
			var collected: Dictionary = _collect(case_obj, sim)
			var events: Array = collected["events"]
			var actors: Array = collected["actors"]
			if not events.is_empty():
				var target: Dictionary = {}
				var best: float = -1.0
				for ev in events:
					var evd: Dictionary = ev
					var pos: Vector3 = evd["position"]
					var xz: Vector2 = Vector2(pos.x, pos.z)
					var d: float = player.distance_to(xz)
					if best < 0.0 or d < best:
						best = d
						target = evd
				var target_xz: Vector2 = Vector2(target["position"].x, target["position"].z)
				if player.distance_to(target_xz) <= INSPECT_RANGE:
					var origin: Vector3 = Vector3(player.x, target["position"].y, player.y)
					var facing: Vector3 = Vector3(target_xz.x - player.x, 0.0, target_xz.y - player.y)
					if facing.length() == 0.0:
						facing = Vector3.FORWARD
					else:
						facing = facing.normalized()
					var picked: Dictionary = trail.pick(events, actors, origin, facing)
					if not picked.is_empty() and case_obj.inspect(picked, "P03"):
						marks.append(picked.duplicate(true))
						notes.append(trail.describe(picked, events))
						trace_minutes.append(int(picked["minute"]))
				else:
					player = _move_toward(player, target_xz, WALK_METERS_PER_MINUTE)
		var state2: Dictionary = case_obj.get_state()
		if int(state2.get("count", 0)) >= TRACE_GOAL and not bool(state2.get("solved", false)):
			var actor: String = str(state2.get("actor", ""))
			var actor_pos: Vector2 = Vector2.ZERO
			var found: bool = false
			for row in moved:
				if row is Dictionary and str(row.get("species_id", "")) == "A06" and str(row.get("agent_id", "")) == actor:
					actor_pos = row["position"]
					found = true
					break
			if not found:
				for row in sim.get_activation().get_active_agents():
					if row is Dictionary and str(row.get("species_id", "")) == "A06" and str(row.get("agent_id", "")) == actor:
						actor_pos = row["position"]
						found = true
						break
			if found:
				var dist: float = player.distance_to(actor_pos)
				if dist <= SIGHT_RANGE:
					var ok: bool = case_obj.sight(actor, "A06", dist, true, sim.get_total_minutes(), actor_pos, sim.get_journal())
					if ok:
						saw = true
						sight_minute = sim.get_total_minutes()
				else:
					player = _move_toward(player, actor_pos, SPRINT_METERS_PER_MINUTE)
		var state3: Dictionary = case_obj.get_state()
		if bool(state3.get("solved", false)) and str(state3.get("name", "")) == "밤송꼬리":
			return _row(seed_value, true, "", "", sim.get_total_minutes(), marks, notes, trace_minutes, saw, sight_minute, case_obj, sim)
	var final_state: Dictionary = case_obj.get_state()
	var final_count: int = int(final_state.get("count", 0))
	var stage: String = "name"
	var reason: String = "목격했는데 사건이 풀리지 않음"
	if final_count == 0:
		stage = "forage"
		reason = "제한 시간 안에 먹은 흔적을 살피지 못함"
	elif final_count == 1:
		stage = "move1"
		reason = "제한 시간 안에 첫 발자국을 살피지 못함"
	elif final_count == 2:
		stage = "move2"
		reason = "제한 시간 안에 두 번째 발자국을 살피지 못함"
	elif final_count == 3 and not saw:
		stage = "sight"
		reason = "제한 시간 안에 A06을 8m 안에서 보지 못함"
	return _row(seed_value, false, stage, reason, sim.get_total_minutes(), marks, notes, trace_minutes, saw, sight_minute, case_obj, sim)

func run(seeds: Array = [], data: Dictionary = {}) -> Dictionary:
	if not _valid_data(data):
		return {"ok": false}
	var use_seeds: Array = seeds
	if use_seeds.is_empty():
		use_seeds = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20]
	for s in use_seeds:
		if typeof(s) != TYPE_INT:
			return {"ok": false}
	var rows: Array = []
	for s in use_seeds:
		rows.append(play(int(s), data))
	return summarize(rows)

func summarize(rows: Array) -> Dictionary:
	if rows.is_empty():
		return {"ok": false}
	for r in rows:
		if not (r is Dictionary):
			return {"ok": false}
		var d: Dictionary = r
		if not d.has("ok") or typeof(d["ok"]) != TYPE_BOOL or not bool(d["ok"]):
			return {"ok": false}
		if not d.has("seed") or typeof(d["seed"]) != TYPE_INT:
			return {"ok": false}
		if not d.has("solved") or typeof(d["solved"]) != TYPE_BOOL:
			return {"ok": false}
		if not d.has("stage") or typeof(d["stage"]) != TYPE_STRING:
			return {"ok": false}
		if not d.has("reason") or typeof(d["reason"]) != TYPE_STRING:
			return {"ok": false}
		if not d.has("minutes") or typeof(d["minutes"]) != TYPE_INT or int(d["minutes"]) < 0:
			return {"ok": false}
		if not d.has("traces") or typeof(d["traces"]) != TYPE_INT:
			return {"ok": false}
		if not d.has("sight_minute") or typeof(d["sight_minute"]) != TYPE_INT:
			return {"ok": false}
	var solved_count: int = 0
	var total_minutes: int = 0
	var solved_minutes: int = 0
	var max_minutes: int = 0
	var blocked: Array = []
	for r in rows:
		var d: Dictionary = r
		var m: int = int(d["minutes"])
		total_minutes += m
		if m > max_minutes:
			max_minutes = m
		if bool(d["solved"]):
			solved_count += 1
			solved_minutes += m
		else:
			blocked.append({"seed": int(d["seed"]), "stage": str(d["stage"]), "reason": str(d["reason"]), "minutes": m, "traces": int(d["traces"])})
	return {
		"ok": true,
		"count": rows.size(),
		"solved": solved_count,
		"blocked_count": blocked.size(),
		"all_solved": blocked.is_empty(),
		"total_minutes": total_minutes,
		"solved_minutes": solved_minutes,
		"max_minutes": max_minutes,
		"seeds": rows.duplicate(true),
		"blocked": blocked,
	}
