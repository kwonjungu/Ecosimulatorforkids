# file: render/animal_views.gd
extends RefCounted

var _nodes: Dictionary = {}
var _species: Dictionary = {}

var _headings: Dictionary = {}

var _gait: Dictionary = {}

var _stale: Dictionary = {}  # 계산을 건너뛴 시간(초): 그동안은 속도·방향으로 이어 그린다
var _tilt: Dictionary = {}  # [땅 기울기를 잰 x,z, 그 법선]

# 배율이 0.6~1.8 밖이라 잘린 횟수. 키는 "종/동작"
var clipped: Dictionary = {}

const Wander := preload("res://ecology/wander.gd")

# forge/rig의 *_anim.json speed_mps: 동작 1배속일 때 발이 땅을 미는 속도(m/s)
const STRIDE := {
	"A05": {"hop": 1.5, "run": 3.5},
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

func _clear_all() -> void:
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
	var near: Array = []
	for i in animals.size():
		if animals[i] is Dictionary and animals[i].has("position_3d") and scenes.has(str(animals[i].get("species_id", ""))):
			var d: float = camera_pos.distance_to(animals[i]["position_3d"])
			if d <= 80.0:
				near.append([d, i])
	near.sort()
	for entry in near:
		var animal: Variant = animals[entry[1]]
		if count >= 24:
			break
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
				var stale: Variant = _nodes[key]
				stale.free()
				_nodes.erase(key)
				_species.erase(key)
				_headings.erase(key)
				_gait.erase(key)
				_stale.erase(key)
				_tilt.erase(key)
		if not reuse:
			var view: Variant = preload("res://render/rigged_view.gd").new()
			var setup_result: Variant = view.setup(source)
			if not _result_ok(setup_result):
				view.free()
				continue
			parent.add_child(view)
			node = view
			_nodes[key] = node
			_species[key] = species_id
		var profile: Dictionary = Wander._profile(species_id)  # 읽기만
		var loco: String = str(profile.get("loco", ""))
		var action: String = str(data.get("action", ""))
		var floor_y: Variant = _floor_height(parent, position_3d) if loco == "air" else null
		var shown_y: float = position_3d.y
		# 쉬는 새는 초당 3m로 내려앉는다
		if floor_y != null and action == "REST":
			var from_y: float = node.position.y if reuse else position_3d.y
			var dt_down: float = delta if is_finite(delta) and delta > 0.0 else 0.0
			shown_y = maxf(float(floor_y), from_y - 3.0 * dt_down) if from_y > float(floor_y) else from_y
		# 물가 종: 시뮬레이션의 성긴 높이 대신 그려지는 땅과 수면에 붙인다
		if profile.has("shore"):
			var feet: Variant = _shore_height(parent, position_3d)
			if feet != null:
				shown_y = float(feet)
		var lead: Vector2 = Vector2.ZERO
		if data.has("turn_still") and action != "REST":
			var age: float = minf(float(_stale.get(key, 0.0)) + maxf(0.0, delta), 0.1)
			_stale[key] = age
			var pace: float = float(data.get("speed_mps", 0.0))
			if is_finite(pace) and pace > 0.05 and is_finite(heading):
				lead = Vector2.from_angle(heading) * pace * age
		else:
			_stale.erase(key)
		node.position = Vector3(position_3d.x + lead.x, shown_y, position_3d.z + lead.y)
		var target_heading: float = heading
		if not is_finite(target_heading):
			target_heading = 0.0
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
			current_heading = previous_heading + clampf(diff, -4.5 * dt, 4.5 * dt)
		_headings[key] = current_heading
		var at_xz: Vector2 = Vector2(position_3d.x, position_3d.z)
		var tilt: Array = _tilt.get(key, [])
		if tilt.is_empty() or not reuse or (tilt[0] as Vector2).distance_squared_to(at_xz) > 0.0625:
			tilt = [at_xz, _ground_normal(parent, at_xz)]
			_tilt[key] = tilt
		var ground: Vector3 = tilt[1]
		node.basis = Basis(Quaternion(Vector3.UP, ground)) * Basis(Vector3.UP, -PI / 2.0 - current_heading)
		var airborne: bool = floor_y != null and shown_y - float(floor_y) > 1.0
		var motion: Dictionary = _motion_for(data, species_id, node, str(_gait.get(key, "")))
		var moving: bool = float(motion["speed"]) > 0.05 and action != "REST"
		var played: bool = false
		# 나는 종과 헤엄치는 종: 제 동작이 모델에 있으면 그것을 튼다
		if (loco == "air" or loco == "water") and (moving or action == "FLEE") and action != "REST":
			var mode: String = "fly" if loco == "air" else "swim"
			var made: Dictionary = node.tick(mode, float(motion["speed"]), Wander.get_mode_speed(species_id, mode), distance, delta)
			played = _result_ok(made)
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
			var stale_node: Variant = _nodes[key]
			stale_node.free()
			_nodes.erase(key)
			_species.erase(key)
			_headings.erase(key)
			_gait.erase(key)
			_stale.erase(key)
			_tilt.erase(key)
	return result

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
	var fleeing: bool = action == "FLEE" or squirrel_state == "flee"
	if fleeing:
		return _gait_motion(node, species_id, table, speed, current, "run")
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
	var held: float = clampf(ratio, 0.6, 1.8)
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
	return normal.normalized()
