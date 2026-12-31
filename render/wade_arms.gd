# file: render/wade_arms.gd
# 물이 가슴께까지 차면 두 팔을 물 위로 들고 걷는다. action_pose의 팔 잇기를 그대로 쓴다
extends RefCounted

const FROM_M := 0.72  # 이 깊이부터 손이 물에 잠기기 시작한다
const FULL_M := 0.98
const ABOVE_M := 0.10

var _arm: RefCounted = preload("res://render/action_pose.gd").new()
var _lift: float = 0.0


func restore() -> void:
	if _arm.has_method("restore"):
		_arm.call("restore")


var _swing: float = 0.0


func hold(skeleton: Skeleton3D, depth: float, delta: float, speed: float = 1.0) -> void:
	# 걸을 때만 팔을 벌려 젓고, 서면 1초 안에 내린다
	var moving: bool = speed > 0.15
	_swing += delta * speed * 3.0
	_lift = move_toward(_lift, smoothstep(FROM_M, FULL_M, depth) if moving else 0.0, delta * (2.5 if moving else 1.2))
	if _lift <= 0.001:
		return
	_arm.set("_skeleton", skeleton)
	skeleton.force_update_all_bone_transforms()
	for side: String in ["1", "-1"]:
		var upper: int = skeleton.find_bone("upper" + side)
		var lower: int = skeleton.find_bone("lower" + side)
		var hand: int = skeleton.find_bone("hand" + side)
		if upper < 0 or lower < 0 or hand < 0:
			continue
		var shoulder: Vector3 = skeleton.get_bone_global_pose(upper).origin
		var now: Vector3 = skeleton.get_bone_global_pose(hand).origin
		var out: float = signf(shoulder.x)
		# 팔꿈치를 굽혀 몸 옆으로 벌리고, 손은 물낯 바로 위에서 좌우로 젓는다
		var sway: float = sin(_swing) * (1.0 if side == "1" else -1.0)
		var target := Vector3(shoulder.x + out * (0.22 + 0.05 * sway), maxf(depth + ABOVE_M * 0.4, now.y), shoulder.z + 0.06 + 0.1 * sway)
		_arm.call("_reach", skeleton, upper, lower, now, target, Vector3(out, 0.1, -0.4), _lift)
