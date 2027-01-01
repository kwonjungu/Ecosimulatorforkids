# file: ecology/eco_base.gd
extends RefCounted
const Biomes := preload("res://world/biomes.gd")
const Soil := preload("res://ecology/soil.gd")
const Migration := preload("res://ecology/migration.gd")
const PHASE_SOIL := 0
const PHASE_PLANTS := 1
const PHASE_FEED := 2
const PHASE_POPULATION := 3
const PHASE_MIGRATION := 4
const PHASE_IDLE := 5
const CELL_CAP_P := 100.0
const REGION_CELLS := 32 # 먹이 생활권 한 변(칸)
const BROWSE_RATE := 0.004 # 서 있는 먹이 가운데 하루에 뜯을 수 있는 몫
const REFUGE_P := 10.0 # 칸마다 남는 식물량(뜯어 먹지 못함)
const REFUGE_D := 1.0
const PREY_HALF := 0.4 # 피식자가 수용력의 이 비율 이상이면 포식자가 배부르다
const DIET_SWITCH := 0.8 # 먹이 하나가 사라지면 남은 먹이로 옮겨 가는 정도
const MAX_TAKE := 0.05 # 하루에 잡아먹힐 수 있는 피식자 비율 상한
const MOVE_RATE := 0.2
const DENSITY_MIX := 4.0
const FRUIT_RATE := 0.2
const MIG_PLAN := 32 # 이동 계획 작업 하나의 칸 수
const MIG_APPLY := 64
const RECENT_MAX := 64
const L_INIT := 0
const L_BIRTH := 1
const L_NAT := 2
const L_STARV := 3
const L_PRED := 4
const L_PLAYER := 5
const L_REL := 6
const LEDGER_KEYS: Array[String] = ["initial", "births", "natural_deaths", "starvation_deaths", "predation_deaths", "consumed_by_player", "released"]
var _width := 0
var _height := 0
var _total := 0
var _seed := 0
var _tick_index := 0
var _total_minutes := 0
var _phase := PHASE_IDLE
var _cursor := 0
var _mig_sp := 0
var _mig_stage := 0
var _p_minutes := 0
var _p_rain := 0.0
var _p_evap := 0.08
var _np := 0
var _na := 0
var _rw := 1
var _nr := 1
var _biome_ids := PackedByteArray()
var _flooded := PackedByteArray()
var _land_cells := PackedInt32Array()
var _region := PackedInt32Array()
var _moisture := PackedFloat32Array()
var _nutrients := PackedFloat32Array()
var _detritus := PackedFloat32Array()
var _plant_ids: Array[String] = []
var _animal_ids: Array[String] = []
var _plants_by_id := {}
var _animals_by_id := {}
var _plant_index := {}
var _animal_index := {}
# 칸 자료는 종 번호 * 칸 수 + 칸 번호인 평평한 배열 하나씩이다. 원소를 바로 고치므로 복사가 없다.
var _bio := PackedFloat32Array()
var _fruit := PackedFloat32Array()
var _cd := PackedInt32Array()
var _cnt := PackedInt32Array()
var _tot := PackedInt32Array() # 종별 칸 합계
var _out := PackedInt32Array() # 활성 개체로 빌려 간 수
var _led := PackedInt32Array() # 종 * 7
var _moved := PackedInt32Array()
# 초기화와 복원 때 한 번 계산하는 종 특성
var _p_suit := PackedFloat32Array() # 식물 * 8
var _p_growth := PackedFloat32Array()
var _p_mort := PackedFloat32Array()
var _p_water := PackedFloat32Array()
var _p_pollinated := PackedByteArray()
var _p_dispersed := PackedByteArray()
var _a_cap := PackedFloat32Array()
var _cache_days := PackedFloat32Array()
var _cache := PackedFloat32Array()
var _a_food := PackedFloat32Array() # 식물, 유기물 단위
var _a_prey := PackedFloat32Array() # 잡는 마리 수
var _a_birth := PackedFloat32Array()
var _a_death := PackedFloat32Array()
var _a_weight := PackedFloat32Array() # 동물 * 칸: 이동 선호, 0은 들어갈 수 없음
var _a_cellcap := PackedFloat32Array() # 동물 * 칸: 섬 수용력 * 적합도 / 적합도 합
var _a_regcap := PackedFloat32Array() # 동물 * 생활권
var _diet_plants: Array = [] # 식물 번호, 유기물은 _np
var _diet_prey: Array = []
var _diet_size := PackedInt32Array()
var _pollinates: Array = []
var _disperses: Array = []
# 하루 틱의 중간 값(저장 대상)
var _sup := PackedFloat32Array() # (식물+1) * 생활권: 뜯을 수 있는 양
var _req := PackedFloat32Array()
var _eat := PackedFloat32Array() # 뜯어 먹히는 비율
var _rn := PackedInt32Array() # 동물 * 생활권 개체 수
var _poll := PackedFloat32Array() # 식물 * 생활권
var _disp := PackedFloat32Array()
var _r_starv := PackedFloat32Array() # 동물 * 생활권
var _r_birth := PackedFloat32Array()
var _r_nat := PackedFloat32Array()
var _r_pred := PackedFloat32Array()
var _prey_fill := PackedFloat32Array()
var _prey_best := PackedFloat32Array() # 가장 잘 채워지는 피식자 하나의 충족률
var _mv_from := PackedInt32Array()
var _mv_to := PackedInt32Array()
var _mv_amt := PackedInt32Array()
var _recent := PackedInt32Array()
# 이번 틱에 난 사냥(잡힌 종, 칸, 잡은 종 -1=모름)을 세 수씩. 틱이 끝나면 _kills_done 으로 옮기고 take_kills 가 한 번만 넘긴다
var _kills := PackedInt32Array()
var _kills_done := PackedInt32Array()

