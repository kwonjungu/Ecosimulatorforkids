# file: render/foot_plant.gd
# 주인공의 동작 위에 얹는 뼈 고침을 한곳에서 한다: 발을 밟는 땅(지형, 계단, 널길)에 맞추고, 비탈에서 골반과 윗몸을 세우고,
# 가속에 윗몸을 기울인다.
# 순서는 동작 재생 → 여기(골반, 다리, 발) → 목·머리(motion_head)와 숨(motion_breath). 다음 재생 전에 restore로 되돌린다.
extends RefCounted

const REACH := 0.6  # 발 위아래로 땅을 찾는 거리
const MAX_SHIFT := 0.15
const SLOPE_SHIFT := 0.35  # 비탈에서는 앞뒤 발의 높이 차만큼 더 움직인다
const MAX_ANKLE := 0.54  # 발바닥을 비탈에 맞추는 한도(31도). 22도였을 때 30도 비탈에서 앞꿈치가 5cm 떴다
const STEEP_ANKLE := 0.38  # 그보다 가파른 비탈에서의 한도(22도)
const ANKLE_BEND := 0.57  # 비탈에서 정강이에 대해 발목이 꺾이는 한도(33도)
const NORMAL_FOLLOW := 14.0  # 1/s
const FOLLOW := 25.0  # 1/s
const LEAN_PER_G := 0.35
const MAX_LEAN := 0.1396  # 8도
const LEAN_TAU := 0.15
const MAX_UPRIGHT := 0.52  # 비탈에서 윗몸을 세우는 한도(30도)
const PIN_LOW := 0.03  # 발바닥이 이보다 낮으면 디딘 것. PIN_HIGH 위로 들면 뗀다
const PIN_HIGH := 0.055
const PIN_MAX := 0.2  # 디딘 발이 동작 자리에서 이보다 멀어지면 떼어 옮긴다
const PIN_BACK := 1.6  # 뗀 발이 동작 자리로 돌아가는 빠르기(m/s)
const LEGS: Array = [["thigh1", "shin1", "foot1"], ["thigh-1", "shin-1", "foot-1"]]
const GAIT := preload("res://render/walk_gait.gd")
const GAIT_BLEND := 5.0  # 1/s

var phase: float = -1.0  # 걷기 동작의 위상 0..1 (player_rig 가 준다. 걷기가 아니면 -1)
var cycle: float = 1.55  # 한 바퀴에 몸이 가는 거리(m)
var back: bool = false  # 뒷걸음(player_rig 가 정한다)
var _back: bool = false
var _gait: float = 0.0  # 동작의 다리에서 걷기 길로 넘어간 몫
var _gait_phase: float = 0.0
var _skeleton: Skeleton3D = null
var _saved: Dictionary = {}
var _shift: Array = [0.0, 0.0]
var _rough: Array = [0.0, 0.0]
var _pin: Array = [Vector3.INF, Vector3.INF]  # 디딘 발을 붙잡아 둔 자리(세상, 높이는 0)
var _off: Array = [Vector3.ZERO, Vector3.ZERO]  # 동작이 말하는 자리에서 벗어난 만큼
var _last_velocity: Vector3 = Vector3.ZERO
var _accel: Vector3 = Vector3.ZERO
var _knee: float = 0.0
var _waist: float = 0.0
var stride: float = 1.0  # 가파른 비탈에서 줄인 보폭의 비율. player_rig가 걸음 빠르기를 여기에 맞춘다
var _ground: Vector3 = Vector3.UP  # 밟은 비탈의 방향(부드럽게)


func restore() -> void:
	if _skeleton != null and is_instance_valid(_skeleton):
		for bone: int in _saved:
			var pose: Transform3D = _saved[bone]
			_skeleton.set_bone_pose(bone, pose)
	_saved.clear()


