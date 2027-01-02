# file: ecology/wander.gd
extends RefCounted

const Grid := preload("res://core/grid.gd")
const Water := preload("res://world/water.gd")
const Agents := preload("res://ecology/agents.gd")
const FleeCover := preload("res://ecology/flee_cover.gd")

const DECIDE_HZ := 6.0
const MAX_CLIFF_SLOPE := 0.85
const DEFAULT_TURN_RATE := 4.5
const PREDATOR_THREAT_RANGE_M := 22.0
const WET_M := 0.1  # 땅 동물이 발을 들이지 않는 실제 수심(물낯 - 그 자리 보이는 땅)
const NO_WATER := -1000000000.0
const FISH_M := 0.12  # 물고기가 헤엄칠 수 있는 실제 수심(그림은 8cm 아래면 띄우지 못한다)
const SPECIES_PROFILES := {
	"A01": {"loco": "air", "walk": 0.0, "run": 0.0, "fly": 3.5, "swim": 0.0, "rest_min": 4.0, "rest_max": 12.0, "flight_y": 25.0, "predator": false, "prey": [], "active_hours": [[9, 17]]},
	"A02": {"wary": true, "back": 3.2, "dash": 6.0, "shy": [4.0, 2.0, 5.0],"loco": "air", "walk": 0.0, "run": 0.0, "fly": 0.5, "swim": 0.0, "rest_min": 3.0, "rest_max": 10.0, "flight_y": 1.2, "predator": false, "prey": [], "active_hours": [[19, 22]]},
	"A03": {"wary": true, "back": 5.5, "dash": 8.0, "shy": [7.0, 4.0, 6.0],"loco": "land", "walk": 0.8, "run": 1.6, "fly": 0.0, "swim": 0.0, "rest_min": 5.0, "rest_max": 15.0, "flight_y": 0.0, "predator": false, "prey": [], "active_hours": [[6, 18]]},
	"A04": {"wary": true, "shy": [7.0, 5.0, 4.0], "loco": "water", "walk": 0.0, "run": 0.0, "fly": 0.0, "swim": 2.2, "rest_min": 4.0, "rest_max": 10.0, "flight_y": 0.0, "predator": false, "prey": [], "active_hours": [[6, 20]]},
	"A05": {"wary": true, "hide": true, "back": 10.0, "dash": 14.0, "shy": [19.0, 7.0, 8.0],"loco": "land", "walk": 1.4, "run": 6.0, "fly": 0.0, "swim": 0.0, "rest_min": 5.0, "rest_max": 15.0, "flight_y": 0.0, "predator": false, "prey": [], "active_hours": [[16, 24], [0, 9]]},
	"A06": {"wary": true, "cover": true, "bound": 3.8,"back": 5.0, "dash": 12.0, "shy": [10.0, 4.0, 6.0],"loco": "land", "walk": 2.5, "run": 4.0,"fly": 0.0, "swim": 0.0, "rest_min": 5.0, "rest_max": 16.0, "flight_y": 0.0, "predator": false, "prey": [], "active_hours": [[5, 11], [15, 19]]},
	"A07": {"wary": true, "back": 3.5, "dash": 12.0, "shy": [5.0, 2.0, 10.0],"loco": "land", "walk": 0.5, "run": 1.15, "fly": 0.0, "swim": 0.0, "rest_min": 5.0, "rest_max": 14.0, "flight_y": 0.0, "predator": true, "prey": ["A01", "A02"], "active_hours": [[9, 21]], "shore": true, "hop_s": 1.5, "sit_s": 4.0},
	"A08": {"loco": "air", "walk": 0.0, "run": 0.0, "fly": 11.0, "swim": 0.0, "rest_min": 4.0, "rest_max": 11.0, "flight_y": 30.0, "predator": true, "prey": ["A03", "A04", "A07"], "active_hours": [[6, 18]]},
	"A09": {"wary": true, "back": 10.0, "dash": 9.0, "shy": [14.0, 0.0, 5.0],"loco": "land", "walk": 1.1, "run": 10.0, "fly": 0.0, "swim": 0.0, "rest_min": 6.0, "rest_max": 18.0, "flight_y": 0.0, "predator": true, "prey": ["A05", "A06"], "active_hours": [[17, 24], [0, 8]]},
	"A10": {"loco": "air", "walk": 0.0, "run": 0.0, "fly": 11.0, "swim": 0.0, "rest_min": 4.0, "rest_max": 12.0, "flight_y": 28.0, "predator": true, "prey": ["A05", "A06"], "active_hours": [[5, 19]]},
}

