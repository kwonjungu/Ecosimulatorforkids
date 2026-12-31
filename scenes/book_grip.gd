extends RefCounted
# 놀이 중 공책 쥐기: 왼손(hand1)은 책 밑 왼쪽 가장자리를 받치고 오른손(hand-1)은 오른쪽 면 위에 둔다.
# 고개는 책을 본다. 매번 뼈를 쓴 자리를 되돌려 놓고 다시 얹는다.

const WRIST_TO_PALM := 0.085  # 손목에서 손바닥 가운데까지
const PALM := 0.022  # 손 뼈 축에서 손바닥 면까지
const TILT := 0.70  # 책 면이 읽는 이 쪽으로 눕는 각(40도)
const AHEAD := 0.26
const BELOW := 0.20  # 어깨 가운데에서 책 가운데까지
const MAX_LOOK := 0.61  # 35도
# 책 좌표(x 읽는 이의 오른쪽, y 쪽 위, z 면 위)의 손바닥 자리와 손가락 방향
const HOLDS: Array = [
	["1", Vector3(-0.115, -0.045, -0.006), 1.0, Vector2(0.75, 0.55)],
	["-1", Vector3(0.095, -0.060, 0.009), -1.0, Vector2(-0.55, 0.65)],
]

var _set: Dictionary = {}


func undo(skeleton: Skeleton3D) -> void:
	for bone: int in _set:
		if bone < skeleton.get_bone_count() and skeleton.get_bone_pose_rotation(bone).is_equal_approx(_set[bone][0]):
			skeleton.set_bone_pose_rotation(bone, _set[bone][1])
	_set.clear()


## weight 0..1만큼 쥔 자세로. front는 뼈대 좌표의 앞. 돌려주는 값: 책의 뼈대 좌표 자리
func apply(skeleton: Skeleton3D, weight: float, front: Vector3) -> Dictionary:
	var ids := {}
	for name: String in ["upper1", "lower1", "hand1", "upper-1", "lower-1", "hand-1", "neck", "head"]:
		ids[name] = skeleton.find_bone(name)
		if ids[name] < 0:
			return {"ok": false}
	undo(skeleton)
	var right: Vector3 = front.cross(Vector3.UP).normalized()
	var mid: Vector3 = (_at(skeleton, ids["upper1"]) + _at(skeleton, ids["upper-1"])) * 0.5
	var normal: Vector3 = (Vector3.UP * cos(TILT) - front * sin(TILT)).normalized()
	var page_up: Vector3 = (Vector3.UP * sin(TILT) + front * cos(TILT)).normalized()
	var book := Transform3D(Basis(right, page_up, normal), mid + front * AHEAD - Vector3.UP * BELOW)
	var palms := {}
	for hold: Array in HOLDS:
		var side: String = hold[0]
		var hand: int = ids["hand" + side]
		var palm: Vector3 = book * (hold[1] as Vector3)
		var face: Vector3 = normal * float(hold[2])
		var along: Vector3 = (right * (hold[3] as Vector2).x + page_up * (hold[3] as Vector2).y).normalized()
		var wrist: Vector3 = palm - along * WRIST_TO_PALM - face * PALM
		var out: Vector3 = right * (-1.0 if side == "1" else 1.0)
		_reach(skeleton, ids["upper" + side], ids["lower" + side], hand, wrist, out * 0.6 - Vector3.UP * 0.7 - front * 0.5, weight)
		# 쉬는 자세의 손: 손가락은 아래(조금 바깥), 손바닥은 몸 쪽
		var rest: Transform3D = skeleton.get_bone_global_rest(hand)
		var sign_x: float = signf(rest.origin.dot(-right))
		var d0: Vector3 = (-right * 0.18 * sign_x - Vector3.UP * 0.98).normalized()
		var n0: Vector3 = (right * 0.98 * sign_x - Vector3.UP * 0.18).normalized()
		var turn: Basis = _frame(along, face) * _frame(d0, n0).transposed()
		_turn_to(skeleton, hand, turn * rest.basis.orthonormalized(), weight)
		palms[side] = _at(skeleton, hand) + along * WRIST_TO_PALM + face * PALM
	# 고개를 책 쪽으로
	var head: int = ids["head"]
	var eye: Vector3 = _at(skeleton, head) + Vector3.UP * 0.07 + front * 0.08
	var to: Vector3 = book.origin - eye
	var down: float = clampf(atan2(-to.y, maxf(0.01, to.dot(front))) - 0.12, 0.0, MAX_LOOK)  # 눈알이 조금 더 내려다본다
	for part: Array in [["neck", 0.4], ["head", 0.6]]:
		var bone: int = ids[part[0]]
		var pose: Basis = skeleton.get_bone_global_pose(bone).basis
		_turn_to(skeleton, bone, Basis(Vector3.UP.cross(front).normalized(), down * float(part[1])) * pose, weight)
	return {"ok": true, "book": book, "palm1": palms["1"], "palm-1": palms["-1"], "down_deg": rad_to_deg(down)}


func _at(skeleton: Skeleton3D, bone: int) -> Vector3:
	return skeleton.get_bone_global_pose(bone).origin


func _frame(along: Vector3, face: Vector3) -> Basis:
	var x: Vector3 = along.normalized()
	var y: Vector3 = (face - x * face.dot(x)).normalized()
	return Basis(x, y, x.cross(y))


func _turn_to(skeleton: Skeleton3D, bone: int, basis: Basis, weight: float) -> void:
	var parent: int = skeleton.get_bone_parent(bone)
	var above: Basis = skeleton.get_bone_global_pose(parent).basis if parent >= 0 else Basis.IDENTITY
	var before: Quaternion = skeleton.get_bone_pose_rotation(bone)
	var want: Quaternion = (above.inverse() * basis).orthonormalized().get_rotation_quaternion()
	skeleton.set_bone_pose_rotation(bone, before.slerp(want, weight))
	_set[bone] = [skeleton.get_bone_pose_rotation(bone), _set[bone][1] if _set.has(bone) else before]


## 두 뼈를 풀어 손목을 target에 보낸다. pole은 팔꿈치가 향할 쪽
func _reach(skeleton: Skeleton3D, upper: int, lower: int, hand: int, target: Vector3, pole: Vector3, weight: float) -> void:
	var s: Vector3 = _at(skeleton, upper)
	var l1: float = s.distance_to(_at(skeleton, lower))
	var l2: float = _at(skeleton, lower).distance_to(_at(skeleton, hand))
	var reach: Vector3 = target - s
	if l1 < 0.001 or l2 < 0.001 or reach.length() < 0.001:
		return
	var dir: Vector3 = reach.normalized()
	var dist: float = clampf(reach.length(), absf(l1 - l2) + 0.001, l1 + l2 - 0.0005)
	var side: Vector3 = (pole - dir * pole.dot(dir)).normalized()
	var a: float = acos(clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0))
	var elbow: Vector3 = s + (dir * cos(a) + side * sin(a)) * l1
	_aim(skeleton, upper, lower, elbow - s, weight)
	_aim(skeleton, lower, hand, s + dir * dist - _at(skeleton, lower), weight)


func _aim(skeleton: Skeleton3D, bone: int, child: int, want: Vector3, weight: float) -> void:
	var now: Vector3 = _at(skeleton, child) - _at(skeleton, bone)
	if now.length() < 0.001 or want.length() < 0.001:
		return
	_turn_to(skeleton, bone, Basis(Quaternion(now.normalized(), want.normalized())) * skeleton.get_bone_global_pose(bone).basis, weight)
