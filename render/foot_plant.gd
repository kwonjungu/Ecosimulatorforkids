# file: render/foot_plant.gd
# 주인공의 동작 위에 얹는 뼈 고침을 한곳에서 한다: 발을 밟는 땅(지형, 계단, 널길)에 맞추고, 비탈에서 골반과 윗몸을 세우고,
# 가속에 윗몸을 기울인다.
# 순서는 동작 재생 → 여기(골반, 다리, 발) → 목·머리(motion_head)와 숨(motion_breath). 다음 재생 전에 restore로 되돌린다.
extends RefCounted

const REACH := 0.6  # 발 위아래로 땅을 찾는 거리
const MAX_SHIFT := 0.15
const SLOPE_SHIFT := 0.35  # 비탈에서는 앞뒤 발의 높이 차만큼 더 움직인다
const MAX_ANKLE := 0.38  # 발바닥을 비탈에 맞추는 한도(22도). 더 가파르면 발끝이나 뒤꿈치로 딛는다
const NORMAL_FOLLOW := 14.0  # 1/s
const FOLLOW := 25.0  # 1/s
const LEAN_PER_G := 0.35
const MAX_LEAN := 0.1396  # 8도
const LEAN_TAU := 0.15
const MAX_UPRIGHT := 0.52  # 비탈에서 윗몸을 세우는 한도(30도)
const LEGS: Array = [["thigh1", "shin1", "foot1"], ["thigh-1", "shin-1", "foot-1"]]

var _skeleton: Skeleton3D = null
var _saved: Dictionary = {}
var _shift: Array = [0.0, 0.0]
var _rough: Array = [0.0, 0.0]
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
	var along: Vector3 = to_world.basis.z.normalized()
	var sloped: bool = own_up.angle_to(_ground) > 0.01
	stride = 1.0 - 0.4 * minf(absf(_ground.dot(along)) / _ground.y / 0.8, 1.0) if sloped else 1.0
	for side: int in 2:
		var shin: int = legs[side][1]
		var foot: int = legs[side][2]
		var pose: Transform3D = skeleton.get_bone_global_pose(foot)
		var rest: Transform3D = skeleton.get_bone_global_rest(foot)
		var sole: Vector3 = pose * (rest.affine_inverse() * Vector3(rest.origin.x, 0.0, rest.origin.z))
		var want: float = 0.0
		var plane: float = 0.0
		var aside := Vector3.ZERO
		var turn := Quaternion.IDENTITY
		if grounded:
			var at: Vector3 = to_world * sole
			var across: Vector3 = to_world.basis.x.normalized()  # 비탈을 옆에 두면 두 발을 모아 디뎌 한쪽 무릎만 접히지 않게 한다
			var steep: float = minf(absf(_ground.dot(across)) / _ground.y / 0.4, 1.0) if sloped else 0.0
			var pull: Vector3 = -across * (at - body.global_position).dot(across) * 0.55 * steep
			pull -= along * (at - body.global_position).dot(along) * (1.0 - stride)
			at += pull
			aside = to_local.basis * pull
			var away: Vector3 = at - body.global_position
			var on_plane: float = -(_ground.x * away.x + _ground.z * away.z) / _ground.y
			plane = on_plane - (away.y - sole.y)  # 비탈 면은 늦지 않게 바로 따르고, 남은 울퉁불퉁함만 부드럽게 따른다
			var bend: float = own_up.angle_to(_ground)
			if bend > 0.01:
				var axis: Vector3 = (to_local.basis * own_up.cross(_ground)).normalized()
				var used: float = minf(bend, MAX_ANKLE)
				turn = Quaternion(axis, used * lerpf(1.0, 0.4, smoothstep(0.06, 0.22, sole.y)))
				plane += 0.1 * tan(bend - used)
				plane -= maxf(sole.y, 0.0) * 0.5 * minf(tan(bend), 1.0)  # 비탈에서는 옮기는 발을 덜 든다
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
		extra.append(minf(maxf(0.0, up.dot(pose.origin - rest.origin)) * 1.4 * knee, 0.26) if grounded else 0.0)
		ankles.append(pose)
		tips.append(_tip(skeleton, shin, foot))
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
		var full: float = skeleton.get_bone_global_rest(legs[side][0]).origin.distance_to(skeleton.get_bone_global_rest(legs[side][1]).origin) + skeleton.get_bone_global_rest(legs[side][1]).origin.distance_to(skeleton.get_bone_global_rest(legs[side][2]).origin)
		var want: Vector3 = (tips[side] as Vector3) + up * float(_shift[side]) + (turns[side][1] as Vector3)
		short = maxf(short, s.distance_to(want) - (full - 0.003))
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
		ankle.basis = Basis(turns[side][0] as Quaternion) * ankle.basis
		var foot_parent: int = skeleton.get_bone_parent(foot)
		var base: Transform3D = skeleton.get_bone_global_pose(foot_parent) if foot_parent >= 0 else Transform3D.IDENTITY
		skeleton.set_bone_pose(foot, base.affine_inverse() * ankle)
		skeleton.force_update_all_bone_transforms()
	if _waist > 0.01:
		_push_through(skeleton, body, up, to_local)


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
	var side: Vector3 = (e - s) - dir * (e - s).dot(dir)
	if side.length() < 0.0001:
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


func _tip(skeleton: Skeleton3D, shin: int, foot: int) -> Vector3:
	return skeleton.get_bone_global_pose(shin) * (skeleton.get_bone_global_rest(shin).affine_inverse() * skeleton.get_bone_global_rest(foot).origin)
