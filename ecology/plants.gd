# file: ecology/plants.gd
extends RefCounted

const Biomes = preload("res://world/biomes.gd")

const STAGE_EMPTY := "EMPTY"
const STAGE_SEED := "SEED"
const STAGE_YOUNG := "YOUNG"
const STAGE_MATURE := "MATURE"
const STAGE_DECAY := "DECAY"

static func _num(v: Variant, fallback: float) -> float:
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		var f: float = float(v)
		if is_finite(f):
			return f
	return fallback

static func _cap_of(state: Dictionary, species: Dictionary) -> float:
	var c: float = _num(state.get("cell_capacity", 0.0), 0.0)
	if c > 0.0:
		return c
	c = _num(species.get("capacity", 0.0), 0.0)
	if c > 0.0:
		return c
	return 1.0

static func _normalize(state: Dictionary, species: Dictionary) -> Dictionary:
	var cap: float = _cap_of(state, species)
	var sid: String = str(state.get("species_id", species.get("id", "")))
	var biomass: float = clampf(_num(state.get("biomass", 0.0), 0.0), 0.0, cap)
	var fruit: float = clampf(_num(state.get("fruit", 0.0), 0.0), 0.0, biomass * 0.5)
	var cd: int = maxi(0, int(_num(state.get("regrow_cooldown_min", 0.0), 0.0)))
	var stage: String = str(state.get("stage", STAGE_EMPTY))
	if biomass <= 0.0:
		fruit = 0.0
		stage = STAGE_EMPTY
	elif stage != STAGE_SEED and stage != STAGE_YOUNG and stage != STAGE_MATURE and stage != STAGE_DECAY:
		stage = STAGE_YOUNG
	return {
		"species_id": sid,
		"stage": stage,
		"biomass": biomass,
		"fruit": fruit,
		"regrow_cooldown_min": cd,
		"cell_capacity": cap,
	}

