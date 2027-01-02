# file: core/simulation.gd
extends RefCounted

const SeedRng := preload("res://core/seed_rng.gd")
const Grid := preload("res://core/grid.gd")
const Clock := preload("res://core/clock.gd")
const Catalog := preload("res://data/catalog.gd")
const Terrain := preload("res://world/terrain.gd")
const Hydrology := preload("res://world/hydrology.gd")
const Biomes := preload("res://world/biomes.gd")
const Weather := preload("res://world/weather.gd")
const Water := preload("res://world/water.gd")
const Landmarks := preload("res://world/landmarks.gd")
const Ecosystem := preload("res://ecology/ecosystem.gd")
const Activation := preload("res://ecology/activation.gd")
const Inventory := preload("res://player/inventory.gd")
const Crafting := preload("res://player/crafting.gd")
const Gathering := preload("res://player/gathering.gd")
const Farming := preload("res://player/farming.gd")
const Journal := preload("res://player/journal.gd")
const SaveCodec := preload("res://persistence/save_codec.gd")
const Wander := preload("res://ecology/wander.gd")

signal minute_changed(total_minutes: int)
signal day_changed(day: int)
signal weather_changed(previous: String, current: String)
signal tide_changed(height_m: float)
signal inventory_changed(item_id: String, amount: int)
signal action_finished(result: Dictionary)
signal discovery_added(species_id: String)
signal save_finished(ok: bool)

const ECO_TICK_MINUTES: int = 60

var _clock: RefCounted = null
var _weather: RefCounted = null
var _rng: RefCounted = null
var _ecosystem: RefCounted = null
var _activation: RefCounted = null
var _inventory: RefCounted = null
var _journal: RefCounted = null
var _catalog: RefCounted = null
var _wander: RefCounted = null
var _waterways: Dictionary = {}
var _biomes: Dictionary = {}
var _landmarks: Dictionary = {}
var _plots: Dictionary = {}
var _resources: Dictionary = {}
var _recipe_ids: Array = []
var _plant_ids: Array = []
var _animal_ids: Array = []
var _player_pos: Vector2 = Vector2.ZERO
var _seed: int = 0
var _prev_weather: String = "CLEAR"
var _prev_tide: float = 0.0
var _prev_day: int = 0
var _eco_due_minutes: int = 0
var _eco_due_rain_mm: float = 0.0
var _eco_due_evap: float = 0.0
var _summary_cache: Dictionary = {}
var _summary_dirty: bool = true
var _summary_age: float = 0.0
var _summary_rebuild_count: int = 0
var _plant_version: int = 0
var _plant_biomass_map: Dictionary = {}

var _squirrel: Dictionary = {}

const SquirrelTracker := preload("res://ecology/squirrel_tracker.gd")
const SimSignals := preload("res://core/sim_signals.gd")
const AnimalStepper := preload("res://ecology/animal_stepper.gd")

func invalidate_summary() -> void:
	_summary_dirty = true

func get_summary_rebuild_count() -> int:
	return _summary_rebuild_count

func _avg_moisture() -> float:
	if _ecosystem == null:
		return 0.0
	var m: PackedFloat32Array = _ecosystem.get_moisture()
	var land: PackedInt32Array = _ecosystem.get_land_cells()
	if m.is_empty() or land.is_empty():
		return 0.0
	var s: float = 0.0
	for id: int in land:
		if id >= 0 and id < m.size():
			s += m[id]
	return s / float(land.size())

func _refresh_plant_biomass() -> void:
	_plant_biomass_map = {}
	if _ecosystem == null:
		return
	for pid: String in _plant_ids:
		_plant_biomass_map[pid] = _ecosystem.get_plant_biomass(pid)

func _advance_plots(minutes: int, rain_mm_h: float, evaporation: float) -> void:
	for pid: String in _plots.keys():
		var plot: Dictionary = _plots[pid]
		var sp: Dictionary = {}
		var crop_id: String = str(plot.get("crop_id", ""))
		if crop_id != "":
			sp = _catalog.get_species(crop_id)
		var result: Dictionary = Farming.advance(plot, sp, rain_mm_h, evaporation, minutes)
		if result is Dictionary and not result.is_empty():
			_plots[pid] = result

