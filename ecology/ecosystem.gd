# file: ecology/ecosystem.gd
extends "res://ecology/eco_base.gd"
const Population := preload("res://ecology/population.gd")
const CACHE_GATHER_FRACTION := 0.25
const CACHE_DECAY_DAYS := 23.0

# Rust(BionEco)가 step() 의 반복을 같은 순서, 같은 작업 단위로 대신 돈다. 배열을 그 자리에서 고치고 phase, cursor 도 같아서
# 조각 사이의 저장, 잡기, 캐기가 그대로다. 아래 GDScript 는 정답지이자 DLL 이 없을 때의 길이다.
const NATIVE_SLICE_USEC := 1000 # 한 프레임에 Rust 가 쓰는 시간
const NATIVE_TABLES := ["width", "total", "np", "na", "nr", "seed", "biome_ids", "flooded", "land_cells", "region", "p_suit", "p_growth", "p_mort", "p_water", "p_pollinated", "p_dispersed", "a_cap", "cache_days", "a_food", "a_prey", "a_birth", "a_death", "a_weight", "a_cellcap", "a_regcap", "diet_plants", "diet_prey", "diet_size", "pollinates", "disperses"]
const NATIVE_ARRAYS := ["moisture", "nutrients", "detritus", "bio", "fruit", "cache", "poll", "disp", "r_starv", "r_birth", "r_nat", "sup", "req", "eat", "r_pred", "prey_fill", "prey_best", "cd", "cnt", "tot", "led", "rn", "moved", "recent", "mv_from", "mv_to", "mv_amt", "kills"]
const NATIVE_NUMS := ["phase", "cursor", "mig_sp", "mig_stage", "tick_index", "total_minutes", "p_minutes"]
const NATIVE_READ := ["out", "p_rain", "p_evap"]
const NATIVE_CONSTS := {"cell_cap_p": CELL_CAP_P, "browse_rate": BROWSE_RATE, "refuge_p": REFUGE_P, "refuge_d": REFUGE_D, "prey_half": PREY_HALF, "diet_switch": DIET_SWITCH, "max_take": MAX_TAKE, "move_rate": MOVE_RATE, "density_mix": DENSITY_MIX, "fruit_rate": FRUIT_RATE, "hunger_rate": Population.HUNGER_RATE_PER_DAY, "gather": CACHE_GATHER_FRACTION, "cache_decay": CACHE_DECAY_DAYS, "decomp": Soil.DECOMP_RATE_PER_DAY, "rain_gain": Soil.RAIN_GAIN_PER_MM, "field_capacity": Soil.FIELD_CAPACITY, "drainage": Soil.DRAINAGE_PER_DAY, "nutrient_cap": Soil.NUTRIENT_CAP, "mig_plan": MIG_PLAN, "mig_apply": MIG_APPLY}
var use_rust := true
var _native: Object = null
var _native_ready := false

func initialize(world: Dictionary, plants_data: Array, animals_data: Array, seed_value: int) -> void:
	_native_ready = false # 표를 새로 만들므로 다시 넘긴다
	super(world, plants_data, animals_data, seed_value)

func restore(snapshot: Dictionary) -> bool:
	_native_ready = false
	return super(snapshot)

func _fields(keys: Array) -> Dictionary:
	var d := {}
	for key in keys:
		d[key] = get("_" + key)
	return d

