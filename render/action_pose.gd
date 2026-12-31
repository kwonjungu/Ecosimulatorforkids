# file: render/action_pose.gd
# 줍기, 따기, 살피기의 몸짓. 동작 클립과 foot_plant 뒤에 얹는다: 손이 대상에 닿을 만큼만 골반을 낮추고(발은 그대로, 무릎은 앞으로)
# 등과 가슴을 굽히고(클립이 뒤로 젖힌 것은 지운다), 오른팔(hand1)을 뻗고, 머리가 손 쪽을 본다. CONTACT 때에 다 닿는다. 다음 동작 재생 전에 restore로 되돌린다.
extends RefCounted

const CONTACT := {"pick_low": 0.50, "pick_high": 0.50, "inspect": 0.45, "chop": 0.55, "plant": 0.60, "craft": 0.85, "drink": 0.45}
const MAX_DROP := 0.62  # 골반이 내려가는 가장 깊은 값(m)
const MAX_BEND := 1.92  # 등과 가슴을 합친 가장 큰 굽힘(라디안, 110도)
const TWIST := 0.35  # 뻗는 어깨를 앞으로
const LOOK := 1.2  # 목과 머리가 더 돌 수 있는 한도
const FINGERS := 0.085  # 손목에서 손끝까지(m)

var posed: bool = false  # 참이면 동작 클립이 앉은 자세를 이미 잡았다: 허리와 골반은 두고 어깨, 팔, 고개만 쓴다
const SHRUG := 0.07  # 어깨를 대상 쪽으로 내미는 거리(m)
const REACH_TURN := 0.6  # 뻗는 어깨가 앞서도록 가슴을 세로축으로만 돌리는 각(라디안, 35도)
var full_body: bool = false  # 참이면 골반, 등, 다리, 머리까지 쓴다(player_rig). 거짓이면 팔만 뻗는다
var _skeleton: Skeleton3D = null
var _saved: Dictionary = {}


func restore() -> void:
	if _skeleton != null and is_instance_valid(_skeleton):
		for bone: int in _saved:
			var pose: Transform3D = _saved[bone]
			_skeleton.set_bone_pose(bone, pose)
	_saved.clear()


## 닿는 때의 앞 0.04, 뒤 0.1(phase)은 다 뻗은 채로 둔다. 동작 신호는 물리 단계에서 조금 늦게 올 수 있다
static func weight(kind: String, phase: float, whole: bool = false) -> float:
	if phase <= 0.0 or phase >= 1.0 or not CONTACT.has(kind):
		return 0.0
	var contact: float = float(CONTACT[kind])
	var from: float = 0.3 if kind == "chop" and whole else contact - 0.04  # 도끼는 먼저 다 들고 내려친다
	var to: float = minf(contact + 0.1, 0.9)
	if phase < from:
		return smoothstep(0.0, 1.0, phase / from)
	if phase <= to:
		return 1.0
	return smoothstep(0.0, 1.0, (1.0 - phase) / (1.0 - to))


