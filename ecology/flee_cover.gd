# file: ecology/flee_cover.gd
# 청설모의 달아나기: 나무나 덤불 뒤로 몇 번 꺾어 20~40m 가서 멈추고 돌아본다. 집에서 80m를 넘으면 집 쪽을 고르고, 오래 쫓기면 지쳐 느려진다.
# 돌려주는 값 Vector3(가야 할 x, y, 빠르기 배율). 배율 0은 멈춰서 돌아보기. 저장하지 않는다
extends RefCounted

const HOME_M := 80.0
const TIRE_AFTER_S := 12.0
const TIRED_S := 6.0
const TIRED_PACE := 0.35

var cover := Callable()  # (자리, 거리) -> PackedVector2Array: 둘레의 나무 줄기와 덤불
var _st: Dictionary = {}

func clear() -> void:
	_st.clear()

## 토끼(aid 는 -1-번호로 온다): 가장 가까운 덤불 뒤로 지그재그로 달려가 숨는다. dt 가 음수면 달아나는 중이 아니다.
## 배율 0 은 숨은 채, -1 은 상관없음. 숨은 뒤 사람이 30초 넘게 멀어야 다시 나온다
const HIDE_FAR_M := 25.0
const HIDE_OUT_S := 30.0

func hide_step(aid: int, pos: Vector2, from: Vector2, dt: float) -> Vector3:
	var s: Dictionary = _st.get(aid, {})
	var none := Vector3(pos.x, pos.y, -1.0)
	var stay := Vector3(pos.x, pos.y, 0.0)
	if not s.is_empty() and pos.distance_to(s["at"]) > 6.0:
		s = {}
		_st.erase(aid)
	if not s.is_empty():
		s["at"] = pos
	if dt < 0.0:
		if s.is_empty() or not s["stop"]:
			_st.erase(aid)
			return none
		s["away"] = float(s["away"]) - dt if pos.distance_to(from) > HIDE_FAR_M else 0.0
		if float(s["away"]) > HIDE_OUT_S:
			_st.erase(aid)
			return none
		return stay
	if s.is_empty():
		s = {"at": pos, "stop": false, "away": 0.0, "goal": Vector2.INF, "bush": Vector2.INF, "wp": Vector2.INF, "side": 1.0 if posmod(aid, 2) == 0 else -1.0, "leg": 2.0, "best": INF, "stall": 0.0, "age": 0.0, "skip": []}
		_st[aid] = s
	if s["stop"]:
		s["away"] = 0.0
		if pos.distance_to(from) >= 6.0:
			return stay
		s["stop"] = false
		s["goal"] = Vector2.INF
	var goal: Vector2 = s["goal"]
	if goal == Vector2.INF:
		goal = _bush(pos, from, s)
		s["goal"] = goal
		s["wp"] = Vector2.INF
		s["best"] = pos.distance_to(goal)
		s["stall"] = 0.0
		s["leg"] = clampf(pos.distance_to(goal) / 4.5, 2.2, 3.5)
	var left: float = pos.distance_to(goal)
	if left < 0.8:
		s["stop"] = true
		return stay
	# 가까워지지 않으면(바위, 물) 그 덤불을 버리고 다른 것을 고른다
	if left < float(s["best"]) - 0.5:
		s["best"] = left
		s["stall"] = 0.0
	else:
		s["stall"] = float(s["stall"]) + dt
		if float(s["stall"]) > 1.2:
			(s["skip"] as Array).append(s["bush"])
			s["goal"] = Vector2.INF
	var wp: Vector2 = s["wp"]
	s["age"] = float(s["age"]) + dt
	if wp == Vector2.INF or pos.distance_to(wp) < 0.6 or float(s["age"]) > 0.9:
		var leg: float = s["leg"]
		wp = goal
		if left > leg * 1.3:
			wp = pos + (goal - pos).normalized().rotated(0.65 * float(s["side"])) * leg
			s["side"] = -float(s["side"])
		s["wp"] = wp
		s["age"] = 0.0
	return Vector3(wp.x, wp.y, 1.0)

