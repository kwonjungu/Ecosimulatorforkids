# file: player/controller.gd
extends CharacterBody3D

const Water := preload("res://world/water.gd")
const Solids := preload("res://world/solids.gd")
const Wade := preload("res://scenes/motion_wade.gd")
const Vault := preload("res://player/vault.gd")
const JUMP_MPS := 4.4  # 0.5m 쯤 뛰어오른다
const JUMP_ASK_SEC := 0.15  # 땅에 닿기 바로 앞에 눌러도 받아 준다
const AIR_STEER := 0.12  # 뛰어오른 동안 방향을 바꾸는 힘의 몫
const LAND_SEC := 0.32  # 선 채로 내려앉았을 때 무릎을 굽혔다 펴는 동안
const WALK_SPEED := 1.8  # 걷기
const JOG_SPEED := 3.2  # Shift 를 누르고 JOG_SEC 안에
const JOG_SEC := 0.4
const RUN_SEC := 1.2  # 그 뒤 이만큼 더 누르면 SPRINT_SPEED
const SLOW_SEC := 0.5  # 떼면 이만큼에 걸음으로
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
const SLIP_AFTER := 0.1  # 밀고 있는데 이만큼 제자리면 걸린 것이다
const SLIP_SIDE := [0.1, 0.2, 0.3, 0.4]  # 이만큼 안에서 옆이 열려 있으면 비껴 간다. 줄기 한가운데와 긴 벽은 이보다 멀어 그대로 선다
const SWIM_PUSH_SEC := 0.4  # 깊은 쪽으로 이만큼 더 밀면 헤엄친다
const SWIM_FROM_M := 0.6  # 이보다 얕은 데서는 밀어도 헤엄치지 않는다
const SWIM_OUT_M := 1.1  # 이보다 얕아지면 선다. 들어가는 깊이(1.2)와 달라 경계에서 떨지 않는다
const SWIM_FLOAT_M := 1.3  # 물낯에서 발 자리까지
const SWIM_SPEED := 0.9  # 평영
const CRAWL_SPEED := 1.3  # 자유형(Shift)
const SWIM_ACCEL := 2.5
const FALL_NET_M := 3.0  # 발이 그 자리 땅보다 이만큼 내려가면 되돌린다
const SPLASH_M := 0.2  # 떨어질 때는 발이 물낯 아래 이만큼 들어가야 헤엄친다

var _pace: float = WALK_SPEED  # 지금 낼 수 있는 빠르기(걷기에서 달리기까지 이어진다)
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
var _held_sec: float = 0.0  # 밀고 있는데 나아가지 못한 시간
var _slip_side: float = 0.0  # 비껴 가는 쪽(1 오른쪽, -1 왼쪽, 0 아직)
var water_top: float = NAN  # 낮은 마른 둔덕 앞의 깊은 물낯(main_water_edge 가 프레임마다 적는다). 갑판 위에서는 안 적힌다
var _snap: float = 0.0  # 헤엄치기 전의 바닥 붙임
var _was_deep: bool = false  # 들어간 뒤 SWIM_OUT_M 보다 깊어진 적이 있는가
var _bob: float = 0.0
var _solids := Solids.new()  # 둘레의 단단한 것
var _vault := Vault.new()
var _jump_ask: float = 0.0
var _jump_held: bool = false
var _airborne: bool = false  # 스페이스바로 뛰어올라 아직 땅에 닿지 않았다
var _landing: float = 0.0
var _last_at: Vector3 = Vector3.INF
var _safe: Vector3 = Vector3.INF  # 마지막으로 딛은 자리
var _net_y: float = INF  # 지난 걸음에 떠 있던 높이
var _lift: float = 0.0  # 턱을 오를 때 카메라가 뒤따라오는 남은 높이
# 몸은 1초에 60번 박자로만 움직인다. 화면은 다른 때에 그려지므로 그대로 두면 한 장면은 그 자리, 다음 장면은 두 걸음씩 가서 뚝뚝 끊긴다.
# 그래서 그릴 때는 앞 박자와 이번 박자 사이의 자리에 세우고(show_between), 다음 박자 앞에 참 자리로 되돌린다(tick_begin)
var _tick_from: Vector3 = Vector3.INF
var _tick_to: Vector3 = Vector3.INF
var _shown: Vector3 = Vector3.INF  # 그리려고 세운 자리. 그동안 누가 몸을 옮겼는지 이것으로 안다

