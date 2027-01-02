# file: render/animal_views.gd
extends RefCounted

var _nodes: Dictionary = {}
var _species: Dictionary = {}
var _spare: Dictionary = {}    # 종 -> [[모델, 만든 원본], ...]. 숨겨 둔다
var _source: Dictionary = {}   # 키 -> 만든 원본

var _headings: Dictionary = {}

var _gait: Dictionary = {}

var _stale: Dictionary = {}  # 계산을 건너뛴 시간(초): 그동안은 속도·방향으로 이어 그린다
var _glide: Dictionary = {}    # 물고기: [그려진 x,z, 가는 쪽]. 계산이 드문 사이를 나눠 따라간다
var _tilt: Dictionary = {}  # [땅 기울기를 잰 x,z, 그 법선]

# 배율이 0.6~1.8 밖이라 잘린 횟수. 키는 "종/동작"
var clipped: Dictionary = {}

const Wander := preload("res://ecology/wander.gd")
const Wade := preload("res://scenes/motion_wade.gd")
var _corners: Dictionary = {}  # 물낯 모서리(게임 1분 동안 쓴다)
var _corner_minute: int = -1
var _weather: Dictionary = {}
var _air: RefCounted = preload("res://render/animal_air.gd").new()
const AIR_CLIMB_MPS := 6.0
const AIR_JUMP_M := 10.0  # 이보다 크면 새로 놓인 것이라 잇지 않는다
var _air_y := {}
var _walker: Vector2 = Vector2.INF  # 앞 프레임의 내 자리
const Water := preload("res://world/water.gd")
const DRAWN := 24
const FISH_DRAWN := 6          # 뼈 모델 물고기의 한도. 나머지 자리는 개구리·물새의 것
const PICK_SEC := 0.25         # 24마리 고르기와 까닭 찾기의 간격
const SPARE := 6               # 떠난 동물의 모델을 종마다 이만큼 남겨 같은 종의 새 동물에게 다시 쓴다
const NEW_A_FRAME := 1          # 모델 하나를 만드는 데 1~3ms. 한꺼번에 여럿이 들어오면 프레임을 나눈다
const FAR_FISH_M := 15.0       # 이 밖의 물고기는 4프레임에 한 번 움직이고 그림자가 없다
var _picked: Dictionary = {}   # 고른 agent_id -> true
var _pick_age: float = 0.0
var _pick_at: Vector3 = Vector3.INF
var _pick_size: int = -1
var _last_size: int = -1       # 앞 프레임의 동물 수
var _cause: Dictionary = {}
var _swim: Dictionary = {}     # 키 -> [x,z, 수면 높이, 분]

# forge/rig의 *_anim.json speed_mps: 동작 1배속일 때 발이 땅을 미는 속도(m/s)
const STRIDE := {
	"A05": {"walk": 0.45, "hop": 1.5, "run": 3.5},
	"A06": {"walk": 0.35, "run": 1.5},
	"A07": {"hop": 0.4, "run": 1.0},
	"A08": {"walk": 0.35, "run": 1.0},
	"A09": {"walk": 0.75, "trot": 2.0, "run": 4.4},
}

func _result_ok(result: Variant) -> bool:
	if not (result is Dictionary):
		return false
	if not result.has("ok"):
		return false
	return result["ok"] == true

## 떠난 동물의 모델을 남겨 둔다. 자리가 찼거나 상태를 비울 수 없는 것은 지운다
func _park(key: String) -> void:
	var node: Variant = _nodes[key]
	var kept: Array = _spare.get(_species.get(key, ""), [])
	if kept.size() >= SPARE or not node.has_method("rest") or not _source.has(key):
		node.free()
	else:
		node.rest()
		kept.append([node, _source[key]])
		_spare[_species[key]] = kept
	_source.erase(key)

func _take(species_id: String, source: Variant, parent: Node3D) -> Variant:
	var kept: Array = _spare.get(species_id, [])
	while not kept.is_empty():
		var row: Array = kept.pop_back()
		if not is_instance_valid(row[0]):
			continue
		if is_same(row[1], source) and (row[0] as Node).get_parent() == parent:
			row[0].visible = true
			return row[0]
		row[0].free()
	return null