static func _copy_state(state: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k: Variant in state.keys():
		out[k] = state[k]
	if not out.has("biomass"):
		out["biomass"] = 0.0
	if not out.has("fruit"):
		out["fruit"] = 0.0
	if not out.has("regrow_cooldown_min"):
		out["regrow_cooldown_min"] = 0
	out["biomass"] = maxf(0.0, _num(out["biomass"], 0.0))
	out["fruit"] = clampf(_num(out["fruit"], 0.0), 0.0, out["biomass"] * 0.5)
	out["regrow_cooldown_min"] = maxi(0, int(_num(out["regrow_cooldown_min"], 0.0)))
	if not out.has("stage"):
		out["stage"] = STAGE_EMPTY
	if out["biomass"] <= 0.0:
		out["fruit"] = 0.0
		out["stage"] = STAGE_EMPTY
	return out

static func advance(state: Dictionary, species: Dictionary, env: Dictionary, minutes: int) -> Dictionary:
	var base: Dictionary = _normalize(state, species)
	var cap: float = float(base["cell_capacity"])
	if minutes <= 0:
		base["growth_delta"] = 0.0
		base["fruit_delta"] = 0.0
		base["litter_produced"] = 0.0
		return base
	var biomass: float = float(base["biomass"])
	var fruit: float = float(base["fruit"])
	var old_cd: int = int(base["regrow_cooldown_min"])
	var new_cd: int = maxi(0, old_cd - minutes)
	var active_min: int = maxi(0, minutes - old_cd)
	if biomass <= 0.0:
		base["stage"] = STAGE_EMPTY
		base["biomass"] = 0.0
		base["fruit"] = 0.0
		base["regrow_cooldown_min"] = new_cd
		base["growth_delta"] = 0.0
		base["fruit_delta"] = 0.0
		base["litter_produced"] = 0.0
		return base
	var biome: String = str(env.get("biome", ""))
	var moisture: float = clampf(_num(env.get("moisture", 0.5), 0.5), 0.0, 1.0)
	var nutrients: float = maxf(0.0, _num(env.get("nutrients", 10.0), 10.0))
	var pollination: float = clampf(_num(env.get("pollination", 0.0), 0.0), 0.0, 1.0)
	var suit: float
	if env.has("suitability"):
		suit = clampf(_num(env["suitability"], 0.0), 0.0, 1.0)
	else:
		var habitats: Array = species.get("habitats", [])
		var slope: float = _num(env.get("slope", 0.1), 0.1)
		suit = Biomes.suitability(biome, habitats, moisture, slope)
	var water_need: float = clampf(_num(species.get("water_need", 0.5), 0.5), 0.0, 1.0)
	var water_factor: float = clampf(1.0 - absf(moisture - water_need) * 1.4, 0.05, 1.0)
	var nutr_factor: float = clampf(nutrients / 5.0, 0.1, 1.0)
	var env_factor: float = suit * water_factor * nutr_factor
	var dt_days: float = float(active_min) / 1440.0
	var total_days: float = float(minutes) / 1440.0
	var headroom: float = clampf(1.0 - biomass / cap, 0.0, 1.0)
	var growth_rate: float = clampf(_num(species.get("daily_growth_rate", 0.0), 0.0), 0.0, 1.0)
	var mortality: float = clampf(_num(species.get("daily_mortality", 0.0), 0.0), 0.0, 0.999999)
	var gain: float = minf(cap - biomass, biomass * growth_rate * env_factor * headroom * dt_days)
	var stress_mort: float = (1.0 - env_factor) * 0.06
	var loss: float = biomass * clampf((mortality + stress_mort) * total_days, 0.0, 0.95)
	var new_biomass: float = clampf(biomass + gain - loss, 0.0, cap)
	var new_fruit: float
	if new_biomass >= cap * 0.45 and active_min > 0 and env_factor >= 0.25:
		var desired: float = new_biomass * 0.35 * (1.0 + 0.5 * pollination)
		new_fruit = maxf(fruit, desired)
	else:
		new_fruit = fruit
	new_fruit = clampf(new_fruit, 0.0, new_biomass * 0.5)
	var growth_delta: float = new_biomass - biomass
	var ratio: float = new_biomass / cap
	var stage: String
	if new_biomass <= 0.0:
		stage = STAGE_EMPTY
	elif env_factor < 0.20 or (growth_delta < -0.0001 and ratio < 0.85):
		stage = STAGE_DECAY
	elif ratio < 0.15:
		stage = STAGE_SEED
	elif ratio < 0.45:
		stage = STAGE_YOUNG
	else:
		stage = STAGE_MATURE
	base["stage"] = stage
	base["biomass"] = new_biomass
	base["fruit"] = new_fruit
	base["regrow_cooldown_min"] = new_cd
	base["growth_delta"] = growth_delta
	base["fruit_delta"] = new_fruit - fruit
	base["litter_produced"] = maxf(0.0, loss)
	return base

static func harvest(state: Dictionary, amount: float, target: String = "fruit") -> Dictionary:
	var copy: Dictionary = _copy_state(state)
	if not is_finite(amount) or amount <= 0.0:
		return {"state": copy, "harvested": 0.0, "ok": false}
	if target == "biomass":
		var old_biomass: float = float(copy["biomass"])
		var taken: float = minf(amount, old_biomass)
		var new_biomass: float = old_biomass - taken
		if new_biomass < 0.0:
			new_biomass = 0.0
		copy["biomass"] = new_biomass
		copy["fruit"] = clampf(float(copy["fruit"]), 0.0, new_biomass * 0.5)
		if new_biomass <= 0.0:
			copy["fruit"] = 0.0
			copy["stage"] = STAGE_EMPTY
		if taken > 0.0:
			var cap: float = _num(copy.get("cell_capacity", 0.0), 0.0)
			if cap <= 0.0:
				cap = old_biomass
			var need: int = 120
			if cap > 0.0 and new_biomass < cap * 0.30:
				need = 240
			copy["regrow_cooldown_min"] = maxi(int(copy["regrow_cooldown_min"]), need)
		return {"state": copy, "harvested": taken, "ok": taken > 0.0}
	var taken_f: float = minf(amount, float(copy["fruit"]))
	copy["fruit"] = float(copy["fruit"]) - taken_f
	if taken_f > 0.0:
		copy["regrow_cooldown_min"] = maxi(int(copy["regrow_cooldown_min"]), 60)
	return {"state": copy, "harvested": taken_f, "ok": taken_f > 0.0}

static func plant_seed(state: Dictionary, species: Dictionary, seed_biomass: float = 1.0) -> Dictionary:
	var copy: Dictionary = _copy_state(state)
	if not is_finite(seed_biomass) or seed_biomass <= 0.0 or float(copy["biomass"]) > 0.0:
		return {"state": copy, "planted": 0.0, "ok": false}
	var cap: float = _cap_of(state, species)
	var planted: float = clampf(seed_biomass, 0.0, cap)
	copy["species_id"] = str(state.get("species_id", species.get("id", "")))
	copy["stage"] = STAGE_SEED
	copy["biomass"] = planted
	copy["fruit"] = 0.0
	copy["regrow_cooldown_min"] = 0
	copy["cell_capacity"] = cap
	return {"state": copy, "planted": planted, "ok": true}

static func advance_grid(biomass: PackedFloat32Array, fruit: PackedFloat32Array, cooldown: PackedInt32Array, biome_ids: PackedByteArray, moisture: PackedFloat32Array, nutrients: PackedFloat32Array, species: Dictionary, cell_capacity: float, minutes: int) -> Dictionary:
	var n: int = biomass.size()
	if n != fruit.size() or n != cooldown.size() or n != biome_ids.size() or n != moisture.size() or n != nutrients.size():
		return {}
	var new_biomass: PackedFloat32Array = biomass.duplicate()
	var new_fruit: PackedFloat32Array = fruit.duplicate()
	var new_cooldown: PackedInt32Array = cooldown.duplicate()
	var cap: float = cell_capacity if cell_capacity > 0.0 else _num(species.get("capacity", 1.0), 1.0)
	if cap <= 0.0:
		cap = 1.0
	if minutes <= 0:
		return {"biomass": new_biomass, "fruit": new_fruit, "cooldown": new_cooldown, "total_litter": 0.0}
	var habitats: Array = species.get("habitats", [])
	var water_need: float = clampf(_num(species.get("water_need", 0.5), 0.5), 0.0, 1.0)
	var growth_rate: float = clampf(_num(species.get("daily_growth_rate", 0.0), 0.0), 0.0, 1.0)
	var mortality: float = clampf(_num(species.get("daily_mortality", 0.0), 0.0), 0.0, 0.999999)
	var total_days: float = float(minutes) / 1440.0
	var total_litter: float = 0.0
	for i: int in range(n):
		var b: float = clampf(biomass[i], 0.0, cap)
		var f: float = clampf(fruit[i], 0.0, b * 0.5)
		var old_cd: int = maxi(0, cooldown[i])
		var new_cd: int = maxi(0, old_cd - minutes)
		new_cooldown[i] = new_cd
		if b <= 0.0:
			new_biomass[i] = 0.0
			new_fruit[i] = 0.0
			continue
		var active_min: int = maxi(0, minutes - old_cd)
		var m: float = clampf(moisture[i], 0.0, 1.0)
		var nutr: float = maxf(0.0, nutrients[i])
		var suit: float = Biomes.suitability(Biomes.biome_name_of(biome_ids[i]), habitats, m, 0.1)
		var water_factor: float = clampf(1.0 - absf(m - water_need) * 1.4, 0.05, 1.0)
		var nutr_factor: float = clampf(nutr / 5.0, 0.1, 1.0)
		var env_factor: float = suit * water_factor * nutr_factor
		var headroom: float = clampf(1.0 - b / cap, 0.0, 1.0)
		var gain: float = minf(cap - b, b * growth_rate * env_factor * headroom * float(active_min) / 1440.0)
		var stress_mort: float = (1.0 - env_factor) * 0.06
		var loss: float = b * clampf((mortality + stress_mort) * total_days, 0.0, 0.95)
		var nb: float = clampf(b + gain - loss, 0.0, cap)
		total_litter += maxf(0.0, loss)
		var nf: float
		if nb >= cap * 0.45 and active_min > 0 and env_factor >= 0.25:
			nf = maxf(f, nb * 0.35)
		else:
			nf = f
		new_biomass[i] = nb
		new_fruit[i] = clampf(nf, 0.0, nb * 0.5)
	return {"biomass": new_biomass, "fruit": new_fruit, "cooldown": new_cooldown, "total_litter": total_litter}
