# file: ecology/wander.gd
extends RefCounted

const Grid := preload("res://core/grid.gd")
const Water := preload("res://world/water.gd")
const Agents := preload("res://ecology/agents.gd")

const DECIDE_HZ := 6.0
const MAX_CLIFF_SLOPE := 0.85
const DEFAULT_TURN_RATE := 4.5
const PREDATOR_THREAT_RANGE_M := 22.0
const SPECIES_PROFILES := {
	"A01": {"loco": "air", "walk": 0.0, "run": 0.0, "fly": 3.5, "swim": 0.0, "rest_min": 4.0, "rest_max": 12.0, "flight_y": 25.0, "predator": false, "prey": [], "active_hours": [[6, 19]]},
	"A02": {"loco": "land", "walk": 1.2, "run": 2.4, "fly": 0.0, "swim": 0.0, "rest_min": 3.0, "rest_max": 10.0, "flight_y": 0.0, "predator": false, "prey": [], "active_hours": [[19, 24], [0, 5]]},
	"A03": {"loco": "land", "walk": 0.8, "run": 1.6, "fly": 0.0, "swim": 0.0, "rest_min": 5.0, "rest_max": 15.0, "flight_y": 0.0, "predator": false, "prey": [], "active_hours": [[6, 18]]},
	"A04": {"loco": "water", "walk": 0.0, "run": 0.0, "fly": 0.0, "swim": 2.2, "rest_min": 4.0, "rest_max": 10.0, "flight_y": 0.0, "predator": true, "prey": ["A02"], "active_hours": [[6, 20]]},
	"A05": {"loco": "amphibious", "walk": 1.6, "run": 3.2, "fly": 0.0, "swim": 1.6, "rest_min": 5.0, "rest_max": 15.0, "flight_y": 0.0, "predator": false, "prey": [], "active_hours": [[5, 12], [16, 20]]},
	"A06": {"loco": "land", "walk": 4.5, "run": 9.0, "fly": 0.0, "swim": 0.0, "rest_min": 5.0, "rest_max": 16.0, "flight_y": 0.0, "predator": false, "prey": [], "active_hours": [[19, 24], [0, 4], [5, 10]]},
	"A07": {"loco": "land", "walk": 0.5, "run": 1.0, "fly": 0.0, "swim": 0.0, "rest_min": 5.0, "rest_max": 14.0, "flight_y": 0.0, "predator": true, "prey": ["A01", "A02"], "active_hours": [[17, 24], [0, 6]], "shore": true, "hop_s": 1.5, "sit_s": 4.0},
	"A08": {"loco": "air", "walk": 0.0, "run": 0.0, "fly": 15.0, "swim": 0.0, "rest_min": 4.0, "rest_max": 11.0, "flight_y": 30.0, "predator": true, "prey": ["A03", "A04", "A07"], "active_hours": [[6, 18]]},
	"A09": {"loco": "land", "walk": 6.0, "run": 12.0, "fly": 0.0, "swim": 0.0, "rest_min": 6.0, "rest_max": 18.0, "flight_y": 0.0, "predator": true, "prey": ["A05", "A06"], "active_hours": [[7, 18]]},
	"A10": {"loco": "air", "walk": 0.0, "run": 0.0, "fly": 22.0, "swim": 0.0, "rest_min": 4.0, "rest_max": 12.0, "flight_y": 28.0, "predator": true, "prey": ["A04", "A05", "A06"], "active_hours": [[5, 19]]},
}

var _decide_hz: float = DECIDE_HZ
var _decide_count: int = 0
var _shore_stale: bool = true
var _seed_value: int = 0
var _runtime: Dictionary = {}
var _cell_cache: Dictionary = {}
var _cache_valid: bool = false
var _cache_minute: int = -1
var _cache_rain: float = -1.0
var _cache_n: int = -1
var _cache_cs: float = -1.0
var _cache_h0: float = 0.0
var _cache_hlast: float = 0.0
var _step_arr: PackedFloat32Array = PackedFloat32Array()
var _step_n: int = 128
var _step_cs: float = 16.0
var _step_half: float = 1024.0
var _step_waterways: Dictionary = {}
var _held: Array = []

static func _num(v: Variant, fallback: float = 0.0) -> float:
	if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
		var f: float = float(v)
		return f if is_finite(f) else fallback
	return fallback

static func _profile(species_id: String) -> Dictionary:
	return SPECIES_PROFILES.get(species_id, {})

static func get_profile(species_id: String) -> Dictionary:
	return _profile(species_id).duplicate(true)