var _decide_hz: float = DECIDE_HZ
var _decide_count: int = 0
var _shore_stale: bool = true
var _seed_value: int = 0
# Rust 판(native\animals)이 있으면 계산과 runtime 을 그쪽이 맡는다. 없거나 못 읽히면 이 파일의 GDScript 로 돈다.
# runtime 은 밖에서 _runtime 을 읽는 순간 사전으로 돌려받고, 다음 step 에 다시 넘긴다(저장 모양은 그대로)
const RUST_CLASS := &"BionAnimals"
static var use_rust := true  # 두 판을 견줄 때만 끈다
static var _told := false  # 어느 판인지 로그에 한 번만 찍는다
var _rs: Object = null
var _rs_live: bool = false
var _rs_wait: bool = false  # 아직 안 만듦
static var off_main := false  # 불러오는 화면의 뒤 스레드에서 짓는 동안 참(main_boot). 거기서 Rust 를 만들거나 부르면 게임이 죽는다
var _runtime: Dictionary = {}:
	get:
		if _rs_live:
			_rs_live = false
			_runtime = _rs.export_runtime()
		return _runtime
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
var _ground := Callable()  # 보이는 땅 높이(world.height_at). 없으면 옛 칸 수심으로 잰다
var _flee: RefCounted = null
var _corners: Dictionary = {}  # 보이는 땅의 4m 꼭짓점 높이(한 번만 묻는다)
var _dry: bool = false  # 지금 옮기는 동물이 물을 피하는 땅 동물인가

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

func _init() -> void:
	_rs_wait = use_rust and ClassDB.class_exists(&"BionAnimals")
	_make_rust()

func _make_rust() -> void:
	if off_main:
		return
	if _rs_wait:
		_rs_wait = false
		_rs = ClassDB.instantiate(&"BionAnimals")
		_rs.configure(SPECIES_PROFILES)
		_hook_rust()
	if not _told:
		_told = true
		print("animals: Rust version (BionAnimals)" if _rs != null else "animals: gdscript version")

## main 이 보이는 땅과 숨을 곳을 알려 준다
func set_world(ground: Callable, cover: Callable) -> void:
	_ground = ground
	_corners.clear()
	_flee = FleeCover.new()
	_flee.set("cover", cover)
	_hook_rust()

func has_world() -> bool:
	return _ground.is_valid()

func _hook_rust() -> void:
	if _rs != null and _flee != null and _rs.has_method("set_hooks"):
		_rs.set_hooks(_ground, Callable(_flee, "step"))

## 그 자리를 덮는 물낯 높이. 칸 가운데가 뭍이어도 곁에 바다가 있으면 낮은 땅은 잠긴다
static func water_level(pos: Vector2, minute: int, weather: Dictionary, ways: Dictionary) -> float:
	var n: int = int(ways.get("size", 128))
	var cs: float = float(ways.get("cell_size", 16.0))
	var gx: int = floori((pos.x + float(n) * cs * 0.5) / cs)
	var gy: int = floori((pos.y + float(n) * cs * 0.5) / cs)
	var tide: float = Water.tide_height(minute)
	if gx < 0 or gy < 0 or gx >= n or gy >= n:
		return tide
	if Water.unified and ways.has("heights"):
		var drawn: Dictionary = Water.surface_at(pos, minute, weather, ways)
		return float(drawn["y"]) if not drawn.is_empty() else NO_WATER
	if not ways.has("ocean_mask") or not ways.has("coast_mask") or not ways.has("lake_mask") or not ways.has("river_mask") or not ways.has("wetland_mask") or not ways.has("river_surface"):
		return NO_WATER
	var id: int = gy * n + gx
	var ocean: PackedByteArray = ways["ocean_mask"]
	var coast: PackedByteArray = ways["coast_mask"]
	var inter: Variant = ways.get("intertidal_mask", null)
	if ocean[id] == 1:
		return tide
	if (ways["lake_mask"] as PackedByteArray)[id] == 1 or (ways["river_mask"] as PackedByteArray)[id] == 1:
		return float((ways["river_surface"] as PackedFloat32Array)[id])
	var salt: bool = false
	for dy: int in range(-1, 2):
		for dx: int in range(-1, 2):
			var x: int = gx + dx
			var y: int = gy + dy
			if x < 0 or y < 0 or x >= n or y >= n:
				continue
			var k: int = y * n + x
			if ocean[k] == 1 or coast[k] == 1 or (inter is PackedByteArray and k < (inter as PackedByteArray).size() and (inter as PackedByteArray)[k] == 1):
				salt = true
	if (ways["wetland_mask"] as PackedByteArray)[id] == 1:
		var rain: float = maxf(0.0, float(weather.get("rain_mm_h", 0.0)))
		if not is_finite(rain):
			rain = 0.0
		var wet: float = 0.25 + clampf(rain * 0.015, 0.0, 0.35)
		return maxf(wet, tide) if salt else wet
	return tide if salt else NO_WATER

func _depth_at(pos: Vector2, minute: int, weather: Dictionary) -> float:
	var level: float = water_level(pos, minute, weather, _step_waterways)
	if level <= NO_WATER:
		return 0.0
	return maxf(0.0, level - _feet(pos))

func _corner(ix: int, iz: int) -> float:
	var key: int = iz * 100000 + ix
	var h: Variant = _corners.get(key)
	if h == null:
		h = float(_ground.call(Vector2(float(ix) * 4.0 - 1024.0, float(iz) * 4.0 - 1024.0)))
		_corners[key] = h
	return h

