# file: render/action_pose.gd
# 줍기, 따기, 살피기의 몸짓. 동작 클립과 foot_plant 뒤에 얹는다: 손이 대상에 닿을 만큼만 골반을 낮추고(발은 그대로, 무릎은 앞으로)
# 등과 가슴을 굽히고(클립이 뒤로 젖힌 것은 지운다), 오른팔(hand1)을 뻗고, 머리가 손 쪽을 본다. CONTACT 때에 다 닿는다. 다음 동작 재생 전에 restore로 되돌린다.
extends RefCounted

const CONTACT := {"pick_low": 0.50, "pick_high": 0.50, "inspect": 0.45, "chop": 0.55, "plant": 0.60, "craft": 0.85, "drink": 0.45}
const MAX_DROP := 0.62  # 골반이 내려가는 가장 깊은 값(m)
const MAX_BEND := 1.92  # 등과 가슴을 합친 가장 큰 굽힘(라디안, 110도)
const TWIST := 0.35  # 뻗는 어깨를 앞으로
const LOOK := 1.2  # 목과 머리가 더 돌 수 있는 한도

var posed: bool = false  # 참이면 동작 클립이 앉은 자세를 이미 잡았다: 허리와 골반은 두고 어깨, 팔, 고개만 쓴다
const SHRUG := 0.07  # 어깨를 대상 쪽으로 내미는 거리(m)
const CUP_APART := 0.043  # 물 뜰 때 두 손목이 가운데에서 떨어지는 거리(m)
const CUP_UP := 0.05
const CUP_BACK := 0.08  # 손목은 물 자리보다 손바닥 길이만큼 뒤
const REACH_TURN := 0.6  # 뻗는 어깨가 앞서도록 가슴을 세로축으로만 돌리는 각(라디안, 35도)
var full_body: bool = false  # 참이면 골반, 등, 다리, 머리까지 쓴다(player_rig). 거짓이면 팔만 뻗는다
var reach_twist: float = TWIST
const CUP_STEP := 0.21  # 물 뜨는 팔이 한 프레임에 도는 한도(12도)
var _slow: Dictionary = {}  # 지난 프레임의 물 뜨는 팔
var _slow_phase: float = 0.0
var _skeleton: Skeleton3D = null
var _saved: Dictionary = {}


func restore() -> void:
	if _skeleton != null and is_instance_valid(_skeleton):
		for bone: int in _saved:
			var pose: Transform3D = _saved[bone]
			_skeleton.set_bone_pose(bone, pose)
	_saved.clear()


const Held := preload("res://render/held_item.gd")
# 도끼를 드는 길(x = 위 손 쪽 바깥, y, z = 앞). 도끼머리는 어깨 바깥 머리 옆 위로 가고 얼굴 앞을 지나지 않는다(PATCH_hands_sub 가 거리를 잰다)
const RAISE_AT := Vector3(0.2, 0.11, 0.3)  # 다 들었을 때 위 손목(y 는 어깨 높이에서)
const OVER_AT := Vector3(0.32, 0.0, 0.43)  # 내려치는 길의 가운데
const RAISE_DIR := Vector3(0.85, 0.95, -0.2)  # 다 들었을 때 자루가 뻗는 쪽


## 도끼 휘두르기가 얼마나 내려왔나(0 = 다 듦, 1 = 닿음). 갈수록 빨라진다
static func _fallen(phase: float) -> float:
	var u: float = clampf((phase - 0.35) / (float(CONTACT["chop"]) - 0.35), 0.0, 1.0)
	return u * u


