# file: player/controller.gd
extends CharacterBody3D

const Water := preload("res://world/water.gd")
const Solids := preload("res://world/solids.gd")
const WALK_SPEED := 3.2
const SPRINT_SPEED := 5.8
const ACCEL := 64.0
const DECEL := 48.0
const STOP_DECEL := 14.0  # 손을 놓으면 걸음 한두 번에 선다
const GRAVITY := 19.6
const MAX_WATER_DEPTH_M := 1.2
const DEPTH_EPSILON_M := 0.001 # float32 지형에서 1.2 m가 1.2000001 m로 나오는 오차
const CAM_MIN_PITCH_DEG := -60.0
const CAM_MAX_PITCH_DEG := 55.0
const DEFAULT_SPRING_LEN := 4.5
const STEP_HEIGHT := 0.36  # 이보다 낮은 턱은 걸어서 올라선다
const STEP_REACH := 0.22  # 올라설 때 턱 위로 내딛는 거리
const SWIM_PUSH_SEC := 0.4  # 깊은 쪽으로 이만큼 더 밀면 헤엄친다
const SWIM_FROM_M := 0.6  # 이보다 얕은 데서는 밀어도 헤엄치지 않는다
const SWIM_OUT_M := 1.1  # 이보다 얕아지면 선다. 들어가는 깊이(1.2)와 달라 경계에서 떨지 않는다
const SWIM_FLOAT_M := 1.3  # 물낯에서 발 자리까지
const SWIM_SPEED := 0.9  # 평영
const CRAWL_SPEED := 1.3  # 자유형(Shift)
const SWIM_ACCEL := 2.5

var move_input: Vector2 = Vector2.ZERO
var sprinting: bool = false
var camera_yaw: float = 0.0
var camera_pitch: float = -0.25
var water_depth: float = 0.0
var next_water_depth: float = 0.0
var gravity_enabled: bool = true
var max_water_depth: float = MAX_WATER_DEPTH_M
var swimming: bool = false
var swim_surface: float = 0.0  # 헤엄치는 물낯의 높이
var swim_from: Vector3 = Vector3.ZERO  # 들어간 자리. 너무 멀어지면 물살이 이쪽으로 민다
var swim_leash: float = 60.0  # main_water_edge 가 밤과 비에 줄인다
var _push_sec: float = 0.0
var _snap: float = 0.0  # 헤엄치기 전의 바닥 붙임
var _was_deep: bool = false  # 들어간 뒤 SWIM_OUT_M 보다 깊어진 적이 있는가
var _bob: float = 0.0
var _solids := Solids.new()  # 둘레의 단단한 것
var _last_at: Vector3 = Vector3.INF
var _lift: float = 0.0  # 턱을 오를 때 카메라가 뒤따라오는 남은 높이

func set_input(dir: Vector2, sprint: bool, yaw: float, cur_water_depth: float = 0.0, ahead_water_depth: float = -1.0) -> void:
	if not is_finite(dir.x) or not is_finite(dir.y):
		dir = Vector2.ZERO
	move_input = dir.limit_length(1.0)
	sprinting = sprint
	camera_yaw = yaw
	_moved()
	water_depth = cur_water_depth
	next_water_depth = ahead_water_depth
	if swimming and cur_water_depth >= SWIM_OUT_M:
		_was_deep = true
	if swimming and cur_water_depth < (SWIM_OUT_M if _was_deep else 0.9):
		stop_swim(cur_water_depth)
	elif not swimming and is_inside_tree() and cur_water_depth > max_water_depth + 0.25:  # 저장을 불러왔거나 밀물이 찼다
		start_swim(global_position.y + cur_water_depth)  # 바닥을 딛고 있으니 수심만큼 위가 물낯이다

func start_swim(surface_y: float) -> void:
	if not swimming:
		_snap = floor_snap_length
		floor_snap_length = 0.0  # 켜 두면 뜬 몸이 매번 바닥으로 끌려 내려간다
	swimming = true
	swim_surface = surface_y
	swim_from = global_position
	_push_sec = 0.0
	_was_deep = false
	velocity.y = 0.0

func stop_swim(depth: float = -1.0) -> void:
	if swimming and depth > 0.0:  # 0 은 잔교나 다리 위다. 높이를 지킨다
		global_position.y = swim_surface - depth  # 바닥에 선다
	if swimming:
		floor_snap_length = _snap
	swimming = false
	_push_sec = 0.0
	velocity.y = 0.0

## 자리가 1m 넘게 바뀌면(저장을 불러오거나 옮겨 놓음) 헤엄과 턱 오르던 카메라 높이를 버린다
func _moved() -> void:
	if not is_inside_tree() or global_position.distance_squared_to(_last_at) <= 1.0:
		return
	_lift = 0.0
	if _last_at.is_finite():
		stop_swim()
	var boom: Node3D = get_node_or_null("SpringArm3D") as Node3D
	if boom != null:
		boom.position.y = 1.45
	_last_at = global_position