static func get_mode_speed(species_id: String, mode: String) -> float:
	if mode not in ["walk", "run", "fly", "swim"]:
		return 0.0
	var p: Dictionary = _profile(species_id)
	if p.is_empty():
		return 0.0
	return maxf(0.0, _num(p.get(mode, 0.0), 0.0))

static func _bilinear(pos: Vector2, waterways: Dictionary) -> float:
	var heights: Variant = waterways.get("heights", null)
	if not (heights is PackedFloat32Array) or (heights as PackedFloat32Array).is_empty():
		return 0.0
	var arr: PackedFloat32Array = heights
	var n: int = int(waterways.get("size", 128))
	if n <= 0:
		n = 128
	var cs: float = maxf(1.0, _num(waterways.get("cell_size", 16.0), 16.0))
	var fx: float = clampf((pos.x + 1024.0) / cs, 0.0, float(n - 1))
	var fy: float = clampf((pos.y + 1024.0) / cs, 0.0, float(n - 1))
	var x0: int = mini(floori(fx), n - 1)
	var y0: int = mini(floori(fy), n - 1)
	var x1: int = mini(x0 + 1, n - 1)
	var y1: int = mini(y0 + 1, n - 1)
	var tx: float = fx - float(x0)
	var ty: float = fy - float(y0)
	var a: float = float(arr[y0 * n + x0])
	var b: float = float(arr[y0 * n + x1])
	var c: float = float(arr[y1 * n + x0])
	var d: float = float(arr[y1 * n + x1])
	return (a * (1.0 - tx) + b * tx) * (1.0 - ty) + (c * (1.0 - tx) + d * tx) * ty

static func _local_slope(pos: Vector2, waterways: Dictionary) -> float:
	var gy: float = _bilinear(pos, waterways)
	var gx: float = _bilinear(pos + Vector2(16.0, 0.0), waterways)
	var gz: float = _bilinear(pos + Vector2(0.0, 16.0), waterways)
	var dx: float = (gx - gy) / 16.0
	var dz: float = (gz - gy) / 16.0
	return sqrt(dx * dx + dz * dz)

static func sample_ground_y(pos: Vector2, waterways: Dictionary, minute: int = 0, weather: Dictionary = {}) -> Dictionary:
	var gy: float = _bilinear(pos, waterways)
	var w: Dictionary = {}
	if waterways.has("heights") and waterways.has("size"):
		w = Water.water_at(pos, minute, weather, waterways)
	else:
		w = {"kind": "DRY", "surface_y": gy, "depth": 0.0, "flow": Vector2.ZERO}
	var slope: float = _local_slope(pos, waterways)
	return {"ground_y": gy, "surface_y": _num(w.get("surface_y", gy), gy), "depth": maxf(0.0, _num(w.get("depth", 0.0), 0.0)), "kind": String(w.get("kind", "DRY")), "slope": slope, "flow": w.get("flow", Vector2.ZERO)}

static func sync_to_activation(activation: RefCounted, moved_agents: Array) -> void:
	if activation == null or not activation.has_method("update_agent_position"):
		return
	for m in moved_agents:
		if m is Dictionary and (m as Dictionary).has("position"):
			activation.update_agent_position(int((m as Dictionary).get("agent_id", -1)), (m as Dictionary)["position"])

const Soundscape := preload("res://audio/soundscape.gd")

func setup(seed_value: int = 0, decide_hz: float = DECIDE_HZ) -> void:
	_seed_value = seed_value
	_decide_hz = clampf(decide_hz if is_finite(decide_hz) else DECIDE_HZ, 5.0, 10.0)
	_decide_count = 0
	_runtime.clear()
	_cache_valid = false
	_cell_cache.clear()
	_shore_stale = true

func reset() -> void:
	_decide_count = 0
	_runtime.clear()
	_cache_valid = false
	_cell_cache.clear()

func set_held(agents: Array) -> void:
	_held = agents

# 물가 종: 칸마다 가장 가까운 물가 땅 칸. 강·호수·습지만 물로 친다(바다는 짜다)
var _shore_of := PackedInt32Array()
var _wet_of := PackedInt32Array()
var _shore_key: Array = []

