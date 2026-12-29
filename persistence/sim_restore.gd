extends RefCounted

static var restore_calls: int = 0

const SaveCodec = preload("res://persistence/save_codec.gd")
const Weather = preload("res://world/weather.gd")
const Ecosystem = preload("res://ecology/ecosystem.gd")
const Activation = preload("res://ecology/activation.gd")
const Wander = preload("res://ecology/wander.gd")
const Inventory = preload("res://player/inventory.gd")
const Journal = preload("res://player/journal.gd")
const SquirrelTracker = preload("res://ecology/squirrel_tracker.gd")
const TraceLog = preload("res://ecology/trace_log.gd")


static func _is_number(v: Variant) -> bool:
	return (typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT) and is_finite(float(v))


static func _is_int_like(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	return typeof(v) == TYPE_FLOAT and is_finite(float(v)) and float(v) == floorf(float(v))


static func _inventory_size(sim: RefCounted) -> int:
	var inv: Variant = sim._inventory
	if inv is Dictionary:
		return int((inv as Dictionary).get("size", 0))
	return int(inv.size)


static func _inventory_limits(sim: RefCounted) -> Dictionary:
	var inv: Variant = sim._inventory
	if inv is Dictionary:
		var limits: Variant = (inv as Dictionary).get("limits", {})
		return limits if limits is Dictionary else {}
	var limits_obj: Variant = inv.limits
	return limits_obj if limits_obj is Dictionary else {}


static func _clear_food_cache(sim: RefCounted) -> void:
	var sq: Variant = sim._squirrel
	if sq is Dictionary:
		(sq as Dictionary).erase("food_cache")


static func restore_save(sim: RefCounted, bytes: PackedByteArray) -> Dictionary:
	restore_calls += 1
	var decoded: Dictionary = SaveCodec.decode(bytes)
	if not decoded.get("ok", false):
		sim.save_finished.emit(false)
		return decoded
	var state: Variant = decoded.get("state", {})
	if not state is Dictionary:
		state = {}
	var state_dict: Dictionary = state
	var errors: Array = []
	var squirrel_copy: Dictionary = {}

	if not state_dict.get("clock", null) is Dictionary:
		errors.append("invalid clock")
	if not state_dict.get("rng", null) is Dictionary:
		errors.append("invalid rng")
	if state_dict.has("weather"):
		if not state_dict["weather"] is Dictionary:
			errors.append("invalid weather")
		elif not Weather.new().restore(state_dict["weather"]):
			errors.append("invalid weather")
	if not state_dict.get("ecosystem", null) is Dictionary:
		errors.append("invalid ecosystem")
	if not state_dict.get("activation", null) is Dictionary or not Activation.new().restore(state_dict.get("activation", {})):
		errors.append("invalid activation")
	if not state_dict.get("inventory", null) is Array:
		errors.append("invalid inventory")
	else:
		var inv_check: RefCounted = Inventory.new()
		inv_check.setup(_inventory_size(sim), _inventory_limits(sim))
		if not inv_check.restore(state_dict["inventory"]):
			errors.append("invalid inventory")
	if not state_dict.get("journal", null) is Dictionary or not Journal.new().restore(state_dict.get("journal", {})):
		errors.append("invalid journal")
	if state_dict.has("wander"):
		if not state_dict["wander"] is Dictionary:
			errors.append("invalid wander")
		elif sim._wander != null and not Wander.new().restore(state_dict["wander"]):
			errors.append("invalid wander")
	if state_dict.has("farming") and not state_dict["farming"] is Dictionary:
		errors.append("invalid farming")
	if state_dict.has("resources") and not state_dict["resources"] is Dictionary:
		errors.append("invalid resources")
	if state_dict.has("appetites") and not state_dict["appetites"] is Dictionary:
		errors.append("invalid appetites")
	if state_dict.has("squirrel"):
		if not state_dict["squirrel"] is Dictionary:
			errors.append("invalid squirrel")
		else:
			squirrel_copy = (state_dict["squirrel"] as Dictionary).duplicate(true)
			if squirrel_copy.has("log"):
				if not squirrel_copy["log"] is Dictionary:
					errors.append("invalid squirrel.log")
				else:
					var fresh_log: RefCounted = TraceLog.new()
					if not fresh_log.restore(squirrel_copy["log"]):
						errors.append("invalid squirrel.log")
	if state_dict.has("player_pos"):
		var pp: Variant = state_dict["player_pos"]
		if not pp is Array or (pp as Array).size() != 2 or not _is_number((pp as Array)[0]) or not _is_number((pp as Array)[1]):
			errors.append("invalid player_pos")
	if state_dict.has("eco_due"):
		var ed: Variant = state_dict["eco_due"]
		var ed_ok: bool = ed is Array and ((ed as Array).size() == 2 or (ed as Array).size() == 3)
		if ed_ok:
			for v: Variant in ed:
				if not _is_number(v):
					ed_ok = false
		if not ed_ok:
			errors.append("invalid eco_due")
	if state_dict.has("world_seed") and not _is_int_like(state_dict["world_seed"]):
		errors.append("invalid world_seed")
	# 생태계 복원은 65ms라 검사용으로 한 번 더 하지 않는다. 검사를 모두 통과한 뒤에야 값을 바꾸므로 마지막 검사를 겸한다
	if errors.is_empty() and not sim._ecosystem.restore(state_dict["ecosystem"]):
		errors.append("invalid ecosystem")
	if errors.size() > 0:
		sim.save_finished.emit(false)
		return {"ok": false, "code": "CORRUPT_PAYLOAD", "version": int(decoded.get("version", 1)), "state": {}, "errors": errors}

	if state_dict.has("world_seed"):
		sim._seed = int(state_dict["world_seed"])
	var prev_plant_version: int = int(sim._plant_version)
	sim._clock.restore(state_dict["clock"])
	if state_dict.has("weather"):
		sim._weather.restore(state_dict["weather"])
	else:
		sim._weather.setup(sim._seed)
		sim._weather.advance(sim.get_total_minutes())
	sim._rng.import_state(state_dict["rng"])
	sim._activation.restore(state_dict["activation"])
	sim._inventory.restore(state_dict["inventory"])
	sim._journal.restore(state_dict["journal"])
	if state_dict.has("wander"):
		if sim._wander != null:
			sim._wander.restore(state_dict["wander"])
	elif sim._wander != null:
		sim._wander.reset()
	if state_dict.has("farming"):
		sim._plots = (state_dict["farming"] as Dictionary).duplicate(true)
	else:
		sim._plots = {}
	if state_dict.has("resources"):
		sim._resources = (state_dict["resources"] as Dictionary).duplicate(true)
	else:
		var default_resources: Dictionary = {}
		for limit_key: Variant in _inventory_limits(sim).keys():
			default_resources[limit_key] = 1000
		sim._resources = default_resources
	if state_dict.has("squirrel"):
		var saved_squirrel: Dictionary = squirrel_copy.duplicate(true)
		var had_log: bool = saved_squirrel.has("log")
		var had_agents_or_legacy: bool = saved_squirrel.has("agents") or saved_squirrel.has("id") or saved_squirrel.has("inputs")
		if saved_squirrel.has("agents") and not saved_squirrel["agents"] is Dictionary:
			saved_squirrel.erase("agents")
		if saved_squirrel.has("agents") and saved_squirrel["agents"] is Dictionary:
			var loaded_minute: int = int(sim.get_total_minutes())
			var saved_agents: Dictionary = saved_squirrel["agents"] as Dictionary
			for agent_key: Variant in saved_agents.keys():
				var saved_agent: Variant = saved_agents.get(agent_key, null)
				if saved_agent is Dictionary and not (saved_agent as Dictionary).has("state_since"):
					(saved_agent as Dictionary)["state_since"] = loaded_minute
		var store: Dictionary = {}
		SquirrelTracker.restore_save(store, saved_squirrel)
		if not had_log:
			store.erase("log")
		if not had_agents_or_legacy:
			store.erase("agents")
		sim._squirrel = store
	else:
		sim._squirrel = {}
	if state_dict.has("appetites"):
		if sim._squirrel is Dictionary:
			(sim._squirrel as Dictionary)["appetites"] = (state_dict["appetites"] as Dictionary).duplicate(true)
	if state_dict.has("player_pos"):
		var pp2: Array = state_dict["player_pos"]
		sim._player_pos = Vector2(float(pp2[0]), float(pp2[1]))
	else:
		var landmarks_value: Variant = {}
		if sim._landmarks is Dictionary:
			landmarks_value = (sim._landmarks as Dictionary).get("landmarks", {})
		var settlement: Variant = null
		if landmarks_value is Dictionary:
			settlement = (landmarks_value as Dictionary).get("settlement", null)
		if settlement is Vector2i:
			sim._player_pos = preload("res://core/grid.gd").cell_center(settlement)
		else:
			sim._player_pos = Vector2.ZERO
	if state_dict.has("eco_due"):
		var ed2: Array = state_dict["eco_due"]
		sim._eco_due_minutes = int(ed2[0])
		sim._eco_due_rain_mm = float(ed2[1])
		if ed2.size() >= 3:
			sim._eco_due_evap = float(ed2[2])
		else:
			sim._eco_due_evap = 0.0
	else:
		sim._eco_due_minutes = 0
		sim._eco_due_rain_mm = 0.0
		sim._eco_due_evap = 0.0
	_clear_food_cache(sim)
	sim._refresh_plant_biomass()
	var appetites_for_version: Dictionary = {}
	if state_dict.has("appetites") and state_dict["appetites"] is Dictionary:
		appetites_for_version = state_dict["appetites"]
	var new_plant_version: int = prev_plant_version + 1
	for app: Variant in appetites_for_version.values():
		if app is Dictionary:
			var candidate: int = int((app as Dictionary).get("version", -1)) + 1
			if candidate > new_plant_version:
				new_plant_version = candidate
	sim._plant_version = new_plant_version
	sim._prev_weather = str(sim._weather.sample().get("kind", "CLEAR"))
	sim._prev_tide = sim.get_tide_height()
	sim._prev_day = sim._clock.day()
	sim.invalidate_summary()
	sim.save_finished.emit(true)
	return {"ok": true, "code": "OK", "version": int(decoded.get("version", 1)), "state": state_dict, "errors": []}