func swim_state() -> Dictionary:
	return {"surface": swim_surface, "from": swim_from, "was_deep": _was_deep} if swimming else {}

## 저장한 헤엄을 되살린다. 자리를 옮긴 뒤에 부른다. 빈 것이면 헤엄을 끝낸다
func restore_swim(state: Variant) -> void:
	stop_swim()
	_last_at = global_position if is_inside_tree() else Vector3.INF
	if not (state is Dictionary) or not ((state as Dictionary).get("surface") is float) or not ((state as Dictionary).get("from") is Vector3):
		return
	var saved: Dictionary = state
	if not is_finite(saved["surface"] + (saved["from"] as Vector3).length()):
		return
	start_swim(saved["surface"])
	swim_from = saved["from"]
	_was_deep = saved.get("was_deep") == true

## 헤엄의 수평 속도: 팔 젓기에 맞춘 빠르기, 들어간 곳에서 너무 멀면 되미는 물살
func swim_velocity(dir: Vector2, sprint: bool, yaw: float) -> Vector3:
	var target: Vector3 = compute_move_direction(dir, yaw) * (CRAWL_SPEED if sprint else SWIM_SPEED)
	var back := Vector3(swim_from.x - global_position.x, 0.0, swim_from.z - global_position.z) if is_inside_tree() else Vector3.ZERO
	var over: float = back.length() - swim_leash
	if over > 0.0:
		target += back.normalized() * minf(2.0, over * 0.2)
	var flow: Vector2 = get_meta("water_flow", Vector2.ZERO)  # 물살(motion_wade 가 적는다)
	target += Vector3(flow.x, 0.0, flow.y)
	return target

func set_camera_angles(yaw_rad: float, pitch_rad: float) -> void:
	camera_yaw = yaw_rad
	camera_pitch = clampf(pitch_rad, deg_to_rad(CAM_MIN_PITCH_DEG), deg_to_rad(CAM_MAX_PITCH_DEG))
	var arm: Node3D = get_node_or_null("SpringArm3D") as Node3D
	if arm != null:
		arm.rotation = Vector3(camera_pitch, camera_yaw, 0.0)

func compute_move_direction(dir: Vector2, yaw: float) -> Vector3:
	if not is_finite(dir.x) or not is_finite(dir.y) or not is_finite(yaw):
		return Vector3.ZERO
	var d: Vector2 = dir.limit_length(1.0)
	var forward: Vector3 = Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right: Vector3 = Vector3(cos(yaw), 0.0, -sin(yaw))
	return right * d.x + forward * d.y

func is_deep_water_blocked(cur_water_depth: float, ahead_water_depth: float) -> bool:
	if cur_water_depth > max_water_depth + DEPTH_EPSILON_M:  # 이미 깊으면 얕은 쪽으로만 나온다
		return ahead_water_depth > cur_water_depth + 0.05
	return ahead_water_depth > max_water_depth + DEPTH_EPSILON_M

func compute_target_velocity(dir: Vector2, sprint: bool, yaw: float, cur_water_depth: float, ahead_water_depth: float) -> Vector3:
	if is_deep_water_blocked(cur_water_depth, ahead_water_depth):
		return Vector3.ZERO
	var speed: float = SPRINT_SPEED if sprint else WALK_SPEED
	var target: Vector3 = compute_move_direction(dir, yaw) * speed
	if cur_water_depth > 0.2:
		var factor: float = clampf(1.0 - (cur_water_depth - 0.2) * 0.35, 0.55, 1.0)
		target.x *= factor
		target.z *= factor
	if cur_water_depth <= max_water_depth + DEPTH_EPSILON_M and ahead_water_depth > cur_water_depth and ahead_water_depth >= max_water_depth - 0.3 and ahead_water_depth <= max_water_depth + DEPTH_EPSILON_M:
		var edge_factor: float = clampf((max_water_depth - minf(ahead_water_depth, max_water_depth)) / 0.3, 0.0, 1.0)
		if ahead_water_depth > max_water_depth and ahead_water_depth - max_water_depth <= 0.000001:
			edge_factor = 1.0
		target.x *= edge_factor
		target.z *= edge_factor
	return target

func apply_water_guard(pos_xz: Vector2, next_xz: Vector2, minute: int, weather: Dictionary, waterways: Dictionary) -> Vector2:
	var result: Dictionary = Water.water_at(next_xz, minute, weather, waterways)
	var depth: float = float(result.get("depth", 0.0))
	if not is_finite(depth):
		return pos_xz
	if depth > max_water_depth + DEPTH_EPSILON_M:
		return pos_xz
	return next_xz

