# file: ecology/soil.gd
extends RefCounted

const DECOMP_RATE_PER_DAY := 0.12
const RAIN_GAIN_PER_MM := 0.008
const NUTRIENT_YIELD := 1.0
const FIELD_CAPACITY := 0.55
const DRAINAGE_PER_DAY := 3.0 # 포장 용수량을 넘는 물은 하루이틀이면 빠진다
# 흙 영양분 상한. 식물 효과는 5에서 이미 가득 차므로 생태는 그대로이고, 끝없이 쌓이는 것만 막는다.
const NUTRIENT_CAP := 50.0


static func drain(moisture: float, dt_days: float) -> float:
	var excess := maxf(0.0, moisture - FIELD_CAPACITY)
	return moisture - excess * (1.0 - exp(-DRAINAGE_PER_DAY * dt_days))


static func _clean(value: float) -> float:
	return value if is_finite(value) and value >= 0.0 else 0.0


static func _biome_factor(biome: String) -> float:
	match biome:
		"BEACH":
			return 1.15
		"ROCKY_SHORE":
			return 1.20
		"ESTUARY":
			return 0.65
		"MEADOW":
			return 1.00
		"LOWLAND_FOREST":
			return 0.80
		"RIDGE":
			return 1.10
		"FRESHWATER":
			return 0.60
		"OCEAN":
			return 0.0
	return 1.00


static func default_evaporation(biome: String, weather_kind: String) -> float:
	var base: float
	match weather_kind:
		"CLEAR":
			base = 0.12
		"GUST":
			base = 0.16
		"CLOUDY":
			base = 0.07
		"FOG":
			base = 0.03
		"RAIN":
			base = 0.01
		_:
			base = 0.08
	return base * _biome_factor(biome)


static func advance(cell: Dictionary, rain_mm_h: float, evaporation: float, is_flooded: bool, minutes: int) -> Dictionary:
	var moisture: float = _clean(float(cell.get("moisture", 0.0)))
	var nutrients: float = _clean(float(cell.get("nutrients", 0.0)))
	var detritus: float = _clean(float(cell.get("detritus", 0.0)))
	var rain_rate: float = _clean(rain_mm_h)
	var evap_rate: float = _clean(evaporation)
	var has_biome: bool = cell.has("biome")
	var biome: String = String(cell.get("biome", ""))
	if minutes <= 0:
		var idle: Dictionary = {
			"moisture": moisture,
			"nutrients": nutrients,
			"detritus": detritus,
			"decomposed": 0.0,
			"rain_added": 0.0,
			"evaporated": 0.0,
		}
		if has_biome:
			idle["biome"] = biome
		return idle
	var dt_days: float = float(minutes) / 1440.0
	var rain_mm: float = rain_rate * (float(minutes) / 60.0)
	var rain_add: float = rain_mm * RAIN_GAIN_PER_MM
	var factor: float = _biome_factor(biome) if has_biome else 1.0
	var evap_loss: float = evap_rate * factor * dt_days
	var new_moisture: float = 1.0 if is_flooded else clampf(moisture + rain_add - evap_loss, 0.0, 1.0)
	var evaporated: float = 0.0 if is_flooded else maxf(0.0, minf(moisture + rain_add, evap_loss))
	var moist_factor: float = 0.25 + 0.75 * new_moisture
	var frac: float = clampf(1.0 - exp(-DECOMP_RATE_PER_DAY * moist_factor * dt_days), 0.0, 1.0)
	var decomposed: float = minf(detritus, detritus * frac)
	var new_detritus: float = maxf(0.0, detritus - decomposed)
	var new_nutrients: float = maxf(0.0, nutrients + decomposed * NUTRIENT_YIELD)
	var result: Dictionary = {
		"moisture": new_moisture,
		"nutrients": new_nutrients,
		"detritus": new_detritus,
		"decomposed": decomposed,
		"rain_added": rain_add,
		"evaporated": evaporated,
	}
	if has_biome:
		result["biome"] = biome
	return result


static func advance_grid(moisture: PackedFloat32Array, nutrients: PackedFloat32Array, detritus: PackedFloat32Array, biome_ids: PackedByteArray, flooded: PackedByteArray, rain_mm_h: float, evaporation: float, minutes: int) -> Dictionary:
	var count: int = moisture.size()
	if count == 0 or nutrients.size() != count or detritus.size() != count or biome_ids.size() != count or flooded.size() != count:
		return {}
	var new_moisture: PackedFloat32Array = moisture.duplicate()
	var new_nutrients: PackedFloat32Array = nutrients.duplicate()
	var new_detritus: PackedFloat32Array = detritus.duplicate()
	if minutes <= 0:
		for i in range(count):
			new_moisture[i] = _clean(moisture[i])
			new_nutrients[i] = _clean(nutrients[i])
			new_detritus[i] = _clean(detritus[i])
		return {"moisture": new_moisture, "nutrients": new_nutrients, "detritus": new_detritus, "total_decomposed": 0.0}
	var dt_days: float = float(minutes) / 1440.0
	var rain_add: float = _clean(rain_mm_h) * (float(minutes) / 60.0) * RAIN_GAIN_PER_MM
	var evap_base: float = _clean(evaporation) * dt_days
	var factors: PackedFloat32Array = PackedFloat32Array()
	factors.resize(256)
	for i in range(256):
		factors[i] = 1.0
	factors[0] = 1.15
	factors[1] = 1.20
	factors[2] = 0.65
	factors[3] = 1.00
	factors[4] = 0.80
	factors[5] = 1.10
	factors[6] = 0.60
	factors[255] = 0.0
	var total_decomposed: float = 0.0
	for i in range(count):
		var m: float = _clean(moisture[i])
		var nu: float = _clean(nutrients[i])
		var de: float = _clean(detritus[i])
		var is_flooded: bool = flooded[i] == 1
		var evap_loss: float = evap_base * factors[biome_ids[i]]
		var nm: float = 1.0 if is_flooded else clampf(m + rain_add - evap_loss, 0.0, 1.0)
		var moist_factor: float = 0.25 + 0.75 * nm
		var frac: float = clampf(1.0 - exp(-DECOMP_RATE_PER_DAY * moist_factor * dt_days), 0.0, 1.0)
		var decomposed: float = minf(de, de * frac)
		total_decomposed += decomposed
		new_moisture[i] = nm
		new_nutrients[i] = maxf(0.0, nu + decomposed * NUTRIENT_YIELD)
		new_detritus[i] = maxf(0.0, de - decomposed)
	return {"moisture": new_moisture, "nutrients": new_nutrients, "detritus": new_detritus, "total_decomposed": total_decomposed}