## 도끼는 오른 어깨 위로 들며 몸을 틀었다가 되돌리며 내려친다. 눈은 베는 곳에 둔다
func _wind(skeleton: Skeleton3D, upper: int, phase: float, w: float) -> void:
	var s: float = signf(skeleton.get_bone_global_rest(upper).origin.x)
	var u: float = _fallen(phase)
	var twist: float = s * lerpf(0.7, -0.45, u)
	var axis: Vector3 = Vector3.UP.cross(Vector3(0.0, 0.0, 1.0))  # 앞(+z)으로 접는 축
	var bend: float = lerpf(-0.12, 0.38, u)  # 젖혔다가 허리를 접으며 친다
	for name: String in ["back", "chest"]:
		var bone: int = skeleton.find_bone(name)
		if bone >= 0:
			_turn(skeleton, bone, Basis(Vector3.UP, twist * 0.5 * w) * Basis(axis.normalized(), bend * 0.5 * w), Vector3.ZERO)
	var neck: int = skeleton.find_bone("neck")
	if neck >= 0:
		_turn(skeleton, neck, Basis(Vector3.UP, -twist * 0.75 * w), Vector3.ZERO)


## 손과 소매 끝의 살은 손 뼈보다 앞에 있다. 뼈에서 돌리면 손이 소매에서 빠져나가므로 이 점(손목 살의 가운데)을 두고 돌린다
static func _wrist(skeleton: Skeleton3D, hand: int) -> Vector3:
	var rest: Transform3D = skeleton.get_bone_global_rest(hand)
	return skeleton.get_bone_global_pose(hand) * (rest.basis.inverse() * Vector3(-0.012 * signf(rest.origin.x), 0.0, 0.06))


## 주먹 구멍(쉬는 손의 +z, 엄지 쪽)을 dir 에 맞추고 손가락은 팔이 뻗는 쪽(away)에서 이어지게 손목을 돌린다
func _turn_hand(skeleton: Skeleton3D, upper: int, lower: int, hand: int, dir: Vector3, away: Vector3, w: float) -> void:
	var down: Vector3 = (away - dir * away.dot(dir)).normalized()
	var turn := Basis((-down).cross(dir), -down, dir).orthonormalized()
	_keep(skeleton, hand)
	var was: Transform3D = skeleton.get_bone_global_pose(hand)
	var rest: Transform3D = skeleton.get_bone_global_rest(hand)
	var at: Vector3 = _wrist(skeleton, hand)
	var want := Basis(was.basis.get_rotation_quaternion().slerp((turn * rest.basis).get_rotation_quaternion(), w))
	var moved: Vector3 = at - want * (was.basis.inverse() * (at - was.origin))
	var above: Transform3D = skeleton.get_bone_global_pose(lower)
	skeleton.set_bone_pose_rotation(hand, (above.basis.orthonormalized().inverse() * want).get_rotation_quaternion())
	skeleton.set_bone_pose_position(hand, above.affine_inverse() * moved)
	skeleton.force_update_all_bone_transforms()


