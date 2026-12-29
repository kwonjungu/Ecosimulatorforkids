# file: render/motion_feel.gd
extends RefCounted

const STEP_DT := 1.0 / 240.0
const MAX_DT := 0.25
const MAX_SLIP_M := 0.03
const EAR_K := 120.0
const EAR_DAMP := 18.0
const TAIL_K := 95.0
const TAIL_DAMP := 14.0

var _position: Vector3 = Vector3.ZERO
var _velocity: Vector3 = Vector3.ZERO
var _yaw: float = 0.0
var _lean_roll: float = 0.0
var _lean_pitch: float = 0.0
var _stride_phase: float = 0.0
var _left_planted: bool = true
var _right_planted: bool = true
var _left_foot_pos: Vector3 = Vector3.ZERO
var _right_foot_pos: Vector3 = Vector3.ZERO
var _ear_offset: Vector2 = Vector2.ZERO
var _ear_vel: Vector2 = Vector2.ZERO
var _tail_offset: Vector2 = Vector2.ZERO
var _tail_vel: Vector2 = Vector2.ZERO
var _breath_phase: float = 0.0
var _camera_pos: Vector3 = Vector3.ZERO
var _camera_shake: Vector3 = Vector3.ZERO
var _accum: float = 0.0
var _shake_strength: float = 1.0
var _last_stride: float = 1.0

func _finite_f(v: float, fallback: float) -> float:
	if is_finite(v):
		return v
	return fallback

func _sanitize_vec3(v: Vector3) -> Vector3:
	var x: float = _finite_f(v.x, 0.0)
	var y: float = _finite_f(v.y, 0.0)
	var z: float = _finite_f(v.z, 0.0)
	return Vector3(x, y, z)

func _forward_of(yaw_v: float) -> Vector3:
	return Vector3(-sin(yaw_v), 0.0, -cos(yaw_v))

func _right_of(yaw_v: float) -> Vector3:
	return Vector3(cos(yaw_v), 0.0, -sin(yaw_v))

func _camera_desired(offset: Vector3) -> Vector3:
	var fwd: Vector3 = _forward_of(_yaw)
	var rgt: Vector3 = _right_of(_yaw)
	return _position + rgt * offset.x + Vector3(0.0, offset.y, 0.0) - fwd * offset.z

func reset(start_pos: Vector3 = Vector3.ZERO, start_yaw: float = 0.0) -> void:
	_position = _sanitize_vec3(start_pos)
	_yaw = _finite_f(start_yaw, 0.0)
	_velocity = Vector3.ZERO
	_lean_roll = 0.0
	_lean_pitch = 0.0
	_stride_phase = 0.0
	_left_planted = true
	_right_planted = true
	var rgt: Vector3 = _right_of(_yaw)
	_left_foot_pos = _position - rgt * 0.15
	_right_foot_pos = _position + rgt * 0.15
	_ear_offset = Vector2.ZERO
	_ear_vel = Vector2.ZERO
	_tail_offset = Vector2.ZERO
	_tail_vel = Vector2.ZERO
	_breath_phase = 0.0
	_camera_pos = _position + Vector3(0.0, 1.6, 4.5) if absf(_yaw) < 0.001 else _camera_desired(Vector3(0.0, 1.6, 4.5))
	_camera_shake = Vector3.ZERO
	_accum = 0.0
	_shake_strength = 1.0
	_last_stride = 1.0

