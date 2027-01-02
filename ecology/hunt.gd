# file: ecology/hunt.gd
# 눈에 보이는 사냥. 두 판(GDScript, Rust)의 걸음 뒤에 같이 도는 연출이다: 잡는 쪽과 잡히는 쪽의 자리와 몸짓만 바꾸고
# 마릿수, 장부, 흔적 기록은 건드리지 않는다. 생태계가 사냥을 정하지 않았으면 끝은 언제나 놓침이고,
# 생태계가 곁(60m)에서 잡았다고 적은 때(wildlife_traces 가 hunt_kills 에 넣는다)만 그 자리에서 물고 덤불로 간다.
extends RefCounted

const HUNTER := "A09"
const PREY: Array[String] = ["A05", "A06"]
const SEE_M := 60.0
const CLEAR_M := 9.0  # 사람이 이 안이면 시작하지 않는다
const STOP_M := 8.0  # 사냥 중에 사람이 이 안에 들면 그만둔다
const START_M := 28.0
const LUNGE_M := 6.0
const STALK_MPS := 0.9
const LUNGE_MPS := 9.0
const FLEE_MPS := 7.5
const LOOK_S := 3.0
const REST_S := 90.0


static func apply(wander: RefCounted, activation: RefCounted, moved: Array, store: Dictionary, dt: float, player: Vector2, minute: int, weather: Dictionary, ways: Dictionary) -> void:
	var s: Dictionary = store.get("hunt", {})
	store["hunt"] = s
	var kills: Array = store.get("hunt_kills", [])
	for i: int in range(kills.size() - 1, -1, -1):
		kills[i]["age"] = float(kills[i]["age"]) + dt
		if float(kills[i]["age"]) > 30.0:
			kills.remove_at(i)
	var at: Dictionary = {}
	for i: int in moved.size():
		if moved[i] is Dictionary:
			at[int((moved[i] as Dictionary).get("agent_id", -1))] = i
	if not s.has("phase"):
		s["rest"] = float(s.get("rest", 0.0)) - dt
		var hour: float = float(posmod(minute, 1440)) / 60.0
		if hour < 7.0 or hour >= 18.0:
			return
		if not _start(s, kills, moved, player):
			return
	var h: int = int(s["hunter"])
	var q: int = int(s["prey"])
	if not at.has(h) or (q >= 0 and not at.has(q)):
		_end(s, 20.0)
		return
	var hp: Vector2 = s["hp"]
	var pp: Vector2 = s["pp"]
	if player.distance_to(hp) < STOP_M or (q >= 0 and player.distance_to(pp) < STOP_M):
		_end(s, 20.0)
		return
	s["t"] = float(s["t"]) + dt
	var phase: String = str(s["phase"])
	var t: float = s["t"]
	var hv: float = 0.0
	var pv: float = 0.0
	var lift: float = 0.0
	var head: float = s["head"]
	var ph: float = s["ph"]
	var old_h: Vector2 = hp
	var old_p: Vector2 = pp
	if phase == "stalk":
		var gap: float = hp.distance_to(pp)
		head = (pp - hp).angle()
		hv = STALK_MPS
		var next: Vector2 = _walk(wander, hp, head, hv * dt, minute, weather, ways)
		if next == hp or t > 45.0:
			_end(s, 20.0)
			return
		hp = next
		if gap <= LUNGE_M:
			s["phase"] = "lunge"
			s["t"] = 0.0
			s["from"] = gap
			if q >= 0:  # 잡히는 쪽은 옆으로 비켜 튄다
				ph = (pp - hp).angle() + 1.1 * (1.0 if posmod(q, 2) == 0 else -1.0)
				s["aim"] = pp + (pp - hp).normalized() * 1.0
			else:
				s["aim"] = pp
	elif phase == "lunge":
		var aim: Vector2 = s["aim"]
		var left: float = hp.distance_to(aim)
		hv = LUNGE_MPS
		if left > 0.05:
			head = (aim - hp).angle()
			hp = _walk(wander, hp, head, minf(left, hv * dt), minute, weather, ways)
		lift = 0.55 * sin(PI * clampf(t * LUNGE_MPS / maxf(1.0, float(s["from"]) + 1.0), 0.0, 1.0))
		if q >= 0:
			pv = FLEE_MPS
		if left <= 0.3 or t > 1.5:
			s["t"] = 0.0
			lift = 0.0
			if q >= 0:
				s["phase"] = "miss"
			else:
				s["phase"] = "carry"
				s["bush"] = _bush(wander, hp, player, minute, weather, ways)
	elif phase == "miss":
		hv = maxf(0.0, 4.0 - t * 5.0)
		if hv > 0.0:
			hp = _walk(wander, hp, head, hv * dt, minute, weather, ways)
		else:
			head = _turn(head, (pp - hp).angle(), 3.0 * dt)
		pv = FLEE_MPS if t < 2.0 else 0.0
		if t > LOOK_S:
			_end(s, REST_S)
			return
	else:  # carry
		var bush: Vector2 = s["bush"]
		hv = 0.0 if t < 0.8 else 2.0
		if hv > 0.0:
			head = (bush - hp).angle()
			var next: Vector2 = _walk(wander, hp, head, minf(hp.distance_to(bush), hv * dt), minute, weather, ways)
			if next == hp or hp.distance_to(bush) < 0.4 or t > 20.0:
				_end(s, REST_S)
				return
			hp = next
	if q >= 0 and pv > 0.0:
		var weave: float = ph + (0.7 if fposmod(float(s["t"]), 0.8) < 0.4 else -0.7)
		for bend: float in [0.0, 0.9, -0.9, 1.8, -1.8]:
			var next: Vector2 = _walk(wander, pp, weave + bend, pv * dt, minute, weather, ways)
			if next != pp:
				pp = next
				weave += bend
				ph += bend
				break
		s["way"] = weave
	s["hp"] = hp
	s["pp"] = pp
	s["head"] = head
	s["ph"] = ph
	phase = str(s["phase"])
	var extra: Dictionary = {"hunt": phase, "lift": lift}
	if phase == "carry":
		extra["carry"] = s["victim"]
	if phase == "miss" and hv <= 0.0:
		extra["mind"] = "look"
	_put(wander, activation, moved, int(at[h]), old_h, hp, head, hv, "REST" if phase == "miss" and hv <= 0.0 else "WANDER", extra)
	if q >= 0:
		var pact: String = "GRAZE" if pv <= 0.0 else "FLEE"
		var pextra: Dictionary = {"hunted": phase, "eating": phase == "stalk"}
		if pv <= 0.0 and phase != "stalk":
			pextra["mind"] = "look"
		_put(wander, activation, moved, int(at[q]), old_p, pp, float(s.get("way", ph)), pv, pact, pextra)