## world.height_at 과 같은 삼각형 위의 높이
func _feet(pos: Vector2) -> float:
	var gx: float = clampf((float(pos.x) + 1024.0) / 4.0, 0.0, 512.0)
	var gz: float = clampf((float(pos.y) + 1024.0) / 4.0, 0.0, 512.0)
	var ix: int = mini(int(gx), 511)
	var iz: int = mini(int(gz), 511)
	var fx: float = gx - float(ix)
	var fz: float = gz - float(iz)
	var b: float = _corner(ix + 1, iz)
	var c: float = _corner(ix, iz + 1)
	if fx + fz <= 1.0:
		var a: float = _corner(ix, iz)
		return a + (b - a) * fx + (c - a) * fz
	var d: float = _corner(ix + 1, iz + 1)
	return d + (c - d) * (1.0 - fx) + (b - d) * (1.0 - fz)

## 물에 든 땅 동물이 나갈 쪽: 가까운 거리부터 여덟 갈래에서 마른 곳(그중 집에 가까운 쪽), 없으면 가장 얕은 쪽
func _shallow_dir(pos: Vector2, home: Vector2, minute: int, weather: Dictionary) -> Vector2:
	var low_dir: Vector2 = Vector2.ZERO
	var low: float = _depth_at(pos, minute, weather)
	for radius: float in [2.0, 6.0, 16.0, 48.0]:
		var best: Vector2 = Vector2.ZERO
		var best_home: float = INF
		for k: int in range(8):
			var dir: Vector2 = Vector2.from_angle(float(k) * TAU / 8.0)
			var at: Vector2 = pos + dir * radius
			if _slope_fast(at) > MAX_CLIFF_SLOPE:
				continue
			var depth: float = _depth_at(at, minute, weather)
			if depth <= WET_M and at.distance_to(home) < best_home:
				best_home = at.distance_to(home)
				best = dir
			if depth < low:
				low = depth
				low_dir = dir
		if best != Vector2.ZERO:
			return best
	if low_dir != Vector2.ZERO:
		return low_dir
	return (home - pos).normalized()

# Rust 쪽에 지금 runtime 을 넘기고 그 객체를 돌려준다. 없으면 null
func rust_core() -> Object:
	if off_main:
		return null
	if _rs_wait:
		_make_rust()
	if _rs != null and not _rs_live:
		_rs.import_runtime(_runtime)
		_rs_live = true
	return _rs

# Rust 가 실패하면 상태를 돌려받고 GDScript 로 계속한다
func drop_rust() -> void:
	if _rs == null:
		return
	var kept: Dictionary = _runtime
	_rs = null
	_runtime = kept
	push_warning("BionAnimals 가 실패해 gdscript 판으로 돌아감")

func setup(seed_value: int = 0, decide_hz: float = DECIDE_HZ) -> void:
	_seed_value = seed_value
	_decide_hz = clampf(decide_hz if is_finite(decide_hz) else DECIDE_HZ, 5.0, 10.0)
	_decide_count = 0
	if _rs != null:
		_rs.setup()
	_rs_live = false
	_runtime.clear()
	_cache_valid = false
	_cell_cache.clear()
	_shore_stale = true
	if _flee != null:
		_flee.clear()

func reset() -> void:
	_decide_count = 0
	if _rs != null:
		_rs.reset()
	_rs_live = false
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
		# 새 물이면 그려지는 물에서 읽는다. 마른 물·습지 종류는 칸 표지로 가린다(native\animals 와 같다)
		var w: Dictionary = _wet_cell(id) if Water.unified else Water.water_at_cell(id, 720, {}, _step_waterways)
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

func _wet_cell(id: int) -> Dictionary:
	var w: Dictionary = Water.water_at(_cell_xz(id), 720, {}, _step_waterways)
	var kind: String = "OCEAN"
	for pair: Array in [["lake_mask", "LAKE"], ["river_mask", "RIVER"], ["wetland_mask", "WETLAND"]]:
		var mask: PackedByteArray = _step_waterways.get(pair[0], PackedByteArray())
		if id < mask.size() and mask[id] == 1:
			kind = pair[1]
			break
	return {"kind": kind, "depth": w.get("depth", 0.0)}

## 러스트 판이 칸 깊이를 보이는 땅에서 재도록 칸 가운데의 땅 높이를 넘긴다
static func cell_floors(waterways: Dictionary) -> PackedFloat64Array:
	var n: int = int(waterways.get("size", 128))
	var cs: float = float(waterways.get("cell_size", 16.0))
	var ground: Variant = waterways.get("ground")
	var heights: PackedFloat32Array = waterways.get("heights", PackedFloat32Array())
	var out := PackedFloat64Array()
	out.resize(n * n)
	for id: int in n * n:
		var at: Vector2 = Vector2(float(id % n) + 0.5, float(id / n) + 0.5) * cs - Vector2.ONE * (float(n) * cs * 0.5)
		if ground is Callable and (ground as Callable).is_valid():
			out[id] = float((ground as Callable).call(at))
		elif id < heights.size():
			out[id] = heights[id]
	return out

func _cell_sample(pos: Vector2, minute: int, weather: Dictionary) -> Vector3:
	var n: int = _step_n
	var gx: int = floori((pos.x + _step_half) / _step_cs)
	var gy: int = floori((pos.y + _step_half) / _step_cs)
	if gx < 0 or gy < 0 or gx >= n or gy >= n:
		return Vector3(0.0, 0.0, 0.0)
	var id: int = gy * n + gx
	if _cell_cache.has(id):
		return _cell_cache[id]
	var w: Dictionary = Water.water_at(_cell_xz(id), minute, weather, _step_waterways) if Water.unified else Water.water_at_cell(id, minute, weather, _step_waterways)
	var v: Vector3 = Vector3(_num(w.get("surface_y", 0.0), 0.0), maxf(0.0, _num(w.get("depth", 0.0), 0.0)), 0.0)
	_cell_cache[id] = v
	return v