func _u(cell: int, key: int) -> float:
	var x: int = ((_seed & 0xffffff) * 39916801 + _tick_index * 1598334677 + cell * 1821285621 + key * 889305853) & 0xffffffff
	x = ((x ^ (x >> 16)) * 73244475) & 0xffffffff
	x = ((x ^ (x >> 16)) * 73244475) & 0xffffffff
	return float((x ^ (x >> 16)) & 0xffffff) / 16777216.0

func _can_live(sp: Dictionary, bid: int) -> bool:
	if bid > 6:
		return false # 바다는 생태 계산에 없으므로 어떤 종도 들이지 않는다
	if Migration.can_enter(str(sp.get("locomotion", "land")), bid):
		return true
	return (sp.get("habitats", []) as Array).has(Biomes.biome_name_of(bid))

func _suits(habitats: Array) -> PackedFloat32Array:
	var arr := PackedFloat32Array()
	arr.resize(8)
	for bi in 7:
		arr[bi] = Biomes.suitability(Biomes.biome_name_of(bi), habitats, 0.5, 0.1)
	return arr

func _setup_species() -> void:
	_np = _plant_ids.size()
	_na = _animal_ids.size()
	_plant_index = {}
	_animal_index = {}
	for p in _np:
		_plant_index[_plant_ids[p]] = p
	for s in _na:
		_animal_index[_animal_ids[s]] = s
	_p_suit = PackedFloat32Array()
	_p_growth.resize(_np)
	_p_mort.resize(_np)
	_p_water.resize(_np)
	_p_pollinated.resize(_np)
	_p_pollinated.fill(0)
	_p_dispersed.resize(_np)
	_p_dispersed.fill(0)
	for p in _np:
		var pd: Dictionary = _plants_by_id[_plant_ids[p]]
		_p_suit.append_array(_suits(pd.get("habitats", [])))
		_p_growth[p] = float(pd.get("daily_growth_rate", 0.05))
		_p_mort[p] = float(pd.get("daily_mortality", 0.01))
		_p_water[p] = float(pd.get("water_need", 0.5))
	_a_cap.resize(_na)
	_a_food.resize(_na)
	_cache_days.resize(_na)
	_a_prey.resize(_na)
	_a_birth.resize(_na)
	_a_death.resize(_na)
	_a_weight.resize(_na * _total)
	_a_weight.fill(0.0)
	_a_cellcap.resize(_na * _total)
	_a_cellcap.fill(0.0)
	_a_regcap.resize(_na * _nr)
	_a_regcap.fill(0.0)
	_diet_plants = []
	_diet_prey = []
	_diet_size.resize(_na)
	_pollinates = []
	_disperses = []
	for s in _na:
		var ad: Dictionary = _animals_by_id[_animal_ids[s]]
		_a_cap[s] = maxf(0.0, float(ad.get("capacity", 0)))
		_a_food[s] = maxf(0.0, float(ad.get("food_per_day", 1.0)))
		_cache_days[s] = maxf(0.0, float(ad.get("cache_days", 0.0)))
		_a_prey[s] = maxf(0.0, float(ad.get("prey_per_day", _a_food[s])))
		_a_birth[s] = maxf(0.0, float(ad.get("daily_birth_rate", 0.0)))
		_a_death[s] = maxf(0.0, float(ad.get("daily_mortality", 0.0)))
		var plants_i := PackedInt32Array()
		var prey_i := PackedInt32Array()
		for r in ad.get("diet", []):
			var rs: String = str(r)
			if rs == "DETRITUS":
				plants_i.append(_np)
			elif _plant_index.has(rs):
				plants_i.append(_plant_index[rs])
			elif _animal_index.has(rs) and _animal_index[rs] != s:
				prey_i.append(_animal_index[rs])
		_diet_plants.append(plants_i)
		_diet_prey.append(prey_i)
		_diet_size[s] = maxi(1, (ad.get("diet", []) as Array).size())
		for pair in [["pollinates", _pollinates], ["disperses", _disperses]]:
			var list := PackedInt32Array()
			for r in ad.get(pair[0], []):
				if _plant_index.has(str(r)):
					list.append(_plant_index[str(r)])
			(pair[1] as Array).append(list)
		for p in _pollinates[s]:
			_p_pollinated[p] = 1
		for p in _disperses[s]:
			_p_dispersed[p] = 1
		var suits: PackedFloat32Array = _suits(ad.get("habitats", []))
		var live := PackedByteArray()
		live.resize(8)
		for bi in 7:
			live[bi] = 1 if _can_live(ad, bi) else 0
		var wsum := 0.0
		for c in _land_cells:
			var bid: int = _biome_ids[c]
			if bid < 7 and live[bid] == 1:
				var good: bool = suits[bid] >= 0.5
				_a_weight[s * _total + c] = suits[bid] if good else 0.02
				if good:
					wsum += suits[bid]
		if wsum > 0.0:
			for c in _land_cells:
				var w: float = _a_weight[s * _total + c]
				if w >= 0.5:
					var k: float = _a_cap[s] * w / wsum
					_a_cellcap[s * _total + c] = k
					_a_regcap[s * _nr + _region[c]] += k