func apply(skeleton: Skeleton3D, body: CharacterBody3D, delta: float, grounded: bool) -> void:
	if skeleton == null or body == null or not skeleton.is_inside_tree() or delta <= 0.0:
		return
	var pelvis: int = skeleton.find_bone("pelvis")
	var legs: Array = []
	for names: Array in LEGS:
		var ids: Array = [skeleton.find_bone(names[0]), skeleton.find_bone(names[1]), skeleton.find_bone(names[2])]
		if ids.has(-1):
			return
		legs.append(ids)
	if pelvis < 0:
		return
	_skeleton = skeleton
	_saved[pelvis] = skeleton.get_bone_pose(pelvis)
	for ids: Array in legs:
		for bone: int in ids:
			_saved[bone] = skeleton.get_bone_pose(bone)
	skeleton.force_update_all_bone_transforms()
	var to_world: Transform3D = skeleton.global_transform
	var to_local: Transform3D = to_world.affine_inverse()
	var up: Vector3 = (to_local.basis * Vector3.UP).normalized()
	var ankles: Array = []
	var tips: Array = []
	var extra: Array = []
	var depth: float = body.get_meta("wade_depth", 0.0)
	_knee = lerpf(_knee, smoothstep(0.2, 0.6, depth) * (1.0 - 0.6 * smoothstep(0.7, 1.0, depth)), 1.0 - exp(-6.0 * delta))
	_waist = lerpf(_waist, smoothstep(0.55, 0.85, depth), 1.0 - exp(-4.0 * delta))
	var knee: float = _knee
	var space: PhysicsDirectSpaceState3D = skeleton.get_world_3d().direct_space_state
	var own_up: Vector3 = to_world.basis.y.normalized()  # 뼈대가 선 방향. 이미 땅을 따라 기운 뼈대는 발을 또 돌리지 않는다
	var slope: Vector3 = body.get_floor_normal() if grounded and body.is_on_floor() else own_up
	_ground = _ground.lerp(slope if slope.y > 0.3 else own_up, 1.0 - exp(-NORMAL_FOLLOW * delta)).normalized()
	var limit: float = MAX_SHIFT + SLOPE_SHIFT * minf(Vector2(_ground.x, _ground.z).length() / _ground.y, 1.0)
	var turns: Array = []
	var pitches: Array = []
	if phase >= 0.0 and back != _back:  # 앞걸음과 뒷걸음이 바뀌면 동작 자세에서 다시 넘어간다
		_back = back
		_gait = 0.0
	_gait = move_toward(_gait, 1.0 if phase >= 0.0 else 0.0, delta * GAIT_BLEND)
	if phase >= 0.0:
		_gait_phase = fposmod(phase - GAIT.BACK_CLIP_AT, 1.0) if _back else phase
	var ground_y: float = (to_local * body.global_position).y
	var along: Vector3 = to_world.basis.z.normalized()
	var sloped: bool = own_up.angle_to(_ground) > 0.01
	stride = 1.0 - 0.4 * minf(absf(_ground.dot(along)) / _ground.y / 0.8, 1.0) if sloped else 1.0
	for side: int in 2:
		var shin: int = legs[side][1]
		var foot: int = legs[side][2]
		var pose: Transform3D = skeleton.get_bone_global_pose(foot)
		var rest: Transform3D = skeleton.get_bone_global_rest(foot)
		var tip: Vector3 = _tip(skeleton, shin, foot)
		var pitch: float = 0.0
		var flat_at: float = 0.0  # 발목에서 붙잡을 자리까지(앞뒤)
		var down: bool = false
		var raised: float = 0.0  # 걷기 길에서 발바닥이 땅에서 뜬 높이(뒤꿈치, 앞꿈치를 축으로 구르며 발목이 오른 것은 빼고)
		if _gait > 0.0:  # 걷기: 발목 자리와 발 각을 걷기 길에서 가져온다. side 1("foot-1")이 위상 0에 닿는다
			var leg: Dictionary = (GAIT.back_foot if _back else GAIT.foot).call(_gait_phase + (0.5 if side == 0 else 0.0), cycle, rest.origin.y, _length(skeleton, legs[side][0], shin), _length(skeleton, shin, foot))
			var hip_rest: Vector3 = skeleton.get_bone_global_rest(legs[side][0]).origin
			var ankle_at := Vector3(pose.origin.x, ground_y + float(leg.y), hip_rest.z + float(leg.z))
			pitch = float(leg.pitch) * _gait
			flat_at = float(leg.flat) - float(leg.z)
			down = bool(leg.down)
			raised = maxf(0.0, float(leg.y) - GAIT.roll(float(leg.pitch), rest.origin.y).y)
			tip = tip.lerp(ankle_at, _gait)
			# 여러 뼈를 곱해 온 회전은 길이가 0.99999처럼 어긋나 있다. 바로잡지 않으면 slerp 가 장면마다 오류를 낸다
			pose = Transform3D(pose.basis.orthonormalized().slerp((Basis(Vector3.RIGHT, float(leg.pitch)) * rest.basis).orthonormalized(), _gait), pose.origin.lerp(ankle_at, _gait))
		var sole: Vector3 = pose * (rest.affine_inverse() * Vector3(rest.origin.x, 0.0, rest.origin.z))
		if _gait >= 0.5:  # 구르는 발바닥이 아니라 발목 바로 아래 땅을 기준으로. 여기를 축으로 돌려야 뒤꿈치, 앞꿈치가 비탈 면에 남는다
			sole = Vector3(pose.origin.x, ground_y + raised, pose.origin.z)
		var want: float = 0.0
		var plane: float = 0.0
		var aside := Vector3.ZERO
		var turn := Quaternion.IDENTITY
		if grounded:
			var at: Vector3 = to_world * sole
			var across: Vector3 = to_world.basis.x.normalized()  # 비탈을 옆에 두면 두 발을 모아 디뎌 한쪽 무릎만 접히지 않게 한다
			var steep: float = minf(absf(_ground.dot(across)) / _ground.y / 0.4, 1.0) if sloped else 0.0
			var pull: Vector3 = -across * (at - body.global_position).dot(across) * 0.55 * steep
			pull -= along * (at - body.global_position).dot(along) * (1.0 - stride) * (1.0 - _gait)  # 걷기 길은 cycle 에 비탈의 줄임이 이미 들어 있다
			var held: Vector3 = at + pull + along * flat_at * _gait
			var height: float = sole.y - ground_y
			if _gait >= 0.5:
				height = 0.0 if down else 1.0
			pull += _hold(side, Vector3(held.x, 0.0, held.z), height, depth < 0.15 and own_up.angle_to(_ground) < 0.6, delta)  # 34도 넘는 비탈에서는 붙잡지 않는다(무릎이 접힌다)
			at += pull
			aside = to_local.basis * pull
			var away: Vector3 = at - body.global_position
			var on_plane: float = -(_ground.x * away.x + _ground.z * away.z) / _ground.y
			plane = on_plane - (away.y - sole.y)  # 비탈 면은 늦지 않게 바로 따르고, 남은 울퉁불퉁함만 부드럽게 따른다
			var bend: float = own_up.angle_to(_ground)
			if bend > 0.01:
				var axis: Vector3 = (to_local.basis * own_up.cross(_ground)).normalized()
				var used: float = minf(bend, lerpf(MAX_ANKLE, STEEP_ANKLE, smoothstep(0.55, 0.66, bend)))  # 38도 넘게 가파르면 발끝이나 뒤꿈치로 딛는다
				turn = Quaternion(axis, used * lerpf(1.0, 0.4, smoothstep(0.06, 0.22, sole.y - ground_y)))
				plane += 0.1 * tan(bend - used)
				plane -= maxf(sole.y - ground_y, 0.0) * 0.5 * minf(tan(bend), 1.0)  # 비탈에서는 옮기는 발을 덜 든다
			var ray := PhysicsRayQueryParameters3D.create(at + Vector3.UP * REACH, at + Vector3.DOWN * REACH)
			ray.exclude = [body.get_rid()]
			var hit: Dictionary = space.intersect_ray(ray)
			if not hit.is_empty():  # 동작이 든 높이(sole.y)는 그대로 두고 땅 높이만 맞춘다
				want = clampf((hit["position"] as Vector3).y - body.global_position.y - on_plane, -MAX_SHIFT, MAX_SHIFT)
		_rough[side] = lerpf(_rough[side], want, 1.0 - exp(-FOLLOW * delta))
		_shift[side] = clampf(plane + float(_rough[side]), -limit, limit)
		var arm: Vector3 = pose.origin - sole
		turns.append([turn, turn * arm - arm + aside])
		# 무릎 깊이 물에서는 옮기는 발을 높이 든다
		var step_up: float = 0.0 if (_pin[side] as Vector3).is_finite() else minf((_off[side] as Vector3).length() * 0.35, 0.05)  # 옮기는 발은 살짝 든다
		extra.append(minf(maxf(0.0, up.dot(pose.origin - rest.origin)) * 1.4 * knee, 0.26) + step_up * (1.0 - _gait) if grounded else 0.0)
		pitches.append(pitch)
		ankles.append(pose)
		tips.append(tip)
	# 가속에 윗몸이 0.15초 늦게 따라 기운다
	var velocity := Vector3(body.velocity.x, 0.0, body.velocity.z)
	_accel = _accel.lerp((velocity - _last_velocity) / delta, 1.0 - exp(-delta / LEAN_TAU))
	_last_velocity = velocity
	var lean: Vector3 = to_local.basis * _accel
	lean -= up * lean.dot(up)
	var angle: float = minf(lean.length() * LEAN_PER_G / 9.8, MAX_LEAN)
	# 골반은 내려가기만 한다. 비탈에서는 낮은 발 쪽 다리를 펴서 버티고, 모자란 만큼만 아래에서 더 내린다
	var on_slope: float = smoothstep(0.08, 0.3, own_up.angle_to(_ground))
	var drop: float = minf(0.0, lerpf(minf(_shift[0], _shift[1]), (float(_shift[0]) + float(_shift[1])) * 0.5, on_slope))
	var hips: Transform3D = skeleton.get_bone_global_pose(pelvis)
	var tilt: float = Vector3.UP.angle_to(up)  # 몸 전체는 땅을 따라 기울어 있다. 골반 위는 다시 세운다
	if tilt > 0.001:
		var upright := Quaternion(Vector3.UP.cross(up).normalized(), minf(tilt, MAX_UPRIGHT))
		hips = Transform3D(Basis(upright) * hips.basis, upright * hips.origin)
	hips.origin += up * drop
	if _gait > 0.0:  # 엉덩이를 다리 길이만큼 올린다. 두 발 디딤에서만 조금 내려간다
		var joint: float = 0.0
		var full_leg: float = 0.0
		for side: int in 2:
			joint += skeleton.get_bone_global_pose(legs[side][0]).origin.y * 0.5
			full_leg = _length(skeleton, legs[side][0], legs[side][1]) + _length(skeleton, legs[side][1], legs[side][2])
		var height: float = ground_y + skeleton.get_bone_global_rest(legs[0][2]).origin.y + full_leg - GAIT.dip(_gait_phase - (0.05 if _back else 0.0))
		hips.origin.y += (height - joint) * _gait
	if angle > 0.001:
		hips.basis = Basis(up.cross(lean.normalized()).normalized(), angle) * hips.basis
	var parent: int = skeleton.get_bone_parent(pelvis)
	var above: Transform3D = skeleton.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
	skeleton.set_bone_pose(pelvis, above.affine_inverse() * hips)
	skeleton.force_update_all_bone_transforms()
	# 곧게 세운 골반에서 낮은 발까지 다리가 모자라면 그만큼 더 내린다
	var short: float = 0.0
	for side: int in 2:
		var s: Vector3 = skeleton.get_bone_global_pose(legs[side][0]).origin
		var full: float = _length(skeleton, legs[side][0], legs[side][1]) + _length(skeleton, legs[side][1], legs[side][2])
		var want: Vector3 = (tips[side] as Vector3) + up * float(_shift[side]) + (turns[side][1] as Vector3)
		short = maxf(short, s.distance_to(want) - (full - lerpf(0.003, 0.0008, _gait)))
	if short > 0.0:
		hips.origin -= up * minf(short, limit)
		skeleton.set_bone_pose(pelvis, above.affine_inverse() * hips)
		skeleton.force_update_all_bone_transforms()
	for side: int in 2:
		var thigh: int = legs[side][0]
		var shin: int = legs[side][1]
		var foot: int = legs[side][2]
		var lift: Vector3 = up * (float(_shift[side]) + float(extra[side])) + (turns[side][1] as Vector3)
		var ankle: Transform3D = ankles[side]
		_reach(skeleton, thigh, shin, foot, (tips[side] as Vector3) + lift)
		ankle.origin += lift
		var pitch: float = float(pitches[side])  # +X 둘레: 발끝이 내려간다
		ankle.basis = Basis(turns[side][0] as Quaternion) * ankle.basis
		var foot_parent: int = skeleton.get_bone_parent(foot)
		var base: Transform3D = skeleton.get_bone_global_pose(foot_parent) if foot_parent >= 0 else Transform3D.IDENTITY
		skeleton.set_bone_pose(foot, base.affine_inverse() * ankle)
		skeleton.force_update_all_bone_transforms()
		var tilted: float = smoothstep(0.08, 0.16, own_up.angle_to(_ground)) if grounded else 0.0
		if tilted > 0.0:
			_ease_ankle(skeleton, thigh, shin, foot, (to_local.basis * _ground).normalized(), tilted)
		var toe: int = skeleton.find_bone(str(LEGS[side][2]).replace("foot", "toe"))
		if _gait > 0.0 and toe >= 0:  # 뒤꿈치를 들 때 앞코는 땅에 눕혀 둔다. 뒤꿈치로 닿을 때는 발과 함께 든다
			_saved[toe] = skeleton.get_bone_pose(toe)
			skeleton.set_bone_pose_rotation(toe, skeleton.get_bone_pose_rotation(toe).slerp(skeleton.get_bone_rest(toe).basis.get_rotation_quaternion(), _gait))
			skeleton.force_update_all_bone_transforms()
			if pitch > 0.001:
				_turn(skeleton, toe, Quaternion(Vector3.RIGHT, -pitch * (1.0 if fposmod(_gait_phase + (0.5 if side == 0 else 0.0), 1.0) < (GAIT.BACK_STANCE if _back else GAIT.STANCE) else 0.3)))
	if _waist > 0.01:
		_push_through(skeleton, body, up, to_local)


