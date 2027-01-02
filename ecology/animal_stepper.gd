# file: ecology/animal_stepper.gd
extends RefCounted

const Grid: Script = preload("res://core/grid.gd")
const SquirrelBush = preload("res://ecology/squirrel_bush.gd")
const SquirrelTracker: Script = preload("res://ecology/squirrel_tracker.gd")
const Activation: Script = preload("res://ecology/activation.gd")
const Senses: Script = preload("res://ecology/senses.gd")
const Hunt: Script = preload("res://ecology/hunt.gd")


static func _dict_of(v: Variant) -> Dictionary:
	if v is Dictionary:
		return v
	return {}


static func _vec2_of(v: Variant) -> Vector2:
	if v is Vector2:
		return v
	return Vector2.INF


# 계산 차례. 플레이어 30m 안은 매 프레임, 30~85m(물 동물은 25m까지)는 0.05초마다, 그 밖과 쉬는 동물은 0.2초마다 나눠서.
# 게임 분이 바뀌는 프레임에는 85m 안에서 움직이는 동물을 모두 계산한다(그 프레임에만 남기는 흔적이 있다)
const CLOSE_M := 30.0
const MID_S := 0.05
const SLOW_S := 0.2

static func _take_turns(agents: Array, store: Dictionary, player_pos: Vector2, dt: float, new_minute: bool) -> Dictionary:
	var wait: Dictionary = _dict_of(store.get("turn_wait", {}))
	var last: Dictionary = _dict_of(store.get("turn_last", {}))
	var go: Dictionary = {}
	var next_wait: Dictionary = {}
	var slow: Array[Vector2i] = []
	var mid: Array[Vector2i] = []
	for raw: Variant in agents:
		if not (raw is Dictionary) or typeof((raw as Dictionary).get("agent_id", null)) != TYPE_INT:
			continue
		var agent: Dictionary = raw
		var id: int = int(agent["agent_id"])
		var waited: float = float(wait.get(id, 0.0)) + dt
		next_wait[id] = waited
		var species_id: String = str(agent.get("species_id", ""))
		var before: Variant = last.get(id, null)
		var is_slow: bool = false
		var is_mid: bool = false
		if before is Dictionary and species_id != "A06":
			var away: float = _vec2_of(agent.get("position", Vector2.INF)).distance_to(player_pos)
			if str((before as Dictionary).get("action", "")) == "REST" and float((before as Dictionary).get("speed_mps", 0.0)) <= 0.01:
				is_slow = true
			elif away > CLOSE_M or away > 25.0:
				var water: bool = str(Wander._profile(species_id).get("loco", "land")) == "water"
				is_slow = away > (25.0 if water else 85.0)
				is_mid = not is_slow and away > CLOSE_M and not new_minute
		if is_slow:
			slow.append(Vector2i(-int(waited * 1000000.0), id))
		elif is_mid:
			mid.append(Vector2i(-int(waited * 1000000.0), id))
		else:
			go[id] = waited
	_share(mid, go, next_wait, dt / MID_S)
	_share(slow, go, next_wait, dt / SLOW_S)
	for id_go: int in go:
		next_wait[id_go] = 0.0
	store["turn_wait"] = next_wait
	return go


# 오래 기다린 것부터 이번 프레임 몫만큼 뽑는다
static func _share(queue: Array[Vector2i], go: Dictionary, waited: Dictionary, part: float) -> void:
	queue.sort()
	for i: int in range(mini(queue.size(), ceili(float(queue.size()) * part))):
		go[queue[i].y] = float(waited[queue[i].y])

# 일과표가 지금 하려는 일 (eat, rest, call 이면 이동 쪽이 멈춰 선다)
static func _want(store: Dictionary, id: int) -> String:
	var day: Variant = _dict_of(_dict_of(store.get("agents", {})).get(id, {})).get("day", null)
	return str((day as RefCounted).get("_state")) if day is RefCounted else ""