func apply(skeleton: Skeleton3D, kind: String, phase: float, target_local: Vector3) -> Dictionary:
	if skeleton == null or not CONTACT.has(kind) or is_nan(phase) or not target_local.is_finite():
		return {"ok": false, "hand": Vector3.ZERO}
	var upper: int = skeleton.find_bone("upper1")
	var lower: int = skeleton.find_bone("lower1")
	var hand: int = skeleton.find_bone("hand1")
	if upper == -1 or lower == -1 or hand == -1 or skeleton.get_bone_parent(lower) != upper or skeleton.get_bone_parent(hand) != lower or skeleton.get_bone_parent(upper) == -1:
		return {"ok": false, "hand": Vector3.ZERO}
	skeleton.force_update_all_bone_transforms()
	var w: float = weight(kind, phase, full_body)
	if w == 0.0:
		return {"ok": true, "hand": skeleton.get_bone_global_pose(hand).origin}
	_skeleton = skeleton
	var forward := Vector3(0.0, 0.0, -1.0)
	var foot: int = skeleton.find_bone("foot1")
	var toe: int = skeleton.find_bone("toe1")
	if foot != -1 and toe != -1:
		var step: Vector3 = skeleton.get_bone_global_rest(toe).origin - skeleton.get_bone_global_rest(foot).origin
		step.y = 0.0
		if step.length() > 0.001:
			forward = step.normalized()
	var aim: Vector3 = target_local
	if full_body and posed:
		_reach_out(skeleton, upper, target_local, forward, w)
	elif full_body:
		_body(skeleton, upper, lower, hand, target_local, forward, w)
	var pole: Vector3 = Vector3(0.25, -0.35, 0.0) - forward
	if full_body and (kind == "inspect" or kind == "pick_low"):  # 뼈의 끝은 손목이다. 손끝이 대상에 닿게 손목은 그 앞에서 멈춘다
		var from: Vector3 = skeleton.get_bone_global_pose(upper).origin
		target_local -= (target_local - from).normalized() * FINGERS
	_reach(skeleton, upper, lower, skeleton.get_bone_global_pose(hand).origin, target_local, pole, w)
	if full_body:
		_look(skeleton, aim, forward, w)
	return {"ok": true, "hand": skeleton.get_bone_global_pose(hand).origin}


## 허리는 굽히지 않는다. 가슴을 돌리고 어깨를 내밀기만 한다. 앞무릎에 얹은 손은 제자리에 다시 잇는다
func _reach_out(skeleton: Skeleton3D, upper: int, target: Vector3, forward: Vector3, w: float) -> void:
	var chest: int = skeleton.find_bone("chest")
	var pelvis: int = skeleton.find_bone("pelvis")
	if chest >= 0 and pelvis >= 0:
		var side: float = signf((skeleton.get_bone_global_pose(upper).origin - skeleton.get_bone_global_pose(pelvis).origin).dot(Vector3.UP.cross(forward)))
		var other: Array = [skeleton.find_bone("upper-1"), skeleton.find_bone("lower-1"), skeleton.find_bone("hand-1")]
		var rest_on: Vector3 = skeleton.get_bone_global_pose(other[2]).origin if not other.has(-1) else Vector3.ZERO
		_turn(skeleton, chest, Basis(Vector3.UP, -side * REACH_TURN * w), Vector3.ZERO)
		if not other.has(-1):
			_reach(skeleton, other[0], other[1], skeleton.get_bone_global_pose(other[2]).origin, rest_on, Vector3(-side, -0.2, 0.0) - forward * 0.3, 1.0)
	var shoulder: int = skeleton.get_bone_parent(upper)
	var toward: Vector3 = (target - skeleton.get_bone_global_pose(upper).origin).normalized()
	_turn(skeleton, shoulder, Basis.IDENTITY, toward * SHRUG * w)