func _is_forbidden(pos: Vector2, loco: String, minute: int, weather: Dictionary) -> bool:
	if loco == "air":
		return false
	if loco == "water":
		# 칸 가운데가 아니라 그 자리의 물낯과 땅. 칸 값으로는 물가 둔덕 속(땅 4m 아래)도 물이었다
		if _ground.is_valid():
			return _depth_at(pos, minute, weather) <= FISH_M
		return _cell_sample(pos, minute, weather).y <= 0.15
	if _slope_fast(pos) > MAX_CLIFF_SLOPE:
		return true
	if loco == "land":
		if _dry and _ground.is_valid():
			return _depth_at(pos, minute, weather) > WET_M
		return _cell_sample(pos, minute, weather).y > 0.2
	return false

func _snap_y(pos: Vector2, p: Dictionary, loco: String, minute: int, weather: Dictionary) -> float:
	var gy: float = _bilinear_fast(pos)
	var s: Vector3 = _cell_sample(pos, minute, weather)
	var sy: float = s.x
	if loco == "air":
		# 마른 칸의 sy 는 칸 높이라 칸 경계에서 몇 m 튄다. 물이 있을 때만 물낯을 본다
		return (maxf(gy, sy) if s.y > 0.0 else gy) + float(p.get("flight_y", 0.0))
	if loco == "water":
		if _ground.is_valid():
			var level: float = water_level(pos, minute, weather, _step_waterways)
			var bed: float = _feet(pos)
			if level <= NO_WATER:
				return bed
			if level - bed <= FISH_M:  # 뭍에 걸린 물고기: 물 쪽으로 가는 동안 땅에 올라 보이지 않게
				return minf(level - 0.02, bed)
			return bed + 0.08 if level - 0.05 >= bed + 0.08 else level - 0.02
		if s.y <= 0.15:
			return gy
		if sy - 0.05 >= gy + 0.08:
			return gy + 0.08
		return sy - 0.02
	if loco == "amphibious" and s.y > 0.2:
		return sy - 0.02
	# 뭍 동물은 그려지는 땅(4m 삼각형)에 선다
	if loco == "land" and _ground.is_valid():
		return _feet(pos)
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

var _sense: Dictionary = {}

func set_sense(sense: Dictionary) -> void:
	_sense = sense