func _build_shore() -> void:
	var n: int = _step_n
	var key: Array = [n, _step_cs, _step_arr.size(), hash(_step_arr)] if _shore_of.is_empty() or _shore_stale else _shore_key
	_shore_stale = false
	if key == _shore_key and _shore_of.size() == n * n:
		return
	_shore_key = key
	_shore_of.resize(n * n)
	_shore_of.fill(-1)
	_wet_of.resize(n * n)
	_wet_of.fill(-1)
	var wet := PackedByteArray()
	wet.resize(n * n)
	var deep := PackedByteArray()
	deep.resize(n * n)
	for id: int in n * n:
		var w: Dictionary = Water.water_at_cell(id, 720, {}, _step_waterways)
		var depth: float = float(w.get("depth", 0.0))
		wet[id] = 1 if depth > 0.05 and String(w.get("kind", "")) in ["LAKE", "RIVER", "WETLAND"] else 0
		deep[id] = 1 if depth > 0.2 else 0
	var queue := PackedInt32Array()
	for id: int in n * n:
		if deep[id] == 1 or _slope_fast(_cell_xz(id)) > MAX_CLIFF_SLOPE:
			continue
		for dy: int in [-1, 0, 1]:
			for dx: int in [-1, 0, 1]:
				var x: int = id % n + dx
				var y: int = id / n + dy
				if _shore_of[id] < 0 and x >= 0 and y >= 0 and x < n and y < n and wet[y * n + x] == 1:
					_shore_of[id] = id
					_wet_of[id] = y * n + x
					queue.append(id)
	var at: int = 0
	while at < queue.size():
		var id: int = queue[at]
		at += 1
		for near: int in [id - 1, id + 1, id - n, id + n]:
			if near < 0 or near >= n * n or _shore_of[near] >= 0 or absi(near % n - id % n) > 1:
				continue
			_shore_of[near] = _shore_of[id]
			_wet_of[near] = _wet_of[id]
			queue.append(near)

func _cell_xz(id: int) -> Vector2:
	return Vector2((float(id % _step_n) + 0.5) * _step_cs - _step_half, (float(id / _step_n) + 0.5) * _step_cs - _step_half)

# [물가 땅, 그 곁 물]. 물이 없는 지형이면 빈 배열
func _shore_near(at: Vector2) -> Array:
	var x: int = clampi(floori((at.x + _step_half) / _step_cs), 0, _step_n - 1)
	var y: int = clampi(floori((at.y + _step_half) / _step_cs), 0, _step_n - 1)
	var id: int = y * _step_n + x
	if _shore_of[id] < 0:
		return []
	return [_cell_xz(_shore_of[id]), _cell_xz(_wet_of[id])]

func get_decide_hz() -> float:
	return _decide_hz

func get_decide_count() -> int:
	return _decide_count

func get_agent_runtime(agent_id: int) -> Dictionary:
	if not _runtime.has(agent_id):
		return {}
	var out: Dictionary = (_runtime[agent_id] as Dictionary).duplicate(true)
	if out.has("wander_target") and out["wander_target"] is Vector2:
		var v: Vector2 = out["wander_target"]
		out["wander_target"] = [v.x, v.y]
	return out

func _ensure_cache(minute: int, weather: Dictionary, waterways: Dictionary) -> void:
	var rain: float = maxf(0.0, _num(weather.get("rain_mm_h", 0.0), 0.0)) if weather.has("rain_mm_h") else 0.0
	var n: int = int(waterways.get("size", 128))
	var cs: float = _num(waterways.get("cell_size", 16.0), 16.0)
	var h0: float = 0.0
	var hlast: float = 0.0
	var heights: Variant = waterways.get("heights", null)
	if heights is PackedFloat32Array and not (heights as PackedFloat32Array).is_empty():
		var arr: PackedFloat32Array = heights
		h0 = float(arr[0])
		hlast = float(arr[arr.size() - 1])
	if _cache_valid and _cache_minute == minute and _cache_rain == rain and _cache_n == n and _cache_cs == cs and _cache_h0 == h0 and _cache_hlast == hlast:
		return
	_cell_cache.clear()
	_cache_valid = true
	_cache_minute = minute
	_cache_rain = rain
	_cache_n = n
	_cache_cs = cs
	_cache_h0 = h0
	_cache_hlast = hlast

func _bilinear_fast(pos: Vector2) -> float:
	if _step_arr.is_empty():
		return 0.0
	var n: int = _step_n
	var fx: float = clampf((pos.x + 1024.0) / _step_cs, 0.0, float(n - 1))
	var fy: float = clampf((pos.y + 1024.0) / _step_cs, 0.0, float(n - 1))
	var x0: int = mini(floori(fx), n - 1)
	var y0: int = mini(floori(fy), n - 1)
	var x1: int = mini(x0 + 1, n - 1)
	var y1: int = mini(y0 + 1, n - 1)
	var tx: float = fx - float(x0)
	var ty: float = fy - float(y0)
	var a: float = float(_step_arr[y0 * n + x0])
	var b: float = float(_step_arr[y0 * n + x1])
	var c: float = float(_step_arr[y1 * n + x0])
	var d: float = float(_step_arr[y1 * n + x1])
	return (a * (1.0 - tx) + b * tx) * (1.0 - ty) + (c * (1.0 - tx) + d * tx) * ty