func set_input(dir: Vector2, sprint: bool, yaw: float, cur_water_depth: float = 0.0, ahead_water_depth: float = -1.0) -> void:
	if not is_finite(dir.x) or not is_finite(dir.y):
		dir = Vector2.ZERO
	move_input = dir.limit_length(1.0)
	sprinting = sprint
	camera_yaw = yaw
	_moved()
	water_depth = cur_water_depth
	next_water_depth = ahead_water_depth
	# 깊은 물 속 바위 위: 깊이는 땅 바닥이 아니라 발에서 물낯까지다. 땅 값으로 재면 서 있어도 억지로 헤엄이 됐다
	if cur_water_depth > max_water_depth - 0.2 and is_inside_tree() and _on_solid():
		var top: float = _real_surface()
		if is_finite(top) and top - global_position.y < cur_water_depth - 0.3:
			cur_water_depth = maxf(0.0, top - global_position.y)
			water_depth = cur_water_depth
			if not swimming:
				water_top = top  # 바위에서 깊은 쪽으로 밀면 헤엄을 시작한다
	if swimming and cur_water_depth >= SWIM_OUT_M:
		_was_deep = true
	# 막 들어선 때(아직 깊은 적 없음)는 더 깊은 쪽으로 미는 동안 헤엄을 이어 간다. 아니면 첫 프레임에 도로 끝난다
	var entering: bool = not _was_deep and (cur_water_depth >= SWIM_FROM_M - 0.1 or ahead_water_depth > max_water_depth - 0.2) and move_input != Vector2.ZERO and ahead_water_depth > cur_water_depth
	if swimming and not entering and cur_water_depth < (SWIM_OUT_M if _was_deep else 0.9):
		stop_swim(cur_water_depth)
	elif not swimming and is_inside_tree() and cur_water_depth > max_water_depth + 0.25:  # 저장을 불러왔거나 밀물이 찼다
		var surface: float = _real_surface()
		if not is_finite(surface):
			start_swim(global_position.y + cur_water_depth)  # 물낯을 모르면 바닥을 딛고 있다고 본다
		elif global_position.y <= surface - (0.0 if is_on_floor() else SPLASH_M) and not _stands(surface):  # 잠긴 바위에서 발이 한 프레임 떠도 서 있는 것이다
			start_swim(surface)

## 발밑에 딛고 설 만한 바닥(땅이든 바위든)이 있는가: 그 바닥에서 물낯까지가 들어가는 깊이보다 얕다

func _push_into(cur: float) -> void:
	var push: Vector3 = compute_move_direction(move_input, camera_yaw).normalized()
	if cur >= SWIM_FROM_M:  # 물속을 딛고 있다
		var surface: float = _real_surface()
		if not is_finite(surface):
			surface = global_position.y + cur
		if global_position.y <= surface - (0.0 if is_on_floor() else SPLASH_M) and _can_enter(surface, push):
			start_swim(surface)
	elif is_on_floor():  # 마른 둔덕. 공중에서는 시작하지 않는다. 물낯은 미는 쪽 앞의 것
		var ahead: Vector3 = compute_move_direction(move_input, camera_yaw) * 1.2  # main 과 main_water_edge 가 보는 거리와 같게(살짝 기울인 막대)
		var there: float = _real_surface(Vector2(ahead.x, ahead.z))
		var level: float = there if is_finite(there) else water_top
		if is_finite(level) and _can_enter(level, push):
			start_swim(level)

## 발밑(또는 off 만큼 떨어진 곳)의 화면에 그려진 물낯. 알 수 없으면 NAN