# 가까운 덤불부터: 8m 는 되어야 몇 번 꺾는다. 사람 곁을 지나야 하는 것은 뺀다. 덤불이 없으면 사람 반대쪽 20m
func _bush(pos: Vector2, from: Vector2, s: Dictionary) -> Vector2:
	var near: PackedVector2Array = cover.call(pos, -40.0) if cover.is_valid() else PackedVector2Array()
	var best: Vector2 = Vector2.INF
	var best_score: float = INF
	for bush: Vector2 in near:
		if (s["skip"] as Array).has(bush) or bush.distance_to(from) < 5.0:
			continue
		var spot: Vector2 = bush + (bush - from).normalized() * 1.1
		var d: float = pos.distance_to(spot)
		if Geometry2D.get_closest_point_to_segment(from, pos, spot).distance_to(from) < minf(8.0, pos.distance_to(from) * 0.9) or spot.distance_to(from) < pos.distance_to(from) + 1.0:
			continue
		var score: float = d if d >= 8.0 else 100.0 - d
		if score < best_score:
			best_score = score
			best = spot
			s["bush"] = bush
	if best != Vector2.INF:
		return best
	s["bush"] = Vector2.INF
	return pos + (pos - from).normalized() * 20.0

func step(aid: int, pos: Vector2, from: Vector2, home: Vector2, dt: float) -> Vector3:
	if aid < 0:
		return hide_step(aid, pos, from, dt)
	var s: Dictionary = _st.get(aid, {})
	if s.is_empty() or pos.distance_to(s["at"]) > 6.0:
		s = {"at": pos, "goal": Vector2.INF, "far": 20.0 + float(posmod(aid * 7, 21)), "run": 0.0, "chase": 0.0, "tired": 0.0, "stop": false, "n": 0, "stuck": 0.0}
		_st[aid] = s
	var moved: float = pos.distance_to(s["at"])
	s["at"] = pos
	if s["stop"]:
		if pos.distance_to(from) >= 5.0:
			return Vector3(pos.x, pos.y, 0.0)
		s["stop"] = false
		s["goal"] = Vector2.INF
	s["run"] = float(s["run"]) + moved
	if float(s["tired"]) > 0.0:
		s["tired"] = float(s["tired"]) - dt
	else:
		s["chase"] = float(s["chase"]) + dt
		if float(s["chase"]) > TIRE_AFTER_S:
			s["tired"] = TIRED_S
			s["chase"] = 0.0
	s["stuck"] = float(s["stuck"]) + dt if moved < 0.2 * dt else 0.0
	var goal: Vector2 = s["goal"]
	# 다 왔거나, 막혔거나, 그 자리가 이제 사람 쪽이면 다음 갈래를 고른다
	if goal == Vector2.INF or pos.distance_to(goal) < 1.5 or float(s["stuck"]) > 0.5 or from.distance_to(goal) < from.distance_to(pos):
		if float(s["run"]) >= float(s["far"]) and pos.distance_to(from) > 6.0:
			s["stop"] = true
			s["run"] = 0.0
			return Vector3(pos.x, pos.y, 0.0)
		goal = _pick(pos, from, home, int(s["n"]))
		s["goal"] = goal
		s["n"] = int(s["n"]) + 1
		s["stuck"] = 0.0
	return Vector3(goal.x, goal.y, TIRED_PACE if float(s["tired"]) > 0.0 else 1.0)

## 사람 반대쪽(집에서 멀면 집 쪽)으로 좌우를 번갈아 꺾는다. 나무나 덤불이 있으면 사람 반대편 뒤로 간다
func _pick(pos: Vector2, from: Vector2, home: Vector2, n: int) -> Vector2:
	var away: Vector2 = (pos - from).normalized() if pos != from else Vector2.RIGHT
	var want: Vector2 = away
	if pos.distance_to(home) > HOME_M:
		want = (home - pos).normalized()
		if want.dot(away) < -0.5:  # 집이 사람 너머면 옆으로 돈다
			want = away.orthogonal() * (1.0 if away.orthogonal().dot(want) >= 0.0 else -1.0)
	var side: float = 1.0 if n % 2 == 0 else -1.0
	var best: Vector2 = Vector2.INF
	var best_score: float = -INF
	var near: PackedVector2Array = cover.call(pos, 16.0) if cover.is_valid() else PackedVector2Array()
	for trunk: Vector2 in near:
		var hide: Vector2 = trunk + (trunk - from).normalized() * 0.9
		var d: float = pos.distance_to(hide)
		if d < 5.0 or d > 16.0:
			continue
		var dir: Vector2 = (hide - pos) / d
		if dir.dot(want) < 0.3 or dir.dot(away) < -0.2:
			continue
		var score: float = dir.dot(want) + (0.6 if want.cross(dir) * side > 0.0 else 0.0) - d * 0.02
		if score > best_score:
			best_score = score
			best = hide
	if best != Vector2.INF:
		return best
	return pos + want.rotated(0.8 * side) * 8.0