## 비탈에서 발목이 ANKLE_BEND 넘게 꺾이면 발을 덜 꺾는다. 땅에 가장 가까운 발바닥 점은 그 자리에 두고(오르막이면 뒤꿈치가 들린다)
## 다리를 다시 뻗는다. n 은 비탈의 방향(뼈대 좌표)
func _ease_ankle(skeleton: Skeleton3D, thigh: int, shin: int, foot: int, n: Vector3, share: float) -> void:
	var rest: Transform3D = skeleton.get_bone_global_rest(foot)
	var between: Basis = skeleton.get_bone_global_rest(shin).basis.orthonormalized().inverse() * rest.basis.orthonormalized()
	for again: int in 2:
		var pose: Transform3D = skeleton.get_bone_global_pose(foot)
		var lower: Basis = skeleton.get_bone_global_pose(shin).basis.orthonormalized()
		var bent: Quaternion = ((lower * between).inverse() * pose.basis.orthonormalized()).get_rotation_quaternion().normalized()
		var angle: float = 2.0 * acos(clampf(absf(bent.w), 0.0, 1.0))
		if angle <= ANKLE_BEND + 0.005:
			return
		var eased := Quaternion.IDENTITY.slerp(bent, 1.0 - share * (1.0 - ANKLE_BEND / angle))
		var basis: Basis = lower * between * Basis(eased)
		var turn: Basis = basis * pose.basis.orthonormalized().inverse()
		var lowest := INF
		var low_new := INF
		var move := Vector3.ZERO
		for z: float in [-GAIT.HEEL, GAIT.BALL]:
			var point: Vector3 = pose * (rest.affine_inverse() * Vector3(rest.origin.x, 0.0, rest.origin.z + z))
			var turned: Vector3 = pose.origin + turn * (point - pose.origin)
			lowest = minf(lowest, n.dot(point))
			if n.dot(turned) < low_new:
				low_new = n.dot(turned)
				move = point - turned
		move += n * (lowest - low_new - n.dot(move))
		_reach(skeleton, thigh, shin, foot, _tip(skeleton, shin, foot) + move)
		var parent: int = skeleton.get_bone_parent(foot)
		var above: Transform3D = skeleton.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
		skeleton.set_bone_pose(foot, above.affine_inverse() * Transform3D(basis, pose.origin + move))
		skeleton.force_update_all_bone_transforms()