func _real_surface(off: Vector2 = Vector2.ZERO) -> float:
	var host: Node = get_parent()
	if host == null or not host.has_method("get_world_builder") or not host.has_method("get_simulation"):
		return NAN
	var world: Object = host.call("get_world_builder")
	var sim: Object = host.call("get_simulation")
	if world == null or sim == null or not world.has_method("get_world_data") or not sim.has_method("get_total_minutes"):
		return NAN
	var ways: Dictionary = (world.call("get_world_data") as Dictionary).get("waterways", {})
	var surface: float = Wade.drawn_surface(ways, Vector2(global_position.x, global_position.z) + off, int(sim.call("get_total_minutes")), sim.call("get_weather"))
	return surface if is_finite(surface) else NAN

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
		var rise: float = swim_surface - depth - global_position.y  # 바닥에 선다
		if is_inside_tree():
			move_and_collide(Vector3(0.0, rise, 0.0))  # 비탈에서는 땅에 걸린다. 높이를 덮어쓰면 뚫고 들어간다
		else:
			global_position.y += rise
	if swimming:
		floor_snap_length = _snap
	swimming = false
	_push_sec = 0.0
	velocity.y = 0.0
	if has_meta("water_flow"):  # 뭍에 나온 뒤에는 물살이 밀지 않는다
		remove_meta("water_flow")

## 자리가 1m 넘게 바뀌면(저장을 불러오거나 옮겨 놓음) 헤엄과 턱 오르던 카메라 높이를 버린다
func _moved() -> void:
	if not is_inside_tree() or global_position.distance_squared_to(_last_at) <= 1.0:
		return
	_lift = 0.0
	_safe = Vector3.INF  # 옮겨 놓기 전에 딛은 자리로 되돌리지 않는다
	if _last_at.is_finite():
		stop_swim()
	_vault.stop(self)  # 넘던 길은 옮기기 전 자리의 것이다
	_airborne = false
	_pace = WALK_SPEED  # 달리던 빠르기를 새 자리로 가져가지 않는다
	_landing = 0.0
	var boom: Node3D = get_node_or_null("SpringArm3D") as Node3D
	if boom != null:
		boom.position.y = 1.45
	_last_at = global_position

func swim_state() -> Dictionary:
	return {"surface": swim_surface, "from": swim_from, "was_deep": _was_deep} if swimming else {}