# 한 작업 수를 돌려준다. Rust 가 맡지 않으면 -1.
func _step_native(budget_usec: int) -> int:
	if not use_rust or _phase == PHASE_IDLE or not ClassDB.class_exists(&"BionEco"):
		return -1
	if _native == null:
		_native = ClassDB.instantiate(&"BionEco")
	if not _native_ready:
		_native_ready = _native.set_tables(_fields(NATIVE_TABLES).merged({"consts": NATIVE_CONSTS}))
	var processed := -1
	if _native_ready:
		var d: Dictionary = _fields(NATIVE_ARRAYS + NATIVE_NUMS + NATIVE_READ)
		for key in NATIVE_ARRAYS: # 여기서 놓아야 Rust 가 복사 없이 그 자리에서 고친다
			set("_" + key, PackedFloat32Array() if d[key] is PackedFloat32Array else PackedInt32Array())
		processed = _native.step(d, mini(budget_usec, NATIVE_SLICE_USEC) if budget_usec > 0 else 0)
		for key in NATIVE_ARRAYS + NATIVE_NUMS:
			set("_" + key, d[key])
	if processed < 0:
		push_warning("BionEco 가 틱을 계산하지 못해 섬의 원래 계산으로 돌아간다")
		use_rust = false
	return processed

func begin_tick(minutes: int, rain_mm_h: float = 0.0, evaporation: float = 0.08) -> void:
	if _phase != PHASE_IDLE or _total == 0 or minutes <= 0:
		return
	_p_minutes = minutes
	_p_rain = maxf(0.0, rain_mm_h) if is_finite(rain_mm_h) else 0.0
	_p_evap = maxf(0.0, evaporation) if is_finite(evaporation) else 0.0
	_sup.fill(0.0)
	_req.fill(0.0)
	_eat.fill(0.0)
	_rn.fill(0)
	_recent = PackedInt32Array()
	_kills = PackedInt32Array()
	_phase = PHASE_SOIL
	_cursor = 0

func is_tick_pending() -> bool:
	return _phase != PHASE_IDLE

func step_minutes(minutes: int, rain_mm_h: float = 0.0, evaporation: float = 0.08) -> Dictionary:
	if _phase != PHASE_IDLE:
		step(0)
	begin_tick(minutes, rain_mm_h, evaporation)
	return step(0)

func _season() -> float:
	return sin(TAU * (float(_total_minutes) / 1440.0 - 30.0) / 365.0)

func _do_soil_cell(cid: int, dt_days: float, rain_add: float) -> void:
	var bid: int = _biome_ids[cid]
	# 지하수와 조수가 있어 지형대마다 수분 하한이 있다.
	var floor_m: float = 0.7 if bid == 0 else (0.6 if bid == 1 else 0.3)
	var nm: float = 1.0 if _flooded[cid] != 0 else clampf(Soil.drain(_moisture[cid], dt_days) + rain_add - _p_evap * dt_days, floor_m, 1.0)
	var d0: float = _detritus[cid]
	var dec: float = d0 * clampf(1.0 - exp(-Soil.DECOMP_RATE_PER_DAY * (0.25 + 0.75 * nm) * dt_days), 0.0, 1.0)
	_moisture[cid] = nm
	_detritus[cid] = maxf(0.0, d0 - dec)
	_nutrients[cid] = minf(_nutrients[cid] + dec, Soil.NUTRIENT_CAP)