## 위 손(hand1)은 이미 갈 곳에 있다. 두 손목을 자루에 맞게 돌리고 아래 손(hand-1)이 자루 밑을 잡는다
func _two_hands(skeleton: Skeleton3D, phase: float, forward: Vector3, w: float) -> void:
	var arms: Array = []
	for n: String in ["1", "-1"]:
		var ids: Array = [skeleton.find_bone("upper" + n), skeleton.find_bone("lower" + n), skeleton.find_bone("hand" + n)]
		if ids.has(-1):
			return
		arms.append(ids)
	var side := Vector3(signf(skeleton.get_bone_global_rest(arms[0][0]).origin.x), 0.0, 0.0)
	var back_dir: Vector3 = (side * RAISE_DIR.x + Vector3.UP * RAISE_DIR.y + forward * RAISE_DIR.z).normalized()
	var down_dir: Vector3 = (-side * 0.15 - Vector3.UP * 0.2 + forward).normalized()
	var dir: Vector3 = back_dir.slerp(down_dir, _fallen(phase))
	var at := Vector3.ZERO  # 위 손의 주먹 가운데
	for i: int in 2:
		var ids: Array = arms[i]
		var rest: Transform3D = skeleton.get_bone_global_rest(ids[2])
		var sx: float = signf(rest.origin.x)
		var offset := Vector3(Held.GRIP.x * sx, Held.GRIP.y, Held.GRIP.z)
		var wrist: Vector3 = _wrist(skeleton, ids[2])
		var grip: Vector3 = wrist if i == 0 else at - dir * Held.GRIP_GAP
		var down: Vector3 = grip - skeleton.get_bone_global_pose(ids[0]).origin
		down = (down - dir * down.dot(dir)).normalized()
		var turn := Basis((-down).cross(dir), -down, dir).orthonormalized()  # _turn_hand 와 같은 자리
		offset -= Vector3(-0.012 * sx, 0.0, 0.06)  # 손목 살 가운데에서 주먹 가운데까지
		if i == 0:
			at = wrist + turn * offset
		else:
			# 팔이 모자라면 그만큼 어깨를 내민다(7cm 까지). 클립에 따라 아래 어깨가 뒤에 있는 순간이 있다
			var goal: Vector3 = grip - turn * offset
			var from: Vector3 = skeleton.get_bone_global_pose(ids[0]).origin
			var elbow: Vector3 = skeleton.get_bone_global_pose(ids[1]).origin
			var short: float = from.distance_to(goal) - (from.distance_to(elbow) + elbow.distance_to(wrist) - 0.01)
			if short > 0.0:
				var move: Vector3 = (goal - from).normalized() * minf(short, SHRUG) * w
				_turn(skeleton, skeleton.get_bone_parent(ids[0]), Basis.IDENTITY, move)
				wrist += move
			_reach(skeleton, ids[0], ids[1], wrist, goal, Vector3(sx * 0.7, -0.6, 0.0) - forward * 0.3, w)
		_turn_hand(skeleton, ids[0], ids[1], ids[2], dir, down, w)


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
	if kind != "drink" or phase < _slow_phase:  # 새 동작
		_slow.clear()
	_slow_phase = phase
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
	if kind == "chop" and full_body:
		_wind(skeleton, upper, phase, w)
	var aim: Vector3 = target_local
	if kind == "chop" and full_body and phase < float(CONTACT["chop"]):
		# 위 손목은 눈높이 옆에서 시작해 앞으로 넘어가며 내려온다. 그래야 아래 손이 가슴 앞에서 자루 밑을 잡는다
		var top: Vector3 = skeleton.get_bone_global_rest(upper).origin
		var side := Vector3(signf(top.x), 0.0, 0.0)
		var u: float = _fallen(phase)
		var high: Vector3 = side * RAISE_AT.x + Vector3.UP * (top.y + RAISE_AT.y) + forward * RAISE_AT.z
		var over: Vector3 = side * OVER_AT.x + Vector3.UP * (top.y + OVER_AT.y) + forward * OVER_AT.z
		aim = high.lerp(over, u).lerp(over.lerp(target_local, u), u)
	if full_body and posed:
		# 두 손으로 뜰 때(물이 가까울 때)는 가슴을 틀지 않는다
		var far: float = clampf((skeleton.get_bone_global_pose(upper).origin.distance_to(target_local) - 0.75) / 0.2, 0.0, 1.0)
		_reach_out(skeleton, upper, target_local, forward, w, REACH_TURN * (far if kind == "drink" else 1.0))
	elif full_body:
		reach_twist = 0.0 if kind == "drink" else TWIST  # 두 손으로 뜰 때는 어깨를 나란히
		_body(skeleton, upper, lower, hand, target_local, forward, w)
	var pole: Vector3 = Vector3(0.25, -0.35, 0.0) - forward
	if kind == "chop" and full_body:
		target_local = aim  # 휘두름은 위에서 정한 길을 따른다
	var end: Vector3 = skeleton.get_bone_global_pose(hand).origin
	if full_body and (kind == "inspect" or kind.begins_with("pick")) and not Held.fishing_from(skeleton):
		# 아래팔과 손은 한 덩이다. 손끝을 대상에 보낸다(손목을 보내면 손끝이 지나치거나 모자란다)
		var palm_turn: Basis = skeleton.get_bone_global_pose(hand).basis * skeleton.get_bone_global_rest(hand).basis.inverse()
		end += palm_turn * Vector3(Held.TIP.x * signf(skeleton.get_bone_global_rest(hand).origin.x), Held.TIP.y, Held.TIP.z)
	_reach(skeleton, upper, lower, end, target_local, pole, w)
	if full_body and kind == "pick_low" and Held.fishing_from(skeleton):
		_turn_hand(skeleton, upper, lower, hand, Held.ROD_DIR.normalized(), _wrist(skeleton, hand) - skeleton.get_bone_global_pose(upper).origin, w)
	if kind == "drink" and full_body:
		_cup(skeleton, aim, forward, w)
	if kind == "chop" and full_body:
		_two_hands(skeleton, phase, forward, w)
	elif full_body:
		_look(skeleton, aim, forward, w)
	return {"ok": true, "hand": skeleton.get_bone_global_pose(hand).origin}