## 저장한 헤엄을 되살린다. 자리를 옮긴 뒤에 부른다. 빈 것이면 헤엄을 끝낸다
func restore_swim(state: Variant) -> void:
	stop_swim()
	_vault.stop(self)  # 넘거나 사다리를 타던 중에 불러오면 옛 길로 끌려갔다
	_airborne = false
	_pace = WALK_SPEED  # 달리던 빠르기를 새 자리로 가져가지 않는다
	_landing = 0.0
	_jump_ask = 0.0
	_lift = 0.0  # 턱을 오르던 카메라 높이는 불러온 자리로 가져가지 않는다
	_safe = Vector3.INF
	var boom: Node3D = get_node_or_null("SpringArm3D") as Node3D
	if boom != null:
		boom.position.y = 1.45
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
	tick_begin()
	_moved()
	_tick_from = global_position if is_inside_tree() else Vector3.INF
	var cur: float = water_depth if cur_water_depth < 0.0 else cur_water_depth
	var ahead: float = next_water_depth if ahead_water_depth < 0.0 else ahead_water_depth
	if not swimming and move_input != Vector2.ZERO and (cur >= SWIM_FROM_M or is_finite(water_top)) and ahead > max_water_depth - 0.2 and ahead >= cur:  # 얕아지는 쪽(뭍으로 나가는 길)이면 다시 헤엄치지 않는다. 1.2m 에 가까울수록 걸음이 0 이 되므로 그 앞에서 잡는다
		_push_sec += delta
		if _push_sec >= SWIM_PUSH_SEC and is_inside_tree():
			_push_into(cur)
	else:
		_push_sec = 0.0
	water_top = NAN
	if _vault.busy():
		return _vault_step(delta)
	var target: Vector3 = swim_velocity(move_input, sprinting, camera_yaw) if swimming else compute_target_velocity(move_input, sprinting, camera_yaw, cur, ahead)
	_pace_step(delta)
	if not swimming and move_input.length() > 0.5:  # 살금살금(작은 입력)은 그대로
		target *= _pace / (SPRINT_SPEED if sprinting else WALK_SPEED)
	var blocked: bool = not swimming and is_deep_water_blocked(cur, ahead)
	var curr_h: Vector2 = Vector2(velocity.x, velocity.z)
	var target_h: Vector2 = Vector2(target.x, target.z)
	var diff: Vector2 = target_h - curr_h
	var turn_decel: bool = curr_h.length() > 0.0 and target_h.length() > 0.0 and absf(curr_h.angle_to(target_h)) > deg_to_rad(45.0)
	var rate: float = STOP_DECEL if move_input == Vector2.ZERO else DECEL if target_h == Vector2.ZERO or turn_decel or target_h.length() < curr_h.length() - 0.001 else ACCEL
	if _airborne:
		rate *= AIR_STEER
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
		if _airborne:
			_airborne = false
			_landing = LAND_SEC
	if swimming:
		_airborne = false
	if _jump_step(delta, cur):
		return _vault_step(0.0)
	_jump_pose(delta)
	if is_inside_tree():
		_solids.follow(self)
		if not swimming and is_on_floor() and is_on_wall():  # 무엇에 걸렸을 때만 올라설 수 있는지 본다
			_step_up(Vector3(velocity.x, 0.0, velocity.z) * delta)
		move_and_slide()
		# 평평한 땅에 0.06 mm 파고든 채 굳으면 바닥하고만 부딪혀 한 치도 못 간다(해변 608,152). 2 mm 띄우면 풀린다
		if not swimming and is_on_floor() and not is_on_wall() and curr_h.length() > 0.5 and get_position_delta().length_squared() < 0.00000001:
			global_position.y += 0.002
		_slip(delta)
		if swimming:  # 물낯에 떠서 너울을 탄다. 얕은 데서는 바닥 위로
			_bob += delta
			var want: float = swim_surface - minf(SWIM_FLOAT_M, cur) + sin(_bob * 1.7) * 0.04
			var rise: float = move_toward(global_position.y, want, delta * 1.2) - global_position.y
			move_and_collide(Vector3(0.0, rise, 0.0))  # 마른 둔덕 위에서는 땅에 걸린다. 높이를 바로 쓰면 뚫고 들어간다
		_fall_net()
		_follow_lift(delta)
		_last_at = global_position
		_tick_to = global_position
		if _tick_from.distance_squared_to(_tick_to) > 1.0:  # 걸어서 간 것이 아니다
			_tick_from = _tick_to
	return {"position": global_position, "velocity": velocity, "blocked_by_water": blocked, "on_floor": is_on_floor()}

## 물체 가장자리에 걸려 선 몸을 가까운 열린 쪽으로 비껴 보낸다. 바닥에 파고든 채 벽에도 닿아 굳은 몸은 한 번 띄운다
func _slip(delta: float) -> void:
	var wish: Vector3 = compute_move_direction(move_input, camera_yaw)
	var speed: float = wish.length() * _pace
	if swimming or not is_on_floor() or not is_on_wall() or move_input.length() < 0.3 or get_position_delta().dot(wish) > 0.2 * speed * delta * wish.length():
		_held_sec = 0.0
		_slip_side = 0.0
		return
	var before: float = _held_sec
	_held_sec += delta
	if _held_sec < SLIP_AFTER:
		return
	if before < SLIP_AFTER and get_position_delta().length_squared() < 0.00000001:
		global_position.y += 0.002
	var way: Vector3 = wish.slide(get_floor_normal()).normalized()
	var side: Vector3 = wish.normalized().cross(Vector3.UP)
	var from: Transform3D = global_transform.translated(Vector3(0.0, 0.1, 0.0))
	for off: float in SLIP_SIDE:
		for turn: float in ([_slip_side] if _slip_side != 0.0 else [1.0, -1.0]):
			if test_move(from, side * turn * off) or test_move(from.translated(side * turn * off), way * 0.4):
				continue
			_slip_side = turn
			move_and_collide(side * turn * minf(off, speed * 0.8 * delta))
			return
	_slip_side = 0.0