func _do_plant_cell(cid: int, dt_days: float, grow: float) -> void:
	var bid: int = _biome_ids[cid]
	var moist: float = _moisture[cid]
	var nutr_factor: float = clampf(_nutrients[cid] / 5.0, 0.1, 1.0)
	var r: int = _region[cid]
	var litter := 0.0
	for p in _np:
		var i: int = p * _total + cid
		var old_cd: int = _cd[i]
		if old_cd > 0:
			_cd[i] = maxi(0, old_cd - _p_minutes)
		var b0: float = _bio[i]
		if b0 <= 0.0:
			# 씨앗 확산: 같은 생활권에서 씨앗을 옮기는 동물이 있으면 빈 적합 칸에 새싹이 난다.
			if _disp[p * _nr + r] > 0.0 and _p_suit[p * 8 + bid] >= 0.5:
				_bio[i] = 2.0 * _disp[p * _nr + r] * minf(1.0, dt_days)
			continue
		var env_f: float = _p_suit[p * 8 + bid] * clampf(1.0 - absf(moist - _p_water[p]) * 1.4, 0.05, 1.0) * nutr_factor
		var a_days: float = float(maxi(0, _p_minutes - old_cd)) / 1440.0
		var gain: float = minf(maxf(0.0, CELL_CAP_P - b0), b0 * _p_growth[p] * grow * env_f * maxf(0.0, 1.0 - b0 / CELL_CAP_P) * a_days)
		if _p_dispersed[p] == 1:
			# 씨앗을 옮기는 동물이 적으면 새 개체가 덜 나 생물량과 결실이 준다.
			gain *= 0.6 + 0.4 * _disp[p * _nr + r]
		var loss: float = b0 * clampf((_p_mort[p] + (1.0 - env_f) * 0.06) * dt_days, 0.0, 0.95)
		var b1: float = clampf(b0 + gain - loss, 0.0, CELL_CAP_P)
		var f1: float = _fruit[i]
		if a_days > 0.0:
			var target := 0.0
			if b1 >= CELL_CAP_P * 0.45 and env_f >= 0.25:
				target = b1 * 0.35
				if _p_pollinated[p] == 1:
					target *= 0.3 + 0.7 * _poll[p * _nr + r]
			f1 += (target - f1) * minf(1.0, FRUIT_RATE * a_days)
		_bio[i] = b1
		_fruit[i] = clampf(f1, 0.0, b1 * 0.5)
		litter += loss
		_sup[p * _nr + r] += maxf(0.0, b1 - REFUGE_P) + _fruit[i]
	_detritus[cid] += litter
	_sup[_np * _nr + r] += maxf(0.0, _detritus[cid] - REFUGE_D)
	for s in _na:
		var n: int = _cnt[s * _total + cid]
		if n > 0:
			_rn[s * _nr + r] += n

# 포식은 섬 전체에서 계산한다. 잡힌 수는 피식자 전체에 같은 비율로 돌아간다.
func _do_predation(dt_days: float) -> void:
	var want := PackedFloat32Array()
	want.resize(_na)
	for s in _na:
		for j in _diet_prey[s]:
			var fill: float = minf(1.0, float(_tot[j]) / maxf(1.0, PREY_HALF * _a_cap[j]))
			# 드물어진 먹이는 포식자가 덜 찾는다(제곱). 곧은 비례면 한 마리당 위험이 안 줄어 드문 종이 사라진다.
			want[j] += float(_tot[s]) * _a_prey[s] * dt_days * fill * fill / float(_diet_size[s])
	var got := PackedFloat32Array()
	got.resize(_na)
	for j in _na:
		var kill: float = minf(want[j], MAX_TAKE * dt_days * float(_tot[j]))
		_r_pred[j] = clampf(kill / float(_tot[j]), 0.0, 1.0) if _tot[j] > 0 else 0.0
		got[j] = kill / want[j] if want[j] > 0.0 else 1.0
	for s in _na:
		var total := 0.0
		var best := 0.0
		for j in _diet_prey[s]:
			var share: float = minf(1.0, float(_tot[j]) / maxf(1.0, PREY_HALF * _a_cap[j])) * got[j]
			total += share / float(_diet_size[s])
			best = maxf(best, share)
		_prey_fill[s] = total
		_prey_best[s] = best

func _cache_request(s: int, r: int, n: int, dt_days: float) -> float:
	var daily: float = float(n) * _a_food[s]
	var space: float = maxf(0.0, daily * _cache_days[s] - _cache[s * _nr + r])
	return minf(space, daily * dt_days * CACHE_GATHER_FRACTION)