func _slope_fast(pos: Vector2) -> float:
	var gy: float = _bilinear_fast(pos)
	var dx: float = (_bilinear_fast(pos + Vector2(16.0, 0.0)) - gy) / 16.0
	var dz: float = (_bilinear_fast(pos + Vector2(0.0, 16.0)) - gy) / 16.0
	return sqrt(dx * dx + dz * dz)

func _cell_sample(pos: Vector2, minute: int, weather: Dictionary) -> Vector3:
	var n: int = _step_n
	var gx: int = floori((pos.x + _step_half) / _step_cs)
	var gy: int = floori((pos.y + _step_half) / _step_cs)
	if gx < 0 or gy < 0 or gx >= n or gy >= n:
		return Vector3(0.0, 0.0, 0.0)
	var id: int = gy * n + gx
	if _cell_cache.has(id):
		return _cell_cache[id]
	var w: Dictionary = Water.water_at_cell(id, minute, weather, _step_waterways)
	var v: Vector3 = Vector3(_num(w.get("surface_y", 0.0), 0.0), maxf(0.0, _num(w.get("depth", 0.0), 0.0)), 0.0)
	_cell_cache[id] = v
	return v

func _is_forbidden(pos: Vector2, loco: String, minute: int, weather: Dictionary) -> bool:
	if loco == "air":
		return false
	if loco == "water":
		return _cell_sample(pos, minute, weather).y <= 0.15
	if _slope_fast(pos) > MAX_CLIFF_SLOPE:
		return true
	if loco == "land":
		return _cell_sample(pos, minute, weather).y > 0.2
	return false

func _snap_y(pos: Vector2, p: Dictionary, loco: String, minute: int, weather: Dictionary) -> float:
	var gy: float = _bilinear_fast(pos)
	var s: Vector3 = _cell_sample(pos, minute, weather)
	var sy: float = s.x
	if loco == "air":
		return maxf(gy, sy) + float(p.get("flight_y", 0.0))
	if loco == "water":
		if s.y <= 0.15:
			return gy
		if sy - 0.05 >= gy + 0.08:
			return gy + 0.08
		return sy - 0.02
	if loco == "amphibious" and s.y > 0.2:
		return sy - 0.02
	return gy

func _desired_speed(p: Dictionary, loco: String, action: String) -> float:
	if action == "REST":
		return 0.0
	if loco == "air":
		return maxf(0.0, float(p.get("fly", 0.0)))
	if loco == "water":
		return maxf(0.0, float(p.get("swim", 0.0)))
	if action == "FLEE":
		var r: float = maxf(0.0, float(p.get("run", 0.0)))
		return r if r > 0.0 else maxf(0.0, float(p.get("walk", 0.0)))
	var w: float = maxf(0.0, float(p.get("walk", 0.0)))
	return w if w > 0.0 else maxf(0.0, float(p.get("run", 0.0)))