func _summary() -> Dictionary:
	return {"ok": true, "total_minutes": get_total_minutes(), "day": _clock.day() if _clock != null else 0, "weather": _weather.sample() if _weather != null else {}, "tide_height": get_tide_height(), "totals": get_all_live_totals(), "soil_avg_moisture": _avg_moisture(), "tick_pending": _ecosystem.is_tick_pending() if _ecosystem != null else false, "tick_done": not (_ecosystem.is_tick_pending() if _ecosystem != null else false)}

func _emit_changes(w_before: String, d_before: int, t_before: float) -> void:
	_prev_weather = str(_weather.sample().get("kind", _prev_weather))
	_prev_day = _clock.day()
	_prev_tide = get_tide_height()
	minute_changed.emit(_clock.total_minutes())
	if _prev_day != d_before:
		day_changed.emit(_prev_day)
	if _prev_weather != w_before:
		weather_changed.emit(w_before, _prev_weather)
	if absf(_prev_tide - t_before) > 0.0001:
		tide_changed.emit(_prev_tide)
	invalidate_summary()

func _grid_side(arr_size: int) -> int:
	if arr_size <= 0:
		return 128
	var side: int = int(sqrt(float(arr_size)))
	return side if side * side == arr_size else 128

func _do_activation(center: Vector2) -> Dictionary:
	var deact: Dictionary = _activation.deactivate(center, _ecosystem)
	var act: Dictionary = _activation.activate(center, _ecosystem)
	var merged: Dictionary = deact.duplicate()
	for k: String in act.keys():
		merged[k] = act[k]
	var deact_delta: Variant = deact.get("aggregate_delta", {})
	var act_delta: Variant = act.get("aggregate_delta", {})
	var summed: Dictionary = {}
	if deact_delta is Dictionary and act_delta is Dictionary:
		for species_id: String in deact_delta.keys():
			summed[species_id] = int(deact_delta[species_id])
		for species_id: String in act_delta.keys():
			if summed.has(species_id):
				summed[species_id] = int(summed[species_id]) + int(act_delta[species_id])
			else:
				summed[species_id] = int(act_delta[species_id])
		merged["aggregate_delta"] = summed
	else:
		merged["aggregate_delta"] = {}
	if not merged.has("deactivated") and deact.has("deactivated"):
		merged["deactivated"] = deact["deactivated"]
	if not merged.has("active_total") and act.has("active_total"):
		merged["active_total"] = act["active_total"]
	return merged