func _do_region(r: int, dt_days: float, season: float) -> void:
	# 1) 이 생활권의 식물, 유기물 수요
	for s in _na:
		var n: int = _rn[s * _nr + r]
		_cache[s * _nr + r] *= exp(-dt_days / CACHE_DECAY_DAYS)
		var items: PackedInt32Array = _diet_plants[s]
		if n <= 0 or items.is_empty():
			continue
		var have := 0.0
		for k in items:
			have += _sup[k * _nr + r]
		if have <= 0.0:
			continue
		var need: float = float(n) * _a_food[s] * dt_days * float(items.size()) / float(_diet_size[s])
		if _cache_days[s] > 0.0 and _diet_prey[s].is_empty():
			need += _cache_request(s, r, n, dt_days)
		for k in items:
			_req[k * _nr + r] += need * _sup[k * _nr + r] / have
	for k in _np + 1:
		var i: int = k * _nr + r
		if _sup[i] > 0.0 and _req[i] > 0.0:
			_eat[i] = minf(_req[i], BROWSE_RATE * _sup[i] * dt_days) / _sup[i]
	# 2) 종별 먹이 충족률과 출생, 굶주림 비율
	for p in _np:
		_poll[p * _nr + r] = 0.0
		_disp[p * _nr + r] = 0.0
	for s in _na:
		var n: int = _rn[s * _nr + r]
		if n <= 0:
			continue
		var items: PackedInt32Array = _diet_plants[s]
		var have := 0.0
		var got := 0.0
		for k in items:
			var i: int = k * _nr + r
			have += _sup[i]
			if _sup[i] > 0.0:
				got += _sup[i] * minf(1.0, BROWSE_RATE * _sup[i] * dt_days / maxf(0.000001, _req[i]))
		var q: float = _prey_fill[s]
		var best: float = _prey_best[s]
		var plant_fill: float = got / have if have > 0.0 else 0.0
		if _cache_days[s] > 0.0 and _diet_prey[s].is_empty():
			var meal: float = float(n) * _a_food[s] * dt_days
			var gathered: float = (meal + _cache_request(s, r, n, dt_days)) * plant_fill
			var available: float = gathered + _cache[s * _nr + r]
			_cache[s * _nr + r] = maxf(0.0, available - meal)
			plant_fill = minf(1.0, available / meal) if meal > 0.0 else 1.0
		q += plant_fill * float(items.size()) / float(_diet_size[s])
		best = maxf(best, plant_fill)
		# 여러 먹이를 먹는 종은 한 먹이가 줄면 남은 먹이 쪽으로 일부 옮겨 간다.
		q = clampf(q + DIET_SWITCH * maxf(0.0, best - q), 0.0, 1.0)
		var cap: float = _a_regcap[s * _nr + r]
		# 생활권 수용력이 작은 희귀종은 섬 전체 밀도를 섞어 본다.
		var island: float = float(_tot[s] + _out[s]) / maxf(1.0, _a_cap[s])
		var density: float = (float(n) + DENSITY_MIX * island) / (cap + DENSITY_MIX)
		var rates: Vector3 = Population.daily_rates(_a_birth[s], _a_death[s], q, density, season, dt_days)
		_r_nat[s] = rates.x
		_r_starv[s * _nr + r] = rates.y
		_r_birth[s * _nr + r] = rates.z
		var visit: float = minf(1.0, float(n) * q / maxf(1.0, 0.25 * cap))
		for p in _pollinates[s]:
			_poll[p * _nr + r] = minf(1.0, _poll[p * _nr + r] + visit)
		for p in _disperses[s]:
			_disp[p * _nr + r] = minf(1.0, _disp[p * _nr + r] + visit)