func step(agents: Array, dt: float, waterways: Dictionary = {}, minute: int = 0, weather: Dictionary = {}, grid_override: Dictionary = {}) -> Array:
	_ensure_cache(minute, weather, waterways)
	_step_waterways = waterways
	_step_n = int(waterways.get("size", 128)) if int(waterways.get("size", 128)) > 0 else 128
	_step_cs = maxf(1.0, _num(waterways.get("cell_size", 16.0), 16.0))
	_step_half = float(_step_n) * _step_cs * 0.5
	var hv: Variant = waterways.get("heights", null)
	_step_arr = hv if hv is PackedFloat32Array else PackedFloat32Array()
	var interval: float = 1.0 / maxf(1.0, _decide_hz)
	var preds: Array = []
	for o: Variant in agents:
		if o is Dictionary and bool(_profile(String((o as Dictionary).get("species_id", ""))).get("predator", false)):
			preds.append(o)
	var seen: Dictionary = {}
	for h: Variant in _held:
		if h is Dictionary:
			seen[int((h as Dictionary).get("agent_id", 0))] = true
			if bool(_profile(String((h as Dictionary).get("species_id", ""))).get("predator", false)):
				preds.append(h)
	var pred_pos: Array[Vector2] = []
	var pred_id: Array[int] = []
	var pred_prey: Array = []
	for hunter: Variant in preds:
		var at: Variant = (hunter as Dictionary).get("position", Vector2.ZERO)
		pred_pos.append(at if at is Vector2 else Vector2.ZERO)
		pred_id.append(int((hunter as Dictionary).get("agent_id", 0)))
		pred_prey.append(_profile(String((hunter as Dictionary).get("species_id", ""))).get("prey", []))
	var result: Array = []
	for agent: Variant in agents:
		if not (agent is Dictionary):
			continue
		var src: Dictionary = agent
		var aid: int = int(src.get("agent_id", 0))
		seen[aid] = true
		var own_dt: float = float(src.get("turn_dt", dt))
		var dt_cap: float = minf(own_dt, 0.25) if is_finite(own_dt) and own_dt > 0.0 else 0.0
		var sid: String = String(src.get("species_id", ""))
		var home_id: int = int(src.get("home_cell_id", -1))
		var pos: Vector2 = src.get("position", Vector2.ZERO) if src.get("position", Vector2.ZERO) is Vector2 else Vector2.ZERO
		var p: Dictionary = _profile(sid)
		var loco: String = String(p.get("loco", "land")) if not p.is_empty() else "land"
		var is_pred: bool = bool(p.get("predator", false)) if not p.is_empty() else false
		var rt: Dictionary = _runtime.get(aid, {})
		if rt.is_empty():
			rt = {"timer": 0.0, "heading": 0.0, "speed_mps": 0.0, "decision": {}, "wander_target": pos + Vector2(30.0, 0.0), "wp_idx": 0, "retry_left": 0.0, "stopped": false, "active_prev": true, "force_decide": false, "prev_action": "", "stuck_time": 0.0, "food_skip": []}
			_runtime[aid] = rt
		rt["timer"] = float(rt.get("timer", 0.0)) - dt_cap
		rt["retry_left"] = float(rt.get("retry_left", 0.0)) - dt_cap
		var home: Vector2 = Grid.cell_center(Vector2i(home_id % 128, home_id / 128)) if home_id >= 0 else pos
		if home == Vector2.INF:
			home = pos
		# 물가 종: 집은 가장 가까운 물가. 물에서 벗어나 있으면(옛 저장, 새 무리) 그리로 옮긴다
		var wet_at: Vector2 = Vector2.INF
		if p.has("shore") and not _step_arr.is_empty():
			_build_shore()
			var found_shore: Array = _shore_near(home)
			if not found_shore.is_empty():
				home = found_shore[0]
				wet_at = found_shore[1]
				if pos.distance_to(wet_at) > 30.0:
					pos = home
					rt["wander_target"] = home
		var wander: Vector2 = rt.get("wander_target", pos) if rt.get("wander_target", pos) is Vector2 else pos
		if wet_at != Vector2.INF and (wander.distance_to(wet_at) > 30.0):
			wander = home
			rt["wander_target"] = wander
		if wet_at == Vector2.INF and wander == pos and pos.distance_to(home) <= 80.0:
			var ang: float = float(aid % 8) * TAU / 8.0
			wander = home + Vector2(cos(ang), sin(ang)) * 40.0
			rt["wander_target"] = wander
		var active_now: bool = _is_active(sid, minute, rt, src) or (p.has("shore") and float(weather.get("rain_mm_h", 0.0)) > 0.0)
		var active_changed: bool = rt.has("active_prev") and bool(rt.get("active_prev", true)) != active_now
		rt["active_prev"] = active_now
		var arrived: bool = pos.distance_squared_to(wander) <= 1.0
		var blocked: bool = _is_forbidden(wander, loco, minute, weather)
		var wander_stopped: bool = bool(rt.get("stopped", false))
		var need_pick: bool = active_now and float(rt.get("retry_left", 0.0)) <= 0.0 and (arrived or blocked or wander_stopped)
		var found: bool = false
		if need_pick:
			rt["wp_idx"] = int(rt.get("wp_idx", 0)) + 1
			var rng: RandomNumberGenerator = RandomNumberGenerator.new()
			rng.seed = hash([aid, int(rt["wp_idx"]), _seed_value])
			for attempt: int in range(12):
				var reach: float = rng.randf_range(20.0, 40.0) if wet_at == Vector2.INF else rng.randf_range(1.5, 6.0)
				var cand: Vector2 = home + Vector2.from_angle(rng.randf_range(0.0, TAU)) * reach
				if cand.distance_to(pos) > 1.0 and not _is_forbidden(cand, loco, minute, weather):
					wander = cand
					rt["wander_target"] = wander
					found = true
					break
			if not found and wet_at == Vector2.INF:
				var bases: Array[Vector2] = [home, pos]
				var radii: Array[float] = [24.0, 32.0, 40.0, 48.0, 60.0, 72.0, 80.0]
				for base: Vector2 in bases:
					for radius: float in radii:
						for idx: int in range(16):
							var a: float = float(aid % 8) * TAU / 8.0 + float(idx) * TAU / 16.0
							var cand2: Vector2 = base + Vector2(cos(a), sin(a)) * radius
							if cand2.distance_to(pos) > 1.0 and not _is_forbidden(cand2, loco, minute, weather):
								wander = cand2
								rt["wander_target"] = wander
								found = true
								break
						if found:
							break
					if found:
						break
			rt["retry_left"] = interval
		var force_decide: bool = bool(rt.get("force_decide", false))
		if force_decide:
			rt["timer"] = 0.0
			rt["force_decide"] = false
		if found or active_changed:
			rt["timer"] = 0.0
		if float(rt.get("timer", 0.0)) <= 0.0:
			var threats: Array = []
			for k_pred: int in range(pred_pos.size()):
				if pos.distance_to(pred_pos[k_pred]) > PREDATOR_THREAT_RANGE_M or pred_id[k_pred] == aid:
					continue
				if sid in (pred_prey[k_pred] as Array):
					threats.append({"position": pred_pos[k_pred], "id": pred_id[k_pred]})
			var decide_agent: Dictionary = {"position": pos, "home": home, "speed_mps": 3.0, "hunger": float(src.get("hunger", 0.0)), "stamina": 1.0, "is_predator": is_pred, "is_active_hour": active_now, "eat_range_m": 2.0, "threat_range_m": PREDATOR_THREAT_RANGE_M, "sense_range_m": 40.0, "home_range_m": 80.0, "wander_target": wander}
			var skip_ids: Array = rt.get("food_skip", []) if rt.get("food_skip", []) is Array else []
			var allowed_food: Array = []
			var raw_food: Variant = src.get("food_sources", [])
			if raw_food is Array and active_now and float(src.get("hunger", 0.0)) >= Agents.HUNGER_THRESHOLD:
				for food_v: Variant in (raw_food as Array):
					if food_v is Dictionary and skip_ids.has((food_v as Dictionary).get("id", null)):
						continue
					allowed_food.append(food_v)
			rt["decision"] = Agents.decide(decide_agent, allowed_food, threats, grid_override)
			_decide_count += 1
			rt["timer"] = interval if bool(rt.get("phased", false)) else interval * float(1 + posmod(aid, 10)) / 10.0
			rt["phased"] = true
		var decision: Dictionary = rt.get("decision", {})
		if decision.is_empty():
			decision = {"action": "WANDER", "target": wander, "target_id": null, "can_eat": false, "distance_to_target": pos.distance_to(wander)}
		var action: String = String(decision.get("action", "WANDER"))
		var target: Vector2 = decision.get("target", pos) if decision.get("target", pos) is Vector2 else pos
		var desired: float = _desired_speed(p, loco, action)
		if action == "FLEE" and wet_at != Vector2.INF:
			decision = decision.duplicate()
			decision["target"] = wet_at
			target = wet_at
		# 개구리: 짧게 뛰고 오래 앉는다
		var sitting: bool = false
		if p.has("hop_s") and action != "FLEE" and action != "REST":
			var clock: float = float(rt.get("hop_clock", float(posmod(aid, 11)) * 0.5)) + dt_cap
			rt["hop_clock"] = clock
			sitting = fposmod(clock, float(p["hop_s"]) + float(p["sit_s"])) >= float(p["hop_s"])
			if sitting:
				desired = 0.0
		var cur_speed: float = float(rt.get("speed_mps", 0.0)) + clampf(desired - float(rt.get("speed_mps", 0.0)), -4.0 * dt_cap, 4.0 * dt_cap)
		rt["speed_mps"] = cur_speed
		var heading: float = float(rt.get("heading", 0.0))
		var turn_rate: float = clampf(18.0 / maxf(cur_speed, 4.0), 0.9, 4.5)
		if target != pos and action != "REST":
			var delta: float = wrapf((target - pos).angle() - heading, -PI, PI)
			heading += clampf(delta, -turn_rate * dt_cap, turn_rate * dt_cap)
		rt["heading"] = heading
		var new_pos: Vector2 = pos
		var adv_ate: bool = false
		var adv_hunger: float = float(src.get("hunger", 0.0))
		var already_forbidden: bool = dt_cap > 0.0 and _is_forbidden(pos, loco, minute, weather)
		if already_forbidden:
			if loco == "land":
				new_pos = _escape_land(pos, cur_speed * dt_cap, minute, weather)
			else:
				new_pos = _escape_open(pos, loco, cur_speed * dt_cap, minute, weather)
		else:
			var step_len: float = cur_speed * dt_cap
			if action != "REST":
				step_len = minf(step_len, pos.distance_to(target))
			new_pos = pos + Vector2.from_angle(heading) * step_len
			adv_ate = (action == "GRAZE" or action == "CHASE") and new_pos.distance_to(target) <= 2.0
			adv_hunger = maxf(0.0, clampf(float(src.get("hunger", 0.0)), 0.0, 1.0) - 0.35) if adv_ate else float(src.get("hunger", 0.0))
			if new_pos != pos and _is_forbidden(new_pos, loco, minute, weather):
				var sx: Vector2 = Vector2(new_pos.x, pos.y)
				var sy: Vector2 = Vector2(pos.x, new_pos.y)
				if not _is_forbidden(sx, loco, minute, weather):
					new_pos = sx
				elif not _is_forbidden(sy, loco, minute, weather):
					new_pos = sy
				else:
					new_pos = pos
		rt["prev_action"] = action
		var ate: bool = adv_ate and new_pos.distance_to(target) <= 2.0
		var wander_stuck_now: bool = not sitting and action == "WANDER" and dt_cap > 0.0 and new_pos == pos
		var food_stuck: bool = not sitting and (action == "GRAZE" or action == "CHASE") and dt_cap > 0.0 and new_pos == pos and not ate
		var stuck_time: float = float(rt.get("stuck_time", 0.0))
		if food_stuck:
			stuck_time += dt_cap
		else:
			stuck_time = 0.0
		var skipped_now: bool = false
		if stuck_time > 0.5:
			var skip_ids2: Array = rt.get("food_skip", []) if rt.get("food_skip", []) is Array else []
			var blocked_id: Variant = decision.get("target_id", null)
			if blocked_id != null and not skip_ids2.has(blocked_id):
				skip_ids2.append(blocked_id)
			rt["food_skip"] = skip_ids2
			rt["force_decide"] = true
			rt["timer"] = 0.0
			stuck_time = 0.0
			skipped_now = true
		rt["stuck_time"] = stuck_time
		rt["stopped"] = wander_stuck_now or skipped_now
		if ate:
			rt["force_decide"] = true
			rt["timer"] = 0.0
		var y: float = _snap_y(new_pos, p, loco, minute, weather)
		if loco == "land":
			var cs: Vector3 = _cell_sample(new_pos, minute, weather)
			if cs.y > 0.2:
				y = cs.x - 0.02
		var out: Dictionary = src.duplicate()
		var p3: Vector3 = Vector3(new_pos.x, y, new_pos.y)
		out["position"] = new_pos
		out["position_3d"] = p3
		out["y"] = p3.y
		out["heading"] = heading
		out["speed_mps"] = cur_speed
		out["action"] = action
		out["moved_distance"] = pos.distance_to(new_pos)
		out["delta"] = new_pos - pos
		out["hunger"] = adv_hunger if ate else float(src.get("hunger", 0.0))
		out["ate"] = ate
		result.append(out)
	var keys: Array = _runtime.keys()
	for k: Variant in keys:
		if not seen.has(int(k)):
			_runtime.erase(k)
	return result

