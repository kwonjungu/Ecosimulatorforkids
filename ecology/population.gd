# file: ecology/population.gd
extends RefCounted
const SeedRng := preload("res://core/seed_rng.gd")
const Biomes := preload("res://world/biomes.gd")
const STARVATION_RATE_PER_DAY := 0.18
const HUNGER_RATE_PER_DAY := 0.12 # daily_rates: 완전히 굶을 때의 하루 사망 세기

static func _clean_nonneg(v: Variant) -> float:
	var f: float = float(v)
	return maxf(0.0, f) if is_finite(f) else 0.0

static func _make_rng(rng_state: Dictionary) -> RefCounted:
	var rng: RefCounted = SeedRng.new()
	if rng_state.has("seed") and rng_state.has("state"):
		rng.import_state(rng_state)
	else:
		rng.setup(0, &"population")
	return rng

static func _sample_binom(n: int, p: float, rng: RefCounted) -> int:
	if n <= 0 or p <= 0.0:
		return 0
	if p >= 1.0:
		return n
	if n <= 64:
		var hits: int = 0
		for i in n:
			if rng.next_float() < p:
				hits += 1
		return hits
	var mean: float = float(n) * p
	var std: float = sqrt(mean * (1.0 - p))
	var u1: float = maxf(1.0e-7, rng.next_float())
	var u2: float = rng.next_float()
	var z: float = sqrt(-2.0 * log(u1)) * cos(TAU * u2)
	return clampi(int(round(mean + std * z)), 0, n)

static func carrying_capacity(species: Dictionary, habitat_suitability: float, food_available: float, moisture: float = 1.0) -> int:
	var base_cap: int = maxi(0, int(species.get("capacity", 0)))
	var suit: float = clampf(habitat_suitability, 0.0, 1.0) if is_finite(habitat_suitability) else 0.0
	var food_avail: float = _clean_nonneg(food_available)
	if base_cap <= 0 or suit <= 0.0 or food_avail <= 0.0:
		return 0
	var food_per_day: float = maxf(0.01, _clean_nonneg(species.get("food_per_day", 1.0)))
	var food_factor: float = clampf(food_avail / maxf(1.0, float(base_cap) * food_per_day), 0.0, 1.0)
	var m: float = clampf(moisture, 0.0, 1.0) if is_finite(moisture) else 1.0
	var moist_factor: float = clampf(0.5 + 0.5 * m, 0.5, 1.0)
	return maxi(0, int(floor(float(base_cap) * suit * food_factor * moist_factor)))

static func advance(species: Dictionary, habitat_suitability: float, food_available: float, count: int, minutes: int, rng_state: Dictionary) -> Dictionary:
	var rng: RefCounted = _make_rng(rng_state)
	var cur: int = maxi(0, count)
	var suit: float = clampf(habitat_suitability, 0.0, 1.0) if is_finite(habitat_suitability) else 0.0
	var food_avail: float = _clean_nonneg(food_available)
	var cap: int = carrying_capacity(species, suit, food_avail, 1.0)
	if cur == 0 or minutes <= 0:
		return {
			"count": cur, "births": 0, "natural_deaths": 0, "starvation_deaths": 0,
			"carrying_capacity": cap, "food_ratio": 0.0, "rng_state": rng.export_state(),
		}
	var dt_days: float = float(minutes) / 1440.0
	var food_per_day: float = maxf(0.01, _clean_nonneg(species.get("food_per_day", 1.0)))
	var food_need: float = float(cur) * food_per_day * dt_days
	var food_ratio: float = clampf(food_avail / maxf(0.0001, food_need), 0.0, 1.0)
	var m_rate: float = clampf(_clean_nonneg(species.get("daily_mortality", 0.01)), 0.0, 0.99)
	var b_rate: float = clampf(_clean_nonneg(species.get("daily_birth_rate", 0.03)), 0.0, 1.0)
	var p_nat: float = clampf(1.0 - exp(-m_rate * dt_days), 0.0, 1.0)
	var nat_deaths: int = _sample_binom(cur, p_nat, rng)
	var after_nat: int = cur - nat_deaths
	var starv_deaths: int = 0
	if food_ratio < 1.0 and after_nat > 0:
		var p_starv: float = clampf(1.0 - exp(-(1.0 - food_ratio) * STARVATION_RATE_PER_DAY * dt_days), 0.0, 1.0)
		starv_deaths = _sample_binom(after_nat, p_starv, rng)
	var survivors: int = after_nat - starv_deaths
	var births: int = 0
	if survivors > 0 and cap > survivors and food_ratio > 0.0 and suit > 0.0:
		var headroom: float = clampf(float(cap - survivors) / float(maxi(1, cap)), 0.0, 1.0)
		var p_birth: float = clampf(1.0 - exp(-b_rate * headroom * food_ratio * suit * dt_days), 0.0, 1.0)
		births = mini(cap - survivors, _sample_binom(survivors, p_birth, rng))
	var next_count: int = survivors + births
	return {
		"count": next_count, "births": births, "natural_deaths": nat_deaths,
		"starvation_deaths": starv_deaths, "carrying_capacity": cap,
		"food_ratio": food_ratio, "rng_state": rng.export_state(),
	}