func _clear_all() -> void:
	for kept: Array in _spare.values():
		for row: Array in kept:
			if is_instance_valid(row[0]):
				row[0].free()
	_spare.clear()
	_source.clear()
	for key in _nodes.keys():
		var node: Variant = _nodes[key]
		node.free()
	_nodes.clear()
	_species.clear()
	_gait.clear()

func update(parent: Node3D, animals: Array, scenes: Dictionary, camera_pos: Vector3, delta: float) -> Dictionary:
	if parent == null:
		return {"ok": false}
	if animals.is_empty() or scenes.is_empty():
		_clear_all()
		_headings.clear()
		return {}
	var result: Dictionary = {}
	var count: int = 0
	var walker: Vector2 = Vector2(camera_pos.x, camera_pos.z)
	var walked: float = walker.distance_to(_walker) / delta if _walker.is_finite() and delta > 0.0 else 0.0
	_walker = walker
	var wading: bool = false
	if walked > 0.4 and walked < 20.0:
		var wet_y: Variant = _shore_height(parent, camera_pos)
		wading = wet_y != null and float(wet_y) - float(_floor_height(parent, camera_pos)) > 0.05
	_pick_age += maxf(0.0, delta)
	# 동물 수가 바뀐 프레임에는 활성 갱신(update_activation, 1~2ms)이 이미 돌았다. 고르기는 그다음 프레임에 한다
	var many: bool = animals.size() > DRAWN * 2 and _pick_size >= 0 and not _nodes.is_empty()
	var just_changed: bool = animals.size() != _last_size and _pick_age < PICK_SEC * 2.0
	_last_size = animals.size()
	var due: bool = _pick_age >= PICK_SEC or animals.size() != _pick_size or _pick_at.distance_squared_to(camera_pos) > 9.0
	var repick: bool = not many or (due and not just_changed)
	var born: int = 0
	var near: Array = []
	if repick:
		# 24마리 안에 사건의 까닭(달아나게 한 천적과 그 먹이)과 보고 있는 동물이 먼저 든다
		_cause = _air.causes(animals, camera_pos)
		var camera: Camera3D = parent.get_viewport().get_camera_3d() if parent.is_inside_tree() else null
		for i in animals.size():
			if animals[i] is Dictionary and animals[i].has("position_3d") and scenes.has(str(animals[i].get("species_id", ""))):
				var d: float = camera_pos.distance_to(animals[i]["position_3d"])
				if d <= 80.0:
					near.append([_air.rank(animals[i], _cause, camera), d, i])
		near.sort()
		_pick_age = 0.0
		_pick_at = camera_pos
		_pick_size = animals.size()
		_picked.clear()
		var fish: int = 0
		for entry in near:
			if _picked.size() >= DRAWN:
				break
			var row: Dictionary = animals[entry[2]]
			if not row.has("agent_id"):
				continue
			if str(Wander._profile(str(row.get("species_id", ""))).get("loco", "")) == "water":
				if _no_water(parent, row["position_3d"]):  # 물 없는 땅에 놓인 물고기는 그리지 않는다(그림 몫도 안 쓴다)
					continue
				if fish >= FISH_DRAWN:
					continue
				fish += 1
			_picked[int(row["agent_id"])] = true
	else:
		for i in animals.size():
			if animals[i] is Dictionary and _picked.has(int(animals[i].get("agent_id", -1))):
				near.append([0, 0.0, i])
	var cause: Dictionary = _cause
	for entry in near:
		var animal: Variant = animals[entry[2]]
		if count >= DRAWN:
			break
		if repick and animal is Dictionary and not _picked.has(int(animal.get("agent_id", -1))):
			continue
		if not (animal is Dictionary):
			continue
		var data: Dictionary = animal
		if not data.has("agent_id"):
			continue
		if not data.has("species_id"):
			continue
		if not data.has("position_3d"):
			continue
		var agent_id: int = int(data["agent_id"])
		var species_id: String = str(data["species_id"])
		var position_3d: Vector3 = data["position_3d"]
		var heading: float = 0.0
		if data.has("heading"):
			heading = float(data["heading"])
		var distance: float = camera_pos.distance_to(position_3d)
		if distance > 80.0:
			continue
		if not scenes.has(species_id):
			continue
		var source: Variant = scenes[species_id]
		if source == null:
			continue
		var key: String = str(agent_id)
		if result.has(key):
			continue
		var node: Variant = null
		var reuse: bool = false
		if _nodes.has(key):
			if _species.has(key) and str(_species[key]) == species_id:
				node = _nodes[key]
				reuse = true
			else:
				_park(key)
				_nodes.erase(key)
				_species.erase(key)
				_headings.erase(key)
				_gait.erase(key)
				_stale.erase(key)
				_glide.erase(key)
				_tilt.erase(key)
		if not reuse:
			node = _take(species_id, source, parent)
			if node == null:
				if many and born >= NEW_A_FRAME:
					continue  # 다음 프레임에 만든다
				born += 1
				var view: Variant = preload("res://render/rigged_view.gd").new()
				var setup_result: Variant = view.setup(source)
				if not _result_ok(setup_result):
					view.free()
					continue
				parent.add_child(view)
				node = view
			if species_id == "A05":
				preload("res://render/hare_gait.gd").dress(node)  # 새 뜀(한 모습에 한 번)
			_source[key] = source
			_nodes[key] = node
			_species[key] = species_id
		var profile: Dictionary = Wander._profile(species_id)  # 읽기만
		var loco: String = str(profile.get("loco", ""))
		var action: String = str(data.get("action", ""))
		var floor_y: Variant = _floor_height(parent, position_3d) if loco == "air" else null
		var shown_y: float = position_3d.y
		# 나는 새: 시뮬레이션은 몇 걸음에 한 번 높이를 바꾼다. 계단처럼 튀지 않게 잇는다
		if loco == "air" and action != "REST":
			var was: float = float(_air_y.get(key, shown_y)) if reuse else shown_y
			if absf(was - shown_y) < AIR_JUMP_M:
				shown_y = move_toward(was, shown_y, AIR_CLIMB_MPS * clampf(delta, 0.0, 0.1))
			_air_y[key] = shown_y
		else:
			_air_y.erase(key)
		# 쉬는 새는 초당 3m로 내려앉는다
		if floor_y != null and action == "REST":
			var from_y: float = node.position.y if reuse else position_3d.y
			var dt_down: float = delta if is_finite(delta) and delta > 0.0 else 0.0
			shown_y = maxf(float(floor_y), from_y - 3.0 * dt_down) if from_y > float(floor_y) else from_y
		# 땅 동물: 시뮬레이션의 성긴 높이 대신 그려지는 땅에 발을 붙인다
		if loco == "land" and not profile.has("shore"):
			var drawn: Variant = _floor_height(parent, position_3d)
			# 습지와 잔기복의 어긋남만 맞춘다. 그보다 크면 일부러 띄운 것이다
			if drawn != null and absf(float(drawn) - position_3d.y) <= 2.5:
				shown_y = float(drawn)
		# 물가 종: 시뮬레이션의 성긴 높이 대신 그려지는 땅과 수면에 붙인다
		if profile.has("shore") or loco == "amphibious" or data.get("species_id", "") == "A05":  # 물뭍 동물도 뭍에서는 보이는 땅, 물에서는 수면. 옛 저장의 물에 뜬 멧토끼는 뭍으로 옮기기 전까지 수면에
			var feet: Variant = _shore_height(parent, position_3d)
			if feet != null:
				shown_y = float(feet)
		# 물고기: 물이 탁해 바닥에 붙이면 안 보인다. 그려지는 수면 바로 밑으로 올라와 헤엄친다(바닥보다는 위)
		if loco == "water":
			var swim: Variant = _swim_cached(key, parent, position_3d) if data.get("action", "") != "REST" else null
			if swim != null:
				shown_y = float(swim)
			else:  # 쉬는 물고기와 아주 얕은 물: 그려지는 바닥 위
				var bed: Variant = _floor_height(parent, position_3d)
				var top: Variant = _shore_height(parent, position_3d)
				if bed != null and top != null and float(bed) + 0.03 > shown_y and float(top) - float(bed) > 0.05:
					shown_y = float(bed) + 0.03
		# 반딧불이: 땅에서 0.5~2m 를 천천히 떠다닌다. 쫓기면 불을 끄고 풀로 내려앉는다(t70a)
		if species_id == "A02":
			var under: Variant = _floor_height(parent, position_3d)
			var scared: bool = str(data.get("mind", "")) == "flee" or action == "FLEE"
			if under != null:
				var up: float = 0.08 if scared else 1.25 + 0.7 * sin(Time.get_ticks_msec() * 0.0007 + agent_id * 1.7)
				shown_y = move_toward(node.position.y, float(under) + up, 0.8 * clampf(delta, 0.0, 0.1)) if reuse else float(under) + up
			_lamp(node, not scared)
		var lead: Vector2 = Vector2.ZERO
		var glides: bool = loco == "water" and action != "REST"
		if data.has("turn_still") and action != "REST" and not glides:
			var age: float = minf(float(_stale.get(key, 0.0)) + maxf(0.0, delta), 0.1)
			_stale[key] = age
			var pace: float = float(data.get("speed_mps", 0.0))
			if is_finite(pace) and pace > 0.05 and is_finite(heading):
				lead = Vector2.from_angle(heading) * pace * age
		else:
			_stale.erase(key)
		if glides:  # 뒤로 밀렸다 튀지 않게: 받은 자리 쪽으로, 몸이 보는 만큼만 나아간다
			var goal := Vector2(position_3d.x, position_3d.z)
			var glide: Array = _glide.get(key, []) if reuse else []
			if glide.is_empty() or (glide[0] as Vector2).distance_squared_to(goal) > 9.0:
				glide = [goal, heading]
			var to: Vector2 = goal - (glide[0] as Vector2)
			var gap: float = to.length()
			if gap > 0.01:
				glide[1] = to.angle()
			if gap > 0.0005:
				var faces: float = maxf(0.0, cos(angle_difference(float(_headings.get(key, glide[1])), to.angle())) - 0.1) / 0.9
				glide[0] = (glide[0] as Vector2) + to / gap * minf(gap, maxf(float(data.get("speed_mps", 0.0)), gap * 6.0) * maxf(0.0, delta) * faces)
			_glide[key] = glide
			lead = (glide[0] as Vector2) - goal
			heading = float(glide[1])
		else:
			_glide.erase(key)
		node.position = Vector3(position_3d.x + lead.x, shown_y, position_3d.z + lead.y)
		var swim_way: Vector2 = Vector2.ZERO
		if loco == "water" and not data.get("action", "") == "REST":
			var here := Vector2(node.position.x, node.position.z)
			var moved: Dictionary = _air.fish(key, here, walker, wading, delta)
			var there: Vector2 = here + (moved["off"] as Vector2)
			var there_3d := Vector3(there.x, shown_y, there.y)
			var swim_there: Variant = shown_y if (moved["off"] as Vector2) == Vector2.ZERO else _swim_height(parent, there_3d)
			if swim_there != null:
				node.position = Vector3(there.x, float(swim_there), there.y)
				if moved["fled"]:
					swim_way = moved["way"]
			else:  # 뭍으로는 안 밀린다
				_air.keep(key, moved["from"])
				node.position += Vector3((moved["from"] as Vector2).x, 0.0, (moved["from"] as Vector2).y)
		if loco == "water":
			if node.has_method("slow"):
				node.slow(4 if distance > FAR_FISH_M else 1)
		var target_heading: float = heading
		if not is_finite(target_heading):
			target_heading = 0.0
		if swim_way.length() > 0.001:
			target_heading = swim_way.angle()
		var current_heading: float = target_heading
		if _headings.has(key):
			var previous_heading: float = float(_headings[key])
			if not is_finite(previous_heading):
				previous_heading = target_heading
			var dt: float = 0.0
			if is_finite(delta) and delta > 0.0:
				dt = delta
			var diff: float = target_heading - previous_heading
			while diff > PI:
				diff -= 2.0 * PI
			while diff < -PI:
				diff += 2.0 * PI
			# 달아날 때 시뮬레이션은 초당 10라디안으로 돈다(wander.gd). 그보다 느리게 돌면 옆걸음이나 뒷걸음으로 보인다
			var rate: float = 10.0 if _air._fleeing(data) else 4.5
			current_heading = previous_heading + clampf(diff, -rate * dt, rate * dt)
		_headings[key] = current_heading
		var at_xz: Vector2 = Vector2(position_3d.x, position_3d.z)
		var tilt: Array = _tilt.get(key, [])
		if tilt.is_empty() or not reuse or (tilt[0] as Vector2).distance_squared_to(at_xz) > 0.0625:
			tilt = [at_xz, _ground_normal(parent, at_xz)]
			_tilt[key] = tilt
		var ground: Vector3 = tilt[1]
		node.basis = Basis(Quaternion(Vector3.UP, ground)) * Basis(Vector3.UP, -PI / 2.0 - current_heading)
		# 눈에 보이는 사냥(ecology/hunt.gd): 살금살금은 몸을 낮추고, 달려들 때는 뛰어오르고, 잡으면 입에 문다
		if data.get("hunt", "") == "stalk":
			node.basis = node.basis * Basis.from_scale(Vector3(1.0, 0.72, 1.0))
		node.position.y += float(data.get("lift", 0.0))
		if species_id == "A05":
			preload("res://render/hare_gait.gd").lean(node, current_heading, float(data.get("speed_mps", 0.0)), delta)
		var squirrel: Variant = data.get("squirrel")  # 사람을 보는 머리(scenes/motion_gaze.gd)가 읽는다
		node.set_meta("gaze_data", [str(data.get("mind", "")), float(data.get("alert", 0.0)), float(data.get("speed_mps", 0.0)), action, str((squirrel as Dictionary).get("state", "")) if squirrel is Dictionary else "", data.has("mind")])
		_carry(node, str(data.get("carry", "")), scenes, distance, delta)
		var airborne: bool = floor_y != null and shown_y - float(floor_y) > 1.0
		var motion: Dictionary = _motion_for(data, species_id, node, str(_gait.get(key, "")))
		var moving: bool = float(motion["speed"]) > 0.05 and action != "REST"
		var played: bool = false
		if swim_way != Vector2.ZERO and node.has_animation("scatter"):
			played = _result_ok(node.tick("scatter", 1.0, 1.0, distance, delta))
		# 나는 천적: 달아나는 먹이 쪽으로 내리꽂고, 평소에는 날갯짓과 선회
		if loco == "air" and bool(profile.get("predator", false)) and action != "REST" and floor_y != null and node.has_animation("glide"):
			var flight: Dictionary = _air.hawk(key, cause.get(agent_id), shown_y, float(floor_y), current_heading, delta)
			node.position.y = float(flight["y"])
			node.basis = node.basis * Basis(Vector3.BACK, float(flight["roll"]))
			played = _result_ok(node.tick(str(flight["clip"]), 1.0, 1.0, distance, delta))
		# 나는 종과 헤엄치는 종: 제 동작이 모델에 있으면 그것을 튼다
		if not played and (loco == "air" or loco == "water") and (moving or action == "FLEE") and action != "REST":
			var mode: String = "fly" if loco == "air" else "swim"
			var made: Dictionary = node.tick(mode, float(motion["speed"]), Wander.get_mode_speed(species_id, mode), distance, delta)
			played = _result_ok(made)
		# 자세를 다른 곳(motion_frog)이 정하는 동물: 여기서는 하려던 동작만 알려 준다
		if not played and node.has_meta("clip_owner"):
			node.set_meta("clip_want", [str(motion["clip"]), distance])
			_gait[key] = str(motion["clip"])
			played = true
		if not played and airborne:
			_freeze(node, distance, delta)
			played = true
		if not played:
			var tick_result: Variant = node.tick(str(motion["clip"]), float(motion["speed"]), float(motion["stride_speed"]), distance, delta)
			if _result_ok(tick_result):
				_gait[key] = str(motion["clip"])
			else:
				node.tick("idle", 1.0, 1.0, distance, delta)
		result[key] = node
		count += 1
	for key in _nodes.keys():
		if not result.has(key):
			_park(key)
			_nodes.erase(key)
			_species.erase(key)
			_headings.erase(key)
			_gait.erase(key)
			_stale.erase(key)
			_glide.erase(key)
			_tilt.erase(key)
			_swim.erase(key)
			_air.forget(key)
		_air_y.erase(key)
	return result