func new_game(seed_value: int, data: Dictionary, world: Dictionary = {}) -> Dictionary:
	_seed = seed_value
	_catalog = Catalog.new()
	var errors: Array = _catalog.load_data(data)
	if not errors.is_empty():
		return {"ok": false, "errors": errors}
	_clock = Clock.new()
	_clock.restore(Clock.new().get_state())
	_weather = Weather.new()
	_weather.setup(seed_value)
	_rng = SeedRng.new()
	_rng.setup(seed_value, &"simulation")
	_ecosystem = Ecosystem.new()
	_activation = Activation.new()
	_journal = Journal.new()
	_inventory = Inventory.new()
	_wander = Wander.new()
	_wander.setup(seed_value)
	_plots = {}
	_resources = {}
	_recipe_ids = []
	_plant_ids = []
	_animal_ids = []
	_player_pos = Vector2.ZERO
	_prev_weather = "CLEAR"
	_prev_tide = 0.0
	_prev_day = 0
	_eco_due_minutes = 0
	_eco_due_rain_mm = 0.0
	_eco_due_evap = 0.0
	_summary_cache = {}
	_summary_dirty = true
	_summary_age = 0.0
	_summary_rebuild_count = 0
	_plant_version = 0
	_plant_biomass_map = {}
	_squirrel = {}
	var limits: Dictionary = {}
	for item: Variant in data.get("items", []):
		if item is Dictionary:
			var iid: String = str(item.get("id", ""))
			var sl: int = int(item.get("stack_limit", 1))
			if iid != "" and sl >= 1:
				limits[iid] = sl
				_resources[iid] = 1000
	for rec: Variant in data.get("recipes", []):
		if rec is Dictionary and str(rec.get("id", "")) != "":
			_recipe_ids.append(str(rec["id"]))
	for p: Variant in data.get("plants", []):
		if p is Dictionary and str(p.get("id", "")) != "":
			_plant_ids.append(str(p["id"]))
	for a: Variant in data.get("animals", []):
		if a is Dictionary and str(a.get("id", "")) != "":
			_animal_ids.append(str(a["id"]))
	_inventory.setup(24, limits)
	var eco_world: Dictionary = {}
	if world.is_empty():
		var terrain: RefCounted = Terrain.new()
		terrain.setup(seed_value)
		var heights: PackedFloat32Array = terrain.sample_height_grid(16.0)
		var hydrology: RefCounted = Hydrology.new()
		_waterways = hydrology.build_waterways(heights, seed_value, 16.0)
		if _waterways.is_empty():
			return {"ok": false, "errors": ["WORLD_GENERATION_FAILED"]}
		var biomes_obj: RefCounted = Biomes.new()
		_biomes = biomes_obj.classify(_waterways)
		var landmarks_obj: RefCounted = Landmarks.new()
		_landmarks = landmarks_obj.generate(_waterways, _biomes, seed_value)
		eco_world = _biomes.duplicate(true)
		var bsize: int = 0
		if _biomes.has("biome_ids"):
			var b: Variant = _biomes["biome_ids"]
			bsize = b.size() if (b is PackedByteArray or b is Array) else 0
		var side: int = _grid_side(bsize)
		eco_world["width"] = side
		eco_world["height"] = side
		eco_world["biome_ids"] = _biomes.get("biome_ids", PackedByteArray())
	else:
		_waterways = world.get("waterways", {})
		_biomes = world.get("biomes", {})
		_landmarks = world.get("landmarks", {})
		eco_world = world.duplicate(true)
		if not eco_world.has("width"):
			var bsize2: int = 0
			if eco_world.has("biome_ids"):
				var b2: Variant = eco_world["biome_ids"]
				bsize2 = b2.size() if (b2 is PackedByteArray or b2 is Array) else 0
			var side2: int = _grid_side(bsize2)
			eco_world["width"] = side2
			eco_world["height"] = side2
	_ecosystem.initialize(eco_world, data.get("plants", []), data.get("animals", []), seed_value)
	preload("res://play/start_spot.gd").prefer = preload("res://world/shape2.gd").settle(_ecosystem) if _waterways.has("shape2") else -1; preload("res://play/start_spot.gd").fixed = preload("res://world/region.gd").start(_waterways); _refresh_plant_biomass()
	var lm: Dictionary = _landmarks.get("landmarks", {})
	if lm.has("settlement") and lm["settlement"] is Vector2i:
		_player_pos = Grid.cell_center(lm["settlement"])
	return _summary()

func advance_minutes(minutes: int, eco_budget_usec: int = 0) -> Dictionary:
	if _clock == null or minutes <= 0:
		var s0: Dictionary = _summary()
		s0["tick_done"] = not (_ecosystem.is_tick_pending() if _ecosystem != null else false)
		return s0
	var w_before: String = _prev_weather; var d_before: int = _prev_day; var t_before: float = _prev_tide
	_clock.advance_minutes(minutes)
	if _squirrel.has("log") and _squirrel["log"] is RefCounted:
		(_squirrel["log"] as RefCounted).advance(get_total_minutes())
	if _ecosystem.is_tick_pending():
		_ecosystem.step(0); _refresh_plant_biomass(); _plant_version += 1
	var total: int = minutes + _eco_due_minutes; var rain_total: float = _eco_due_rain_mm; var evap_total: float = _eco_due_evap
	_eco_due_minutes = 0; _eco_due_rain_mm = 0.0; _eco_due_evap = 0.0
	var remaining: int = minutes
	while remaining > 0:
		var step_min: int = mini(ECO_TICK_MINUTES, remaining)
		_weather.advance(step_min)
		var rain: float = maxf(0.0, float(_weather.sample().get("rain_mm_h", 0.0)))
		rain_total += rain * float(step_min)
		evap_total += 0.08 * float(step_min)
		_advance_plots(step_min, rain, 0.08)
		remaining -= step_min
	_ecosystem.begin_tick(total, rain_total / float(maxi(1, total)), evap_total / float(maxi(1, total)))
	_ecosystem.step(eco_budget_usec)
	if not _ecosystem.is_tick_pending():
		_refresh_plant_biomass(); _plant_version += 1
	_emit_changes(w_before, d_before, t_before)
	var s: Dictionary = _summary(); s["tick_done"] = not _ecosystem.is_tick_pending(); return s