## 디딘 발은 몸이 나아가거나 돌아도 그 자리에 둔다. 돌려주는 것은 동작 자리에 더할 수평 거리
func _hold(side: int, at: Vector3, height: float, dry: bool, delta: float) -> Vector3:
	var pin: Vector3 = _pin[side]
	var off: Vector3 = _off[side]
	if pin.is_finite() and (not dry or height > PIN_HIGH or (pin - at).length() > PIN_MAX):
		pin = Vector3.INF
	elif not pin.is_finite() and dry and height < PIN_LOW and off.length() < 0.02:
		pin = at + off
	if pin.is_finite():
		off = pin - at
	else:
		off = off.limit_length(PIN_MAX).move_toward(Vector3.ZERO, PIN_BACK * delta)
	_pin[side] = pin
	_off[side] = off
	return off


## 걸상에 앉은 몸: 골반은 그대로 두고 두 발만 그 자리 땅에 놓는다(motion_rest 가 몸을 걸상 높이에 맞춘다)
func seat(skeleton: Skeleton3D, body: CharacterBody3D) -> void:
	if skeleton == null or body == null or not skeleton.is_inside_tree():
		return
	_skeleton = skeleton
	skeleton.force_update_all_bone_transforms()
	var to_world: Transform3D = skeleton.global_transform
	var up: Vector3 = (to_world.affine_inverse().basis * Vector3.UP).normalized()
	var space: PhysicsDirectSpaceState3D = skeleton.get_world_3d().direct_space_state
	for names: Array in LEGS:
		var thigh: int = skeleton.find_bone(names[0])
		var shin: int = skeleton.find_bone(names[1])
		var foot: int = skeleton.find_bone(names[2])
		if thigh < 0 or shin < 0 or foot < 0:
			return
		# 발바닥의 낮은 곳: 뒤꿈치 쪽(발 뼈)과 앞코(발가락 뼈) 가운데 낮은 쪽
		var low := Vector3(0.0, INF, 0.0)
		for bone: int in [foot, skeleton.find_bone(str(names[2]).replace("foot", "toe"))]:
			if bone < 0:
				continue
			var rest: Transform3D = skeleton.get_bone_global_rest(bone)
			var point: Vector3 = to_world * (skeleton.get_bone_global_pose(bone) * (rest.affine_inverse() * Vector3(rest.origin.x, 0.0, rest.origin.z)))
			if point.y < low.y:
				low = point
		var ray := PhysicsRayQueryParameters3D.create(low + Vector3.UP * REACH, low + Vector3.DOWN * REACH)
		ray.exclude = [body.get_rid()]
		var hit: Dictionary = space.intersect_ray(ray)
		if hit.is_empty():
			continue
		for bone: int in [thigh, shin, foot]:
			_saved[bone] = skeleton.get_bone_pose(bone)
		var lift: Vector3 = up * clampf((hit["position"] as Vector3).y - low.y, -0.25, 0.5)  # 몸을 의자까지 내린 만큼 발을 올린다
		var ankle: Transform3D = skeleton.get_bone_global_pose(foot)
		_reach(skeleton, thigh, shin, foot, _tip(skeleton, shin, foot) + lift)
		ankle.origin += lift
		var parent: int = skeleton.get_bone_parent(foot)
		var above: Transform3D = skeleton.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
		skeleton.set_bone_pose(foot, above.affine_inverse() * ankle)
		skeleton.force_update_all_bone_transforms()