func get_state() -> Dictionary:
	var rt_out: Dictionary = {}
	for k in _runtime.keys():
		var r: Dictionary = (_runtime[k] as Dictionary).duplicate(true)
		if r.has("wander_target") and r["wander_target"] is Vector2:
			var v: Vector2 = r["wander_target"]
			r["wander_target"] = [v.x, v.y]
		rt_out[str(k)] = r
	return {"decide_hz": _decide_hz, "decide_count": _decide_count, "seed": _seed_value, "runtime": rt_out}

func restore(state: Dictionary) -> bool:
	if not state.has("decide_hz") or not state.has("decide_count") or not state.has("runtime"):
		return false
	if not (state["runtime"] is Dictionary):
		return false
	var hz: float = _num(state["decide_hz"], -1.0)
	if hz < 5.0 or hz > 10.0:
		return false
	_decide_hz = hz
	_decide_count = int(state["decide_count"])
	_seed_value = int(state.get("seed", 0))
	_runtime.clear()
	for k in (state["runtime"] as Dictionary).keys():
		var r: Dictionary = ((state["runtime"] as Dictionary)[k] as Dictionary).duplicate(true)
		if r.has("wander_target") and r["wander_target"] is Array and (r["wander_target"] as Array).size() >= 2:
			r["wander_target"] = Vector2(_num((r["wander_target"] as Array)[0]), _num((r["wander_target"] as Array)[1]))
		_runtime[int(k)] = r
	_cache_valid = false
	_cell_cache.clear()
	return true