static func _start(s: Dictionary, kills: Array, moved: Array, player: Vector2) -> bool:
	var hunters: Array = []
	var prey: Array = []
	for row_v: Variant in moved:
		if not (row_v is Dictionary) or not ((row_v as Dictionary).get("position", null) is Vector2):
			continue
		var row: Dictionary = row_v
		var pos: Vector2 = row["position"]
		if pos.distance_to(player) > SEE_M:
			continue
		var sid: String = str(row.get("species_id", ""))
		if sid == HUNTER:
			hunters.append(row)
		elif sid in PREY:
			prey.append(row)
	# 생태계가 이미 정한 잡음이 먼저다
	for i: int in kills.size():
		var spot: Vector2 = kills[i]["at"]
		for row: Dictionary in hunters:
			var from: Vector2 = row["position"]
			if from.distance_to(spot) <= START_M and player.distance_to(spot) >= CLEAR_M and player.distance_to(from) >= CLEAR_M:
				_begin(s, row, -1, spot)
				s["victim"] = kills[i]["victim"]
				kills.remove_at(i)
				return true
	if float(s.get("rest", 0.0)) > 0.0:
		return false
	for row: Dictionary in hunters:
		var from: Vector2 = row["position"]
		if player.distance_to(from) < CLEAR_M:
			continue
		var best: Dictionary = {}
		var near: float = START_M
		for other: Dictionary in prey:
			var to: Vector2 = other["position"]
			var d: float = from.distance_to(to)
			if d < near and d > LUNGE_M + 2.0 and player.distance_to(to) >= CLEAR_M and str(other.get("mind", "")) != "flee":
				near = d
				best = other
		if not best.is_empty():
			_begin(s, row, int(best["agent_id"]), best["position"])
			return true
	return false


static func _begin(s: Dictionary, hunter: Dictionary, prey: int, spot: Vector2) -> void:
	var from: Vector2 = hunter["position"]
	s["phase"] = "stalk"
	s["hunter"] = int(hunter["agent_id"])
	s["prey"] = prey
	s["hp"] = from
	s["pp"] = spot
	s["t"] = 0.0
	s["head"] = (spot - from).angle()
	s["ph"] = s["head"]
	s.erase("way")


static func _end(s: Dictionary, rest: float) -> void:
	s.clear()
	s["rest"] = rest


static func _turn(a: float, b: float, most: float) -> float:
	return a + clampf(wrapf(b - a, -PI, PI), -most, most)


static func _dry(wander: RefCounted, at: Vector2, minute: int, weather: Dictionary, ways: Dictionary) -> bool:
	var level: float = wander.water_level(at, minute, weather, ways)
	return level <= wander.NO_WATER or level - float(wander._feet(at)) <= wander.WET_M


# 한 걸음. 물이 앞에 있으면 서 있는다
static func _walk(wander: RefCounted, pos: Vector2, way: float, length: float, minute: int, weather: Dictionary, ways: Dictionary) -> Vector2:
	var next: Vector2 = pos + Vector2.from_angle(way) * length
	return next if _dry(wander, next + Vector2.from_angle(way) * 0.5, minute, weather, ways) else pos


static func _bush(wander: RefCounted, pos: Vector2, player: Vector2, minute: int, weather: Dictionary, ways: Dictionary) -> Vector2:
	var flee: Variant = wander.get("_flee")
	var best: Vector2 = pos + (pos - player).normalized() * 14.0
	if flee == null or not (flee.get("cover") as Callable).is_valid():
		return best
	var near: float = INF
	for bush: Vector2 in (flee.get("cover") as Callable).call(pos, 30.0):
		var d: float = pos.distance_to(bush)
		if d > 3.0 and d < near and bush.distance_to(player) > pos.distance_to(player) and _dry(wander, bush, minute, weather, ways):
			near = d
			best = bush
	return best


static func _put(wander: RefCounted, activation: RefCounted, moved: Array, i: int, was: Vector2, pos: Vector2, heading: float, speed: float, action: String, extra: Dictionary) -> void:
	var row: Dictionary = (moved[i] as Dictionary).duplicate()
	for key: String in ["turn_still", "mind", "alert", "squirrel"]:
		row.erase(key)
	var y: float = wander._feet(pos)
	row["position"] = pos
	row["position_3d"] = Vector3(pos.x, y, pos.y)
	row["y"] = y
	row["heading"] = heading
	row["speed_mps"] = speed
	row["action"] = action
	row["moved_distance"] = was.distance_to(pos)
	row["delta"] = pos - was
	row["ate"] = false
	row["eating"] = false
	row.merge(extra, true)
	moved[i] = row
	activation.update_agent_position(int(row["agent_id"]), pos)