static func step(ctx: Dictionary, dt: float) -> Dictionary:
	if dt <= 0.0 or not is_finite(dt):
		return {"ok": false, "moved": [], "plant_changes": 0}
	var store: Variant = ctx.get("store", null)
	var wander: Variant = ctx.get("wander", null)
	var activation: Variant = ctx.get("activation", null)
	if not (store is Dictionary) or not (wander is RefCounted) or not (activation is RefCounted):
		return {"ok": false, "moved": [], "plant_changes": 0}
	var at_now: Variant = ctx.get("player_pos", null)
	var sense: Dictionary = Senses.read(store, at_now if at_now is Vector2 else Vector2.ZERO, dt, _dict_of(ctx.get("waterways", {})), int(ctx.get("minute", 0)), _dict_of(ctx.get("weather", {})))
	ctx["sense"] = sense
	# 덤불은 두 판이 같이 여기서 고른다(앞 걸음의 먹이 목록을 쓴다)
	SquirrelBush.plan(store, activation, _dict_of(ctx.get("waterways", {})), _dict_of(ctx.get("plant_biomass_map", {})), _dict_of(ctx.get("landmarks", {})), int(ctx.get("minute", 0)), ctx["player_pos"] if ctx.get("player_pos") is Vector2 else Vector2.INF)
	# Rust 판: 본체는 native\animals 의 stepper, 흔적 시계와 다람쥐는 아래 GDScript 를 같이 쓴다
	if wander.get_script() == Wander:
		var core: Object = wander.rust_core()
		if core != null:
			var done: Dictionary = _step_rust(core, ctx, dt, store, wander, activation)
			if not done.is_empty():
				_hunt(ctx, done, store, wander, activation, dt)
				return done
			wander.drop_rust()
	var catalog: Variant = ctx.get("catalog", null)
	var ecosystem: Variant = ctx.get("ecosystem", null)
	var plant_biomass_map: Dictionary = _dict_of(ctx.get("plant_biomass_map", {}))
	var waterways: Dictionary = _dict_of(ctx.get("waterways", {}))
	var weather: Dictionary = _dict_of(ctx.get("weather", {}))
	var player_pos: Vector2 = ctx.get("player_pos", Vector2.ZERO) as Vector2
	if not (ctx.get("player_pos", Vector2.ZERO) is Vector2):
		player_pos = Vector2.ZERO
	var now_minute: int = int(ctx.get("minute", 0))
	var plant_version: int = int(ctx.get("plant_version", 0))
	var agents: Array = activation.get_active_agents()
	if agents.is_empty():
		return _step_empty(store, wander, now_minute)
	var appetites: Dictionary = _dict_of(store.get("appetites", {}))
	var food_cache: Dictionary = _dict_of(store.get("food_cache", {}))
	var diet_cache: Dictionary = _dict_of(store.get("diets", {}))
	var food_minute: Dictionary = _dict_of(store.get("food_minute", {}))
	var new_minute: bool = int(store.get("turn_minute", now_minute)) != now_minute
	store["turn_minute"] = now_minute
	var turns: Dictionary = _take_turns(agents, store, player_pos, dt, new_minute)
	var turn_last: Dictionary = _dict_of(store.get("turn_last", {}))
	var held: Array = []
	var ids: Array = []
	for raw_id_agent: Variant in agents:
		if not (raw_id_agent is Dictionary):
			continue
		var id_agent: Dictionary = raw_id_agent as Dictionary
		if typeof(id_agent.get("agent_id", null)) != TYPE_INT:
			continue
		if turns.has(int(id_agent.get("agent_id", 0))) and (str(id_agent.get("species_id", "")) == "A06" or float(_dict_of(appetites.get(int(id_agent.get("agent_id", 0)), {})).get("hunger", 0.0)) >= 0.35):
			ids.append(int(id_agent.get("agent_id", 0)))
	var due: Dictionary = _due_food(ids, food_cache, food_minute, appetites, now_minute, plant_version, 4)
	var first_left: int = 6
	var active_ids: Dictionary = {}
	var before_hunger: Dictionary = {}
	var before_by_id: Dictionary = {}
	var enriched: Array = []
	for raw_agent: Variant in agents:
		if not (raw_agent is Dictionary):
			continue
		var agent: Dictionary = raw_agent
		var agent_id: Variant = agent.get("agent_id", null)
		if typeof(agent_id) != TYPE_INT:
			continue
		var key: int = int(agent_id)
		active_ids[key] = true
		if not turns.has(key):
			held.append(agent)  # 읽기만 한다: 베끼지 않는다
			continue
		agent = agent.duplicate()
		agent["turn_dt"] = float(turns[key])
		var previous: Dictionary = _dict_of(appetites.get(key, {}))
		var elapsed: int = maxi(0, now_minute - int(previous.get("minute", now_minute)))
		var hunger: float = clampf(float(previous.get("hunger", 0.0)) + float(elapsed) / 1440.0, 0.0, 1.0)
		var species_of_turn: String = str(agent.get("species_id", ""))
		var refresh: bool = due.has(key)
		if not food_cache.has(key) and (first_left > 0 or species_of_turn == "A06"):
			first_left -= 1
			refresh = true
		var species_id: String = str(agent.get("species_id", ""))
		if species_id == "A04" and wander.has_method("rehome_fish"):
			var was: Vector2 = _vec2_of(agent.get("position", Vector2.INF))
			if was.is_finite():
				var home: Vector2 = wander.rehome_fish(was, waterways, now_minute, weather)
				if home != was:
					agent["position"] = home
					agent["home_cell_id"] = floori((home.y + 1024.0) / 16.0) * 128 + floori((home.x + 1024.0) / 16.0)
		var food_sources: Array = []
		if refresh:
			var diet: Array = []
			if not diet_cache.has(species_id):
				if catalog is RefCounted:
					var species_info: Dictionary = _dict_of(catalog.get_species(species_id))
					var raw_diet: Variant = species_info.get("diet", [])
					if raw_diet is Array:
						diet = raw_diet
				diet_cache[species_id] = diet
			elif diet_cache[species_id] is Array:
				diet = diet_cache[species_id]
			var position: Vector2 = _vec2_of(agent.get("position", Vector2.INF))
			food_sources = _find_food_sources(species_id, position, diet, plant_biomass_map, waterways, now_minute, weather)
			food_cache[key] = food_sources
			food_minute[key] = now_minute
		else:
			var cached: Variant = food_cache.get(key, [])
			if cached is Array:
				food_sources = cached
		agent["food_sources"] = food_sources
		agent["hunger"] = hunger
		before_hunger[key] = hunger
		if species_id == "A06":
			agent["want"] = _want(store, key)
			var bush: Dictionary = _dict_of(_dict_of(store.get("bush", {})).get(key, {}))
			if bush.has("stand"):
				agent["bush_stand"] = bush["stand"]
				agent["bush_at"] = bush["at"]
			before_by_id[key] = agent
		enriched.append(agent)
	if wander.has_method("set_held"):
		wander.set_held(held)
	if wander.has_method("set_sense"):
		var told: Dictionary = sense.duplicate()
		told["at"] = player_pos
		wander.set_sense(told)
	var moved: Array = wander.step(enriched, dt, waterways, now_minute, weather)
	wander.sync_to_activation(activation, moved)
	SquirrelTracker.get_trace_log(store).advance(now_minute)
	for result: Variant in moved:
		if not (result is Dictionary):
			continue
		var result_id: Variant = (result as Dictionary).get("agent_id", null)
		if typeof(result_id) != TYPE_INT or not before_hunger.has(int(result_id)):
			continue
		var rkey: int = int(result_id)
		if not (result as Dictionary).has("ate"):
			var rdecision: Dictionary = _dict_of(_dict_of(wander.get_agent_runtime(rkey)).get("decision", {}))
			var target: Vector2 = _vec2_of(rdecision.get("target", Vector2.INF))
			var rpos: Vector2 = _vec2_of((result as Dictionary).get("position", Vector2.INF))
			var ate: bool = float((result as Dictionary).get("hunger", 0.0)) < float(before_hunger[rkey]) and rpos.distance_to(target) <= 2.0
			(result as Dictionary)["ate"] = ate
			if not ate:
				(result as Dictionary)["hunger"] = before_hunger[rkey]
		appetites[rkey] = {"minute": now_minute, "hunger": float((result as Dictionary).get("hunger", 0.0)), "version": plant_version}
	var stored_agents_dict: Dictionary = _dict_of(store.get("agents", {}))
	for k: Variant in appetites.keys():
		if not active_ids.has(k):
			appetites.erase(k)
	for k2: Variant in food_cache.keys():
		if not active_ids.has(k2):
			food_cache.erase(k2)
	for k3: Variant in stored_agents_dict.keys():
		if not active_ids.has(k3):
			stored_agents_dict.erase(k3)
	store["agents"] = stored_agents_dict
	store["appetites"] = appetites
	for k4: Variant in food_minute.keys():
		if not active_ids.has(k4):
			food_minute.erase(k4)
	store["food_minute"] = food_minute
	store["food_cache"] = food_cache
	store["diets"] = diet_cache
	for made: Variant in moved:
		if made is Dictionary:
			turn_last[int((made as Dictionary).get("agent_id", -1))] = made
	for gone: Variant in turn_last.keys():
		if not active_ids.has(gone):
			turn_last.erase(gone)
	moved = []
	for raw_turn: Variant in agents:
		if not (raw_turn is Dictionary) or typeof((raw_turn as Dictionary).get("agent_id", null)) != TYPE_INT:
			continue
		var turn_id: int = int((raw_turn as Dictionary)["agent_id"])
		if not turn_last.has(turn_id):
			continue
		var still: Dictionary = turn_last[turn_id]
		if not turns.has(turn_id) and not still.has("turn_still"):
			still = still.duplicate()
			still["turn_still"] = true
			still["moved_distance"] = 0.0
			still["delta"] = Vector2.ZERO
			still["ate"] = false
			turn_last[turn_id] = still
		moved.append(still)
	store["turn_last"] = turn_last
	var plant_changes: int = _tick_squirrels(range(moved.size()), moved, before_by_id, store, dt, now_minute, player_pos, ecosystem, plant_biomass_map)
	var result: Dictionary = {"ok": true, "moved": moved, "plant_changes": plant_changes}
	_hunt(ctx, result, store, wander, activation, dt)
	return result