func _build_land() -> void:
	_land_cells = PackedInt32Array()
	_region.resize(_total)
	_rw = maxi(1, (_width + REGION_CELLS - 1) / REGION_CELLS)
	_nr = _rw * maxi(1, (_height + REGION_CELLS - 1) / REGION_CELLS)
	for i in _total:
		_region[i] = (i / _width) / REGION_CELLS * _rw + (i % _width) / REGION_CELLS
		if _biome_ids[i] != Biomes.OCEAN_ID:
			_land_cells.append(i)

func _fill_default_f(src: PackedFloat32Array, land_val: float) -> PackedFloat32Array:
	if src.size() == _total:
		return src.duplicate()
	var out := PackedFloat32Array()
	out.resize(_total)
	out.fill(0.0)
	for cid in _land_cells:
		out[cid] = land_val
	return out

func _resize_work() -> void:
	_cache.resize(_na * _nr)
	_cache.fill(0.0)
	_sup.resize((_np + 1) * _nr)
	_req.resize((_np + 1) * _nr)
	_eat.resize((_np + 1) * _nr)
	_rn.resize(_na * _nr)
	_poll.resize(_np * _nr)
	_disp.resize(_np * _nr)
	_r_starv.resize(_na * _nr)
	_r_birth.resize(_na * _nr)
	_r_nat.resize(_na)
	_r_pred.resize(_na)
	_prey_fill.resize(_na)
	_prey_best.resize(_na)
	_moved.resize(_na)
	_sup.fill(0.0)
	_req.fill(0.0)
	_eat.fill(0.0)
	_rn.fill(0)
	_poll.fill(1.0)
	_disp.fill(1.0)
	_r_starv.fill(0.0)
	_r_birth.fill(0.0)
	_r_nat.fill(0.0)
	_r_pred.fill(0.0)
	_prey_fill.fill(0.0)
	_prey_best.fill(0.0)
	_moved.fill(0)
	_mv_from = PackedInt32Array()
	_mv_to = PackedInt32Array()
	_mv_amt = PackedInt32Array()
	_recent = PackedInt32Array()
	_kills = PackedInt32Array()
	_kills_done = PackedInt32Array()

