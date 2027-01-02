# file: ecology/wildlife_traces.gd
extends RefCounted

const Grid = preload("res://core/grid.gd")
const Wander = preload("res://ecology/wander.gd")

func record(host: Variant, animals: Array, minute: int, first_minute_frame: bool) -> Dictionary:
	if host == null or minute < 0:
		return {"ok": false}
	var sim: Variant = host._sim
	if sim == null or host._player == null:
		return {"ok": false}
	if not sim.has_method("get_trace_log"):
		return {"ok": false}
	var log: Variant = sim.get_trace_log()
	if log == null and host.has_meta("log"):
		log = host.get_meta("log")
	if log == null or not log.has_method("record"):
		return {"ok": false}
	var ppos: Variant = host._player.position
	if typeof(ppos) != TYPE_VECTOR3 or not ppos.is_finite():
		return {"ok": false}
	var player_xz: Vector2 = Vector2(ppos.x, ppos.z)
	if first_minute_frame and log.has_method("guard"):
		var case_v: Variant = host.get_meta("case") if host.has_meta("case") else null
		var trail_of: String = String((case_v as Object).call("get_state").get("actor", "")) if case_v is Object and is_instance_valid(case_v) and (case_v as Object).has_method("get_state") else ""
		log.guard(int(trail_of) if trail_of.is_valid_int() else -1, player_xz)
	var moves: int = 0
	var forages: int = 0
	var kills: int = 0
	var state: Dictionary = {}
	if not first_minute_frame and host.has_meta("wildlife_traces"):
		var kept: Variant = host.get_meta("wildlife_traces")
		if typeof(kept) == TYPE_DICTIONARY:
			state = kept
	for row in animals:
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var sid: String = str(row.get("species_id", ""))
		if row.has("turn_still") and state.has(row.get("agent_id", -1)):
			continue
		if sid == "A03" or sid == "A06" or sid == "A09":
			continue
		var loco: String = str(Wander._profile(sid).get("loco", ""))
		if loco != "land" and loco != "amphibious":
			continue
		var aid_v: Variant = row.get("agent_id", null)
		if typeof(aid_v) != TYPE_INT or aid_v < 0:
			continue
		var aid: int = aid_v
		var xz_v: Variant = row.get("position", null)
		if typeof(xz_v) != TYPE_VECTOR2 or not xz_v.is_finite():
			continue
		var xz: Vector2 = xz_v
		var p3_v: Variant = row.get("position_3d", null)
		if typeof(p3_v) != TYPE_VECTOR3 or not p3_v.is_finite():
			continue
		var p3: Vector3 = p3_v
		var e: Dictionary = _entry_for(state, aid, sid)
		var step: float = 0.0
		var md_v: Variant = row.get("moved_distance", null)
		var md_t: int = typeof(md_v)
		if md_t == TYPE_INT:
			step = float(md_v) if md_v > 0 else 0.0
		elif md_t == TYPE_FLOAT and is_finite(md_v):
			step = md_v if md_v > 0.0 else 0.0
		var dist: float = float(e.get("dist", 0.0)) + step
		e["dist"] = dist
		var add: Vector2 = Vector2.ZERO
		var d_v: Variant = row.get("delta", null)
		if typeof(d_v) == TYPE_VECTOR2 and d_v.is_finite():
			add = d_v
		var cum: Vector2 = e.get("delta", Vector2.ZERO) + add
		e["delta"] = cum
		if bool(row.get("ate", false)) and not bool(e.get("ate", false)):
			e["ate"] = true
			e["pos3"] = p3
			e["xz"] = xz
		if not bool(e.get("moved", false)) and dist >= 0.5:
			var cell: int = Grid.cell_id(Grid.world_to_cell(xz))
			var submerged := false
			var world: Variant = host.get("_world")
			if cell >= 0 and world is Object and world.has_method("water_at") and world.has_method("height_at"):
				var water: Variant = world.water_at(xz, minute)
				if water is Dictionary and water.get("kind", "") not in ["", "DRY"]:
					var surface: float = float(water["surface_y"]) if water.get("surface_y") is float or water.get("surface_y") is int else NAN
					var ground: float = world.height_at(xz)
					submerged = is_finite(surface) and is_finite(ground) and surface - ground > 0.05
			if cell >= 0 and not submerged and log.record("move", sid, cell, minute, p3, cum, Vector3.UP, aid):
				e["moved"] = true
				moves += 1
		if bool(e.get("ate", false)) and not bool(e.get("fed", false)):
			var exz: Vector2 = e.get("xz", Vector2.ZERO)
			var fcell: int = Grid.cell_id(Grid.world_to_cell(exz))
			if fcell >= 0 and log.record("forage", sid, fcell, minute, e.get("pos3", Vector3.ZERO), Vector2.ZERO, Vector3.UP, aid):
				e["fed"] = true
				forages += 1
	host.set_meta("wildlife_traces", state)
	var eco: Variant = null
	if sim.has_method("get_ecosystem"):
		eco = sim.get_ecosystem()
	if eco == null:
		return {"ok": true, "moves": moves, "forages": forages, "kills": kills}
	if not eco.has_method("take_kills"):
		return _record_by_ledger(host, eco, log, animals, minute, player_xz, moves, forages)
	# 생태계가 틱 안에서 모은 (잡힌 종, 칸, 잡은 종)을 그대로 적는다. 틱마다 한 번만 나온다
	for kill: Array in eco.take_kills():
		var c: int = kill[1]
		if c < 0 or c >= Grid.SIZE * Grid.SIZE:
			continue
		var center: Vector2 = Grid.cell_center(Grid.id_to_cell(c))
		if not center.is_finite() or center.distance_to(player_xz) > 60.0:
			continue
		var spot: Vector3 = Vector3(center.x, _ground_y(host, center), center.y)
		if log.record("kill", kill[0], c, minute, spot, Vector2.ZERO, Vector3.UP, _actor_for(animals, kill[2], center)):
			kills += 1
			if log.has_method("name_hunter"):
				log.name_hunter(minute, c, kill[0], kill[2])
			# 눈에 보이는 사냥(hunt.gd)이 이 자리에서 잡는 모습을 한 번 보인다
			var store: Variant = sim.get("_squirrel")
			if store is Dictionary and kill[2] == "A09" and kill[0] in ["A05", "A06"]:
				var waiting: Array = (store as Dictionary).get("hunt_kills", [])
				waiting.append({"victim": kill[0], "at": center, "age": 0.0})
				(store as Dictionary)["hunt_kills"] = waiting
	return {"ok": true, "moves": moves, "forages": forages, "kills": kills}