func advance_seconds(real_seconds: float, eco_budget_usec: int = 0, move_animals: bool = true) -> Dictionary:
	if _clock == null:
		return {"ok": false, "minutes_passed": 0, "tick_done": false, "total_minutes": 0}
	_summary_age += real_seconds
	var m: int = _clock.advance_seconds(real_seconds)
	var w_before: String = _prev_weather
	var d_before: int = _prev_day
	var t_before: float = _prev_tide
	if m > 0:
		_weather.advance(m)
		if _squirrel.has("log") and _squirrel["log"] is RefCounted:
			(_squirrel["log"] as RefCounted).advance(get_total_minutes())
		var rain: float = maxf(0.0, float(_weather.sample().get("rain_mm_h", 0.0)))
		_advance_plots(m, rain, 0.08)
		_eco_due_minutes += m
		_eco_due_rain_mm += rain * float(m)
		_eco_due_evap += 0.08 * float(m)
	var tick_finished: bool = false
	if _ecosystem.is_tick_pending():
		_ecosystem.step(eco_budget_usec)
		tick_finished = not _ecosystem.is_tick_pending()
	if not _ecosystem.is_tick_pending() and _eco_due_minutes >= ECO_TICK_MINUTES:
		var total: int = _eco_due_minutes
		var rt: float = _eco_due_rain_mm
		var et: float = _eco_due_evap
		_eco_due_minutes = 0
		_eco_due_rain_mm = 0.0
		_eco_due_evap = 0.0
		_ecosystem.begin_tick(total, rt / float(maxi(1, total)), et / float(maxi(1, total)))
		_ecosystem.step(eco_budget_usec)
		tick_finished = tick_finished or not _ecosystem.is_tick_pending()
	if tick_finished:
		_refresh_plant_biomass()
		_plant_version += 1
	if m > 0:
		_emit_changes(w_before, d_before, t_before)
	elif tick_finished:
		invalidate_summary()
	if move_animals and _activation != null:
		step_animals(real_seconds)
	var tick_pending: bool = _ecosystem.is_tick_pending()
	var total_minutes: int = get_total_minutes()
	return {"ok": true, "minutes_passed": m, "tick_done": not tick_pending, "tick_pending": tick_pending, "total_minutes": total_minutes, "minute_of_day": total_minutes % 1440, "plant_version": _plant_version}

func step_ecosystem(budget_usec: int = 0) -> Dictionary:
	if _ecosystem == null:
		return {"ok": false}
	var r: Dictionary = _ecosystem.step(budget_usec)
	if not _ecosystem.is_tick_pending():
		_refresh_plant_biomass()
		_plant_version += 1
	invalidate_summary()
	return r

func run_headless_days(days: int, player_pos: Vector2 = Vector2.ZERO) -> Dictionary:
	_player_pos = player_pos
	if days > 0:
		for i: int in range(days * 24):
			advance_minutes(60, 0)
	return {"ok": days >= 0, "days": days, "total_minutes": get_total_minutes(), "totals": get_all_live_totals(), "ledger": _ecosystem.get_ledger() if _ecosystem != null else {}, "weather": _weather.sample() if _weather != null else {}, "soil_avg_moisture": _avg_moisture(), "tick_pending": _ecosystem.is_tick_pending() if _ecosystem != null else false}

func update_activation(player_pos: Vector2) -> Dictionary:
	_player_pos = player_pos
	var r: Dictionary = _do_activation(player_pos)
	if int(r.get("activated_count", 0)) > 0 or int(r.get("deactivated_count", 0)) > 0:
		invalidate_summary()
	return r

func update_activation_for_camera(cam_pos: Vector3, focus_pos: Vector2 = Vector2.INF) -> Dictionary:
	var xz: Vector2 = Vector2(cam_pos.x, cam_pos.z)
	var r: Dictionary = _do_activation(xz)
	_player_pos = focus_pos if focus_pos.is_finite() else xz
	if int(r.get("activated_count", 0)) > 0 or int(r.get("deactivated_count", 0)) > 0:
		invalidate_summary()
	return r