## 달리기 키를 누른 동안 걷기 -> 가벼운 달리기 -> 달리기로 오르고, 떼면 SLOW_SEC 에 걸음으로 내려온다
func _pace_step(delta: float) -> void:
	if not (sprinting and not swimming and move_input.length() > 0.5):
		_pace = move_toward(_pace, WALK_SPEED, (SPRINT_SPEED - WALK_SPEED) / SLOW_SEC * delta)
	elif _pace < JOG_SPEED - 0.001:
		_pace = move_toward(_pace, JOG_SPEED, (JOG_SPEED - WALK_SPEED) / JOG_SEC * delta)
	else:
		_pace = move_toward(_pace, SPRINT_SPEED, (SPRINT_SPEED - JOG_SPEED) / RUN_SEC * delta)

## 마지막 그물: 땅 밑으로 빠졌으면 마지막으로 딛은 자리(없으면 그 자리 땅 위)로 되돌린다. 땅 높이는 발이 떠 있을 때만 묻는다
func _fall_net() -> void:
	if swimming:
		return
	if is_on_floor():
		_safe = global_position
		return
	var host: Node = get_parent()
	var world: Object = host.call("get_world_builder") if host != null and host.has_method("get_world_builder") else null
	if world == null or not world.has_method("height_at"):
		return
	var ground: float = world.call("height_at", Vector2(global_position.x, global_position.z))
	# 바닥 면 바로 밑에 끼어 떨어지지도 못하는 것(01-01 우포 가장자리)도 건진다
	var wedged: bool = global_position.y < ground - 0.4 and velocity.y < -3.0 and absf(global_position.y - _net_y) < 0.005
	_net_y = global_position.y
	if global_position.y >= ground - FALL_NET_M and not wedged:
		return
	if _safe.is_finite() and _safe.distance_to(global_position) <= 60.0 and _safe.y>= float(world.call("height_at", Vector2(_safe.x, _safe.z))) - FALL_NET_M:
		global_position = _safe
	else:
		global_position.y = ground + 0.05
	velocity = Vector3.ZERO

## 카메라 팔은 카메라 모양으로 쓸어 보아서, 어깨로 옮기면 좌우를 바꿀 때 제 몸에 걸려 머리 속으로 들어갔다(화면이 번쩍)
## 스페이스바가 눌려 있는가(main_keys 가 걸음마다 부른다). 막 누른 때 한 번만 센다
## free 가 거짓(창이 열림, 줍는 중)이면 눌린 것만 기억한다. 그 키를 뗐다가 다시 눌러야 뛴다
func press_jump(held: bool, free: bool = true) -> void:
	if held and free and not _jump_held:
		_jump_ask = JUMP_ASK_SEC
	_jump_held = held

## 뛰거나 넘거나 사다리를 잡는다. 정해진 길로 가기 시작했으면 true
func _jump_step(delta: float, depth: float) -> bool:
	if swimming or depth > SWIM_FROM_M or not is_inside_tree() or not is_on_floor():
		_jump_ask = maxf(0.0, _jump_ask - delta)
		return false
	var dir: Vector3 = compute_move_direction(move_input, camera_yaw)
	if _jump_ask <= 0.0:
		return _vault.grab(self, dir, false, delta)
	if dir.length() < 0.1:
		var visual: Node3D = get_node_or_null("PlayerVisual") as Node3D
		dir = -visual.global_transform.basis.z if visual != null else Vector3(-sin(camera_yaw), 0.0, -cos(camera_yaw))
	_jump_ask = 0.0
	_landing = 0.0
	if _vault.begin(self, dir):
		return true
	velocity.y = JUMP_MPS * lerpf(1.0, 0.6, clampf(depth / SWIM_FROM_M, 0.0, 1.0))
	_airborne = true
	return false