## 물 마시기: 두 손바닥을 위로 해 새끼손가락 쪽을 맞대고 오목하게 모은다(손가락 굽힘은 held_item)
func _cup(skeleton: Skeleton3D, target: Vector3, forward: Vector3, w: float) -> void:
	var arms: Array = []
	for n: String in ["1", "-1"]:
		var ids: Array = [skeleton.find_bone("upper" + n), skeleton.find_bone("lower" + n), skeleton.find_bone("hand" + n)]
		if ids.has(-1):
			return
		arms.append(ids)
	for ids: Array in arms:
		var sx: float = signf(skeleton.get_bone_global_rest(ids[0]).origin.x)
		var goal: Vector3 = target + Vector3(sx * CUP_APART, CUP_UP, 0.0) - forward * CUP_BACK
		var from: Vector3 = skeleton.get_bone_global_pose(ids[0]).origin
		var arm: float = from.distance_to(skeleton.get_bone_global_pose(ids[1]).origin) + skeleton.get_bone_global_pose(ids[1]).origin.distance_to(_wrist(skeleton, ids[2]))
		# 손이 닿지 않게 먼 물에는 한 손 뻗기와 동작 그대로 둔다. 문턱에서 툭 끊지 않고 0.2m 에 걸쳐 줄인다
		var near: float = w * clampf((arm + 0.3 - from.distance_to(goal)) / 0.2, 0.0, 1.0)
		if posed and ids != arms[0]:  # 오른 어깨는 _reach_out 이 이미 내밀었다
			_turn(skeleton, skeleton.get_bone_parent(ids[0]), Basis.IDENTITY, (goal - from).normalized() * SHRUG * near)
		_arm_to(skeleton, ids, goal, Vector3(sx * 0.7, -0.6, 0.0) - forward * 0.3, near)
		# 엄지는 바깥, 손가락은 앞으로(조금 아래) 뻗으면 손바닥이 위를 본다
		_turn_hand(skeleton, ids[0], ids[1], ids[2], Vector3.UP.cross(forward).normalized() * sx, forward + Vector3.DOWN * 0.25, near)