func step_animals(dt: float) -> Array:
	if _wander == null or _activation == null or dt <= 0.0:
		return []
	var weather: Dictionary = _weather.sample() if _weather != null else {}
	var context: Dictionary = {"store": _squirrel, "wander": _wander, "activation": _activation, "catalog": _catalog, "ecosystem": _ecosystem, "plant_biomass_map": _plant_biomass_map, "waterways": _waterways, "weather": weather, "player_pos": _player_pos, "minute": get_total_minutes(), "plant_version": _plant_version, "landmarks": _landmarks.get("landmarks", {})}
	var step_res: Dictionary = AnimalStepper.step(context, dt)
	var changes: int = int(step_res.get("plant_changes", 0))
	if changes > 0:
		_plant_version += changes
		invalidate_summary()
	return step_res.get("moved", []) as Array

func get_wander() -> RefCounted:
	return _wander
func _apply_plant_delta(kind: String, species_id: String, amount: int, cell_id: int) -> bool:
	if species_id == "" or amount <= 0 or _ecosystem == null:
		return false
	var delta: int = 0
	if kind == "gather" or kind == "chop":
		delta = -amount
	elif kind == "plant":
		delta = amount
	else:
		return false
	if cell_id < 0:
		var biomass: PackedFloat32Array = _ecosystem.get_plant_biomass(species_id)
		if biomass.is_empty():
			return false
		var best_index: int = -1
		var best_value: float = 0.0
		for i: int in range(biomass.size()):
			if biomass[i] > best_value:
				best_value = biomass[i]
				best_index = i
		if best_index < 0:
			return false
		if (kind == "gather" or kind == "chop") and best_value < float(amount):
			return false
		cell_id = best_index
	else:
		var biomass: PackedFloat32Array = _ecosystem.get_plant_biomass(species_id)
		if cell_id >= biomass.size():
			return false
		if (kind == "gather" or kind == "chop") and biomass[cell_id] < float(amount):
			return false
	var changed: float = _ecosystem.change_plant(cell_id, species_id, delta)
	if changed != float(delta):
		_ecosystem.change_plant(cell_id, species_id, -changed)
		return false
	_plant_biomass_map[species_id] = _ecosystem.get_plant_biomass(species_id)
	_plant_version += 1
	if kind == "chop": _squirrel["chop"] = _player_pos  # 도끼 소리(ecology/senses.gd): 벤 뒤에만 낸다
	return true

func try_action(action: Dictionary) -> Dictionary:
	var act: Dictionary = action.duplicate(true)
	var kind: String = str(act.get("kind", ""))
	if (kind == "gather" or kind == "chop") and not act.has("resources"):
		act["resources"] = _resources
	var species_id: String = str(act.get("species_id", act.get("plant_id", "")))
	var requested_amount: int = int(act.get("amount", 1))
	var has_species: bool = ((kind == "gather" or kind == "chop") and species_id != "") or kind == "plant"
	if has_species:
		if _ecosystem == null or requested_amount <= 0:
			var pre_fail: Dictionary = {"ok": false, "code": "NOT_ENOUGH_RESOURCE", "amount": 0, "events": []}
			action_finished.emit(pre_fail)
			return pre_fail
		var biomass: PackedFloat32Array = _ecosystem.get_plant_biomass(species_id)
		if biomass.is_empty():
			var pre_fail: Dictionary = {"ok": false, "code": "NOT_ENOUGH_RESOURCE", "amount": 0, "events": []}
			action_finished.emit(pre_fail)
			return pre_fail
		var chosen_cell: int = int(act.get("cell_id", -1))
		if chosen_cell < -1:
			var pre_fail: Dictionary = {"ok": false, "code": "NOT_ENOUGH_RESOURCE", "amount": 0, "events": []}
			action_finished.emit(pre_fail)
			return pre_fail
		if chosen_cell >= 0:
			if chosen_cell >= biomass.size() or (kind != "plant" and biomass[chosen_cell] < float(requested_amount)):
				var pre_fail: Dictionary = {"ok": false, "code": "NOT_ENOUGH_RESOURCE", "amount": 0, "events": []}
				action_finished.emit(pre_fail)
				return pre_fail
			act["cell_id"] = chosen_cell
		else:
			var best_index: int = -1
			var best_value: float = 0.0
			for i: int in range(biomass.size()):
				if biomass[i] > best_value:
					best_value = biomass[i]
					best_index = i
			if best_index < 0 or (kind != "plant" and best_value < float(requested_amount)):
				var pre_fail: Dictionary = {"ok": false, "code": "NOT_ENOUGH_RESOURCE", "amount": 0, "events": []}
				action_finished.emit(pre_fail)
				return pre_fail
			act["cell_id"] = best_index
	var inventory_state: Array = []
	if _inventory != null:
		inventory_state = _inventory.get_state().duplicate(true)
	if has_species and kind != "plant" and str(_resources.get(str(act.get("item_id", "")), 1000)).to_float() < requested_amount: _resources[str(act.get("item_id", ""))] = 1000  # 1000번 얻으면 영영 못 얻던 옛 상한. 남은 양은 위에서 본 식물이 정한다
	var resources_before: Dictionary = _resources.duplicate(true)
	var result: Dictionary = Gathering.try_action(act, _inventory, _ecosystem, _activation)
	if bool(result.get("ok", false)):
		var amount: int = int(result.get("amount", int(act.get("amount", 1))))
		var item_id: String = str(act.get("item_id", ""))
		var applied: bool = _apply_plant_delta(kind, species_id, amount, int(act.get("cell_id", -1)))
		if not applied and has_species:
			if _inventory != null:
				_inventory.restore(inventory_state)
			_resources.clear()
			for key: Variant in resources_before:
				_resources[key] = resources_before[key].duplicate(true) if resources_before[key] is Dictionary else resources_before[key]
			var fail_result: Dictionary = {"ok": false, "code": "NOT_ENOUGH_RESOURCE", "amount": 0, "events": []}
			action_finished.emit(fail_result)
			return fail_result
		if item_id != "":
			inventory_changed.emit(item_id, SimSignals.inventory_delta(kind, amount))
		invalidate_summary()
	action_finished.emit(result)
	return result