# take_kills 가 없는 생태계(계약 시험 C465 의 가짜)만 쓰는 옛 방식: 장부의 증가와 최근 칸
func _record_by_ledger(host: Variant, eco: Variant, log: Variant, animals: Array, minute: int, player_xz: Vector2, moves: int, forages: int) -> Dictionary:
	var kills: int = 0
	if not eco.has_method("get_ledger") or not eco.has_method("get_recent_predation_cells"):
		return {"ok": true, "moves": moves, "forages": forages, "kills": kills}
	var prev: Dictionary = {}
	if host.has_meta("wildlife_predation_deaths"):
		var pv: Variant = host.get_meta("wildlife_predation_deaths")
		if typeof(pv) == TYPE_DICTIONARY:
			prev = pv
	var ledger: Dictionary = eco.get_ledger()
	var now: Dictionary = {}
	var victims: Array = []
	for lsid in ledger:
		var lrow: Variant = ledger[lsid]
		var deaths: int = _count_of(lrow.get("predation_deaths", 0)) if typeof(lrow) == TYPE_DICTIONARY else 0
		now[lsid] = deaths
		if deaths > _count_of(prev.get(lsid, 0)):
			victims.append(str(lsid))
	host.set_meta("wildlife_predation_deaths", now)
	if victims.is_empty():
		return {"ok": true, "moves": moves, "forages": forages, "kills": kills}
	var recent: Variant = eco.get_recent_predation_cells()
	for c in recent:
		if c < 0 or c >= Grid.SIZE * Grid.SIZE:
			continue
		var center: Vector2 = Grid.cell_center(Grid.id_to_cell(c))
		if not center.is_finite():
			continue
		if center.distance_to(player_xz) > 60.0:
			continue
		var spot: Vector3 = Vector3(center.x, _ground_y(host, center), center.y)
		for victim in victims:
			var vic: String = str(victim)
			if log.record("kill", vic, c, minute, spot, Vector2.ZERO, Vector3.UP, _predator_near(animals, vic, center)):
				kills += 1
	return {"ok": true, "moves": moves, "forages": forages, "kills": kills}

func _entry_for(state: Dictionary, aid: int, sid: String) -> Dictionary:
	var got: Variant = state.get(aid, null)
	if typeof(got) == TYPE_DICTIONARY and got.get("sid") == sid:
		return got
	var e: Dictionary = {"sid": sid, "dist": 0.0, "delta": Vector2.ZERO, "moved": false, "ate": false, "pos3": Vector3.ZERO, "xz": Vector2.ZERO, "fed": false}
	state[aid] = e
	return e

func _count_of(v: Variant) -> int:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return v
	if t == TYPE_FLOAT and is_finite(v) and v == floor(v):
		return int(v)
	return 0

func _ground_y(host: Variant, center: Vector2) -> float:
	var world: Variant = host._world
	if world == null or not world.has_method("height_at"):
		return 0.0
	var h: Variant = world.height_at(center)
	var t: int = typeof(h)
	if t == TYPE_INT:
		return float(h)
	if t == TYPE_FLOAT and is_finite(h):
		return h
	return 0.0

# 그 칸에서 잡은 종의 가장 가까운 개체. 가까이(60m) 없으면 -1
func _actor_for(animals: Array, killer: String, center: Vector2) -> int:
	var actor: int = -1
	var best: float = 0.0
	for row in animals:
		if typeof(row) != TYPE_DICTIONARY or killer == "" or str(row.get("species_id", "")) != killer:
			continue
		var pos_v: Variant = row.get("position", null)
		if typeof(pos_v) != TYPE_VECTOR2 or not pos_v.is_finite():
			continue
		var d: float = pos_v.distance_to(center)
		if d > 60.0:
			continue
		var aid_v: Variant = row.get("agent_id", null)
		if typeof(aid_v) != TYPE_INT or aid_v < 0:
			continue
		if actor < 0 or d < best or (d == best and aid_v < actor):
			actor = aid_v
			best = d
	return actor

func _predator_near(animals: Array, victim: String, center: Vector2) -> int:
	var actor: int = -1
	var best: float = 0.0
	for row in animals:
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var prey_v: Variant = Wander.get_profile(str(row.get("species_id", ""))).get("prey", null)
		if typeof(prey_v) != TYPE_ARRAY or not prey_v.has(victim):
			continue
		var pos_v: Variant = row.get("position", null)
		if typeof(pos_v) != TYPE_VECTOR2 or not pos_v.is_finite():
			continue
		var d: float = pos_v.distance_to(center)
		if d > 60.0:
			continue
		var aid_v: Variant = row.get("agent_id", null)
		if typeof(aid_v) != TYPE_INT or aid_v < 0:
			continue
		if actor < 0 or d < best or (d == best and aid_v < actor):
			actor = aid_v
			best = d
	return actor