func _is_active(sid: String, minute: int, rt: Dictionary, src: Dictionary) -> bool:
	if not rt.has("scheduled"):
		rt["scheduled"] = src.has("hunger") or src.has("food_sources")
	if not bool(rt.get("scheduled", false)):
		return true
	var profile: Dictionary = _profile(sid)
	if profile.is_empty():
		return true
	var windows: Variant = profile.get("active_hours", null)
	if not (windows is Array) or (windows as Array).is_empty():
		return true
	var hour: float = float(posmod(minute, 1440)) / 60.0
	for window_v: Variant in (windows as Array):
		if window_v is Array and (window_v as Array).size() >= 2:
			var start: float = float((window_v as Array)[0])
			var end: float = float((window_v as Array)[1])
			if hour >= start and hour < end:
				return true
	return false

func _escape_land(pos: Vector2, distance: float, minute: int, weather: Dictionary) -> Vector2:
	if distance <= 0.0:
		return pos
	var cur_depth: float = _cell_sample(pos, minute, weather).y
	var cur_slope: float = _slope_fast(pos)
	var cur_excess: float = maxf(0.0, cur_depth - 0.2) + maxf(0.0, cur_slope - MAX_CLIFF_SLOPE)
	if cur_excess <= 0.0:
		return pos
	var depth_limit: float = maxf(cur_depth, 0.2)
	var slope_limit: float = maxf(cur_slope, MAX_CLIFF_SLOPE)
	var best_dir: Vector2 = Vector2.ZERO
	var best_excess: float = cur_excess
	var dirs: Array[Vector2] = [Vector2(1.0, 0.0), Vector2(-1.0, 0.0), Vector2(0.0, 1.0), Vector2(0.0, -1.0)]
	for dir: Vector2 in dirs:
		var half_pt: Vector2 = pos + dir * (_step_cs * 0.5)
		var full_pt: Vector2 = pos + dir * _step_cs
		if _cell_sample(half_pt, minute, weather).y > depth_limit or _slope_fast(half_pt) > slope_limit:
			continue
		if _cell_sample(full_pt, minute, weather).y > depth_limit or _slope_fast(full_pt) > slope_limit:
			continue
		var dest: Vector2 = pos + dir * distance
		if _cell_sample(dest, minute, weather).y > depth_limit or _slope_fast(dest) > slope_limit:
			continue
		var half_excess: float = maxf(0.0, _cell_sample(half_pt, minute, weather).y - 0.2) + maxf(0.0, _slope_fast(half_pt) - MAX_CLIFF_SLOPE)
		var full_excess: float = maxf(0.0, _cell_sample(full_pt, minute, weather).y - 0.2) + maxf(0.0, _slope_fast(full_pt) - MAX_CLIFF_SLOPE)
		var probe_excess: float = minf(half_excess, full_excess)
		if probe_excess < cur_excess and probe_excess < best_excess:
			best_excess = probe_excess
			best_dir = dir
	if best_dir == Vector2.ZERO:
		return pos
	return pos + best_dir * distance

func _escape_open(pos: Vector2, loco: String, distance: float, minute: int, weather: Dictionary) -> Vector2:
	if distance <= 0.0:
		return pos
	var gx: int = floori((pos.x + _step_half) / _step_cs)
	var gy: int = floori((pos.y + _step_half) / _step_cs)
	var best_center: Vector2 = Vector2.ZERO
	var best_dist: float = -1.0
	for dx: int in range(-1, 2):
		for dy: int in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var nx: int = gx + dx
			var ny: int = gy + dy
			if nx < 0 or ny < 0 or nx >= _step_n or ny >= _step_n:
				continue
			var center: Vector2 = Vector2((float(nx) + 0.5) * _step_cs - _step_half, (float(ny) + 0.5) * _step_cs - _step_half)
			if _is_forbidden(center, loco, minute, weather):
				continue
			var dist: float = pos.distance_to(center)
			if best_dist < 0.0 or dist < best_dist:
				best_dist = dist
				best_center = center
	if best_dist < 0.0:
		return pos
	if best_dist <= distance:
		return best_center
	return pos + (best_center - pos) * (distance / best_dist)