## 지금 손목 자리에서 goal 쪽으로 w 만큼 옮겨 팔을 푼다. 지금 팔 모양에서 풀면 팔이 거의 펴지는 순간
## 팔꿈치가 돌아 한 프레임에 90~170도 튀었다(m16)
func _arm_to(skeleton: Skeleton3D, ids: Array, goal: Vector3, pole: Vector3, w: float) -> void:
	var up_rest: Transform3D = skeleton.get_bone_global_rest(ids[0])
	var low_rest: Transform3D = skeleton.get_bone_global_rest(ids[1])
	var hand_rest: Transform3D = skeleton.get_bone_global_rest(ids[2])
	var sx: float = signf(up_rest.origin.x)
	var wrist_rest: Vector3 = hand_rest.origin + Vector3(-0.012 * sx, 0.0, 0.06)
	var s: Vector3 = skeleton.get_bone_global_pose(ids[0]).origin
	var was_elbow: Vector3 = skeleton.get_bone_global_pose(ids[1]).origin
	var was_wrist: Vector3 = _wrist(skeleton, ids[2])
	var l1: float = up_rest.origin.distance_to(low_rest.origin)
	var l2: float = low_rest.origin.distance_to(wrist_rest)
	var want: Vector3 = was_wrist.lerp(goal, w)
	var dir: Vector3 = (want - s).normalized()
	var dist: float = clampf(s.distance_to(want), absf(l1 - l2) + 0.005, l1 + l2 - 0.005)
	# 팔꿈치 쪽은 동작의 것(m 단위 그대로)에 바라는 쪽을 조금 더한다. 팔이 곧게 펴져도 쪽이 남는다
	var bent: Vector3 = was_elbow - (s + was_wrist) * 0.5 + pole.normalized() * 0.08 * w
	var side: Vector3 = (bent - dir * bent.dot(dir)).normalized()
	var a: float = acos(clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0))
	var elbow: Vector3 = s + (dir * cos(a) + side * sin(a)) * l1
	var wanted: Array = [(elbow - s).normalized(), (s + dir * dist - elbow).normalized()]
	for k: int in 2:
		var from: Vector3 = skeleton.get_bone_global_pose(ids[k]).origin
		var end: Vector3 = skeleton.get_bone_global_pose(ids[1]).origin if k == 0 else _wrist(skeleton, ids[2])
		var now: Vector3 = (end - from).normalized()
		if now.cross(wanted[k]).length() > 0.0001:
			_turn(skeleton, ids[k], Basis(Quaternion(now, wanted[k])), Vector3.ZERO)
	# 일어서며 팔꿈치 쪽이 바뀌는 순간에도 한 프레임에 12도까지만 돈다
	for k: int in 2:
		var q: Quaternion = skeleton.get_bone_pose_rotation(ids[k]).normalized()
		if _slow.has(ids[k]):
			var before: Quaternion = _slow[ids[k]]
			var turned: float = before.angle_to(q)
			if turned > CUP_STEP:
				q = before.slerp(q, CUP_STEP / turned)
				skeleton.set_bone_pose_rotation(ids[k], q)
		_slow[ids[k]] = q
	skeleton.force_update_all_bone_transforms()


## 허리는 굽히지 않는다. 가슴을 돌리고 어깨를 내밀기만 한다. 앞무릎에 얹은 손은 제자리에 다시 잇는다
func _reach_out(skeleton: Skeleton3D, upper: int, target: Vector3, forward: Vector3, w: float, chest_turn: float = REACH_TURN) -> void:
	var chest: int = skeleton.find_bone("chest")
	var pelvis: int = skeleton.find_bone("pelvis")
	if chest >= 0 and pelvis >= 0:
		var side: float = signf((skeleton.get_bone_global_pose(upper).origin - skeleton.get_bone_global_pose(pelvis).origin).dot(Vector3.UP.cross(forward)))
		var other: Array = [skeleton.find_bone("upper-1"), skeleton.find_bone("lower-1"), skeleton.find_bone("hand-1")]
		var rest_on: Vector3 = skeleton.get_bone_global_pose(other[2]).origin if not other.has(-1) else Vector3.ZERO
		_turn(skeleton, chest, Basis(Vector3.UP, -side * chest_turn * w), Vector3.ZERO)
		if not other.has(-1):
			# 팔꿈치는 클립이 굽힌 쪽 그대로 둔다. 정해 둔 쪽으로 꺾으면 손을 뻗기 시작하는 순간 왼팔이 70도씩 튀었다(m8)
			# 팔 전체를 통째로 돌려 손을 얹은 자리로 돌려보낸다. 팔꿈치를 다시 풀면 팔이 곧게 펴진 순간에 뒤집혀
			# 왼팔이 한 프레임에 70~140도 튀었다(m8)
			var from: Vector3 = skeleton.get_bone_global_pose(other[0]).origin
			var now: Vector3 = skeleton.get_bone_global_pose(other[2]).origin
			_turn(skeleton, other[0], Basis(Quaternion((now - from).normalized(), (rest_on - from).normalized())), Vector3.ZERO)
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
		var twist := Basis(Vector3.UP, -outer * reach_twist * minf(1.0, s * 2.0))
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
	_turn(skeleton, chest, Basis(Vector3.UP, -outer * reach_twist * minf(1.0, depth * 2.0) * w) * Basis(axis, half), Vector3.ZERO)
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