func initialize(world: Dictionary, plants_data: Array, animals_data: Array, seed_value: int) -> void:
	_seed = seed_value
	_tick_index = 0
	_total_minutes = 0
	_phase = PHASE_IDLE
	_cursor = 0
	_mig_sp = 0
	_mig_stage = 0
	_p_minutes = 0
	_plant_ids = []
	_animal_ids = []
	_plants_by_id = {}
	_animals_by_id = {}
	var bids: PackedByteArray = PackedByteArray()
	var top_bids: Variant = world.get("biome_ids", PackedByteArray())
	if top_bids is PackedByteArray:
		bids = top_bids
	elif top_bids is Array:
		bids = PackedByteArray(top_bids)
	if bids.is_empty():
		var nested_biomes: Variant = world.get("biomes", {})
		if nested_biomes is Dictionary:
			var nested_bids: Variant = (nested_biomes as Dictionary).get("biome_ids", PackedByteArray())
			if nested_bids is PackedByteArray:
				bids = nested_bids
			elif nested_bids is Array:
				bids = PackedByteArray(nested_bids)
	var w: int = int(world.get("width", 128))
	if w < 1 or bids.size() == 0 or bids.size() % w != 0:
		_width = 0
		_height = 0
		_total = 0
		_np = 0
		_na = 0
		_land_cells = PackedInt32Array()
		return
	_width = w
	_height = bids.size() / w
	_total = bids.size()
	_biome_ids = bids.duplicate()
	_build_land()
	var fl_in: PackedByteArray = world.get("flooded", PackedByteArray())
	_flooded = fl_in.duplicate()
	if _flooded.size() != _total:
		_flooded = PackedByteArray()
		_flooded.resize(_total)
		_flooded.fill(0)
		for c in _land_cells:
			if _biome_ids[c] == 2 or _biome_ids[c] == 6:
				_flooded[c] = 1
	var moisture_in: PackedFloat32Array = PackedFloat32Array()
	var top_moisture: Variant = world.get("moisture", PackedFloat32Array())
	if top_moisture is PackedFloat32Array:
		moisture_in = top_moisture
	elif top_moisture is Array:
		moisture_in = PackedFloat32Array(top_moisture)
	if moisture_in.is_empty():
		var biomes_in: Variant = world.get("biomes", {})
		if biomes_in is Dictionary:
			var nested_moisture: Variant = (biomes_in as Dictionary).get("moisture", PackedFloat32Array())
			if nested_moisture is PackedFloat32Array:
				moisture_in = nested_moisture
			elif nested_moisture is Array:
				moisture_in = PackedFloat32Array(nested_moisture)
	_moisture = _fill_default_f(moisture_in, 0.55)
	var nutrients_in: PackedFloat32Array = PackedFloat32Array()
	var top_nutrients: Variant = world.get("nutrients", PackedFloat32Array())
	if top_nutrients is PackedFloat32Array:
		nutrients_in = top_nutrients
	elif top_nutrients is Array:
		nutrients_in = PackedFloat32Array(top_nutrients)
	_nutrients = _fill_default_f(nutrients_in, 10.0)
	var detritus_in: PackedFloat32Array = PackedFloat32Array()
	var top_detritus: Variant = world.get("detritus", PackedFloat32Array())
	if top_detritus is PackedFloat32Array:
		detritus_in = top_detritus
	elif top_detritus is Array:
		detritus_in = PackedFloat32Array(top_detritus)
	_detritus = _fill_default_f(detritus_in, 15.0)
	for pv in plants_data:
		var pd: Dictionary = pv
		_plants_by_id[str(pd["id"])] = pd.duplicate(true)
		_plant_ids.append(str(pd["id"]))
	_plant_ids.sort()
	for av in animals_data:
		var ad: Dictionary = av
		_animals_by_id[str(ad["id"])] = ad.duplicate(true)
		_animal_ids.append(str(ad["id"]))
	_animal_ids.sort()
	_setup_species()
	_resize_work()
	_bio.resize(_np * _total)
	_bio.fill(0.0)
	_fruit.resize(_np * _total)
	_fruit.fill(0.0)
	_cd.resize(_np * _total)
	_cd.fill(0)
	for p in _np:
		for cid in _land_cells:
			var bid: int = _biome_ids[cid]
			if bid < 7 and _p_suit[p * 8 + bid] >= 0.5:
				var bx: int = (cid % _width) / 2
				var by: int = (cid / _width) / 2
				var group: int = by * ((_width + 1) / 2) + bx
				var amount: float = 15.0 + 80.0 * _u(group, 1000 + p)
				_bio[p * _total + cid] = amount
				_fruit[p * _total + cid] = amount * 0.25
	_cnt.resize(_na * _total)
	_cnt.fill(0)
	_tot.resize(_na)
	_tot.fill(0)
	_out.resize(_na)
	_out.fill(0)
	_led.resize(_na * 7)
	_led.fill(0)
	for s in _na:
		_place(s, maxi(0, int((_animals_by_id[_animal_ids[s]] as Dictionary).get("initial_population", 0))))

func _place(s: int, count: int) -> void:
	var base: int = s * _total
	var pool := PackedInt32Array()
	var sum := 0.0
	for c in _land_cells:
		if _a_weight[base + c] >= 0.5:
			pool.append(c)
			sum += _a_weight[base + c]
	if pool.is_empty():
		for c in _land_cells:
			if _a_weight[base + c] > 0.0:
				pool.append(c)
				sum += _a_weight[base + c]
	if pool.is_empty() or count <= 0:
		return
	var step_w: float = sum / float(count)
	var next: float = step_w * _u(s, 11)
	var acc := 0.0
	var placed := 0
	for c in pool:
		acc += _a_weight[base + c]
		while placed < count and next < acc:
			_cnt[base + c] += 1
			placed += 1
			next += step_w
	_cnt[base + pool[pool.size() - 1]] += count - placed
	_tot[s] = count
	_led[s * 7 + L_INIT] = count

const _SNAP_F := ["moisture", "nutrients", "detritus", "sup", "req", "eat", "poll", "disp", "r_starv", "r_birth", "r_nat", "r_pred", "prey_fill", "prey_best"]
const _SNAP_I := ["rn", "tot", "out", "led", "moved", "mv_from", "mv_to", "mv_amt", "recent"]
const _SNAP_N := ["width", "height", "seed", "tick_index", "total_minutes", "phase", "cursor", "mig_sp", "mig_stage", "p_minutes", "p_rain", "p_evap"]

func get_snapshot() -> Dictionary:
	return snapshot_finish(snapshot_take())

