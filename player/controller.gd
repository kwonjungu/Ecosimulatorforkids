# file: player/controller.gd
extends CharacterBody3D

const Water := preload("res://world/water.gd")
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

var move_input: Vector2 = Vector2.ZERO
var sprinting: bool = false
var camera_yaw: float = 0.0
var camera_pitch: float = -0.25
var water_depth: float = 0.0
var next_water_depth: float = 0.0
var gravity_enabled: bool = true
var max_water_depth: float = MAX_WATER_DEPTH_M

func set_input(dir: Vector2, sprint: bool, yaw: float, cur_water_depth: float = 0.0, ahead_water_depth: float = -1.0) -> void:
	if not is_finite(dir.x) or not is_finite(dir.y):
		dir = Vector2.ZERO
	move_input = dir.limit_length(1.0)
	sprinting = sprint
	camera_yaw = yaw
	water_depth = cur_water_depth
	next_water_depth = ahead_water_depth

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
	if cur_water_depth > max_water_depth + DEPTH_EPSILON_M:
		return false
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
	var cur: float = water_depth if cur_water_depth < 0.0 else cur_water_depth
	var ahead: float = next_water_depth if ahead_water_depth < 0.0 else ahead_water_depth
	var target: Vector3 = compute_target_velocity(move_input, sprinting, camera_yaw, cur, ahead)
	var blocked: bool = is_deep_water_blocked(cur, ahead)
	var curr_h: Vector2 = Vector2(velocity.x, velocity.z)
	var target_h: Vector2 = Vector2(target.x, target.z)
	var diff: Vector2 = target_h - curr_h
	var turn_decel: bool = curr_h.length() > 0.0 and target_h.length() > 0.0 and absf(curr_h.angle_to(target_h)) > deg_to_rad(45.0)
	var rate: float = STOP_DECEL if move_input == Vector2.ZERO else DECEL if target_h == Vector2.ZERO or turn_decel or target_h.length() < curr_h.length() - 0.001 else ACCEL
	var max_step: float = rate * delta
	if diff.length() <= max_step:
		curr_h = target_h
	else:
		curr_h += diff.normalized() * max_step
	velocity.x = curr_h.x
	velocity.z = curr_h.y
	if gravity_enabled and not is_on_floor():
		velocity.y -= GRAVITY * delta
	elif is_on_floor():
		velocity.y = minf(velocity.y, 0.0)
	if is_inside_tree():
		move_and_slide()
	return {"position": global_position, "velocity": velocity, "blocked_by_water": blocked, "on_floor": is_on_floor()}

func _physics_process(delta: float) -> void:
	step_move(delta)