func step_move(delta: float, cur_water_depth: float = -1.0, ahead_water_depth: float = -1.0) -> Dictionary:
	_moved()
	var cur: float = water_depth if cur_water_depth < 0.0 else cur_water_depth
	var ahead: float = next_water_depth if ahead_water_depth < 0.0 else ahead_water_depth
	if not swimming and move_input != Vector2.ZERO and cur >= SWIM_FROM_M and ahead > max_water_depth + DEPTH_EPSILON_M:
		_push_sec += delta
		if _push_sec >= SWIM_PUSH_SEC and is_inside_tree():
			start_swim(global_position.y + cur)
	else:
		_push_sec = 0.0
	var target: Vector3 = swim_velocity(move_input, sprinting, camera_yaw) if swimming else compute_target_velocity(move_input, sprinting, camera_yaw, cur, ahead)
	var blocked: bool = not swimming and is_deep_water_blocked(cur, ahead)
	var curr_h: Vector2 = Vector2(velocity.x, velocity.z)
	var target_h: Vector2 = Vector2(target.x, target.z)
	var diff: Vector2 = target_h - curr_h
	var turn_decel: bool = curr_h.length() > 0.0 and target_h.length() > 0.0 and absf(curr_h.angle_to(target_h)) > deg_to_rad(45.0)
	var rate: float = STOP_DECEL if move_input == Vector2.ZERO else DECEL if target_h == Vector2.ZERO or turn_decel or target_h.length() < curr_h.length() - 0.001 else ACCEL
	var max_step: float = (SWIM_ACCEL if swimming else rate) * delta
	if diff.length() <= max_step:
		curr_h = target_h
	else:
		curr_h += diff.normalized() * max_step
	velocity.x = curr_h.x
	velocity.z = curr_h.y
	if swimming:
		velocity.y = 0.0
	elif gravity_enabled and not is_on_floor():
		velocity.y -= GRAVITY * delta
	elif is_on_floor():
		velocity.y = minf(velocity.y, 0.0)
	if is_inside_tree():
		_solids.follow(self)
		if not swimming and is_on_floor() and is_on_wall():  # 무엇에 걸렸을 때만 올라설 수 있는지 본다
			_step_up(Vector3(velocity.x, 0.0, velocity.z) * delta)
		move_and_slide()
		if swimming:  # 물낯에 떠서 너울을 탄다. 얕은 데서는 바닥 위로
			_bob += delta
			var want: float = swim_surface - minf(SWIM_FLOAT_M, cur) + sin(_bob * 1.7) * 0.04
			global_position.y = move_toward(global_position.y, want, delta * 1.2)
		_follow_lift(delta)
		_last_at = global_position
	return {"position": global_position, "velocity": velocity, "blocked_by_water": blocked, "on_floor": is_on_floor()}

func _physics_process(delta: float) -> void:
	step_move(delta)
## 앞이 낮은 턱에 걸리면 그 위로 올려 놓는다. 벽, 높은 턱, 내리막에서는 아무것도 하지 않는다
func _step_up(motion: Vector3) -> void:
	if motion.length_squared() < 0.000001:
		return
	var from: Transform3D = global_transform
	var hit := KinematicCollision3D.new()
	if not test_move(from, motion, hit) or hit.get_normal().y > 0.7:
		return
	var lift := Vector3(0.0, STEP_HEIGHT, 0.0)
	if test_move(from, lift):
		return
	var ahead: Vector3 = motion.normalized() * maxf(motion.length(), STEP_REACH)
	var over: Transform3D = from.translated(lift)
	if test_move(over, ahead):
		return
	over = over.translated(ahead)
	var down := KinematicCollision3D.new()
	if not test_move(over, -lift, down) or down.get_normal().y < 0.7:
		return
	# 둥근 몸은 턱 모서리에 닿는다. 내려 본 자리가 아니라 모서리 높이에 세우고, 손을 떼도 걸치지 않게 조금 더 안으로 든다
	var edge: Vector3 = down.get_position()
	var gain: float = edge.y - from.origin.y
	if gain < 0.02 or gain > STEP_HEIGHT + 0.01:
		return
	var way: Vector3 = motion.normalized()
	var extra: Vector3 = way * clampf(Vector2(edge.x - over.origin.x, edge.z - over.origin.z).dot(Vector2(way.x, way.z)) - 0.08, 0.0, 0.2)
	over.origin.y = from.origin.y + gain + 0.005
	if extra.length_squared() > 0.0 and not test_move(over, extra):
		over = over.translated(extra)
	global_position = over.origin
	_lift = minf(_lift + gain, 0.5)

func _follow_lift(delta: float) -> void:
	var arm: Node3D = get_node_or_null("SpringArm3D") as Node3D
	if arm == null or (_lift <= 0.0 and is_equal_approx(arm.position.y, 1.45)):
		return
	_lift = move_toward(_lift, 0.0, delta * 1.5)
	arm.position.y = 1.45 - _lift
