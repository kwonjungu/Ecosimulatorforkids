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
const BODY_H := 0.048           # t71: 몸길이 7cm 참개구리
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
## 이번 프레임에 둘레를 뒤졌는가. 뒤지기는 한 프레임에 한 마리만 하고, 나머지는 앉은 채 다음 프레임에 한다
var _looked: bool = false
## 목주머니: 평소에는 접혀 살빛이고, 그 개구리 울음소리가 날 때만 부풀어 제 색(파랑)이 난다
const FOLDED := 0.45           # throat 뼈의 접힌 크기
const CALL_S := 0.85           # 울음 한 번(synth 의 A07: 0.27초마다 0.14초짜리 음 세 번)
const HEAR_M := 1.0            # 소리 난 자리와 개구리의 거리
static var _pale: Dictionary = {}   # 원래 재질 id -> 접었을 때의 재질
var _calls: Array = []         # 이번 프레임의 개구리 울음 [[번호, 자리]]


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
	_looked = false
	_calls = _listen(animal_views)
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
		var wait: bool = false
		if float(s["t"]) < 0.0 and goal.distance_to(s.get("perch_from", Vector2.INF)) > 0.3:
			if _looked:
				wait = true
			else:
				s["perch_from"] = goal
				s["perch"] = _perch(world, node.get_parent(), goal, minute, weather)
		var perch: Dictionary = s.get("perch", {})
		if wait:
			goal = s["at"]  # 어디로 뛸지 모르는 채 뛰지 않는다. 앉은 잎의 높이(perch)는 그대로 둔다
		elif not perch.is_empty():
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
		_throat(node, s, Vector2(node.position.x, node.position.z), delta)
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


## 지금 울리는 개구리 소리들. 소리는 host(views 의 부모)의 "sound" 메타가 낸다
func _listen(views: Dictionary) -> Array:
	var out: Array = []
	for v: Variant in views.values():
		if not (v is Node) or not is_instance_valid(v):
			continue
		var host: Node = (v as Node).get_parent()
		if host == null or not host.has_meta("sound"):
			return out
		var sound: Variant = host.get_meta("sound")
		var players: Variant = sound.get("_voice_players") if sound is Object else null
		if not (players is Array):
			return out
		for i in (players as Array).size():
			if int(sound.get("_voice_active")[i]) == 1 and str(sound.get("_voice_species")[i]) == "A07":
				var at: Vector3 = (players[i] as AudioStreamPlayer3D).position
				out.append([int(sound.get("_voice_seq")[i]), Vector2(at.x, at.z)])
		return out
	return out


func _throat(node: Node3D, s: Dictionary, at: Vector2, delta: float) -> void:
	for call: Array in _calls:
		if int(call[0]) != int(s.get("heard", -1)) and at.distance_to(call[1]) < HEAR_M:
			s["heard"] = call[0]
			s["sing"] = 0.0
	var sing: float = float(s.get("sing", CALL_S))
	var size: float = FOLDED
	if sing < CALL_S:
		var note: float = fposmod(sing, 0.27)
		var full: float = 0.95 + 0.2 * (sin(PI * note / 0.14) if note < 0.14 else 0.0)
		var open: float = minf(1.0, minf(sing / 0.08, (CALL_S - sing) / 0.12))
		size = lerpf(FOLDED, full, open)
		s["sing"] = sing + delta
	var parts: Array = node.get_meta("throat_parts", [])
	if parts.is_empty():
		var found: Array = node.find_children("*", "Skeleton3D", true, false)
		var skeleton: Skeleton3D = found[0] if not found.is_empty() else null
		parts = [skeleton, skeleton.find_bone("throat") if skeleton != null else -1, node.find_child("A07_body", true, false)]
		node.set_meta("throat_parts", parts)
	if parts[0] != null and int(parts[1]) >= 0:
		(parts[0] as Skeleton3D).set_bone_pose_scale(int(parts[1]), Vector3.ONE * size)
	var body: MeshInstance3D = parts[2] as MeshInstance3D
	if body != null and body.mesh != null:
		var quiet: Material = _quiet(body.mesh.surface_get_material(0)) if size < 0.7 else null
		if body.get_surface_override_material(0) != quiet:
			body.set_surface_override_material(0, quiet)


## 원래 재질과 같되 파란 점만 배 살빛으로 칠한다
static func _quiet(own: Material) -> Material:
	var base: StandardMaterial3D = own as StandardMaterial3D
	if base == null or base.albedo_texture == null:
		return null
	var key: int = base.get_instance_id()
	if not _pale.has(key):
		var shader := Shader.new()
		shader.code = """shader_type spatial;
uniform sampler2D skin : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D bumps : hint_normal, filter_linear_mipmap;
uniform float bump = 1.0;
uniform float rough = 0.8;
uniform float spec = 0.5;
void fragment() {
	vec3 c = texture(skin, UV).rgb;
	float blue = smoothstep(0.02, 0.10, c.b - c.r) * smoothstep(0.01, 0.08, c.g - c.r);
	float light = dot(c, vec3(0.299, 0.587, 0.114));
	ALBEDO = mix(c, vec3(0.34, 0.35, 0.22) * (0.45 + 1.7 * light), blue);
	NORMAL_MAP = texture(bumps, UV).rgb;
	NORMAL_MAP_DEPTH = bump;
	ROUGHNESS = rough;
	SPECULAR = spec;
}
"""
		var made := ShaderMaterial.new()
		made.shader = shader
		made.set_shader_parameter("skin", base.albedo_texture)
		if base.normal_enabled and base.normal_texture != null:
			made.set_shader_parameter("bumps", base.normal_texture)
		made.set_shader_parameter("bump", base.normal_scale if base.normal_enabled and base.normal_texture != null else 0.0)
		made.set_shader_parameter("rough", base.roughness)
		made.set_shader_parameter("spec", base.metallic_specular)
		_pale[key] = made
	return _pale[key]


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
	_looked = true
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
	var parts: Array = drop_parts()
	drops.process_material = parts[0]
	drops.draw_pass_1 = parts[1]
	parent.add_child(drops)
	drops.position = Vector3(node.position.x, surface, node.position.z)
	drops.finished.connect(drops.queue_free)
	drops.emitting = true


static var _drop: Array = []

## 물방울의 움직임과 모양. 한 번만 만들어 나눠 쓴다. 뛸 때마다 새로 만들면 셰이더를 다시 짓느라 화면이 0.04초 멈춘다
static func drop_parts() -> Array:
	if not _drop.is_empty():
		return _drop
	var flow := ParticleProcessMaterial.new()
	flow.direction = Vector3.UP
	flow.spread = 40.0
	flow.initial_velocity_min = 0.5
	flow.initial_velocity_max = 1.3
	flow.gravity = Vector3(0.0, -GRAVITY, 0.0)
	flow.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	flow.emission_sphere_radius = 0.06
	var drop := SphereMesh.new()
	drop.radius = 0.007
	drop.height = 0.014
	drop.radial_segments = 4
	drop.rings = 2
	var look := StandardMaterial3D.new()
	look.albedo_color = Color(0.85, 0.92, 0.95)
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	drop.material = look
	_drop = [flow, drop]
	return _drop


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