func step(agents: Array, dt: float, waterways: Dictionary = {}, minute: int = 0, weather: Dictionary = {}, grid_override: Dictionary = {}) -> Array:
	_ensure_cache(minute, weather, waterways)
	_step_waterways = waterways
	if Water.unified and waterways.has("heights") and not waterways.has("water_corners"):
		waterways["water_corners"] = Water.corner_field(waterways)
	if Water.unified and waterways.has("heights") and not waterways.has("water_floor"):
		waterways["water_floor"] = cell_floors(waterways)
	_step_n = int(waterways.get("size", 128)) if int(waterways.get("size", 128)) > 0 else 128
	_step_cs = maxf(1.0, _num(waterways.get("cell_size", 16.0), 16.0))
	_step_half = float(_step_n) * _step_cs * 0.5
	var hv: Variant = waterways.get("heights", null)
	_step_arr = hv if hv is PackedFloat32Array else PackedFloat32Array()
	if _ground.is_valid():
		agents = _hares_ashore(agents, minute, weather)
	var core: Object = rust_core()
	if core != null:
		var fast: Array = core.step(agents, dt, waterways, minute, weather, _held, _seed_value, _decide_hz)
		_decide_count += int(core.take_decides())
		if not fast.is_empty() or agents.is_empty():
			return fast
		drop_rust()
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
		_dry = loco == "land" and not p.has("shore")
		var rt: Dictionary = _runtime.get(aid, {})
		if rt.is_empty():
			rt = {"timer": 0.0, "heading": 0.0, "speed_mps": 0.0, "decision": {}, "wander_target": pos + Vector2(30.0, 0.0), "wp_idx": 0, "retry_left": 0.0, "stopped": false, "active_prev": true, "force_decide": false, "prev_action": "", "stuck_time": 0.0, "food_skip": []}
			_runtime[aid] = rt
		# 놀란 토끼는 뭍 동물처럼 물을 피한다
		if p.has("hide") and float(rt.get("alert", 0.0)) >= 0.25:
			loco = "land"
			_dry = true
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
			_set_hop(rt, clock)
			sitting = fposmod(clock, float(p["hop_s"]) + float(p["sit_s"])) >= float(p["hop_s"])
			if sitting:
				desired = 0.0
		# 알아챔: 알아채는 종만. 결정은 여기 한 곳에서 한다
		var mind: Dictionary = {}
		var mode: String = ""
		# 성격 있는 종은 40m 안이거나 이미 알아챈 것만 잰다
		if p.has("wary") and not _sense.is_empty() and (not p.has("shy") or rt.has("alert") or pos.distance_to(_sense.get("at", Vector2.ZERO)) <= 40.0):
			mind = _sense
			mode = _notice(rt, pos, dt_cap, mind, minute, weather, p.get("shy", []))
		var accel: float = 4.0
		var covered: Vector3 = Vector3.ZERO
		var hides: bool = mode == "flee" and p.has("cover") and _flee != null
		if hides:
			covered = _flee.step(aid, pos, Vector2(float(rt.get("mind_x", pos.x)), float(rt.get("mind_y", pos.y))), home, dt_cap)
		elif p.has("hide") and not mind.is_empty() and _flee != null:  # 토끼는 달아나지 않을 때도 숨어 있는지 묻는다
			covered = _flee.step(-1 - aid, pos, mind.get("at", Vector2.ZERO), home, dt_cap if mode == "flee" else -dt_cap)
			hides = covered.z >= 0.0
		if hides and covered.z <= 0.0:  # 멈춰서 돌아본다
			mode = "look"
		if mode == "flee":
			action = "FLEE"
			desired = maxf(0.0, float(p["run"]))
			target = _escape_target(pos, rt, loco, minute, weather)
			# 물가 종: 물이 사람 반대쪽이면 물로, 아니면 반대쪽으로 크게 뛴다
			var from: Vector2 = mind.get("at", Vector2.ZERO)
			if wet_at != Vector2.INF and wet_at.distance_to(from) > pos.distance_to(from) + 1.0:
				target = wet_at
			if hides:
				var goal := Vector2(covered.x, covered.y)
				if not _is_forbidden(pos + (goal - pos).limit_length(3.0), loco, minute, weather) and not _is_forbidden(goal, loco, minute, weather):
					target = goal
				desired *= covered.z
			accel = float(p.get("dash", 30.0))
		elif p.has("back") and not (p.has("hide") and hides) and mode == "look" and _backs(rt, pos, mind, float(p["back"])):
			# 더 다가오면 몸을 돌려 빠른 걸음으로 몇 걸음 물러난다
			mode = "back"
			action = "WANDER"
			target = _escape_target(pos, rt, loco, minute, weather)
			# 걷기의 두 배까지, 다만 달리기의 0.6배(걷기가 더 빠르면 걷기)를 넘지 않는다. 청설모가 전력(4m/s)으로 물러나 쫓아도 달아나기가 안 켜졌다
			desired = minf(maxf(0.0, float(p.get("walk", 0.0))) * 2.0, maxf(float(p.get("run", 0.0)) * 0.6, float(p.get("walk", 0.0))))
			accel = 8.0
		elif p.has("back") and mode == "ear" and pos.distance_to(mind.get("at", Vector2.ZERO)) >= _room(p.get("shy", [])):
			# 먹던 것을 멈추고 고개를 든다
			action = "REST"
			desired = 0.0
			accel = 8.0
		elif mode == "look" or (not _sense.is_empty() and _stays(String(src.get("want", "")), action, pos.distance_to(target))):
			action = "REST"
			desired = 0.0
			accel = 40.0
		elif not mind.is_empty() and pos.distance_to(mind.get("at", Vector2.ZERO)) < _room(p.get("shy", [])):
			# 가만히 선 사람은 돌아서 간다
			var by: Vector2 = mind.get("at", Vector2.ZERO)
			target = _escape_target(pos, {"mind_x": by.x, "mind_y": by.y, "heading": rt.get("heading", 0.0)}, loco, minute, weather)
		# 청설모: 고른 덤불 곁으로 걸어가 서서 덤불을 본다(알아채고 돌아보거나 달아날 때는 빼고)
		var face_to: Vector2 = Vector2.INF
		if mode != "flee" and mode != "look" and mode != "back" and not (p.has("back") and mode == "ear") and src.get("bush_stand") is Vector2:
			var stand: Vector2 = src["bush_stand"]
			var left: float = pos.distance_to(stand)
			if left <= 0.3:
				action = "REST"
				desired = 0.0
				accel = 40.0
				face_to = src["bush_at"]
			else:
				target = stand
				if action != "GRAZE":
					action = "WANDER"
				desired = maxf(0.0, float(p.get("walk", 0.0)))
				if left < 3.0:  # 천천히 다가가야 자리를 빙 돌지 않는다
					desired = minf(desired, 0.4 + left)
					accel = 20.0
		# 뒤를 보고 있으면 몸부터 돌린다(사람 쪽으로 몇 걸음 가지 않게)
		var turning: bool = p.has("back") and (mode == "flee" or mode == "back") and target != pos
		if turning and absf(wrapf((target - pos).angle() - float(rt.get("heading", 0.0)), -PI, PI)) > 1.6:
			desired *= 0.25
		# 청설모는 미끄러지듯 가지 않는다: 두세 번 뛰고 멈춰 고개를 든 뒤 다시 간다
		var paused: bool = false
		if p.has("bound") and mode != "flee" and mode != "look" and mode != "back" and action != "REST" and desired >= float(p["walk"]):
			var clock: float = float(rt.get("hop_clock", float(posmod(aid, 11)) * 0.31)) + dt_cap
			_set_hop(rt, clock)
			var beat: int = floori(clock / 1.4)
			paused = fposmod(clock, 1.4) >= 0.85 - 0.1 * float(posmod(aid * 3 + beat * 7, 3))
			desired = 0.0 if paused else float(p["bound"])
			accel = 40.0
			sitting = sitting or paused
		var cur_speed: float = float(rt.get("speed_mps", 0.0)) + clampf(desired - float(rt.get("speed_mps", 0.0)), -accel * dt_cap, accel * dt_cap)
		rt["speed_mps"] = cur_speed
		var heading: float = float(rt.get("heading", 0.0))
		var turn_rate: float = clampf(18.0 / maxf(cur_speed, 4.0), 0.9, 4.5)
		if mode == "flee":
			turn_rate = 10.0
		if mode == "back":
			turn_rate = 6.0
		if mode == "look" and not p.has("hide"):  # 토끼는 얼어붙는다
			var watch: Vector2 = Vector2(float(rt.get("mind_x", pos.x)), float(rt.get("mind_y", pos.y)))
			if watch != pos:
				heading += clampf(wrapf((watch - pos).angle() - heading, -PI, PI), -6.0 * dt_cap, 6.0 * dt_cap)
		if face_to != Vector2.INF and face_to != pos:
			heading += clampf(wrapf((face_to - pos).angle() - heading, -PI, PI), -6.0 * dt_cap, 6.0 * dt_cap)
		if target != pos and action != "REST":
			var delta: float = wrapf((target - pos).angle() - heading, -PI, PI)
			heading += clampf(delta, -turn_rate * dt_cap, turn_rate * dt_cap)
		rt["heading"] = heading
		var new_pos: Vector2 = pos
		var adv_ate: bool = false
		var adv_hunger: float = float(src.get("hunger", 0.0))
		var already_forbidden: bool = dt_cap > 0.0 and _is_forbidden(pos, loco, minute, weather)
		if already_forbidden and _dry and _ground.is_valid() and _depth_at(pos, minute, weather) > WET_M:
			# 물에 들어 있으면 쉬던 참이라도 걸어 나온다
			cur_speed = maxf(cur_speed, maxf(0.0, float(p.get("walk", 0.0))))
			rt["speed_mps"] = cur_speed
			var out_dir: Vector2 = _shallow_dir(pos, home, minute, weather)
			if out_dir != Vector2.ZERO:
				heading = out_dir.angle()
				rt["heading"] = heading
			new_pos = pos + out_dir * (cur_speed * dt_cap)
		elif already_forbidden and loco == "water" and _ground.is_valid():
			# 뭍에 걸렸거나 물이 얕아졌다: 쉬던 참이라도 깊은 쪽으로 헤엄친다
			cur_speed = maxf(cur_speed, maxf(0.0, float(p.get("swim", 0.0))) * 0.5)
			rt["speed_mps"] = cur_speed
			new_pos = _deeper(pos, cur_speed * dt_cap, minute, weather)
			if new_pos != pos:
				heading = (new_pos - pos).angle()
				rt["heading"] = heading
		elif already_forbidden:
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
		if not mind.is_empty() and mode == "flee" and dt_cap > 0.0:
			var went: float = pos.distance_to(new_pos)
			var block: float = float(rt.get("block_time", 0.0)) + dt_cap if went < 0.3 * cur_speed * dt_cap or went <= 0.0 else 0.0
			if block >= 0.4:
				rt["detour"] = int(rt.get("detour", 0)) + 1
				block = 0.0
			rt["block_time"] = block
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
			# 보이는 땅을 알면 그 자리의 실제 수심으로 본다. 칸 수심으로는 마른 둔덕이 칸 수면 아래로 덮여 1.58m 파묻혔다
			if _ground.is_valid():
				if _depth_at(new_pos, minute, weather) > 0.2:
					y = water_level(new_pos, minute, weather, _step_waterways) - 0.02
			else:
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
		if _dry and _ground.is_valid():
			out["wet"] = _depth_at(new_pos, minute, weather) > 0.02
		if not mind.is_empty():
			out["alert"] = float(rt.get("alert", 0.0))
			out["mind"] = "ear" if paused and mode == "" else mode  # 멈춘 동안 고개를 든다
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
	if _rs != null:
		_rs.clear_cache()
	_rs_live = false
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