## 허리 깊이: 윗몸을 앞으로 민다. 팔은 wade_arms 가 걷는 동안에만 든다
func _push_through(skeleton: Skeleton3D, body: CharacterBody3D, up: Vector3, to_local: Transform3D) -> void:
	var left: int = skeleton.find_bone("upper1")
	var right: int = skeleton.find_bone("upper-1")
	var chest: int = skeleton.find_bone("back")
	if left < 0 or right < 0 or chest < 0:
		return
	for bone: int in [left, right, chest, skeleton.find_bone("lower1"), skeleton.find_bone("lower-1")]:
		if bone >= 0:
			_saved[bone] = skeleton.get_bone_pose(bone)
	var across: Vector3 = skeleton.get_bone_global_pose(left).origin - skeleton.get_bone_global_pose(right).origin
	across -= up * across.dot(up)
	if across.length() < 0.001:
		return
	across = across.normalized()
	var forward: Vector3 = to_local.basis * Vector3(body.velocity.x, 0.0, body.velocity.z)
	forward -= up * forward.dot(up)
	var push: float = clampf(forward.length() / 2.0, 0.0, 1.0)
	forward = forward.normalized() if push > 0.01 else Vector3.ZERO
	if push > 0.01:
		_turn(skeleton, chest, Quaternion(up.cross(forward).normalized(), 0.22 * _waist * push))