## 넘거나 사다리를 타는 동안의 한 박자
func _vault_step(delta: float) -> Dictionary:
	if _jump_ask > 0.0 and _vault.on_ladder():
		_vault.let_go(self)
	else:
		_vault.step(self, delta, move_input.y, sprinting)
	_jump_ask = 0.0
	if _vault.on_ladder() or not _vault.busy():  # 넘는 길은 단단한 것 속을 지난다. 그때 부르면 낀 줄 알고 밖으로 밀어낸다
		_solids.follow(self)
	_follow_lift(delta)
	_last_at = global_position
	_tick_to = global_position
	if _tick_from.distance_squared_to(_tick_to) > 1.0:  # 밀려난 것은 잇지 않는다(걷기와 같다)
		_tick_from = _tick_to
	return {"position": global_position, "velocity": velocity, "blocked_by_water": false, "on_floor": false}

## 몸(render/player_rig.gd)에 점프와 내려앉는 동작을 알린다
func _jump_pose(delta: float) -> void:
	_landing = maxf(0.0, _landing - delta) if Vector2(velocity.x, velocity.z).length() < 1.0 else 0.0
	if _airborne:
		set_meta("stunt", {"clip": "jump", "phase": clampf(0.5 - velocity.y / (2.0 * JUMP_MPS), 0.0, 1.0)})
	elif _landing > 0.0:
		set_meta("stunt", {"clip": "jump_land", "phase": 1.0 - _landing / LAND_SEC})
	elif has_meta("stunt"):
		remove_meta("stunt")

func _ready() -> void:
	var boom: SpringArm3D = get_node_or_null("SpringArm3D") as SpringArm3D
	if boom != null:
		boom.add_excluded_object(get_rid())
		boom.collision_mask |= Solids.VIEW_LAYER  # 큰 바위와 줄기 속으로 들어가지 않게
	process_priority = -100  # 몸을 세운 뒤에 main 이 동작, 카메라, 발을 맞춘다
	Engine.physics_jitter_fix = 0.0  # 박자를 억지로 맞추면 사이 자리가 틀린다
	var first := TickFirst.new()
	first.name = "TickFirst"
	first.process_physics_priority = -100  # main 의 입력 읽기보다 먼저
	add_child(first)

class TickFirst extends Node:
	func _physics_process(_delta: float) -> void:
		get_parent().call("tick_begin")

func _process(_delta: float) -> void:
	show_between(Engine.get_physics_interpolation_fraction())

## 앞 박자(0)와 이번 박자(1) 사이에 몸을 세운다. 팔과 카메라, 몸통은 딸려 온다
func show_between(share: float) -> void:
	if not is_inside_tree():
		return
	tick_begin()
	if not _tick_to.is_finite() or not _tick_from.is_finite() or global_position.distance_squared_to(_tick_to) > 0.000001:
		return
	global_position = _tick_from.lerp(_tick_to, clampf(share, 0.0, 1.0))
	_shown = global_position

## 참 자리로 되돌린다. 그리는 동안 누가 몸을 옮겼으면(저장, 앉기) 그 자리를 참으로 삼는다
func tick_begin() -> void:
	if not _shown.is_finite() or not is_inside_tree():
		return
	if global_position.distance_squared_to(_shown) < 0.000001:
		global_position = _tick_to
	else:
		_tick_to = Vector3.INF
	_shown = Vector3.INF

func _physics_process(delta: float) -> void:
	step_move(delta)