## 멧토끼는 헤엄치지 않는다(t70a). 옛 저장에서 물에 떠 있던 것은 가까운 뭍으로
func _hares_ashore(agents: Array, minute: int, weather: Dictionary) -> Array:
	var out: Array = agents
	for i: int in agents.size():
		var a: Variant = agents[i]
		if not (a is Dictionary) or str((a as Dictionary).get("species_id", "")) != "A05" or not ((a as Dictionary).get("position", null) is Vector2):
			continue
		var pos: Vector2 = (a as Dictionary)["position"]
		if _depth_at(pos, minute, weather) <= 0.2:
			continue
		var land: Vector2 = nearest_dry(pos, func(at: Vector2) -> bool: return _depth_at(at, minute, weather) <= 0.02)
		if land == pos:
			continue
		if out == agents:
			out = agents.duplicate()
		var moved: Dictionary = (a as Dictionary).duplicate()
		moved["position"] = land
		out[i] = moved
	return out

static func nearest_dry(pos: Vector2, dry: Callable) -> Vector2:
	for ring: int in range(1, 41):
		for k: int in 16:
			var at: Vector2 = pos + Vector2.from_angle(TAU * k / 16.0) * (ring * 2.0)
			if dry.call(at):
				return at
	return pos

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

## 물이 없어진 칸(윗강)에 남은 물고기를 가장 가까운 헤엄칠 물로 옮긴다. 16 m 안에 물이 있으면 그대로 두고 헤엄쳐 가게 한다(더 멀면 25 m 아래 강까지 뭍을 지나야 했다)
func rehome_fish(pos: Vector2, waterways: Dictionary, minute: int, weather: Dictionary) -> Vector2:
	if not _ground.is_valid() or not waterways.has("river_mask") or not waterways.has("lake_mask"):
		return pos
	_step_waterways = waterways
	if _depth_at(pos, minute, weather) > FISH_M:
		return pos
	for radius: float in [4.0, 8.0, 16.0]:
		for i: int in range(16):
			if _depth_at(pos + Vector2.from_angle(float(i) * TAU / 16.0) * radius, minute, weather) > FISH_M:
				return pos
	var n: int = int(waterways.get("size", 128))
	var cs: float = float(waterways.get("cell_size", 16.0))
	var rivers: PackedByteArray = waterways["river_mask"]
	var lakes: PackedByteArray = waterways["lake_mask"]
	var best: Vector2 = pos
	var near: float = INF
	for id: int in n * n:
		if rivers[id] != 1 and lakes[id] != 1:
			continue
		var at: Vector2 = (Vector2(id % n, id / n) + Vector2(0.5, 0.5)) * cs - Vector2.ONE * (float(n) * cs * 0.5)
		var far: float = pos.distance_squared_to(at)
		if far < near and _depth_at(at, minute, weather) > FISH_M + 0.08:
			near = far
			best = at
	return best