var _glow: SphereMesh = null

func _lamp(node: Node3D, lit: bool) -> void:
	var lamp: Node3D = node.get_node_or_null("lamp") as Node3D
	if lamp == null:
		if _glow == null:
			_glow = SphereMesh.new()
			_glow.radius = 0.012
			_glow.height = 0.024
			_glow.radial_segments = 8
			_glow.rings = 4
			var light := StandardMaterial3D.new()
			light.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			light.albedo_color = Color(0.75, 1.0, 0.35)
			light.emission_enabled = true
			light.emission = Color(0.7, 1.0, 0.3)
			light.emission_energy_multiplier = 2.0
			_glow.material = light
		var dot := MeshInstance3D.new()
		dot.name = "lamp"
		dot.mesh = _glow
		dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		dot.position = Vector3(0.0, 0.03, 0.06)  # 배 끝
		node.add_child(dot)
		lamp = dot
	lamp.visible = lit

func _carry(node: Node3D, species_id: String, scenes: Dictionary, distance: float, delta: float) -> void:
	var held: Node = node.get_node_or_null("carried")
	if species_id == "" or not scenes.has(species_id):
		if held != null:
			held.free()
		return
	if held == null:
		var view: Node3D = preload("res://render/rigged_view.gd").new()
		if not _result_ok(view.call("setup", scenes[species_id])):
			view.free()
			return
		view.name = "carried"
		node.add_child(view)
		# 몸 앞(-z) 입 높이에 가로로 문다
		view.transform = Transform3D(Basis(Vector3.FORWARD, 0.5).scaled(Vector3.ONE * 0.8), Vector3(0.0, 0.28, -0.55))
		held = view
	held.call("tick", "idle", 0.0, 1.0, distance, delta)