## 앞이 낮은 턱에 걸리면 그 위로 올려 놓는다. 벽, 높은 턱, 내리막에서는 아무것도 하지 않는다
func _step_up(motion: Vector3) -> void:
	if motion.length_squared() < 0.000001:
		return
	var from: Transform3D = global_transform
	var hit := KinematicCollision3D.new()
	if not test_move(from, motion, hit):
		return
	var face: Vector3 = hit.get_normal()
	if face.y > 0.7 and is_on_wall():  # 천천히 걸으면 첫 닿음이 딛고 선 비탈면이다. 막은 것은 벽 쪽
		face = get_wall_normal()
	if face.y > 0.7:
		return
	var lift := Vector3(0.0, STEP_HEIGHT, 0.0)
	if test_move(from, lift):
		return
	# 비스듬히 밀 때는 턱 면에 곧게 내딛는다. 그러지 않으면 모서리에만 닿아 못 오른다
	var into := Vector3(-face.x, 0.0, -face.z).normalized()
	var way: Vector3 = motion.normalized()
	if into != Vector3.ZERO and way.dot(into) > 0.2:
		way = into
	var over: Transform3D
	var edge := Vector3.ZERO
	var gain := -1.0
	for reach: float in [STEP_REACH, STEP_REACH * 1.7]:  # 천천히 걸을 때 다리 널 모서리에 걸리면 조금 더 앞을 내려 본다
		var ahead: Vector3 = way * maxf(motion.length(), reach)
		over = from.translated(lift)
		if test_move(over, ahead):
			continue
		over = over.translated(ahead)
		var down := KinematicCollision3D.new()
		if not test_move(over, -lift, down) or down.get_normal().y < 0.7:
			continue
		# 둥근 몸은 턱 모서리에 닿는다. 내려 본 자리가 아니라 모서리 높이에 세우고, 손을 떼도 걸치지 않게 조금 더 안으로 든다
		edge = down.get_position()
		gain = edge.y - from.origin.y
		if gain >= 0.02 and gain <= STEP_HEIGHT + 0.01:
			break
	if gain < 0.02 or gain > STEP_HEIGHT + 0.01:
		return
	var extra: Vector3 = way * clampf(Vector2(edge.x - over.origin.x, edge.z - over.origin.z).dot(Vector2(way.x, way.z)) - 0.08, 0.0, 0.2)
	over.origin.y = from.origin.y + gain + 0.005
	if extra.length_squared() > 0.0 and not test_move(over, extra):
		over = over.translated(extra)
	global_position = over.origin
	_tick_from += over.origin - from.origin  # 오른 높이는 카메라 팔(_lift)이 잇는다. 여기서도 이으면 카메라가 한 번 꺼진다
	_lift = minf(_lift + gain, 0.5)

## 헤엄 중에는 is_on_floor 가 서지 않으니 발밑 5cm 를 더듬는다
func _on_solid() -> bool:
	return test_move(global_transform, Vector3(0.0, -0.05, 0.0)) if swimming else is_on_floor()

func _follow_lift(delta: float) -> void:
	var arm: Node3D = get_node_or_null("SpringArm3D") as Node3D
	if arm == null or (_lift <= 0.0 and is_equal_approx(arm.position.y, 1.45)):
		return
	_lift = move_toward(_lift, 0.0, delta * 1.5)
	arm.position.y = 1.45 - _lift

func _stands(surface: float) -> bool:
	var down: float = global_position.y - (surface - SWIM_OUT_M)  # 헤엄이 풀리는 깊이와 같아야 풀리자마자 다시 켜지지 않는다
	return down > 0.0 and test_move(global_transform, Vector3(0.0, -down, 0.0))

## 마른 데서 밀어 들어갈 수 있는가: 물낯에서 0.8m 안이고 앞이 바위나 통나무로 막히지 않았다

func _can_enter(surface: float, ahead: Vector3) -> bool:
	if global_position.y - surface >= 0.8:
		return false
	return ahead == Vector3.ZERO or not test_move(global_transform.translated(Vector3.UP * 0.35), ahead.normalized() * 0.6)

## 깊은 쪽으로 밀어서 헤엄을 시작한다. 공중에서는 시작하지 않는다