static func advance_grid(counts: PackedInt32Array, biome_ids: PackedByteArray, moisture: PackedFloat32Array, food_available: PackedFloat32Array, species: Dictionary, minutes: int, rng_state: Dictionary) -> Dictionary:
	var total: int = counts.size()
	if total == 0 or biome_ids.size() != total or moisture.size() != total or food_available.size() != total:
		return {}
	var rng: RefCounted = _make_rng(rng_state)
	var out_c := PackedInt32Array(); out_c.resize(total); out_c.fill(0)
	var out_b := PackedInt32Array(); out_b.resize(total); out_b.fill(0)
	var out_n := PackedInt32Array(); out_n.resize(total); out_n.fill(0)
	var out_s := PackedInt32Array(); out_s.resize(total); out_s.fill(0)
	var tot_b: int = 0; var tot_n: int = 0; var tot_s: int = 0; var tot_c: int = 0
	if minutes <= 0:
		for i in total:
			var c0: int = maxi(0, counts[i])
			out_c[i] = c0; tot_c += c0
		return {
			"counts": out_c, "births": out_b, "natural_deaths": out_n, "starvation_deaths": out_s,
			"total_births": 0, "total_natural_deaths": 0, "total_starvation_deaths": 0,
			"total_count": tot_c, "rng_state": rng.export_state(),
		}
	var dt_days: float = float(minutes) / 1440.0
	var base_cap: int = maxi(0, int(species.get("capacity", 0)))
	var food_per_day: float = maxf(0.01, _clean_nonneg(species.get("food_per_day", 1.0)))
	var m_rate: float = clampf(_clean_nonneg(species.get("daily_mortality", 0.01)), 0.0, 0.99)
	var b_rate: float = clampf(_clean_nonneg(species.get("daily_birth_rate", 0.03)), 0.0, 1.0)
	var habitats: Array = species.get("habitats", [])
	var suits := PackedFloat32Array(); suits.resize(7)
	for bi in 7:
		suits[bi] = Biomes.suitability(Biomes.biome_name_of(bi), habitats, 1.0, 0.1)
	var p_nat: float = clampf(1.0 - exp(-m_rate * dt_days), 0.0, 1.0)
	for i in total:
		var cur: int = maxi(0, counts[i])
		if cur == 0:
			continue
		var bid: int = biome_ids[i]
		var suit: float = suits[bid] if bid < 7 else 0.0
		var food_avail: float = _clean_nonneg(food_available[i])
		var m: float = clampf(moisture[i], 0.0, 1.0) if is_finite(moisture[i]) else 1.0
		var cap: int = 0
		if base_cap > 0 and suit > 0.0 and food_avail > 0.0:
			var ff: float = clampf(food_avail / maxf(1.0, float(base_cap) * food_per_day), 0.0, 1.0)
			cap = maxi(0, int(floor(float(base_cap) * suit * ff * clampf(0.5 + 0.5 * m, 0.5, 1.0))))
		var food_ratio: float = clampf(food_avail / maxf(0.0001, float(cur) * food_per_day * dt_days), 0.0, 1.0)
		var nd: int = _sample_binom(cur, p_nat, rng)
		var after_nat: int = cur - nd
		var sd: int = 0
		if food_ratio < 1.0 and after_nat > 0:
			var ps: float = clampf(1.0 - exp(-(1.0 - food_ratio) * STARVATION_RATE_PER_DAY * dt_days), 0.0, 1.0)
			sd = _sample_binom(after_nat, ps, rng)
		var surv: int = after_nat - sd
		var b: int = 0
		if surv > 0 and cap > surv and food_ratio > 0.0 and suit > 0.0:
			var hr: float = clampf(float(cap - surv) / float(maxi(1, cap)), 0.0, 1.0)
			var pb: float = clampf(1.0 - exp(-b_rate * hr * food_ratio * suit * dt_days), 0.0, 1.0)
			b = mini(cap - surv, _sample_binom(surv, pb, rng))
		var nc: int = surv + b
		out_c[i] = nc; out_b[i] = b; out_n[i] = nd; out_s[i] = sd
		tot_c += nc; tot_b += b; tot_n += nd; tot_s += sd
	return {
		"counts": out_c, "births": out_b, "natural_deaths": out_n, "starvation_deaths": out_s,
		"total_births": tot_b, "total_natural_deaths": tot_n, "total_starvation_deaths": tot_s,
		"total_count": tot_c, "rng_state": rng.export_state(),
	}

# 생태계(C19)가 생활권마다 쓰는 하루 비율. x 자연사, y 굶주림 사망, z 생존자 한 마리당 출생.
static func daily_rates(birth_rate: float, death_rate: float, food_ratio: float, density: float, season: float, dt_days: float) -> Vector3:
	var days: float = maxf(0.0, dt_days)
	var q: float = clampf(food_ratio, 0.0, 1.0)
	var natural: float = 1.0 - exp(-maxf(0.0, death_rate) * days)
	var hunger: float = 1.0 - exp(-HUNGER_RATE_PER_DAY * (1.0 - q) * (1.0 - q) * days)
	var breed: float = maxf(0.0, birth_rate) * maxf(0.0, 1.0 + 0.25 * season) * q * q * maxf(0.0, 1.0 - density)
	return Vector3(natural, hunger, 1.0 - exp(-breed * days))