# 눈에 보이는 사냥(ecology/hunt.gd): 보이는 땅을 아는 게임 안에서만, 두 판의 걸음 뒤에 같이 돈다
static func _hunt(ctx: Dictionary, result: Dictionary, store: Dictionary, wander: RefCounted, activation: RefCounted, dt: float) -> void:
	var at: Variant = ctx.get("player_pos", null)
	if not (at is Vector2) or wander.get_script() != Wander or not wander.has_world() or not (result.get("moved") is Array):
		return
	Hunt.apply(wander, activation, result["moved"], store, dt, at, int(ctx.get("minute", 0)), _dict_of(ctx.get("weather", {})), _dict_of(ctx.get("waterways", {})))


static func _step_rust(core: Object, ctx: Dictionary, dt: float, store: Dictionary, wander: RefCounted, activation: RefCounted) -> Dictionary:
	# activation.gd 그대로면 안쪽 목록을 읽기만 해서 사전 200개를 베끼지 않는다
	var made: Dictionary = core.stepper(ctx, dt, activation.get_script() == Activation, wander._seed_value, wander._decide_hz)
	if made.is_empty():
		return {}
	wander._decide_count += int(core.take_decides())
	var now_minute: int = int(ctx.get("minute", 0))
	if made.has("empty"):
		return _step_empty(store, wander, now_minute)
	SquirrelTracker.get_trace_log(store).advance(now_minute)
	var moved: Array = made["moved"]
	var at: Variant = ctx.get("player_pos", Vector2.ZERO)
	var changes: int = _tick_squirrels(made["squirrels"], moved, made["before"], store, dt, now_minute, at if at is Vector2 else Vector2.ZERO, ctx.get("ecosystem", null), _dict_of(ctx.get("plant_biomass_map", {})))
	return {"ok": true, "moved": moved, "plant_changes": changes}