# 이 순간의 값을 packed 배열째 떠 둔다(복사는 누가 고칠 때만 난다). Array 로 푸는 수 ms 는 snapshot_finish 가
# 아무 스레드에서나 한다. 자동 저장이 화면을 멈추지 않으려고 둘로 나눴다
func snapshot_take() -> Dictionary:
	var raw := {"np": _np, "na": _na, "total": _total, "biome_ids": _biome_ids.duplicate(), "flooded": _flooded.duplicate(), "plant_ids": _plant_ids.duplicate(), "animal_ids": _animal_ids.duplicate(),
		"plants_data": _plants_by_id.duplicate(true), "animals_data": _animals_by_id.duplicate(true), "bio": _bio.duplicate(), "fruit": _fruit.duplicate(), "cd": _cd.duplicate(), "cnt": _cnt.duplicate()}
	for key in _SNAP_F + _SNAP_I:
		raw[key] = get("_" + key).duplicate()
	raw["cache"] = _cache.duplicate()
	for key in _SNAP_N:
		raw[key] = get("_" + key)
	raw["kills"] = _kills.duplicate()
	return raw

static func snapshot_finish(raw: Dictionary) -> Dictionary:
	var pb := {}
	var pf := {}
	var pc := {}
	var ac := {}
	var total: int = raw["total"]
	for p in int(raw["np"]):
		var a: int = p * total
		var id: String = raw["plant_ids"][p]
		pb[id] = Array(raw["bio"].slice(a, a + total))
		pf[id] = Array(raw["fruit"].slice(a, a + total))
		pc[id] = Array(raw["cd"].slice(a, a + total))
	for s in int(raw["na"]):
		ac[raw["animal_ids"][s]] = Array(raw["cnt"].slice(s * total, (s + 1) * total))
	var out := {"biome_ids": Array(raw["biome_ids"]), "flooded": Array(raw["flooded"]), "plant_ids": raw["plant_ids"], "animal_ids": raw["animal_ids"],
		"plants_data": raw["plants_data"], "animals_data": raw["animals_data"], "p_bio": pb, "p_fruit": pf, "p_cd": pc, "a_cnt": ac}
	for key in _SNAP_F:
		out[key] = Array(raw[key] as PackedFloat32Array)
	out["cache"] = Array(raw["cache"])
	for key in _SNAP_I:
		out[key] = Array(raw[key] as PackedInt32Array)
	for key in _SNAP_N:
		out[key] = raw[key]
	if not raw["kills"].is_empty():
		out["kills"] = Array(raw["kills"])
	return out