func try_craft(recipe_id: String) -> Dictionary:
	var recipe: Dictionary = _catalog.get_recipe(recipe_id)
	if recipe.is_empty():
		return {"ok": false, "code": "INVALID_RECIPE", "missing": {}}
	var result: Dictionary = Crafting.craft(recipe, _inventory)
	if bool(result.get("ok", false)):
		for oid: String in result.get("outputs_added", {}).keys():
			inventory_changed.emit(oid, int(result["outputs_added"][oid]))
		invalidate_summary()
	return result

func create_farm_plot(plot_id: String, biome: String = "MEADOW", initial_moisture: float = 0.4) -> Dictionary:
	var plot: Dictionary = Farming.create_plot(plot_id, biome, initial_moisture)
	_plots[plot_id] = plot
	invalidate_summary()
	return {"ok": true, "plot": plot.duplicate(true)}

func plant_crop(plot_id: String, seed_item_id: String, species_id: String) -> Dictionary:
	if not _plots.has(plot_id):
		return {"ok": false, "code": "NO_PLOT", "plot": {}}
	var result: Dictionary = Farming.plant(_plots[plot_id], seed_item_id, _catalog.get_species(species_id), _inventory)
	if bool(result.get("ok", false)):
		_plots[plot_id] = result["plot"]
		invalidate_summary()
	return result

func water_crop(plot_id: String, amount: float = 0.35) -> Dictionary:
	if not _plots.has(plot_id):
		return {"ok": false, "plot": {}}
	var result: Dictionary = Farming.water(_plots[plot_id], amount)
	if bool(result.get("ok", false)):
		_plots[plot_id] = result["plot"]
		invalidate_summary()
	return result

func harvest_crop(plot_id: String, yield_item_id: String, yield_amount: int) -> Dictionary:
	if not _plots.has(plot_id):
		return {"ok": false, "code": "NO_PLOT", "amount": 0, "plot": {}}
	var result: Dictionary = Farming.harvest(_plots[plot_id], yield_item_id, yield_amount, _inventory)
	if bool(result.get("ok", false)):
		_plots[plot_id] = result["plot"]
		inventory_changed.emit(yield_item_id, yield_amount)
		invalidate_summary()
	return result

func observe_species(species_id: String, position: Vector2) -> Dictionary:
	var result: Dictionary = _journal.observe(species_id, get_total_minutes(), position)
	if bool(result.get("ok", false)): invalidate_summary()
	if bool(result.get("ok", false)) and bool(result.get("is_new", false)): discovery_added.emit(species_id)
	return result

