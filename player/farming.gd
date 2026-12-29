# file: player/farming.gd
extends RefCounted

const Soil := preload("res://ecology/soil.gd")
const Inventory := preload("res://player/inventory.gd")
const STAGE_EMPTY := "EMPTY"
const STAGE_GROWING := "GROWING"
const STAGE_READY := "READY"


static func _finite(v: float) -> bool:
	return v == v and v > -INF and v < INF


static func _num(d: Dictionary, key: String, fallback: float) -> float:
	var v: Variant = d.get(key, fallback)
	if typeof(v) == TYPE_INT:
		return float(v)
	if typeof(v) == TYPE_FLOAT and _finite(float(v)):
		return float(v)
	return fallback


static func create_plot(plot_id: String, biome: String = "MEADOW", initial_moisture: float = 0.4) -> Dictionary:
	var m: float = initial_moisture
	if not _finite(m):
		m = 0.4
	return {
		"plot_id": plot_id,
		"biome": biome,
		"moisture": clampf(m, 0.0, 1.0),
		"nutrients": 10.0,
		"detritus": 6.0,
		"crop_id": "",
		"stage": STAGE_EMPTY,
		"growth": 0.0,
		"harvested": false,
	}


static func plant(plot: Dictionary, seed_item_id: String, species: Dictionary, inv: RefCounted) -> Dictionary:
	var copy: Dictionary = plot.duplicate()
	if str(copy.get("stage", STAGE_EMPTY)) != STAGE_EMPTY:
		return {"ok": false, "code": "PLOT_OCCUPIED", "plot": copy}
	if inv == null or seed_item_id == "" or inv.count_item(seed_item_id) < 1:
		return {"ok": false, "code": "MISSING_SEED", "plot": copy}
	var raw_id: Variant = species.get("id")
	var id_type: int = typeof(raw_id)
	var id_str: String = str(raw_id)
	if id_type != TYPE_STRING and id_type != TYPE_STRING_NAME or id_str == "":
		return {"ok": false, "code": "BAD_CROP", "plot": copy}
	var removed: int = inv.remove_item(seed_item_id, 1)
	if removed < 1:
		return {"ok": false, "code": "MISSING_SEED", "plot": copy}
	copy["crop_id"] = id_str
	copy["stage"] = STAGE_GROWING
	copy["growth"] = 0.05
	copy["harvested"] = false
	return {"ok": true, "code": "OK", "plot": copy}

static func water(plot: Dictionary, amount: float = 0.35) -> Dictionary:
	var copy: Dictionary = plot.duplicate()
	if amount <= 0.0 or not _finite(amount):
		return {"ok": false, "plot": copy}
	copy["moisture"] = clampf(_num(copy, "moisture", 0.0) + amount, 0.0, 1.0)
	return {"ok": true, "plot": copy}


static func advance(plot: Dictionary, species: Dictionary, rain_mm_h: float, evaporation: float, minutes: int) -> Dictionary:
	var result: Dictionary = Soil.advance(
		{"moisture": _num(plot, "moisture", 0.0), "nutrients": _num(plot, "nutrients", 10.0), "detritus": _num(plot, "detritus", 6.0), "biome": str(plot.get("biome", "MEADOW"))},
		rain_mm_h, evaporation, false, minutes)
	var new_plot: Dictionary = plot.duplicate()
	new_plot["moisture"] = clampf(_num(result, "moisture", _num(plot, "moisture", 0.0)), 0.0, 1.0)
	new_plot["nutrients"] = maxf(0.0, _num(result, "nutrients", _num(plot, "nutrients", 10.0)))
	new_plot["detritus"] = maxf(0.0, _num(result, "detritus", _num(plot, "detritus", 6.0)))
	new_plot["soil_decomposed"] = maxf(0.0, _num(result, "decomposed", 0.0))
	if str(new_plot.get("stage", STAGE_EMPTY)) == STAGE_GROWING and minutes > 0:
		var water_need: float = clampf(_num(species, "water_need", 0.5), 0.0, 1.0)
		var water_factor: float = clampf(1.0 - absf(new_plot["moisture"] - water_need) * 1.4, 0.05, 1.0)
		var nutr_factor: float = clampf(new_plot["nutrients"] / 5.0, 0.1, 1.0)
		var rate: float = maxf(0.0, _num(species, "daily_growth_rate", 0.05)) * 4.0
		var new_growth: float = clampf(_num(new_plot, "growth", 0.0) + rate * water_factor * nutr_factor * (float(minutes) / 1440.0), 0.0, 1.0)
		new_plot["growth"] = new_growth
		if new_growth >= 1.0:
			new_plot["stage"] = STAGE_READY
	return new_plot


static func harvest(plot: Dictionary, yield_item_id: String, yield_amount: int, inv: RefCounted) -> Dictionary:
	var copy: Dictionary = plot.duplicate()
	if str(copy.get("stage", STAGE_EMPTY)) != STAGE_READY:
		return {"ok": false, "code": "NOT_READY", "amount": 0, "plot": copy}
	if inv == null or yield_item_id == "" or yield_amount < 1:
		return {"ok": false, "code": "INVALID_HARVEST", "amount": 0, "plot": copy}
	var clone: RefCounted = Inventory.new()
	clone.setup(int(inv.size), inv.limits.duplicate())
	if not clone.restore(inv.get_state()):
		return {"ok": false, "code": "NO_SPACE", "amount": 0, "plot": copy}
	if clone.add_item(yield_item_id, yield_amount) != yield_amount:
		return {"ok": false, "code": "NO_SPACE", "amount": 0, "plot": copy}
	if inv.add_item(yield_item_id, yield_amount) != yield_amount:
		return {"ok": false, "code": "NO_SPACE", "amount": 0, "plot": copy}
	copy["stage"] = STAGE_EMPTY
	copy["crop_id"] = ""
	copy["growth"] = 0.0
	copy["harvested"] = true
	return {"ok": true, "code": "OK", "amount": yield_amount, "plot": copy}