func _floor_height(parent: Node3D, at: Vector3) -> Variant:
	var target: Variant = parent
	if not target.has_method("get_world_builder"):
		return null
	var world: Variant = target.get_world_builder()
	if world == null or not world.has_method("height_at"):
		return null
	var h: Variant = world.height_at(Vector2(at.x, at.z))
	return float(h) if (h is float or h is int) and is_finite(float(h)) else null

func _shore_height(parent: Node3D, at: Vector3) -> Variant:
	var floor_y: Variant = _floor_height(parent, at)
	if floor_y == null:
		return null
	var world: Variant = parent.call("get_world_builder")
	if not world.has_method("water_at"):
		return floor_y
	var sim: Variant = parent.call("get_simulation") if parent.has_method("get_simulation") else null
	var minute: int = sim.get_total_minutes() if sim != null else 720
	var weather: Dictionary = sim.get_weather() if sim != null else {}
	var water: Dictionary = world.water_at(Vector2(at.x, at.z), minute, weather)
	if float(water.get("depth", 0.0)) <= 0.0:
		return floor_y
	return maxf(float(floor_y), float(water.get("surface_y", floor_y)) - 0.02)

# 수면 높이는 0.25m 넘게 옮겼거나 분이 바뀔 때만 다시 잰다
func _swim_cached(key: String, parent: Node3D, at: Vector3) -> Variant:
	var sim: Variant = parent.call("get_simulation") if parent.has_method("get_simulation") else null
	var minute: int = sim.get_total_minutes() if sim != null else 720
	var xz := Vector2(at.x, at.z)
	var kept: Array = _swim.get(key, [])
	if kept.is_empty() or kept[2] != minute or (kept[0] as Vector2).distance_squared_to(xz) > 0.0625:
		kept = [xz, _swim_height(parent, at), minute]
		_swim[key] = kept
	return kept[1]