func _turn(skeleton: Skeleton3D, bone: int, turn: Quaternion) -> void:
	var pose: Transform3D = skeleton.get_bone_global_pose(bone)
	var parent: int = skeleton.get_bone_parent(bone)
	var above: Transform3D = skeleton.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
	skeleton.set_bone_pose_rotation(bone, (above.basis.inverse() * Basis(turn) * pose.basis).get_rotation_quaternion())
	skeleton.force_update_all_bone_transforms()


## 허벅지와 정강이를 돌려 정강이 끝(쉬는 자세에서 발 뼈 자리)을 target에 보낸다. 무릎이 굽는 쪽은 지금 그대로다
func _reach(skeleton: Skeleton3D, thigh: int, shin: int, foot: int, target: Vector3) -> void:
	var up_pose: Transform3D = skeleton.get_bone_global_pose(thigh)
	var low_pose: Transform3D = skeleton.get_bone_global_pose(shin)
	var s: Vector3 = up_pose.origin
	var e: Vector3 = low_pose.origin
	var h: Vector3 = _tip(skeleton, shin, foot)
	var l1: float = s.distance_to(e)
	var l2: float = e.distance_to(h)
	var reach: Vector3 = target - s
	var dist: float = reach.length()
	if l1 < 0.001 or l2 < 0.001 or dist < 0.001:
		return
	var dir: Vector3 = reach / dist
	dist = clampf(dist, absf(l1 - l2) + 0.001, l1 + l2 - 0.0005)
	# 무릎이 굽는 쪽은 지금 다리(엉덩이-발목 선)를 새 선으로 돌려서 정한다. 새 선에 바로 재면, 다리를 앞으로 옮길 때
	# 무릎이 선 뒤에 남아 거꾸로 꺾였다(뛰기 30~40도, m8)
	var was: Vector3 = (h - s).normalized()
	var side: Vector3 = Quaternion(was, dir) * ((e - s) - was * (e - s).dot(was))
	side -= dir * side.dot(dir)
	if side.length() < 0.004:
		side = Vector3.BACK - dir * dir.z
	side = side.normalized()
	var a: float = acos(clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0))
	var knee_dir: Vector3 = dir * cos(a) + side * sin(a)
	var q1 := Quaternion((e - s).normalized(), knee_dir)
	var knee: Vector3 = s + knee_dir * l1
	var q2 := Quaternion((q1 * (h - e)).normalized(), (s + dir * dist - knee).normalized())
	var new_up := Transform3D(Basis(q1) * up_pose.basis, s)
	var new_low := Transform3D(Basis(q2) * Basis(q1) * low_pose.basis, knee)
	var parent: int = skeleton.get_bone_parent(thigh)
	var above: Transform3D = skeleton.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
	skeleton.set_bone_pose_rotation(thigh, (above.affine_inverse() * new_up).basis.get_rotation_quaternion())
	skeleton.set_bone_pose_rotation(shin, (new_up.affine_inverse() * new_low).basis.get_rotation_quaternion())
	skeleton.force_update_all_bone_transforms()


func _length(skeleton: Skeleton3D, from: int, to: int) -> float:
	return skeleton.get_bone_global_rest(from).origin.distance_to(skeleton.get_bone_global_rest(to).origin)


func _tip(skeleton: Skeleton3D, shin: int, foot: int) -> Vector3:
	return skeleton.get_bone_global_pose(shin) * (skeleton.get_bone_global_rest(shin).affine_inverse() * skeleton.get_bone_global_rest(foot).origin)
