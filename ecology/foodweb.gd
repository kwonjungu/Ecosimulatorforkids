# file: ecology/foodweb.gd
extends RefCounted

const ENERGY_EFFICIENCY := 0.8
const POLLINATION_RATE := 0.015
const SEED_DISPERSAL_RATE := 0.02

static func _finite_number(v: Variant, fallback: float) -> float:
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		var f: float = float(v)
		if is_finite(f):
			return f
	return fallback

static func _count_value(v: Variant) -> int:
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		var f: float = float(v)
		if is_finite(f):
			return maxi(0, int(f))
	return 0

static func resolve(animals: Dictionary, plants: Dictionary, detritus: float, food_table: Dictionary, minutes: int) -> Dictionary:
	var norm_animals: Dictionary = {}
	for k in animals.keys():
		var key: String = String(k)
		norm_animals[key] = _count_value(animals[k])
	var norm_plants: Dictionary = {}
	for k in plants.keys():
		var key: String = String(k)
		var f: float = _finite_number(plants[k], 0.0)
		norm_plants[key] = f if f > 0.0 else 0.0
	var norm_detritus: float = detritus
	if not is_finite(norm_detritus) or norm_detritus < 0.0:
		norm_detritus = 0.0
	var empty_result: Dictionary = {
		"animals": norm_animals.duplicate(),
		"plants": norm_plants.duplicate(),
		"detritus": norm_detritus,
		"consumed": {},
		"predation_deaths": {},
		"plant_consumed": {},
		"detritus_consumed": 0.0,
		"energy_gained": {},
		"pollination_events": [],
		"dispersal_events": [],
	}
	if minutes <= 0:
		return empty_result
	var dt_days: float = float(minutes) / 1440.0
	var consumer_ids: Array = []
	for k in food_table.keys():
		var cid: String = String(k)
		if norm_animals.has(cid) and int(norm_animals[cid]) > 0:
			consumer_ids.append(cid)
	consumer_ids.sort()
	var demand: Dictionary = {}
	var energy_factors: Dictionary = {}
	var pollinates_map: Dictionary = {}
	var disperses_map: Dictionary = {}
	var float_resources: Array = []
	var prey_resources: Array = []
	var seen_float: Dictionary = {}
	var seen_prey: Dictionary = {}
	for cid in consumer_ids:
		var spec: Dictionary = food_table[cid]
		var fpd: float = _finite_number(spec.get("food_per_day", 1.0), 0.0)
		if fpd < 0.0:
			fpd = 0.0
		var ef: float = _finite_number(spec.get("energy_factor", ENERGY_EFFICIENCY), 0.0)
		if ef < 0.0:
			ef = 0.0
		energy_factors[cid] = ef
		var poll_list: Array = spec.get("pollinates", []) if spec.has("pollinates") else []
		var disp_list: Array = spec.get("disperses", []) if spec.has("disperses") else []
		if not (poll_list is Array):
			poll_list = []
		if not (disp_list is Array):
			disp_list = []
		pollinates_map[cid] = poll_list
		disperses_map[cid] = disp_list
		var total_need: float = float(int(norm_animals[cid])) * fpd * dt_days
		if total_need <= 0.0:
			continue
		var diet_raw: Array = spec.get("diet", []) if spec.has("diet") else []
		if not (diet_raw is Array):
			diet_raw = []
		var diet_set: Dictionary = {}
		for r in diet_raw:
			var rs: String = String(r)
			if rs != cid and not diet_set.has(rs):
				diet_set[rs] = true
		var diet_ids: Array = diet_set.keys()
		diet_ids.sort()
		var avail_items: Array = []
		for r in diet_ids:
			if r == "DETRITUS":
				if norm_detritus > 0.0:
					avail_items.append(r)
			elif norm_animals.has(r):
				if int(norm_animals[r]) > 0:
					avail_items.append(r)
			elif norm_plants.has(r):
				if float(norm_plants[r]) > 0.0:
					avail_items.append(r)
		if avail_items.is_empty():
			continue
		var per: float = total_need / float(avail_items.size())
		var sub: Dictionary = {}
		for r in avail_items:
			sub[r] = per
			if r == "DETRITUS" or norm_plants.has(r):
				if not seen_float.has(r):
					seen_float[r] = true
					float_resources.append(r)
			else:
				if not seen_prey.has(r):
					seen_prey[r] = true
					prey_resources.append(r)
		demand[cid] = sub
	float_resources.sort()
	prey_resources.sort()
	var new_animals: Dictionary = norm_animals.duplicate()
	var new_plants: Dictionary = norm_plants.duplicate()
	var new_detritus: float = norm_detritus
	var pending: Dictionary = {}
	var plant_consumed: Dictionary = {}
	var detritus_consumed: float = 0.0
	for r in float_resources:
		var avail: float = norm_detritus if r == "DETRITUS" else float(norm_plants[r])
		var total_d: float = 0.0
		for cid in consumer_ids:
			if demand.has(cid) and (demand[cid] as Dictionary).has(r):
				total_d += float((demand[cid] as Dictionary)[r])
		if total_d <= 0.0:
			continue
		var scale: float = 1.0 if total_d <= avail else avail / total_d
		var sum_taken: float = 0.0
		for cid in consumer_ids:
			if not demand.has(cid) or not (demand[cid] as Dictionary).has(r):
				continue
			var taken: float = float((demand[cid] as Dictionary)[r]) * scale
			if sum_taken + taken > avail:
				taken = avail - sum_taken
			if taken > 0.0:
				sum_taken += taken
				if not pending.has(cid):
					pending[cid] = {}
				pending[cid][r] = taken
				if r == "DETRITUS":
					detritus_consumed += taken
				else:
					plant_consumed[r] = float(plant_consumed.get(r, 0.0)) + taken
		if r == "DETRITUS":
			new_detritus = avail - sum_taken
		else:
			new_plants[r] = avail - sum_taken
	var predation_deaths: Dictionary = {}
	for p in prey_resources:
		var avail_int: int = int(norm_animals[p])
		var total_d: float = 0.0
		var demanding: Array = []
		for cid in consumer_ids:
			if demand.has(cid) and (demand[cid] as Dictionary).has(p):
				demanding.append(cid)
				total_d += float((demand[cid] as Dictionary)[p])
		if total_d <= 0.0 or avail_int <= 0:
			continue
		var total_kill: int = mini(avail_int, int(floor(total_d + 1.0e-9)))
		if total_kill <= 0:
			continue
		var bases: Array = []
		var rems: Array = []
		var sum_base: int = 0
		for cid in demanding:
			var q: float = float((demand[cid] as Dictionary)[p]) * (float(total_kill) / total_d)
			var base: int = int(floor(q))
			bases.append(base)
			rems.append(q - float(base))
			sum_base += base
		var order: Array = []
		for i in range(demanding.size()):
			order.append(i)
		for i in range(order.size()):
			for j in range(i + 1, order.size()):
				var a: int = int(order[i])
				var b: int = int(order[j])
				var swap: bool = false
				if float(rems[b]) > float(rems[a]):
					swap = true
				elif float(rems[b]) == float(rems[a]) and String(demanding[b]) < String(demanding[a]):
					swap = true
				if swap:
					order[i] = b
					order[j] = a
		var alloc: Array = bases.duplicate()
		var remaining: int = total_kill - sum_base
		var idx: int = 0
		while remaining > 0 and idx < order.size():
			alloc[int(order[idx])] = int(alloc[int(order[idx])]) + 1
			remaining -= 1
			idx += 1
		for i in range(demanding.size()):
			var k: int = int(alloc[i])
			if k > 0:
				var cid: String = String(demanding[i])
				if not pending.has(cid):
					pending[cid] = {}
				pending[cid][p] = float(k)
				predation_deaths[p] = int(predation_deaths.get(p, 0)) + k
		new_animals[p] = avail_int - total_kill
	var consumed: Dictionary = {}
	var energy_gained: Dictionary = {}
	var pollination_events: Array = []
	var dispersal_events: Array = []
	for cid in consumer_ids:
		if not pending.has(cid):
			continue
		var res_ids: Array = (pending[cid] as Dictionary).keys()
		res_ids.sort()
		var sub_consumed: Dictionary = {}
		for r in res_ids:
			var taken: float = float((pending[cid] as Dictionary)[r])
			if taken > 0.0:
				sub_consumed[r] = taken
		if not sub_consumed.is_empty():
			consumed[cid] = sub_consumed
		var ef: float = float(energy_factors.get(cid, 0.0))
		var poll_list: Array = pollinates_map.get(cid, [])
		var disp_list: Array = disperses_map.get(cid, [])
		for r in res_ids:
			var taken: float = float((pending[cid] as Dictionary)[r])
			if ef > 0.0 and taken * ef > 0.0:
				energy_gained[cid] = float(energy_gained.get(cid, 0.0)) + taken * ef
			if poll_list.has(r):
				pollination_events.append({"species_id": cid, "plant_id": r, "intensity": clampf(taken * POLLINATION_RATE, 0.0, 1.0)})
			if disp_list.has(r):
				dispersal_events.append({"species_id": cid, "plant_id": r, "amount": taken * SEED_DISPERSAL_RATE})
	return {
		"animals": new_animals,
		"plants": new_plants,
		"detritus": new_detritus,
		"consumed": consumed,
		"predation_deaths": predation_deaths,
		"plant_consumed": plant_consumed,
		"detritus_consumed": detritus_consumed,
		"energy_gained": energy_gained,
		"pollination_events": pollination_events,
		"dispersal_events": dispersal_events,
	}