func get_state_view() -> Dictionary:
	if not _summary_dirty and not _summary_cache.is_empty() and _summary_age < 0.5:
		var out: Dictionary = _summary_cache.duplicate()
		out["plant_biomass_map"] = (_summary_cache.get("plant_biomass_map", {}) as Dictionary).duplicate()
		return out
	var view: Dictionary = _summary()
	var craftable: Dictionary = {}
	if _catalog != null and _inventory != null:
		for rid: String in _recipe_ids:
			craftable[rid] = bool(Crafting.can_craft(_catalog.get_recipe(rid), _inventory).get("ok", false))
	var inventory_state: Array = _inventory.get_state() if _inventory != null else []
	var journal_entries: Dictionary = _journal.get_all_entries() if _journal != null else {}
	var recipes: Array = []
	if _catalog != null:
		for rid: String in _recipe_ids:
			recipes.append(_catalog.get_recipe(rid))
	view.merge({"craftable_map": craftable, "player_pos": _player_pos, "inventory": inventory_state, "plots": _plots.duplicate(true), "resources": _resources.duplicate(true), "landmarks": _landmarks.duplicate(true), "eco_due": [_eco_due_minutes, _eco_due_rain_mm, _eco_due_evap], "plant_biomass_map": get_plant_biomass_map(), "plant_version": _plant_version, "minute_of_day": get_total_minutes() % 1440, "inventory_slots": inventory_state, "journal_entries": journal_entries, "recipes": recipes})
	_summary_cache = view.duplicate()
	_summary_cache["plant_biomass_map"] = _plant_biomass_map.duplicate()
	_summary_dirty = false
	_summary_age = 0.0
	_summary_rebuild_count += 1
	return view

func get_save_dict(eco_state: Dictionary = {}) -> Dictionary:  # eco_state: 먼저 떠 둔 생태계(자동 저장)
	var result: Dictionary = {"clock": _clock.get_state(), "ecosystem": _ecosystem.get_snapshot() if eco_state.is_empty() else eco_state, "activation": _activation.get_state(), "inventory": _inventory.get_state(), "journal": _journal.get_state(), "rng": _rng.export_state(), "weather": _weather.get_state(), "farming": _plots.duplicate(true), "resources": _resources.duplicate(true), "world_seed": _seed, "player_pos": [_player_pos.x, _player_pos.y], "eco_due": [_eco_due_minutes, _eco_due_rain_mm, _eco_due_evap]}
	if _wander != null:
		result["wander"] = _wander.get_state()
	if _squirrel.has("appetites") and _squirrel["appetites"] is Dictionary:
		result["appetites"] = (_squirrel["appetites"] as Dictionary).duplicate(true)
	if not _squirrel.is_empty():
		var squirrel_state: Dictionary = {}
		if _squirrel.has("log") and _squirrel["log"] is RefCounted:
			squirrel_state["log"] = (_squirrel["log"] as RefCounted).get_state()
		var agents_state: Dictionary = {}
		if _squirrel.has("agents") and _squirrel["agents"] is Dictionary:
			for agent_id_key: Variant in (_squirrel["agents"] as Dictionary).keys():
				if not (agent_id_key is int):
					continue
				var agent_id: int = int(agent_id_key)
				var agent_state: Variant = (_squirrel["agents"] as Dictionary).get(agent_id_key, {})
				if not (agent_state is Dictionary):
					continue
				var agent_dict: Dictionary = agent_state as Dictionary
				var saved_agent: Dictionary = {"minute": int(agent_dict.get("minute", 0)), "distance": float(agent_dict.get("distance", 0.0)), "elapsed": float(agent_dict.get("elapsed", 0.0)), "state": "", "last_threat": 0, "state_since": int(agent_dict.get("minute", 0))}
				if agent_dict.has("pos") and agent_dict["pos"] is Vector2:
					var pos_vec: Vector2 = agent_dict["pos"] as Vector2
					saved_agent["pos"] = [pos_vec.x, pos_vec.y]
				if agent_dict.has("day") and agent_dict["day"] is RefCounted:
					var day_obj: RefCounted = agent_dict["day"] as RefCounted
					saved_agent["state"] = str(day_obj.get("_state"))
					saved_agent["last_threat"] = int(day_obj.get("_last_threat"))
					saved_agent["state_since"] = int(day_obj.get("_state_since"))
				agents_state[agent_id] = saved_agent
		squirrel_state["agents"] = agents_state
		result["squirrel"] = squirrel_state
	return preload("res://world/world_shape.gd").stamp(result, _waterways)

func encode_save() -> PackedByteArray:
	return SaveCodec.encode(get_save_dict())