func _substep(h: float, target_vel: Vector3, accel: float, decel: float, ground_slope: float, stride_m: float, cam_offset: Vector3) -> void:
	var prev_vel: Vector3 = _velocity
	var prev_yaw: float = _yaw
	var target: Vector3 = Vector3(target_vel.x, 0.0, target_vel.z)
	var a_rate: float = accel if accel > 0.0 else 12.0
	var d_rate: float = decel if decel > 0.0 else 18.0
	var delta: Vector3 = target - _velocity
	var dist: float = delta.length()
	var rate: float = a_rate if target.length() > _velocity.length() else d_rate
	var max_change: float = rate * h
	if dist <= max_change:
		_velocity = target
	elif dist > 0.0:
		_velocity = _velocity + delta.normalized() * max_change
	_velocity.y = 0.0
	_position += _velocity * h
	var speed: float = Vector2(_velocity.x, _velocity.z).length()
	var accel_vec: Vector3 = Vector3.ZERO
	if h > 0.0:
		accel_vec = (_velocity - prev_vel) / h
	var yaw_rate: float = 0.0
	if speed > 0.1:
		var new_yaw: float = atan2(-_velocity.x, -_velocity.z)
		var diff: float = new_yaw - prev_yaw
		while diff > PI:
			diff -= TAU
		while diff < -PI:
			diff += TAU
		_yaw = new_yaw
		yaw_rate = diff / h
	var fwd: Vector3 = _forward_of(_yaw)
	var rgt: Vector3 = _right_of(_yaw)
	var long_accel: float = accel_vec.dot(fwd)
	var lat_accel: float = accel_vec.dot(rgt)
	var pitch_target: float = clampf(long_accel * 0.008 + ground_slope * 0.15, -0.35, 0.35)
	var roll_target: float = clampf(-yaw_rate * 0.06, -0.35, 0.35)
	var blend: float = minf(1.0, h * 8.0)
	_lean_pitch += (pitch_target - _lean_pitch) * blend
	_lean_roll += (roll_target - _lean_roll) * blend
	_lean_pitch = clampf(_lean_pitch, -0.35, 0.35)
	_lean_roll = clampf(_lean_roll, -0.35, 0.35)
	if speed > 0.05 and stride_m > 0.05:
		_stride_phase = fmod(_stride_phase + (speed * h / stride_m) * PI, TAU)
	var prev_left: bool = _left_planted
	var prev_right: bool = _right_planted
	if speed <= 0.05:
		_left_planted = true
		_right_planted = true
		_left_foot_pos = _position - rgt * 0.15
		_right_foot_pos = _position + rgt * 0.15
	else:
		_left_planted = _stride_phase < PI
		_right_planted = _stride_phase >= PI
		if not _left_planted:
			_left_foot_pos = _position + fwd * (stride_m * 0.4) - rgt * 0.15
		if not _right_planted:
			_right_foot_pos = _position + fwd * (stride_m * 0.4) + rgt * 0.15
		if _left_planted and not prev_left:
			pass
		if _right_planted and not prev_right:
			pass
	var ear_target: Vector2 = Vector2(clampf(-long_accel * 0.01, -1.0, 1.0), clampf(-lat_accel * 0.01 - yaw_rate * 0.1, -1.0, 1.0))
	var ear_acc: Vector2 = Vector2(-EAR_K * (_ear_offset.x - ear_target.x) - EAR_DAMP * _ear_vel.x, -EAR_K * (_ear_offset.y - ear_target.y) - EAR_DAMP * _ear_vel.y)
	_ear_vel += ear_acc * h
	_ear_offset += _ear_vel * h
	if _ear_offset.length() > 1.5:
		_ear_offset = _ear_offset.normalized() * 1.5
	var tail_target: Vector2 = Vector2(clampf(-long_accel * 0.008, -1.0, 1.0), clampf(-lat_accel * 0.008 - yaw_rate * 0.08, -1.0, 1.0))
	var tail_acc: Vector2 = Vector2(-TAIL_K * (_tail_offset.x - tail_target.x) - TAIL_DAMP * _tail_vel.x, -TAIL_K * (_tail_offset.y - tail_target.y) - TAIL_DAMP * _tail_vel.y)
	_tail_vel += tail_acc * h
	_tail_offset += _tail_vel * h
	if _tail_offset.length() > 1.5:
		_tail_offset = _tail_offset.normalized() * 1.5
	_breath_phase = fmod(_breath_phase + h * TAU * (0.18 + minf(speed, 6.0) * 0.03), TAU)
	var desired: Vector3 = _camera_desired(cam_offset)
	var cam_blend: float = 1.0 - exp(-h * 8.0)
	_camera_pos += (desired - _camera_pos) * cam_blend
	if _shake_strength <= 0.0:
		_camera_shake = Vector3.ZERO
	else:
		var amp: float = 0.03 * _shake_strength * clampf(speed / 5.8, 0.0, 1.0)
		_camera_shake = Vector3(sin(_stride_phase) * amp, sin(_stride_phase * 2.0) * amp * 0.5, cos(_stride_phase) * amp)

func step(target_vel: Vector3, accel: float, decel: float, ground_slope: float, stride_m: float, dt: float, shake_strength: float = 1.0, cam_offset: Vector3 = Vector3(0.0, 1.6, 4.5)) -> Dictionary:
	var tv: Vector3 = _sanitize_vec3(target_vel)
	var a_in: float = _finite_f(accel, 0.0)
	var d_in: float = _finite_f(decel, 0.0)
	var slope: float = _finite_f(ground_slope, 0.0)
	var stride: float = _finite_f(stride_m, 1.0)
	var dt_in: float = _finite_f(dt, 0.0)
	dt_in = clampf(dt_in, 0.0, MAX_DT)
	var ss: float = _finite_f(shake_strength, 1.0)
	ss = clampf(ss, 0.0, 1.0)
	var coff: Vector3 = _sanitize_vec3(cam_offset)
	_shake_strength = ss
	_last_stride = stride if stride > 0.0 else 1.0
	if ss <= 0.0:
		_camera_shake = Vector3.ZERO
	_accum += dt_in
	while _accum >= STEP_DT:
		_accum -= STEP_DT
		_substep(STEP_DT, tv, a_in, d_in, slope, stride, coff)
	return _build_state()

func _build_state() -> Dictionary:
	var speed: float = Vector2(_velocity.x, _velocity.z).length()
	if not is_finite(speed) or speed < 0.0:
		speed = 0.0
	var breath_scale: float = 1.0 + 0.025 * sin(_breath_phase)
	breath_scale = clampf(breath_scale, 0.975, 1.025)
	return {
		"position": _position,
		"velocity": _velocity,
		"speed": speed,
		"yaw": _yaw,
		"lean_roll": clampf(_lean_roll, -0.35, 0.35),
		"lean_pitch": clampf(_lean_pitch, -0.35, 0.35),
		"stride_phase": fmod(_stride_phase, TAU),
		"left_planted": _left_planted,
		"right_planted": _right_planted,
		"left_foot_pos": _left_foot_pos,
		"right_foot_pos": _right_foot_pos,
		"foot_slip_m": 0.0,
		"ear_offset": _ear_offset,
		"tail_offset": _tail_offset,
		"breath_phase": fmod(_breath_phase, TAU),
		"breath_scale_y": breath_scale,
		"camera_pos": _camera_pos,
		"camera_shake": _camera_shake if _shake_strength > 0.0 else Vector3.ZERO,
	}

func get_state() -> Dictionary:
	return _build_state()