## 팔이 닿는 가장 얕은 자세를 골라 골반, 등, 가슴, 다리에 얹는다. 그 뼈들이 없는 뼈대는 팔만 뻗는다
func _body(skeleton: Skeleton3D, upper: int, lower: int, hand: int, target: Vector3, forward: Vector3, w: float) -> void:
	var pelvis: int = skeleton.find_bone("pelvis")
	var back: int = skeleton.find_bone("back")
	var chest: int = skeleton.find_bone("chest")
	if pelvis < 0 or back < 0 or chest < 0:
		return
	var hips: Vector3 = skeleton.get_bone_global_pose(pelvis).origin
	var waist: Vector3 = skeleton.get_bone_global_pose(back).origin
	var ribs: Vector3 = skeleton.get_bone_global_pose(chest).origin
	var shoulder: Vector3 = skeleton.get_bone_global_pose(upper).origin
	var sunk: float = maxf(0.0, skeleton.get_bone_global_rest(pelvis).origin.y - hips.y)  # 클립이 이미 내린 만큼
	var arm: float = skeleton.get_bone_global_rest(upper).origin.distance_to(skeleton.get_bone_global_rest(lower).origin) + skeleton.get_bone_global_rest(lower).origin.distance_to(skeleton.get_bone_global_rest(hand).origin)
	var axis: Vector3 = Vector3.UP.cross(forward).normalized()
	var outer: float = signf((shoulder - hips).dot(axis))
	var neck: int = skeleton.find_bone("neck")
	var spine: Vector3 = skeleton.get_bone_global_pose(neck if neck >= 0 else chest).origin - hips
	var lean: float = atan2(spine.dot(forward), spine.y)  # 지금 앞으로 굽은 각(클립이 젖혔으면 음수)
	var depth: float = 1.0
	var best: float = INF
	var floor_s: float = clampf(sunk / MAX_DROP, 0.0, 1.0)  # 동작이 이미 앉았으면 그보다 일으키지 않는다
	for i: int in 25:
		var s: float = i / 24.0
		var bend := Basis(axis, maxf(0.0, s * MAX_BEND - lean) * 0.5)  # 클립이 이미 굽힌 만큼은 더 굽히지 않는다
		var twist := Basis(Vector3.UP, -outer * TWIST * minf(1.0, s * 2.0))
		var at: Vector3 = hips + _sink(maxf(s, floor_s), sunk, forward)  # 클립이 내린 것까지 셈해 끝에서 튀지 않는다
		var w2: Vector3 = at + (waist - hips)
		var c2: Vector3 = w2 + bend * (ribs - waist)
		var gap: float = (c2 + twist * (bend * (bend * (shoulder - ribs)))).distance_to(target) - (arm - 0.02)
		if gap < best:
			best = gap
			depth = s
		if gap <= 0.0:
			break
	var legs: Array = []
	for names: Array in [["thigh1", "shin1", "foot1"], ["thigh-1", "shin-1", "foot-1"]]:
		var ids: Array = [skeleton.find_bone(names[0]), skeleton.find_bone(names[1]), skeleton.find_bone(names[2])]
		if not ids.has(-1):
			var ankle: Vector3 = skeleton.get_bone_global_pose(ids[1]) * (skeleton.get_bone_global_rest(ids[1]).affine_inverse() * skeleton.get_bone_global_rest(ids[2]).origin)
			legs.append([ids[0], ids[1], ankle])
	_turn(skeleton, pelvis, Basis.IDENTITY, _sink(maxf(depth, floor_s), sunk, forward) * w)
	var half: float = maxf(0.0, depth * MAX_BEND - lean) * w * 0.5  # 비중 0 이면 클립 자세 그대로라 앞뒤가 이어진다
	_turn(skeleton, back, Basis(axis, half), Vector3.ZERO)
	_turn(skeleton, chest, Basis(Vector3.UP, -outer * TWIST * minf(1.0, depth * 2.0) * w) * Basis(axis, half), Vector3.ZERO)
	var free: int = skeleton.find_bone("upper-1")
	if free >= 0:  # 노는 팔은 윗몸을 따라 뒤로 뻗치지 않고 아래로 늘어진다
		_turn(skeleton, free, Basis(axis, -2.0 * half * 0.85), Vector3.ZERO)
	for leg: Array in legs:  # 발 뼈는 따로 있어 그대로다. 다리만 발목에 다시 잇는다
		var end: Vector3 = skeleton.get_bone_global_pose(leg[1]) * (skeleton.get_bone_global_rest(leg[1]).affine_inverse() * skeleton.get_bone_global_rest(skeleton.find_bone("foot1" if leg[0] == skeleton.find_bone("thigh1") else "foot-1")).origin)
		_reach(skeleton, leg[0], leg[1], end, leg[2], forward, 1.0)


func _sink(s: float, sunk: float, forward: Vector3) -> Vector3:
	return Vector3.DOWN * (s * MAX_DROP - sunk) + forward * (s * 0.04)