func _do_pop_cell(cid: int) -> void:
	var r: int = _region[cid]
	for p in _np:
		var frac: float = _eat[p * _nr + r]
		if frac > 0.0:
			var i: int = p * _total + cid
			var b: float = _bio[i]
			_fruit[i] *= 1.0 - frac
			if b > REFUGE_P:
				b -= (b - REFUGE_P) * frac
				_bio[i] = b
				_fruit[i] = minf(_fruit[i], b * 0.5)
	var d: float = _detritus[cid]
	if d > REFUGE_D:
		d -= (d - REFUGE_D) * _eat[_np * _nr + r]
	for s in _na:
		var i: int = s * _total + cid
		var n: int = _cnt[i]
		if n <= 0:
			continue
		var j: int = s * _nr + r
		var pred: int = mini(n, int(float(n) * _r_pred[s] + _u(cid, s * 8 + 1)))
		var nat: int = mini(n - pred, int(float(n - pred) * _r_nat[s] + _u(cid, s * 8 + 2)))
		var starv: int = mini(n - pred - nat, int(float(n - pred - nat) * _r_starv[j] + _u(cid, s * 8 + 3)))
		var alive: int = n - pred - nat - starv
		var born: int = int(float(alive) * _r_birth[j] + _u(cid, s * 8 + 4))
		_cnt[i] = alive + born
		_tot[s] += alive + born - n
		var l: int = s * 7
		_led[l + L_BIRTH] += born
		_led[l + L_NAT] += nat
		_led[l + L_STARV] += starv
		_led[l + L_PRED] += pred
		d += 0.5 * float(nat + starv)
		if pred > 0:
			if _recent.size() < RECENT_MAX:
				_recent.append(cid)
			_kills.append(s)
			_kills.append(cid)
			_kills.append(_killer(s, cid, r))
	_detritus[cid] = d

# 그 칸에서 이 종을 잡은 종: 칸에 있는 천적 가운데 사냥 몫이 가장 큰 것, 칸에 없으면 생활권에서. 난수를 쓰지 않는다
func _killer(victim: int, cid: int, r: int) -> int:
	var best := -1
	var most := 0.0
	for s in _na:
		if _cnt[s * _total + cid] > 0 and _diet_prey[s].has(victim):
			var w: float = float(_cnt[s * _total + cid]) * _a_prey[s]
			if w > most:
				best = s
				most = w
	if best < 0:
		for s in _na:
			if _rn[s * _nr + r] > 0 and _diet_prey[s].has(victim):
				var w: float = float(_rn[s * _nr + r]) * _a_prey[s]
				if w > most:
					best = s
					most = w
	return best

# 끝난 틱의 사냥 [잡힌 종 id, 칸, 잡은 종 id 또는 ""]. 한 번만 넘긴다
func take_kills() -> Array:
	var out: Array = []
	for i in range(0, _kills_done.size(), 3):
		var killer: int = _kills_done[i + 2]
		out.append([_animal_ids[_kills_done[i]], _kills_done[i + 1], _animal_ids[killer] if killer >= 0 else ""])
	_kills_done = PackedInt32Array()
	return out

# 이동 단계의 작업 하나. 끝나면 true.
func _do_migration(dt_days: float) -> bool:
	if _mig_sp >= _na:
		return true
	var s: int = _mig_sp
	if _mig_stage == 0:
		if _cursor == 0:
			_moved[s] = 0
		var end: int = mini(_land_cells.size(), _cursor + MIG_PLAN)
		var plan: Dictionary = Migration.plan_cells(_cnt, _a_weight, _a_cellcap, s * _total, _total, _land_cells, _cursor, end, _width,
			minf(0.5, MOVE_RATE * dt_days), ((_seed & 0xffffff) * 31 + _tick_index * 1009 + s) & 0x7fffffff)
		_mv_from.append_array(plan["from"])
		_mv_to.append_array(plan["to"])
		_mv_amt.append_array(plan["amount"])
		_cursor = end
		if _cursor >= _land_cells.size():
			_mig_stage = 1
			_cursor = 0
	else:
		var base: int = s * _total
		var end: int = mini(_mv_from.size(), _cursor + MIG_APPLY)
		for e in range(_cursor, end):
			var f: int = base + _mv_from[e]
			var take: int = mini(_mv_amt[e], _cnt[f])
			_cnt[f] -= take
			_cnt[base + _mv_to[e]] += take
			_moved[s] += take
		_cursor = end
		if _cursor >= _mv_from.size():
			_mv_from = PackedInt32Array()
			_mv_to = PackedInt32Array()
			_mv_amt = PackedInt32Array()
			_mig_stage = 0
			_mig_sp += 1
			_cursor = 0
	return _mig_sp >= _na