static func _step_empty(store: Dictionary, wander: RefCounted, now_minute: int) -> Dictionary:
	SquirrelTracker.get_trace_log(store).advance(now_minute)
	var stored_agents: Variant = store.get("agents", null)
	if stored_agents is Dictionary:
		(stored_agents as Dictionary).clear()
	store["agents"] = {}
	store["appetites"] = {}
	store["food_cache"] = {}
	wander.reset()
	return {"ok": true, "moved": [], "plant_changes": 0}


static func _tick_squirrels(indices: Variant, moved: Array, before_by_id: Dictionary, store: Dictionary, dt: float, now_minute: int, player_pos: Vector2, ecosystem: Variant, plant_biomass_map: Dictionary) -> int:
	var stored_agents_dict: Dictionary = _dict_of(store.get("agents", {}))
	var plant_changes: int = 0
	for moved_idx: int in indices:
		var after: Variant = moved[moved_idx]
		if not (after is Dictionary):
			continue
		if str((after as Dictionary).get("species_id", "")) != "A06":
			continue
		var after_id: Variant = (after as Dictionary).get("agent_id", null)
		if typeof(after_id) != TYPE_INT or not before_by_id.has(int(after_id)):
			continue
		# 판단은 이동 쪽 한 곳: 달아난 뒤에는 먹던 일로 바로 돌아가지 않는다
		if str((after as Dictionary).get("mind", "")) == "flee":
			var held_entry: Variant = stored_agents_dict.get(int(after_id), null)
			if held_entry is Dictionary and (held_entry as Dictionary).get("day", null) is RefCounted:
				((held_entry as Dictionary)["day"] as RefCounted).set("_state", "travel")
				((held_entry as Dictionary)["day"] as RefCounted).set("_state_since", now_minute)
		var tick_result: Dictionary = SquirrelTracker.tick(store, before_by_id[int(after_id)], after, dt, now_minute, player_pos, ecosystem, plant_biomass_map)
		if bool(tick_result.get("ok", false)):
			if bool(tick_result.get("plant_changed", false)):
				plant_changes += 1
			tick_result.erase("plant_changed")
			(after as Dictionary)["squirrel"] = tick_result
			(after as Dictionary)["eating"] = str(tick_result.get("state", "")) == "eat"
		else:
			var stored_entry: Variant = stored_agents_dict.get(int(after_id), null)
			var eating: bool = false
			if stored_entry is Dictionary:
				var entry: Dictionary = stored_entry as Dictionary
				var day: Variant = entry.get("day", null)
				if int(entry.get("minute", -1)) == now_minute and day is RefCounted and str((day as RefCounted).get("_state")) == "eat":
					eating = true
			(after as Dictionary)["eating"] = eating
		moved[moved_idx] = after
	return plant_changes