func restore(snapshot: Dictionary) -> bool:
	for k in _SNAP_F + _SNAP_I + _SNAP_N + ["biome_ids", "flooded", "plant_ids", "animal_ids", "plants_data", "animals_data", "p_bio", "p_fruit", "p_cd", "a_cnt"]:
		if not snapshot.has(k):
			return false
	for k in _SNAP_N:
		var scalar: Variant = snapshot[k]
		if k == "p_rain" or k == "p_evap":
			if not (scalar is int or scalar is float) or not is_finite(float(scalar)):
				return false
		elif not (scalar is int or scalar is float) or float(scalar) != floorf(float(scalar)):
			return false
	var w: int = int(snapshot["width"])
	var h: int = int(snapshot["height"])
	if w < 1 or h < 1:
		return false
	var tot: int = w * h
	var rw: int = maxi(1, (w + REGION_CELLS - 1) / REGION_CELLS)
	var nr: int = rw * maxi(1, (h + REGION_CELLS - 1) / REGION_CELLS)
	var biome_raw: Variant = snapshot["biome_ids"]
	var biome_arr: Array = []
	if biome_raw is Array:
		biome_arr = biome_raw
	elif biome_raw is PackedByteArray:
		biome_arr = Array(biome_raw)
	elif biome_raw is PackedInt32Array:
		biome_arr = Array(biome_raw)
	else:
		return false
	if biome_arr.size() != tot:
		return false
	var land_count: int = 0
	for cell_id in tot:
		var biome_value: Variant = biome_arr[cell_id]
		if not (biome_value is int or biome_value is float) or float(biome_value) != floorf(float(biome_value)):
			return false
		var biome_id: int = int(biome_value)
		if biome_id < 0 or (biome_id > 6 and biome_id != 255):
			return false
		if biome_id != 255:
			land_count += 1
	var flooded_raw: Variant = snapshot["flooded"]
	var flooded_arr: Array = []
	if flooded_raw is Array:
		flooded_arr = flooded_raw
	elif flooded_raw is PackedByteArray:
		flooded_arr = Array(flooded_raw)
	elif flooded_raw is PackedInt32Array:
		flooded_arr = Array(flooded_raw)
	else:
		return false
	if flooded_arr.size() != tot:
		return false
	for cell_id in tot:
		var flooded_value: Variant = flooded_arr[cell_id]
		if not (flooded_value is int or flooded_value is float) or float(flooded_value) != floorf(float(flooded_value)):
			return false
		var flooded_id: int = int(flooded_value)
		if flooded_id != 0 and flooded_id != 1:
			return false
	var plant_ids_raw: Variant = snapshot["plant_ids"]
	if not (plant_ids_raw is Array):
		return false
	var plant_ids_arr: Array = plant_ids_raw
	var plant_count: int = plant_ids_arr.size()
	var seen_plants: Dictionary = {}
	for pid_value in plant_ids_arr:
		if not (pid_value is String):
			return false
		var pid: String = pid_value
		if seen_plants.has(pid):
			return false
		seen_plants[pid] = true
	var animal_ids_raw: Variant = snapshot["animal_ids"]
	if not (animal_ids_raw is Array):
		return false
	var animal_ids_arr: Array = animal_ids_raw
	var animal_count: int = animal_ids_arr.size()
	var seen_animals: Dictionary = {}
	for aid_value in animal_ids_arr:
		if not (aid_value is String):
			return false
		var aid: String = aid_value
		if seen_animals.has(aid):
			return false
		seen_animals[aid] = true
	var plants_data_raw: Variant = snapshot["plants_data"]
	if not (plants_data_raw is Dictionary):
		return false
	var plants_data_dict: Dictionary = plants_data_raw
	if plants_data_dict.size() != plant_count:
		return false
	for pid_value in plant_ids_arr:
		var pid: String = pid_value
		if not plants_data_dict.has(pid):
			return false
		var plant_entry_raw: Variant = plants_data_dict[pid]
		if not (plant_entry_raw is Dictionary):
			return false
		var plant_entry: Dictionary = plant_entry_raw
		if plant_entry.has("habitats") and not (plant_entry["habitats"] is Array):
			return false
		for field in ["daily_growth_rate", "daily_mortality", "water_need"]:
			if plant_entry.has(field):
				var field_value: Variant = plant_entry[field]
				if not (field_value is int or field_value is float) or not is_finite(float(field_value)):
					return false
	var animals_data_raw: Variant = snapshot["animals_data"]
	if not (animals_data_raw is Dictionary):
		return false
	var animals_data_dict: Dictionary = animals_data_raw
	if animals_data_dict.size() != animal_count:
		return false
	for aid_value in animal_ids_arr:
		var aid: String = aid_value
		if not animals_data_dict.has(aid):
			return false
		var animal_entry_raw: Variant = animals_data_dict[aid]
		if not (animal_entry_raw is Dictionary):
			return false
		var animal_entry: Dictionary = animal_entry_raw
		if animal_entry.has("habitats") and not (animal_entry["habitats"] is Array):
			return false
		if animal_entry.has("diet") and not (animal_entry["diet"] is Array):
			return false
		if animal_entry.has("pollinates") and not (animal_entry["pollinates"] is Array):
			return false
		if animal_entry.has("disperses") and not (animal_entry["disperses"] is Array):
			return false
		if animal_entry.has("locomotion") and not (animal_entry["locomotion"] is String):
			return false
		for field in ["capacity", "food_per_day", "cache_days", "prey_per_day", "daily_birth_rate", "daily_mortality"]:
			if animal_entry.has(field):
				var field_value: Variant = animal_entry[field]
				if not (field_value is int or field_value is float) or not is_finite(float(field_value)):
					return false
	var expected_f: Dictionary = {"moisture": tot, "nutrients": tot, "detritus": tot, "sup": (plant_count + 1) * nr, "req": (plant_count + 1) * nr, "eat": (plant_count + 1) * nr, "poll": plant_count * nr, "disp": plant_count * nr, "r_starv": animal_count * nr, "r_birth": animal_count * nr, "r_nat": animal_count, "r_pred": animal_count, "prey_fill": animal_count, "prey_best": animal_count}
	for k in expected_f:
		var raw: Variant = snapshot[k]
		var arr: Array = []
		if raw is Array:
			arr = raw
		elif raw is PackedFloat32Array:
			arr = Array(raw)
		else:
			return false
		if arr.size() != int(expected_f[k]):
			return false
		var is_ratio: bool = ["moisture", "eat", "poll", "disp", "r_starv", "r_birth", "r_nat", "r_pred", "prey_fill", "prey_best"].has(str(k))
		var is_nonneg: bool = ["nutrients", "detritus", "sup", "req"].has(str(k))
		for elem in arr:
			if not (elem is int or elem is float) or not is_finite(float(elem)):
				return false
			if is_ratio and (float(elem) < -0.00001 or float(elem) > 1.00001):
				return false
			if is_nonneg and float(elem) < -0.00001:
				return false
	var expected_i: Dictionary = {"rn": animal_count * nr, "tot": animal_count, "out": animal_count, "led": animal_count * 7, "moved": animal_count}
	for k in expected_i:
		var raw: Variant = snapshot[k]
		var arr: Array = []
		if raw is Array:
			arr = raw
		elif raw is PackedInt32Array:
			arr = Array(raw)
		else:
			return false
		if arr.size() != int(expected_i[k]):
			return false
		for elem in arr:
			if not (elem is int or elem is float) or float(elem) != floorf(float(elem)):
				return false
			if int(elem) < 0:
				return false
	var mv_arrays: Dictionary = {}
	for k in ["mv_from", "mv_to", "mv_amt"]:
		var raw: Variant = snapshot[k]
		var arr: Array = []
		if raw is Array:
			arr = raw
		elif raw is PackedInt32Array:
			arr = Array(raw)
		else:
			return false
		mv_arrays[k] = arr
	var mv_size: int = (mv_arrays["mv_from"] as Array).size()
	if (mv_arrays["mv_to"] as Array).size() != mv_size or (mv_arrays["mv_amt"] as Array).size() != mv_size:
		return false
	for move_index in mv_size:
		var from_value: Variant = mv_arrays["mv_from"][move_index]
		var to_value: Variant = mv_arrays["mv_to"][move_index]
		var amt_value: Variant = mv_arrays["mv_amt"][move_index]
		if not (from_value is int or from_value is float) or float(from_value) != floorf(float(from_value)):
			return false
		if not (to_value is int or to_value is float) or float(to_value) != floorf(float(to_value)):
			return false
		if not (amt_value is int or amt_value is float) or float(amt_value) != floorf(float(amt_value)):
			return false
		var from_cell: int = int(from_value)
		var to_cell: int = int(to_value)
		var mv_amt_value: int = int(amt_value)
		if from_cell < 0 or from_cell >= tot or to_cell < 0 or to_cell >= tot or mv_amt_value < 0:
			return false
	var recent_raw: Variant = snapshot["recent"]
	var recent_arr: Array = []
	if recent_raw is Array:
		recent_arr = recent_raw
	elif recent_raw is PackedInt32Array:
		recent_arr = Array(recent_raw)
	else:
		return false
	for elem in recent_arr:
		if not (elem is int or elem is float) or float(elem) != floorf(float(elem)):
			return false
		var recent_cell: int = int(elem)
		if recent_cell < 0 or recent_cell >= tot:
			return false
	for k in ["p_bio", "p_fruit", "p_cd"]:
		var dict_raw: Variant = snapshot[k]
		if not (dict_raw is Dictionary):
			return false
		var species_dict: Dictionary = dict_raw
		if species_dict.size() != plant_count:
			return false
		for pid_value in plant_ids_arr:
			var pid: String = pid_value
			if not species_dict.has(pid):
				return false
			var raw: Variant = species_dict[pid]
			var arr: Array = []
			if k == "p_cd":
				if raw is Array:
					arr = raw
				elif raw is PackedInt32Array:
					arr = Array(raw)
				else:
					return false
			else:
				if raw is Array:
					arr = raw
				elif raw is PackedFloat32Array:
					arr = Array(raw)
				else:
					return false
			if arr.size() != tot:
				return false
			for elem in arr:
				if k == "p_cd":
					if not (elem is int or elem is float) or float(elem) != floorf(float(elem)):
						return false
				elif not (elem is int or elem is float) or not is_finite(float(elem)):
					return false
				if k == "p_cd" and float(elem) < 0.0:
					return false
				if k == "p_bio" and (float(elem) < -0.00001 or float(elem) > CELL_CAP_P + 0.00001):
					return false
				if k == "p_fruit" and float(elem) < -0.00001:
					return false
	var p_bio_dict: Dictionary = snapshot["p_bio"]
	var p_fruit_dict: Dictionary = snapshot["p_fruit"]
	for pid_value in plant_ids_arr:
		var pid: String = pid_value
		var bio_raw: Variant = p_bio_dict[pid]
		var fruit_raw: Variant = p_fruit_dict[pid]
		var bio_arr: Array = []
		var fruit_arr: Array = []
		if bio_raw is Array:
			bio_arr = bio_raw
		elif bio_raw is PackedFloat32Array:
			bio_arr = Array(bio_raw)
		if fruit_raw is Array:
			fruit_arr = fruit_raw
		elif fruit_raw is PackedFloat32Array:
			fruit_arr = Array(fruit_raw)
		for cell_index in tot:
			if float(fruit_arr[cell_index]) > float(bio_arr[cell_index]) + 0.00001:
				return false
	var a_cnt_raw: Variant = snapshot["a_cnt"]
	if not (a_cnt_raw is Dictionary):
		return false
	var a_cnt_dict: Dictionary = a_cnt_raw
	if a_cnt_dict.size() != animal_count:
		return false
	for aid_value in animal_ids_arr:
		var aid: String = aid_value
		if not a_cnt_dict.has(aid):
			return false
		var raw: Variant = a_cnt_dict[aid]
		var arr: Array = []
		if raw is Array:
			arr = raw
		elif raw is PackedInt32Array:
			arr = Array(raw)
		else:
			return false
		if arr.size() != tot:
			return false
		for elem in arr:
			if not (elem is int or elem is float) or float(elem) != floorf(float(elem)):
				return false
			if int(elem) < 0:
				return false
	var cache_good: bool = false
	var cache_raw: Variant = snapshot.get("cache", [])
	var cache_arr: Array = []
	var cache_has_value: bool = false
	if cache_raw is Array:
		cache_arr = cache_raw
		cache_has_value = true
	elif cache_raw is PackedFloat32Array:
		cache_arr = Array(cache_raw)
		cache_has_value = true
	if cache_has_value and cache_arr.size() == animal_count * nr:
		cache_good = true
		for elem in cache_arr:
			if not (elem is int or elem is float) or not is_finite(float(elem)):
				cache_good = false
				break
			if float(elem) < -0.00001:
				return false
	var phase: int = int(snapshot["phase"])
	var cursor: int = int(snapshot["cursor"])
	var mig_sp: int = int(snapshot["mig_sp"])
	var mig_stage: int = int(snapshot["mig_stage"])
	var p_minutes: int = int(snapshot["p_minutes"])
	if int(snapshot["tick_index"]) < 0 or int(snapshot["total_minutes"]) < 0:
		return false
	if float(snapshot["p_rain"]) < 0.0 or float(snapshot["p_evap"]) < 0.0:
		return false
	if phase < 0 or phase > PHASE_IDLE:
		return false
	if phase == PHASE_IDLE:
		if cursor != 0 or mig_sp != 0 or mig_stage != 0 or p_minutes != 0:
			return false
	else:
		if p_minutes <= 0 or mig_sp < 0 or mig_stage < 0 or mig_stage > 1:
			return false
		if phase == PHASE_FEED:
			if cursor < 0 or cursor > nr + 1 or mig_sp != 0 or mig_stage != 0:
				return false
		elif phase == PHASE_MIGRATION:
			if mig_sp >= animal_count:
				return false
			if mig_stage == 0:
				if cursor < 0 or cursor > land_count:
					return false
			elif cursor < 0 or cursor > mv_size:
				return false
		else:
			if cursor < 0 or cursor > land_count or mig_sp != 0 or mig_stage != 0:
				return false
	var kills_raw: Variant = snapshot.get("kills")  # 아래에서 값을 바꾸기 전에 본다
	if kills_raw is Array:
		for value: Variant in kills_raw:
			if not (value is int or value is float) or not is_finite(float(value)):
				return false
	for k in _SNAP_N:
		set("_" + k, float(snapshot[k]) if k == "p_rain" or k == "p_evap" else int(snapshot[k]))
	_total = tot
	_biome_ids = PackedByteArray(snapshot["biome_ids"])
	_flooded = PackedByteArray(snapshot["flooded"])
	_plants_by_id = (snapshot["plants_data"] as Dictionary).duplicate(true)
	_animals_by_id = (snapshot["animals_data"] as Dictionary).duplicate(true)
	_plant_ids = []
	_animal_ids = []
	for pid in snapshot["plant_ids"]:
		_plant_ids.append(str(pid))
	for aid in snapshot["animal_ids"]:
		_animal_ids.append(str(aid))
	_build_land()
	_np = _plant_ids.size()
	_na = _animal_ids.size()
	_setup_species()
	_cache = PackedFloat32Array()
	if cache_good:
		_cache = PackedFloat32Array(snapshot["cache"])
	if _cache.size() != _na * _nr:
		_cache.resize(_na * _nr)
		_cache.fill(0.0)
	for key in _SNAP_F:
		set("_" + key, PackedFloat32Array(snapshot[key]))
	for key in _SNAP_I:
		set("_" + key, PackedInt32Array(snapshot[key]))
	# "kills" 는 틱 도중의 저장에만 있다. 옛 저장에는 없고, 끝난 틱의 사냥은 다시 넘기지 않는다
	_kills = PackedInt32Array()
	_kills_done = PackedInt32Array()
	if kills_raw is Array or kills_raw is PackedInt32Array:
		for i in range(0, kills_raw.size() - 2, 3):
			var victim: int = int(kills_raw[i])
			var cell: int = int(kills_raw[i + 1])
			var killer: int = int(kills_raw[i + 2])
			if victim >= 0 and victim < _na and cell >= 0 and cell < tot and killer >= -1 and killer < _na:
				_kills.append_array(PackedInt32Array([victim, cell, killer]))
	_bio = PackedFloat32Array()
	_fruit = PackedFloat32Array()
	_cd = PackedInt32Array()
	_cnt = PackedInt32Array()
	for pid in _plant_ids:
		_bio.append_array(PackedFloat32Array(snapshot["p_bio"][pid]))
		_fruit.append_array(PackedFloat32Array(snapshot["p_fruit"][pid]))
		_cd.append_array(PackedInt32Array(snapshot["p_cd"][pid]))
	for aid in _animal_ids:
		_cnt.append_array(PackedInt32Array(snapshot["a_cnt"][aid]))
	return true