func step(budget_usec: int = 0) -> Dictionary:
	var t0: int = Time.get_ticks_usec()
	var processed: int = _step_native(budget_usec)
	if processed >= 0:
		return _step_result(processed)
	processed = 0
	var ln: int = _land_cells.size()
	var dt_days: float = float(_p_minutes) / 1440.0
	var season: float = _season()
	var rain_add: float = _p_rain * (float(_p_minutes) / 60.0) * Soil.RAIN_GAIN_PER_MM
	var grow: float = 1.0 + 0.3 * season
	while _phase != PHASE_IDLE:
		if _phase == PHASE_SOIL:
			if _cursor >= ln:
				_phase = PHASE_PLANTS
				_cursor = 0
				continue
			_do_soil_cell(_land_cells[_cursor], dt_days, rain_add)
			_cursor += 1
		elif _phase == PHASE_PLANTS:
			if _cursor >= ln:
				_phase = PHASE_FEED
				_cursor = 0
				continue
			_do_plant_cell(_land_cells[_cursor], dt_days, grow)
			_cursor += 1
		elif _phase == PHASE_FEED:
			if _cursor > _nr:
				_phase = PHASE_POPULATION
				_cursor = 0
				continue
			if _cursor == 0:
				_do_predation(dt_days)
			else:
				_do_region(_cursor - 1, dt_days, season)
			_cursor += 1
		elif _phase == PHASE_POPULATION:
			if _cursor >= ln:
				_phase = PHASE_MIGRATION
				_cursor = 0
				_mig_sp = 0
				_mig_stage = 0
				continue
			_do_pop_cell(_land_cells[_cursor])
			_cursor += 1
		elif _do_migration(dt_days):
			_phase = PHASE_IDLE
			_cursor = 0
			_mig_sp = 0
			_tick_index += 1
			_total_minutes += _p_minutes
			_p_minutes = 0
		processed += 1
		if budget_usec > 0 and Time.get_ticks_usec() - t0 >= budget_usec:
			break
	return _step_result(processed)

func _step_result(processed: int) -> Dictionary:
	if _phase == PHASE_IDLE and not _kills.is_empty():
		_kills_done = _kills
		_kills = PackedInt32Array()
	return {"done": _phase == PHASE_IDLE, "phase": _phase, "cursor": _cursor, "processed": processed, "total_minutes": _total_minutes, "tick_index": _tick_index}

func _index_of(cell_id: int, species_id: String) -> int:
	if cell_id < 0 or cell_id >= _total or not _animal_index.has(species_id):
		return -1
	return _animal_index[species_id]

# 칸에서 amount까지 빼고 실제 뺀 수를 돌려준다.
func _take(cell_id: int, species_id: String, amount: int) -> int:
	var s: int = _index_of(cell_id, species_id)
	if s < 0 or amount <= 0:
		return 0
	var i: int = s * _total + cell_id
	var take: int = mini(amount, _cnt[i])
	_cnt[i] -= take
	_tot[s] -= take
	return take

func _put(s: int, cell_id: int, amount: int) -> void:
	_cnt[s * _total + cell_id] += amount
	_tot[s] += amount

func can_live(cell_id: int, species_id: String) -> bool:
	var s: int = _index_of(cell_id, species_id)
	return s >= 0 and _a_weight[s * _total + cell_id] > 0.0

func consume(cell_id: int, species_id: String, amount: int) -> int:
	var take: int = _take(cell_id, species_id, amount)
	if take > 0:
		_led[int(_animal_index[species_id]) * 7 + L_PLAYER] += take
	return take