# 새 물에서 그 자리에 물이 아예 없는가(사라진 윗강에 놓인 물고기)
func _no_water(parent: Node3D, at: Vector3) -> bool:
	var world: Variant = parent.call("get_world_builder") if parent.has_method("get_world_builder") else null
	if world == null or not Water.unified or not world.has_method("get_world_data"):
		return false
	var ways: Dictionary = world.get_world_data().get("waterways", {})
	var bed: Variant = _floor_height(parent, at)
	if bed == null or not ways.has("heights") or not ways.has("size"):
		return false
	var sim: Variant = parent.call("get_simulation") if parent.has_method("get_simulation") else null
	var minute: int = sim.get_total_minutes() if sim != null else 720
	var top: Dictionary = Water.surface_at(Vector2(at.x, at.z), minute, sim.get_weather() if sim != null else {}, ways)
	return top.is_empty() or float(top["y"]) - float(bed) <= 0.025

# 물고기가 뜨는 높이. 물이 8cm 보다 얕으면 null
func _swim_height(parent: Node3D, at: Vector3) -> Variant:
	var bed: Variant = _floor_height(parent, at)
	if bed == null:
		return null
	var world: Variant = parent.call("get_world_builder")
	var surface: float = -INF
	if world.has_method("get_world_data"):
		var sim: Variant = parent.call("get_simulation") if parent.has_method("get_simulation") else null
		var data: Dictionary = world.get_world_data()
		var minute: int = sim.get_total_minutes() if sim != null else 720
		if minute != _corner_minute:  # 물때는 분마다만 달라진다
			_corner_minute = minute
			_corners.clear()
			_weather = sim.get_weather() if sim != null else {}
		surface = Wade.drawn_surface(data.get("waterways", {}), Vector2(at.x, at.z), minute, _weather, _corners)
	if not is_finite(surface):
		var computed: Variant = _shore_height(parent, at)
		surface = float(computed) + 0.02 if computed != null else float(bed)
	if surface - float(bed) <= 0.08:
		return null
	return maxf(float(bed) + 0.03, surface - 0.035)