func restore_save(bytes: PackedByteArray) -> Dictionary:
	return preload("res://persistence/sim_restore.gd").restore_save(self, bytes)

func get_ecosystem() -> RefCounted:
	return _ecosystem

func get_activation() -> RefCounted:
	return _activation

func get_inventory() -> RefCounted:
	return _inventory

func get_journal() -> RefCounted:
	return _journal

func get_catalog() -> RefCounted:
	return _catalog

func get_waterways() -> Dictionary:
	return _waterways.duplicate(true)

func get_biomes() -> Dictionary:
	return _biomes.duplicate(true)

func get_landmarks() -> Dictionary:
	return _landmarks.duplicate(true)

func get_weather() -> Dictionary:
	return _weather.sample()

func get_total_minutes() -> int:
	return _clock.total_minutes() if _clock != null else 0

func get_tide_height() -> float:
	return Water.tide_height(get_total_minutes())

func get_farm_plots() -> Dictionary:
	return _plots.duplicate(true)

func get_resources() -> Dictionary:
	return _resources.duplicate(true)

func get_plant_biomass_map() -> Dictionary:
	return _plant_biomass_map.duplicate()

func get_plant_version() -> int:
	return _plant_version


func get_all_live_totals() -> Dictionary:
	var out: Dictionary = {}
	if _ecosystem == null:
		return out
	var seen: Dictionary = {}
	for sid: String in _ecosystem.get_all_totals().keys():
		seen[sid] = true
		out[sid] = _ecosystem.get_total_count(sid) + _activation.get_active_count(sid)
	for sid: String in _animal_ids:
		if not seen.has(sid):
			out[sid] = _ecosystem.get_total_count(sid) + _activation.get_active_count(sid)
	return out

func set_weather_kind(kind: String, rain_mm_h: float = -1.0) -> bool:
	var prev: String = str(_weather.sample().get("kind", ""))
	var state: Dictionary = _weather.get_state().duplicate(true)
	state["kind"] = kind; state["visibility_m"] = state["visibility_m"] if kind == prev else float({"CLEAR": 25000.0, "CLOUDY": 11000.0, "RAIN": 5000.0, "FOG": 350.0, "GUST": 10000.0}.get(kind, 25000.0))  # 가시거리도 새 날씨를 따른다
	if kind == "RAIN":
		state["minutes_since_rain"] = 0
		state["has_rained"] = true
		state["rain_mm_h"] = SimSignals.normalize_rain_mm_h(rain_mm_h)
	else:
		state["rain_mm_h"] = 0.0
	var ok: bool = _weather.restore(state)
	if ok:
		_prev_weather = kind
		weather_changed.emit(prev, kind)
		if SimSignals.should_emit_tide(_prev_tide, get_tide_height()): _prev_tide = get_tide_height(); tide_changed.emit(_prev_tide)
		invalidate_summary()
	return ok

func set_minute(minute: int) -> void:
	if minute < 0 or _clock == null: return
	var state: Dictionary = _clock.get_state().duplicate(true); if minute < int(state.get("total_minutes", 0)): state["remainder_seconds"] = 0.0
	state["total_minutes"] = minute; _clock.restore(state)
	if _weather != null:
		var weather_minute: int = int(_weather.sample().get("minute", 0))
		if minute > weather_minute:
			_weather.advance(minute - weather_minute)
		elif minute < weather_minute:
			_weather.setup(_seed)
			if minute > 0: _weather.advance(minute)
		_prev_weather = str(_weather.sample().get("kind", _prev_weather))
	SimSignals.rewind_trace_log(_squirrel, minute); SimSignals.rewind_agents(_squirrel, minute); _prev_day = _clock.day(); _prev_tide = get_tide_height(); invalidate_summary()

func _tick_squirrel(before: Dictionary, after: Dictionary, dt: float) -> Dictionary:
	var result: Dictionary = SquirrelTracker.tick(_squirrel, before, after, dt, get_total_minutes(), _player_pos, _ecosystem, _plant_biomass_map)
	if bool(result.get("plant_changed", false)):
		_plant_version += 1
		invalidate_summary()
	result.erase("plant_changed")
	return result

func get_trace_log() -> RefCounted:
	return SquirrelTracker.get_trace_log(_squirrel)

func get_minute_fraction() -> float:
	return _clock.minute_fraction() if _clock != null else 0.0
