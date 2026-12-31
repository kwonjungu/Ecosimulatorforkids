# file: scenes/motion_frog.gd
extends RefCounted

const Wander := preload("res://ecology/wander.gd")
const Wade := preload("res://scenes/motion_wade.gd")
const Cover := preload("res://world/cover.gd")
## 개구리(A07)가 그려지는 자리와 동작 시각을 여기 한 곳에서 정한다. 시뮬레이션 자리는 갈 곳일 뿐이다.
## 뜀 한 번 = 차기(발이 땅에, 안 움직임) -> 공중(포물선) -> 앞발 착지와 뒷다리 거두기(안 움직임) -> 앉기.
## 시간과 이륙각은 잰 값(desk_jobs/done_animal_real_motion.md), 동작은 forge/rig 의 같은 시간표로 구웠다.

const PUSH := 0.187
const LAND := 0.078
const RECOVER := 0.15
const SLOPE := 0.6745          # tan 34도
const GRAVITY := 9.8
## 동작마다: 구운 공중 시간, 뜰 때 몸이 발보다 앞선 거리, 닿을 때 뒤처진 거리, 가장 먼 뜀, 앉아 쉬는 시간
const HOPS := {
	"hop": {"air": 0.198, "px": 0.07, "qx": -0.015, "far": 0.30, "rest": 0.25},
	"run": {"air": 0.296, "px": 0.11, "qx": -0.025, "far": 0.95, "rest": 0.05},
}
const NEAR := 0.12             # 이보다 가까우면 앉아 있는다
const BIG := 0.40              # 이보다 뒤처지면 큰 뜀
const SNAP := 5.0
## 몸 높이(모델 12cm). 물이 그 절반보다 깊으면 눈과 등만 내놓고 떠서 뒷다리로 헤엄친다
const BODY_H := 0.12
const EYES := 0.02             # 떠 있을 때 물 위로 내놓는 높이
const KICK_S := 0.9            # 헤엄 한 번: 다리를 모았다 차고 미끄러진다
const KICK_M := 0.22
const CLIP_S := 0.45           # hop 동작에서 다리를 쓰는 앞부분
## 물에서 앉을 자리: 수련 잎 위 > 물풀 곁 > 물 위로 나온 돌 위
const PERCH: Array[String] = ["lily_pads", "lily_flower", "reed", "cattail", "reed_bed", "rock", "tide_pool_rock", "lichen_rock"]
const PERCH_M := 1.2

var _states: Dictionary = {}
## 물 칸마다 네 모서리의 물낯. 마리마다 프레임마다 다시 재면 한 장에 3ms가 넘는다. 시각(분), 날씨, 세계가 바뀌면 비운다
var _cells: Dictionary = {}
var _cells_for: Array = []


func tick(animal_views: Dictionary, species_by_key: Dictionary, world: Variant, minute: int, weather: Dictionary, delta: float) -> Dictionary:
	if animal_views.is_empty() or species_by_key.is_empty():
		return {"ok": false}
	if world == null or not (world is Object):
		return {"ok": false}
	if not is_instance_valid(world as Object):
		return {"ok": false}
	if not (world as Object).has_method("height_at"):
		return {"ok": false}
	if not is_finite(delta) or delta < 0.0:
		return {"ok": false}
	var now: Array = [(world as Object).get_instance_id(), minute, weather.get("kind", ""), weather.get("rain_mm_h", 0.0)]
	if now != _cells_for:
		_cells.clear()
		_cells_for = now
	var seen: Dictionary = {}
	var hopping: int = 0
	for key_v in animal_views.keys():
		var key: String = str(key_v)
		if str(species_by_key.get(key, "")) != "A07":
			continue
		var node_v: Variant = animal_views[key_v]
		if not (node_v is Node3D) or not is_instance_valid(node_v):
			continue
		var node: Node3D = node_v as Node3D
		var goal := Vector2(node.position.x, node.position.z)
		if not is_finite(goal.x) or not is_finite(goal.y):
			continue
		var s: Dictionary = _states.get(key, {})
		if s.is_empty() or s["id"] != node.get_instance_id() or (s["at"] as Vector2).distance_to(goal) > SNAP:
			s = {"id": node.get_instance_id(), "at": goal, "t": -1.0, "rest": 0.0}
		var high: float = BODY_H * node.scale.y
		# 갈 곳 가까이에 잎, 물풀, 돌이 있으면 거기를 먼저 고른다(갈 곳이 30cm 넘게 옮겨졌을 때만 다시 찾는다)
		if float(s["t"]) < 0.0 and goal.distance_to(s.get("perch_from", Vector2.INF)) > 0.3:
			s["perch_from"] = goal
			s["perch"] = _perch(world, node.get_parent(), goal, minute, weather)
		var perch: Dictionary = s.get("perch", {})
		if not perch.is_empty():
			goal = perch["at"]
		var floating: bool = world.has_method("get_world_data") and _depth(world, s["at"], minute, weather) > high * 0.5
		var step: Dictionary = _swim(s, goal, delta) if bool(s.get("swim", false)) or (floating and float(s["t"]) < 0.0) else _advance(s, goal, delta)
		var at: Vector2 = s["at"]
		var base: float = _base_y(world, at, minute, weather, high)
		if not is_finite(base):
			continue
		if perch.has("top") and at.distance_to(perch["at"]) <= NEAR + 0.01:
			base = float(perch["top"])
		node.position = Vector3(at.x, base + float(step["up"]), at.y)
		if s.has("dir"):
			var up: Vector3 = node.basis.y.normalized()
			node.basis = Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, -PI / 2.0 - (s["dir"] as Vector2).angle())
		_play(node, s, step, delta)
		if bool(step["landed"]) and _is_wet(world, at, minute, weather):
			_splash(node, base)
		if float(s["t"]) >= 0.0:
			hopping += 1
		_states[key] = s
		seen[key] = true
	for old_key in _states.keys():
		if not seen.has(old_key):
			_states.erase(old_key)
	return {"ok": true, "adjusted": seen.size(), "hopping": hopping}