# 공중에서는 다리를 젓지 않는다: 뛰는 동작의 한 자세에서 멈춘다
func _freeze(node: Variant, distance: float, delta: float) -> void:
	var held: Dictionary = node.tick("run", 0.0, 1.0, distance, delta)
	if not _result_ok(held):
		node.tick("idle", 0.0, 1.0, distance, delta)

# 몸 속도에 가장 가까운(비율로) 보폭의 동작. 지금 동작은 15% 안에서는 바꾸지 않는다
func _pick_gait(node: Variant, table: Dictionary, speed: float, current: String) -> String:
	var player: Variant = node.get("_player") if node != null else null
	var best: String = ""
	var best_cost: float = INF
	var current_cost: float = INF
	for clip: String in table:
		if player != null and not player.has_animation(clip):
			continue
		var cost: float = absf(log(speed / float(table[clip])))
		if cost < best_cost:
			best = clip
			best_cost = cost
		if clip == current:
			current_cost = cost
	if current_cost - best_cost < 2.0 * log(1.15):
		return current
	return best

func _motion_for(data: Dictionary, species_id: String, node: Variant = null, current: String = "") -> Dictionary:
	var speed: float = 0.0
	if data.has("speed_mps"):
		var raw_speed: Variant = data["speed_mps"]
		if raw_speed is float or raw_speed is int:
			var numeric_speed: float = float(raw_speed)
			if is_finite(numeric_speed) and numeric_speed >= 0.0:
				speed = numeric_speed
	var table: Dictionary = STRIDE.get(species_id, {"walk": 1.407, "run": 4.503})
	match species_id:
		"A02":
			table = {"walk": 1.2, "run": 2.4}
		"A03":
			table = {"walk": 0.8, "run": 1.6}
	var squirrel_state: String = ""
	if data.has("squirrel") and data["squirrel"] is Dictionary:
		var squirrel: Dictionary = data["squirrel"]
		if squirrel.has("state"):
			squirrel_state = str(squirrel["state"])
	var action: String = ""
	if data.has("action"):
		action = str(data["action"])
	var eating: bool = false
	if data.has("eating"):
		eating = bool(data["eating"])
	var ate: bool = false
	if data.has("ate"):
		ate = bool(data["ate"])
	var mind: String = str(data.get("mind", ""))
	var fleeing: bool = action == "FLEE" or squirrel_state == "flee"
	if fleeing:
		return _gait_motion(node, species_id, table, speed, current, "run")
	# 알아챔: 귀를 들면 먹던 고개를 들고, 멈춰 볼 때는 경계 자세
	if mind == "look":
		return {"clip": "alert", "speed": speed, "stride_speed": 0.0}
	if mind == "ear" and speed <= 0.05:
		return {"clip": "alert", "speed": speed, "stride_speed": 0.0}
	if squirrel_state == "alert":
		return {"clip": "alert", "speed": speed, "stride_speed": 0.0}
	if eating or squirrel_state == "eat" or ate:
		return {"clip": "eat", "speed": speed, "stride_speed": 0.0}
	if action == "REST" or squirrel_state == "nest" or squirrel_state == "rest":
		return {"clip": "sleep", "speed": speed, "stride_speed": 0.0}
	if speed > 0.05:
		return _gait_motion(node, species_id, table, speed, current, "walk")
	return {"clip": "idle", "speed": speed, "stride_speed": 0.0}