## 가까운 고리부터 열여섯 방향을 재어, 헤엄칠 물이 처음 나오는 고리의 가장 깊은 쪽으로 한 걸음
func _deeper(pos: Vector2, distance: float, minute: int, weather: Dictionary) -> Vector2:
	for radius: float in [4.0, 8.0, 16.0, 24.0, 32.0, 48.0, 64.0]:
		var best := Vector2.ZERO
		var deepest: float = FISH_M
		for i: int in range(16):
			var dir := Vector2.from_angle(float(i) * TAU / 16.0)
			var depth: float = _depth_at(pos + dir * radius, minute, weather)
			if depth > deepest:
				deepest = depth
				best = dir
		if best != Vector2.ZERO:
			return pos + best * distance
	return pos

## 0~1 알아챔. 0.25 귀, 0.5 멈춰 보기, 0.8 달아나기(1.5초 이상). 돌려주는 값은 "", "ear", "look", "flee"
func _notice(rt: Dictionary, pos: Vector2, dt: float, sense: Dictionary, minute: int, weather: Dictionary, shy: Array) -> String:
	if not rt.has("alert"):
		rt.merge({"alert": 0.0, "mind_x": float(pos.x), "mind_y": float(pos.y), "mind_age": 99.0, "flee_left": 0.0, "detour": 0, "block_time": 0.0})
	var at: Vector2 = sense.get("at", Vector2.ZERO)
	var speed: float = float(sense.get("speed", 0.0))
	var away: float = pos.distance_to(at)
	# 가만히 있으면 절반, 달리면 두 배 거리에서 알아챈다
	var k: float = 2.0 if speed > 4.0 else (0.5 if speed < 0.3 else 1.0)  # 살금살금의 절반 거리는 senses.gd 가 speed 0 으로 알려 준다
	var reach: float = maxf(5.0, float(sense.get("sight", 2.0)) * 2.0) if shy.is_empty() else float(shy[0]) * k * 1.3
	var seen: bool = away < reach and not _hidden(pos, at, minute, weather)
	var level: float = 0.0
	if seen and not shy.is_empty():
		var flee: float = float(shy[1])
		if float(sense.get("still", 0.0)) > float(shy[2]):
			level = 1.0 if flee > 0.0 and away <= 1.2 else 0.0
		elif flee > 0.0 and away <= flee * (3.0 if speed > 4.0 else k):  # 달려들면 더 멀리서 튄다
			level = 1.0
		elif away <= float(shy[0]) * k:
			level = 0.6
		else:
			level = 0.3
	elif seen:
		var vel: Vector2 = sense.get("vel", Vector2.ZERO)
		var closing: float = vel.x * ((pos.x - at.x) / maxf(away, 0.01)) + vel.y * ((pos.y - at.y) / maxf(away, 0.01))
		if away <= 2.0 or (closing > 2.0 and away < 10.0):
			level = 1.0
		elif away < float(sense.get("sight", 2.0)):
			level = 0.6
		elif speed > 0.5:
			level = 0.3
	var noise: float = float(sense.get("noise", 0.0))
	var heard: bool = noise > 0.0 and away <= noise
	if heard:
		# 성격 있는 종은 소리만으로는 달아나지 않고 본다. 큰 포식자는 발소리에 비키지 않는다
		level = maxf(level, 0.9 if shy.is_empty() and speed > 4.0 and away < noise * 0.35 else 0.65)
		if not shy.is_empty() and float(shy[1]) <= 0.0:
			level = minf(level, 0.6)
		# 소리는 한 번만 나도 고개가 번쩍 든다
		if level > float(rt.get("alert", 0.0)):
			rt["alert"] = level
			rt["mind_x"] = at.x
			rt["mind_y"] = at.y
			rt["mind_age"] = 0.0
	if seen and away < 6.0:
		rt["mind_x"] = at.x
		rt["mind_y"] = at.y
	var alert: float = float(rt.get("alert", 0.0))
	if level > 0.0 and level >= alert - 0.05:
		alert = minf(level, alert + dt * 2.5) if level > alert else level
		rt["mind_x"] = at.x
		rt["mind_y"] = at.y
		rt["mind_age"] = 0.0
	else:
		var age: float = float(rt.get("mind_age", 0.0)) + dt
		rt["mind_age"] = age
		if age > 3.0:
			alert = maxf(level, alert - dt * 0.2)
	var fleeing: float = float(rt.get("flee_left", 0.0))
	if fleeing > 0.0:
		fleeing = maxf(0.0, fleeing - dt)
		# 위험이 남아 있으면 더 달리고, 0.3 아래로 2.5초 지나면 경계로 돌아온다
		if level >= 0.3:
			fleeing = maxf(fleeing, 2.5)
		if fleeing == 0.0:
			alert = minf(alert, 0.6)
			rt["mind_age"] = 0.0
	elif alert >= 0.8:
		fleeing = 1.5
		rt["detour"] = 0
		rt["block_time"] = 0.0
	rt["alert"] = alert
	rt["flee_left"] = fleeing
	if fleeing > 0.0:
		return "flee"
	if alert >= 0.5:
		return "look"
	return "ear" if alert >= 0.25 else ""