## 뜀 시계를 delta 만큼 돌린다. 땅에 닿아 있는 동안에는 s["at"] 이 바뀌지 않는다
func _advance(s: Dictionary, goal: Vector2, delta: float) -> Dictionary:
	var out := {"up": 0.0, "clip": "", "time": 0.0, "landed": false}
	if float(s["t"]) < 0.0:
		s["rest"] = maxf(0.0, float(s["rest"]) - delta)
		var to: Vector2 = goal - (s["at"] as Vector2)
		var gap: float = to.length()
		if float(s["rest"]) > 0.0 or gap < NEAR:
			return out
		var kind: String = "run" if gap > BIG else "hop"
		var far: float = minf(gap, float(HOPS[kind]["far"]))
		s["swim"] = false
		s["kind"] = kind
		s["far"] = far
		s["dir"] = to / gap
		s["from"] = s["at"]
		s["air"] = sqrt(2.0 * far * SLOPE / GRAVITY)
		s["down"] = false
		s["t"] = 0.0
	else:
		s["t"] = float(s["t"]) + delta
	var hop: Dictionary = HOPS[s["kind"]]
	var t: float = float(s["t"])
	var air: float = float(s["air"])
	var far_d: float = float(s["far"])
	var a: float = clampf((t - PUSH) / air, 0.0, 1.0)
	var travel: float = maxf(0.0, far_d - float(hop["px"]) + float(hop["qx"]))
	s["at"] = (s["from"] as Vector2) + (s["dir"] as Vector2) * travel * a
	out["up"] = far_d * SLOPE * a * (1.0 - a)
	out["clip"] = s["kind"]
	if t < PUSH:
		out["time"] = t
	elif t < PUSH + air:
		out["time"] = PUSH + a * float(hop["air"])
	else:
		out["time"] = PUSH + float(hop["air"]) + (t - PUSH - air)
		if not bool(s["down"]):
			s["down"] = true
			out["landed"] = true
	if t >= PUSH + air + LAND + RECOVER:
		s["t"] = -1.0
		s["rest"] = float(hop["rest"])
	return out


## {"at": 자리, "top": 올라앉는 높이(없으면 곁에 뜬다)}. 물가가 아니거나 둘레에 없으면 빈 사전
func _perch(world: Variant, host: Node, goal: Vector2, minute: int, weather: Dictionary) -> Dictionary:
	if host == null or not world.has_method("get_world_data") or _depth(world, goal, minute, weather) <= 0.0:
		return {}
	var level: float = _level(world, goal, minute, weather)
	var best: Dictionary = {}
	var best_score: float = INF
	for row: Array in Cover.around(goal, PERCH_M, host, PERCH):
		var kind: String = row[0]
		var placed: Transform3D = row[1]
		var at := Vector2(placed.origin.x, placed.origin.z)
		var found: Dictionary = {}
		var rank: int = 0
		if kind.begins_with("lily"):
			if _depth(world, at, minute, weather) <= 0.0:
				continue
			found = {"at": at, "top": _level(world, at, minute, weather) + 0.01}
		elif kind in ["reed", "cattail", "reed_bed"]:
			rank = 1
			at += (goal - at).limit_length(0.1)  # 줄기 속이 아니라 곁에
			if _depth(world, at, minute, weather) <= 0.0:
				continue
			found = {"at": at}
		else:
			rank = 2
			var box: AABB = (row[2] as Mesh).get_aabb()
			var top: float = (placed * Vector3(box.get_center().x, box.end.y, box.get_center().z)).y
			if top < level or top > level + 0.25:
				continue
			found = {"at": at, "top": top - 0.01}
		var score: float = float(rank) * 10.0 + goal.distance_to(at)
		if score < best_score:
			best_score = score
			best = found
	return best