func _gait_motion(node: Variant, species_id: String, table: Dictionary, speed: float, current: String, still: String) -> Dictionary:
	if speed <= 0.05:
		return {"clip": still, "speed": speed, "stride_speed": float(table.get(still, 1.0))}
	var clip: String = _pick_gait(node, table, speed, current)
	if clip == "":
		return {"clip": still, "speed": speed, "stride_speed": speed / clampf(speed / float(table.get(still, 1.0)), 0.6, 1.8)}
	var ratio: float = speed / float(table[clip])
	# 청설모는 초당 4.5m로 다닌다(wander.gd). 1.8배에서 자르면 발이 1.8m/s씩 미끄러진다. 작은 짐승은 발이 잦다
	var held: float = clampf(ratio, 0.6, 2.7 if species_id == "A06" and clip == "run" else 1.8)
	if absf(held - ratio) > 0.001:
		var tag: String = species_id + "/" + clip
		clipped[tag] = int(clipped.get(tag, 0)) + 1
	return {"clip": clip, "speed": speed, "stride_speed": speed / held}

func _ground_normal(parent: Node3D, xz: Vector2) -> Vector3:
	var world: Variant = null
	var target: Variant = parent
	if target != null:
		if target.has_method("get_world_builder"):
			var builder: Variant = target.get_world_builder()
			if builder != null and builder.has_method("height_at"):
				world = builder
		if world == null and target.has_method("height_at"):
			world = target
	if world == null:
		return Vector3.UP
	var east: Variant = world.height_at(xz + Vector2(2.0, 0.0))
	var west: Variant = world.height_at(xz - Vector2(2.0, 0.0))
	var south: Variant = world.height_at(xz + Vector2(0.0, 2.0))
	var north: Variant = world.height_at(xz - Vector2(0.0, 2.0))
	if not (east is float or east is int):
		return Vector3.UP
	if not (west is float or west is int):
		return Vector3.UP
	if not (south is float or south is int):
		return Vector3.UP
	if not (north is float or north is int):
		return Vector3.UP
	var east_height: float = float(east)
	var west_height: float = float(west)
	var south_height: float = float(south)
	var north_height: float = float(north)
	if not is_finite(east_height) or not is_finite(west_height) or not is_finite(south_height) or not is_finite(north_height):
		return Vector3.UP
	var grad_x: float = (east_height - west_height) / 4.0
	var grad_z: float = (south_height - north_height) / 4.0
	var normal: Vector3 = Vector3(-grad_x, 1.0, -grad_z)
	if normal.length() < 0.001:
		return Vector3.UP
	var unit: Vector3 = normal.normalized()
	if unit.y < 0.866:
		var flat: Vector3 = Vector3(unit.x, 0.0, unit.z)
		var flat_len: float = flat.length()
		if flat_len < 0.0001:
			return Vector3.UP
		flat /= flat_len
		return Vector3(flat.x * 0.5, 0.866, flat.z * 0.5)
	return unit