## 마지막으로 안 사람 자리가 back 거리 안이고 다가오는 중인가
func _backs(rt: Dictionary, pos: Vector2, sense: Dictionary, back: float) -> bool:
	var from: Vector2 = Vector2(float(rt.get("mind_x", pos.x)), float(rt.get("mind_y", pos.y)))
	var away: float = pos.distance_to(from)
	var speed: float = float(sense.get("speed", 0.0))
	var k: float = 2.0 if speed > 4.0 else (0.5 if speed < 0.3 else 1.0)
	if away > back * k or away <= 0.01:
		return false
	var vel: Vector2 = sense.get("vel", Vector2.ZERO)
	return vel.x * ((pos.x - from.x) / away) + vel.y * ((pos.y - from.y) / away) > 0.3

## 땅이 눈높이 선을 가리면 지금 자리를 모른다

func _hidden(pos: Vector2, at: Vector2, minute: int, weather: Dictionary) -> bool:
	if _step_arr.is_empty():
		return false
	var mine: float = _snap_y(pos, {}, "land", minute, weather) + 0.3
	var theirs: float = _snap_y(at, {}, "land", minute, weather) + 1.5
	for i: int in range(1, 6):
		var f: float = float(i) / 6.0
		if _snap_y(pos.lerp(at, f), {}, "land", minute, weather) > lerpf(mine, theirs, f):
			return true
	return false

## 마지막으로 안 자리의 반대쪽부터 몇 갈래를 본다. 막히면 detour 가 다음 갈래로 넘긴다
func _escape_target(pos: Vector2, rt: Dictionary, loco: String, minute: int, weather: Dictionary) -> Vector2:
	var from: Vector2 = Vector2(float(rt.get("mind_x", pos.x - 1.0)), float(rt.get("mind_y", pos.y)))
	var base: float = (pos - from).angle() if pos != from else float(rt.get("heading", 0.0))
	var skip: int = int(rt.get("detour", 0)) % 7
	var turns: Array[float] = [0.0, 0.7, -0.7, 1.4, -1.4, 2.1, -2.1]
	for i: int in range(7):
		var dir: Vector2 = Vector2.from_angle(base + turns[(i + skip) % 7])
		if not _is_forbidden(pos + dir * 3.0, loco, minute, weather) and not _is_forbidden(pos + dir * 8.0, loco, minute, weather):
			return pos + dir * 12.0
	return pos + Vector2.from_angle(base + turns[skip]) * 12.0

## 먹고 쉬고 우는 동안은 선다. 다만 배고파 다른 칸의 먹이로 가는 길은 멈추지 않는다
static func _stays(want: String, action: String, to_food: float) -> bool:
	return want in ["eat", "rest", "call"] and not (action == "GRAZE" and to_food > 12.0)

## 가만히 선 사람을 돌아가는 거리
static func _room(shy: Array) -> float:
	if shy.is_empty():
		return 6.0
	return 8.0 if float(shy[1]) <= 0.0 else clampf(float(shy[1]) * 0.7, 2.5, 6.0)

## Rust 판의 저장 순서(뜀 시계 다음에 알아챔)를 지킨다
static func _set_hop(rt: Dictionary, clock: float) -> void:
	if rt.has("hop_clock") or not rt.has("alert"):
		rt["hop_clock"] = clock
		return
	var later: Dictionary = {}
	for key: String in ["alert", "mind_x", "mind_y", "mind_age", "flee_left", "detour", "block_time"]:
		later[key] = rt[key]
		rt.erase(key)
	rt["hop_clock"] = clock
	rt.merge(later)
