# file: render/animal_air.gd
# 맹금과 물고기의 화면 쪽 일: 누구를 먼저 그릴지, 맹금의 급강하·선회, 발걸음에 흩어지는 물고기. 시뮬레이션의 자리와 수는 안 바꾼다
extends RefCounted

const Wander := preload("res://ecology/wander.gd")
const HUNT_M := 30.0      # 달아나는 먹이에서 이 안의 천적이 그 까닭이다(수평)
const REACH_M := 110.0    # 그리는 거리 80 + 사냥 거리
const SWOOP_ABOVE := 5.0  # 급강하는 먹이 위 이 높이까지
const STARTLE_M := 3.0    # 물속에서 걷는 발이 이 안에 오면 물고기가 흩어진다

var _hawks: Dictionary = {}  # 키 -> {"drop", "roll", "heading", "clock"}
var _fish: Dictionary = {}   # 키 -> {"off": Vector2}

static func _fleeing(row: Dictionary) -> bool:
	var squirrel: Variant = row.get("squirrel")
	return str(row.get("action", "")) == "FLEE" or str(row.get("mind", "")) == "flee" or (squirrel is Dictionary and str(squirrel.get("state", "")) == "flee")

## 달아나는 동물마다 가장 가까운 천적. {천적 agent_id: 먹이 자리(Vector3), 먹이 agent_id: 먹이 자리}
## 동물은 천 마리에 가깝다. 그릴 수 있는 거리 안의 달아나는 먹이만, 그 종을 잡는 천적하고만 견준다
func causes(animals: Array, origin: Vector3) -> Dictionary:
	var fled: Array = []
	var wanted: Dictionary = {}  # 달아나는 먹이의 종 -> 그 종을 잡는 천적들
	for prey: Variant in animals:
		if not (prey is Dictionary) or not _fleeing(prey) or not (prey.get("position_3d") is Vector3):
			continue
		var p: Vector3 = prey["position_3d"]
		if Vector2(p.x - origin.x, p.z - origin.z).length_squared() > REACH_M * REACH_M:
			continue
		fled.append(prey)
		wanted[str(prey.get("species_id", ""))] = []
	var out: Dictionary = {}
	if fled.is_empty():
		return out
	var hunts: Dictionary = {}  # 천적 종 -> 지금 달아나는 종 가운데 잡는 것
	for hunter: Variant in animals:
		if not (hunter is Dictionary):
			continue
		var sid: String = str(hunter.get("species_id", ""))
		var mine: Variant = hunts.get(sid)
		if mine == null:
			var all: Array = Wander._profile(sid).get("prey", [])
			mine = all.filter(func(kind): return wanted.has(kind))
			hunts[sid] = mine
		if (mine as Array).is_empty() or not (hunter.get("position_3d") is Vector3):
			continue
		for kind: String in mine:
			(wanted[kind] as Array).append(hunter)
	for prey: Dictionary in fled:
		var at: Vector3 = prey["position_3d"]
		var best: int = -1
		var near: float = HUNT_M * HUNT_M
		for hunter: Dictionary in wanted[str(prey.get("species_id", ""))]:
			var p: Vector3 = hunter["position_3d"]
			var d: float = (p.x - at.x) * (p.x - at.x) + (p.z - at.z) * (p.z - at.z)
			if d <= near:
				near = d
				best = int(hunter.get("agent_id", -1))
		if best >= 0:
			out[best] = at
			out[int(prey.get("agent_id", -1))] = at
	return out

## 0 이면 먼저 그린다: 사건의 까닭과 그 먹이, 그리고 화면 가운데서 보고 있는 동물
func rank(row: Dictionary, cause: Dictionary, camera: Camera3D) -> int:
	if cause.has(int(row.get("agent_id", -1))):
		return 0
	if camera != null:
		var to: Vector3 = (row["position_3d"] as Vector3) - camera.global_position
		var far: float = to.length()
		if far > 0.1 and far <= 60.0 and (-camera.global_basis.z).dot(to / far) > 0.978:  # 12도 안
			return 0
	return 1

## 나는 천적(자료의 predator + air): 높이를 낮추는 만큼, 기울기, 틀 동작
func hawk(key: String, cause: Variant, shown_y: float, floor_y: float, heading: float, delta: float) -> Dictionary:
	var dt: float = clampf(delta, 0.0, 0.25) if is_finite(delta) else 0.0
	var s: Dictionary = _hawks.get(key, {"drop": 0.0, "roll": 0.0, "heading": heading, "clock": float(key.to_int() % 90) / 10.0})
	var want: float = 0.0
	if cause is Vector3:
		want = clampf(shown_y - ((cause as Vector3).y + SWOOP_ABOVE), 0.0, maxf(0.0, shown_y - floor_y - 2.0))
	var before: float = s["drop"]
	var drop: float = move_toward(before, want, (14.0 if want > before else 6.0) * dt)
	s["drop"] = drop
	s["clock"] = fmod(float(s["clock"]) + dt, 9.0)
	var turned: float = wrapf(heading - float(s["heading"]), -PI, PI) / maxf(dt, 0.001)
	s["heading"] = heading
	s["roll"] = lerpf(float(s["roll"]), clampf(turned * 0.6, -0.7, 0.7), minf(1.0, dt * 3.0))
	_hawks[key] = s
	var clip: String = "fly" if float(s["clock"]) < 3.0 else "glide"
	if drop > before + 0.001:
		clip = "dive"
	elif drop < before - 0.001:
		clip = "climb"
	elif drop > 0.5:
		clip = "glide"
	return {"y": shown_y - drop, "roll": float(s["roll"]), "clip": clip}

## 물고기가 화면에서 비켜난 거리. 발이 물속에서 움직이면 밀려나고, 멎거나 떠나면 천천히 모인다
func fish(key: String, at: Vector2, walker: Vector2, wading: bool, delta: float) -> Dictionary:
	var dt: float = clampf(delta, 0.0, 0.25) if is_finite(delta) else 0.0
	var off: Vector2 = _fish.get(key, {}).get("off", Vector2.ZERO)
	var away: Vector2 = at + off - walker
	var gap: float = away.length()
	var fled: bool = wading and gap < STARTLE_M
	var next: Vector2 = off
	if fled:
		var dir: Vector2 = away / gap if gap > 0.01 else Vector2.from_angle(float(key.to_int() % 63) / 10.0)
		dir = dir.rotated((float(key.to_int() % 7) - 3.0) * 0.18)  # 한 줄로 가지 않는다
		next = (off + dir * 3.5 * dt).limit_length(3.0)
	else:
		next = off.move_toward(Vector2.ZERO, 0.5 * dt)
	_fish[key] = {"off": next}
	return {"off": next, "from": off, "fled": fled, "way": next - off}

## 옮긴 자리가 물이 아니면 되돌린다
func keep(key: String, off: Vector2) -> void:
	_fish[key] = {"off": off}

func forget(key: String) -> void:
	_hawks.erase(key)
	_fish.erase(key)