## 떠 있을 때: 뜀 대신 뒷다리를 모았다 차며 물낯에서 미끄러진다
func _swim(s: Dictionary, goal: Vector2, delta: float) -> Dictionary:
	var out := {"up": 0.0, "clip": "", "time": 0.0, "landed": false}
	if float(s["t"]) < 0.0:
		var to: Vector2 = goal - (s["at"] as Vector2)
		if to.length() < NEAR:
			return out
		s["swim"] = true
		s["dir"] = to.normalized()
		s["from"] = s["at"]
		s["far"] = minf(to.length(), KICK_M)
		s["t"] = 0.0
	else:
		s["t"] = float(s["t"]) + delta
	var part: float = clampf(float(s["t"]) / KICK_S, 0.0, 1.0)
	var glide: float = 1.0 - (1.0 - clampf((part - 0.3) / 0.7, 0.0, 1.0)) ** 2  # 앞의 30%는 다리를 모으고, 차면서 나아간다
	s["at"] = (s["from"] as Vector2) + (s["dir"] as Vector2) * float(s["far"]) * glide
	out["clip"] = "hop"
	out["time"] = part * CLIP_S
	if part >= 1.0:
		s["t"] = -1.0
		s["swim"] = false
	return out


## 그 자리의 실제 수심: 그려지는 물낯 - 보이는 땅 (경사진 강은 칸 수면값과 그림이 0.5m 넘게 어긋난다)
func _level(world: Variant, xz: Vector2, minute: int, weather: Dictionary) -> float:
	if world.has_method("get_world_data"):
		var drawn: float = Wade.drawn_surface((world.get_world_data() as Dictionary).get("waterways", {}), xz, minute, weather, _cells)
		return Wander.NO_WATER if drawn == -INF else drawn
	if not world.has_method("water_at"):
		return Wander.NO_WATER
	var water: Variant = world.water_at(xz, minute, weather)
	if not (water is Dictionary) or float((water as Dictionary).get("depth", 0.0)) <= 0.0:
		return Wander.NO_WATER
	return float((water as Dictionary).get("surface_y", Wander.NO_WATER))


func _depth(world: Variant, xz: Vector2, minute: int, weather: Dictionary) -> float:
	var level: float = _level(world, xz, minute, weather)
	return 0.0 if level <= Wander.NO_WATER else maxf(0.0, level - float(world.height_at(xz)))


## 뛰는 동안은 시계대로 자세를 잡고, 앉아 있을 때는 제자리 동작만 튼다
func _play(node: Node3D, s: Dictionary, step: Dictionary, delta: float) -> void:
	if not node.has_method("pose_at"):
		return
	node.set_meta("clip_owner", true)
	var want: Array = node.get_meta("clip_want", ["idle", 0.0])
	if str(step["clip"]) != "":
		node.call("pose_at", str(step["clip"]), float(step["time"]))
		return
	var clip: String = str(want[0]) if str(want[0]) in ["eat", "alert", "sleep"] else "idle"
	node.call("tick", clip, 1.0, 1.0, float(want[1]), delta)


func _is_wet(world: Variant, xz: Vector2, minute: int, weather: Dictionary) -> bool:
	if not world.has_method("water_at"):
		return false
	var water: Variant = world.water_at(xz, minute, weather)
	return water is Dictionary and float((water as Dictionary).get("depth", 0.0)) > 0.02


## 물에 내려앉을 때 한 번 튀는 작은 물방울
func _splash(node: Node3D, surface: float) -> void:
	var parent: Node = node.get_parent()
	if parent == null:
		return
	var drops := GPUParticles3D.new()
	drops.one_shot = true
	drops.explosiveness = 0.95
	drops.amount = 24
	drops.lifetime = 0.5
	var flow := ParticleProcessMaterial.new()
	flow.direction = Vector3.UP
	flow.spread = 40.0
	flow.initial_velocity_min = 0.5
	flow.initial_velocity_max = 1.3
	flow.gravity = Vector3(0.0, -GRAVITY, 0.0)
	flow.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	flow.emission_sphere_radius = 0.06
	drops.process_material = flow
	var drop := SphereMesh.new()
	drop.radius = 0.007
	drop.height = 0.014
	drop.radial_segments = 4
	drop.rings = 2
	var look := StandardMaterial3D.new()
	look.albedo_color = Color(0.85, 0.92, 0.95)
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	drop.material = look
	drops.draw_pass_1 = drop
	parent.add_child(drops)
	drops.position = Vector3(node.position.x, surface, node.position.z)
	drops.finished.connect(drops.queue_free)
	drops.emitting = true


## 얕으면 바닥에 앉고(몸이 반쯤 나온다), 깊으면 눈과 등만 내놓고 뜬다
func _base_y(world: Variant, xz: Vector2, minute: int, weather: Dictionary, high: float) -> float:
	var ground_v: Variant = world.height_at(xz)
	if not (ground_v is float or ground_v is int):
		return NAN
	var ground: float = float(ground_v)
	if not is_finite(ground):
		return NAN
	var level: float = _level(world, xz, minute, weather)
	if level - ground <= 0.0:
		return ground
	if not world.has_method("get_world_data"):  # 높이와 물낯만 주는 세계에서는 물낯에 앉는다
		return level
	return level - high + EYES if level - ground > high * 0.5 else ground