const Wander: Script = preload("res://ecology/wander.gd")

static func _find_food_sources(species_id: String, position: Vector2, diet: Array, plant_biomass_map: Dictionary, waterways: Dictionary, now_minute: int, weather: Dictionary) -> Array:
	var sources: Array = []
	if position == Vector2.INF:
		return sources
	var loco: String = "land"
	if waterways.has("heights"):
		var profile: Dictionary = _dict_of(Wander.get_profile(species_id))
		loco = str(profile.get("loco", "land"))
		if profile.is_empty():
			loco = "land"
	var base: Vector2i = Grid.world_to_cell(position)
	for dx: int in range(-3, 4):
		for dy: int in range(-3, 4):
			var c: Vector2i = Vector2i(base.x + dx, base.y + dy)
			var cell_id: int = Grid.cell_id(c)
			var center: Vector2 = Grid.cell_center(c)
			if cell_id < 0 or center.distance_to(position) > 40.0:
				continue
			if waterways.has("heights") and loco != "air":
				var sample: Dictionary = _dict_of(Wander.sample_ground_y(center, waterways, now_minute, weather))
				var depth: float = float(sample.get("depth", 0.0))
				var slope: float = float(sample.get("slope", 0.0))
				if loco == "water" and depth <= 0.15:
					continue
				if loco == "amphibious" and slope > 0.85:
					continue
				if loco != "water" and loco != "amphibious" and (depth > 0.2 or slope > 0.85):
					continue
			for plant_id: Variant in diet:
				if not plant_biomass_map.has(plant_id):
					continue
				var arr: Variant = plant_biomass_map[plant_id]
				if not (arr is PackedFloat32Array):
					continue
				if cell_id >= (arr as PackedFloat32Array).size():
					continue
				var amount: float = minf(float((arr as PackedFloat32Array)[cell_id]), 100.0)
				if amount <= 0.0:
					continue
				sources.append({"id": cell_id, "position": center, "amount": amount})
	return sources

static func _due_food(ids: Array, food_cache: Dictionary, food_minute: Dictionary, appetites: Dictionary, now_minute: int, plant_version: int, limit: int) -> Dictionary:
	var keys: Array[Vector2i] = []
	for id_variant: Variant in ids:
		var id_value: int = int(id_variant)
		if not food_cache.has(id_value):
			continue
		var minute_value: int = int(food_minute.get(id_value, -1))
		var version_value: int = plant_version
		if appetites.has(id_value):
			var appetite_variant: Variant = appetites.get(id_value)
			if appetite_variant is Dictionary:
				var appetite: Dictionary = appetite_variant
				if appetite.has("version"):
					version_value = int(appetite.get("version"))
		if minute_value < now_minute or version_value != plant_version:
			keys.append(Vector2i(minute_value, id_value))
	keys.sort()
	var result: Dictionary = {}
	var count: int = mini(limit, keys.size())
	for i: int in range(count):
		result[keys[i].y] = true
	return result