func transfer(from_id: int, to_id: int, species_id: String, amount: int) -> int:
	if from_id == to_id or not can_live(to_id, species_id):
		return 0
	var moved: int = _take(from_id, species_id, amount)
	if moved > 0:
		_put(_animal_index[species_id], to_id, moved)
	return moved

func add_animals(cell_id: int, species_id: String, amount: int, reason: String = "release") -> int:
	if amount <= 0 or not can_live(cell_id, species_id):
		return 0
	var s: int = _animal_index[species_id]
	_put(s, cell_id, amount)
	_led[s * 7 + L_REL] += amount
	return amount

# 활성 개체로 빌려 주고 돌려받는다. 플레이어 장부에는 적지 않는다.
func checkout(cell_id: int, species_id: String, amount: int) -> int:
	var take: int = _take(cell_id, species_id, amount)
	if take > 0:
		_out[_animal_index[species_id]] += take
	return take

func checkin(cell_id: int, species_id: String, amount: int) -> int:
	if amount <= 0 or not can_live(cell_id, species_id):
		return 0
	var s: int = _animal_index[species_id]
	var back: int = mini(amount, _out[s])
	if back > 0:
		_out[s] -= back
		_put(s, cell_id, back)
	return back

# 빌려 간 개체가 플레이어에게 잡혔다.
func commit_checkout(species_id: String, amount: int) -> int:
	if amount <= 0 or not _animal_index.has(species_id):
		return 0
	var s: int = _animal_index[species_id]
	var take: int = mini(amount, _out[s])
	_out[s] -= take
	_led[s * 7 + L_PLAYER] += take
	return take

func get_checked_out(species_id: String) -> int:
	return _out[_animal_index[species_id]] if _animal_index.has(species_id) else 0

func get_cell_count(cell_id: int, species_id: String) -> int:
	var s: int = _index_of(cell_id, species_id)
	return _cnt[s * _total + cell_id] if s >= 0 else 0

func get_total_count(species_id: String) -> int:
	return _tot[_animal_index[species_id]] if _animal_index.has(species_id) else 0

func get_all_totals() -> Dictionary:
	var out := {}
	for s in _na:
		out[_animal_ids[s]] = _tot[s]
	return out

func get_ledger() -> Dictionary:
	var out := {}
	for s in _na:
		var row := {}
		for k in 7:
			row[LEDGER_KEYS[k]] = _led[s * 7 + k]
		out[_animal_ids[s]] = row
	return out

func get_land_cells() -> PackedInt32Array:
	return _land_cells.duplicate()

func get_width() -> int:
	return _width

func get_plant_biomass(plant_id: String) -> PackedFloat32Array:
	if not _plant_index.has(plant_id):
		return PackedFloat32Array()
	var p: int = _plant_index[plant_id]
	return _bio.slice(p * _total, (p + 1) * _total)

func get_moisture() -> PackedFloat32Array:
	return _moisture.duplicate()

# 화면 표현용 조회
func get_recent_predation_cells() -> PackedInt32Array:
	return _recent.duplicate()

func get_migration_flow(species_id: String) -> int:
	return _moved[_animal_index[species_id]] if _animal_index.has(species_id) else 0

func get_pollination(plant_id: String, cell_id: int) -> float:
	if not _plant_index.has(plant_id) or cell_id < 0 or cell_id >= _total:
		return 0.0
	return _poll[int(_plant_index[plant_id]) * _nr + _region[cell_id]]

func change_plant(cell_id: int, plant_id: String, delta: float) -> float:
	if cell_id < 0 or cell_id >= _total or not _plant_index.has(plant_id) or not is_finite(delta) or _biome_ids[cell_id] == 255:
		return 0.0
	var p: int = _plant_index[plant_id]
	var idx: int = p * _total + cell_id
	var old: float = _bio[idx]
	var new_val: float = clampf(old + delta, 0.0, CELL_CAP_P)
	_bio[idx] = new_val
	if _fruit[idx] > new_val * 0.5:
		_fruit[idx] = new_val * 0.5
	return new_val - old