## 뼈를 뼈대 좌표에서 제자리 기준으로 돌리고 옮긴다
func _turn(skeleton: Skeleton3D, bone: int, rotate: Basis, move: Vector3) -> void:
	_keep(skeleton, bone)
	var pose: Transform3D = skeleton.get_bone_global_pose(bone)
	var parent: int = skeleton.get_bone_parent(bone)
	var above: Transform3D = skeleton.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
	var local: Transform3D = above.affine_inverse() * Transform3D(rotate * pose.basis, pose.origin + move)
	skeleton.set_bone_pose_rotation(bone, local.basis.get_rotation_quaternion())
	if move != Vector3.ZERO:
		skeleton.set_bone_pose_position(bone, local.origin)
	skeleton.force_update_all_bone_transforms()


func _keep(skeleton: Skeleton3D, bone: int) -> void:
	if not _saved.has(bone):
		_saved[bone] = skeleton.get_bone_pose(bone)


## 두 마디(팔, 다리)의 끝 end 를 target 에 보낸다. 가운데 관절은 pole 쪽으로 굽는다
func _reach(skeleton: Skeleton3D, first: int, second: int, end: Vector3, target: Vector3, pole: Vector3, w: float) -> void:
	var up: Transform3D = skeleton.get_bone_global_pose(first)
	var low: Transform3D = skeleton.get_bone_global_pose(second)
	var s: Vector3 = up.origin
	var e: Vector3 = low.origin
	var l1: float = s.distance_to(e)
	var l2: float = e.distance_to(end)
	var reach: Vector3 = target - s
	var dist: float = reach.length()
	if l1 < 0.001 or l2 < 0.001 or dist < 0.001:
		return
	var dir: Vector3 = reach / dist
	dist = clampf(dist, absf(l1 - l2) + 0.001, l1 + l2 - 0.001)
	var side: Vector3 = pole - dir * pole.dot(dir)
	if side.length() < 0.01:
		side = dir.cross(Vector3.RIGHT)
	side = side.normalized()
	var a: float = acos(clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0))
	var mid_dir: Vector3 = dir * cos(a) + side * sin(a)
	var q1 := Quaternion((e - s).normalized(), mid_dir)
	var mid: Vector3 = s + mid_dir * l1
	var q2 := Quaternion((q1 * (end - e)).normalized(), (s + dir * dist - mid).normalized())
	var b1: Quaternion = Quaternion.IDENTITY.slerp(q1, w)
	var b2: Quaternion = Quaternion.IDENTITY.slerp(q2, w)
	var new_up := Transform3D(Basis(b1) * up.basis, s)
	var new_low := Transform3D(Basis(b2) * Basis(b1) * low.basis, s + b1 * (e - s))
	_keep(skeleton, first)
	_keep(skeleton, second)
	var above: Transform3D = skeleton.get_bone_global_pose(skeleton.get_bone_parent(first))
	skeleton.set_bone_pose_rotation(first, (above.affine_inverse() * new_up).basis.get_rotation_quaternion())
	skeleton.set_bone_pose_rotation(second, (new_up.affine_inverse() * new_low).basis.get_rotation_quaternion())
	skeleton.force_update_all_bone_transforms()


## 목 40%, 머리 60%로 얼굴을 손이 가는 곳으로 돌린다
func _look(skeleton: Skeleton3D, target: Vector3, forward: Vector3, w: float) -> void:
	var neck: int = skeleton.find_bone("neck")
	var head: int = skeleton.find_bone("head")
	if neck < 0 or head < 0:
		return
	if w <= 0.0:
		return
	for part: Array in [[neck, 0.4], [head, 1.0]]:
		var pose: Transform3D = skeleton.get_bone_global_pose(head)
		var face: Vector3 = (pose.basis * skeleton.get_bone_global_rest(head).basis.inverse() * forward).normalized()
		var want: Vector3 = (target - pose.origin).normalized()
		var axis: Vector3 = face.cross(want)
		if axis.length() < 0.001:
			return
		var angle: float = minf(face.angle_to(want), LOOK) * float(part[1]) * w
		_turn(skeleton, part[0], Basis(axis.normalized(), angle), Vector3.ZERO)
