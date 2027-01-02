# file: scenes/motion_breath.gd
extends RefCounted

var _run_sec: float = 0.0
var _settle_sec: float = 0.0
var _phase_sec: float = 0.0
var _set: Dictionary = {}  # 뼈 -> [내가 놓은 자세, 놓기 전 자세]. 동작이 다시 쓰지 않은 뼈가 쌓이지 않게 되돌린다
var _on: Skeleton3D = null


## 불러온 뒤: 앞 판에서 달린 숨을 이어 쉬지 않는다
func reset(_host: Variant) -> void:
	_run_sec = 0.0
	_settle_sec = 0.0
	_phase_sec = 0.0


## (뼈대, 속도, 시간) 또는 놀이에서 (main, 시간)
func tick(subject: Object, speed_mps: float, delta: float = -1.0) -> Dictionary:
	if subject == null:
		return {"ok": false}
	if not (subject is Skeleton3D):
		return _play(subject, speed_mps)
	var skeleton: Skeleton3D = subject
	if not is_finite(speed_mps) or speed_mps < 0.0:
		return {"ok": false}
	if not is_finite(delta) or delta <= 0.0:
		return {"ok": false}
	_undo(skeleton)
	var back_idx: int = skeleton.find_bone("back")
	var chest_idx: int = skeleton.find_bone("chest")
	var shoulder1_idx: int = skeleton.find_bone("shoulder1")
	var shoulder_minus1_idx: int = skeleton.find_bone("shoulder-1")
	if back_idx == -1 or chest_idx == -1 or shoulder1_idx == -1 or shoulder_minus1_idx == -1:
		return {"ok": false}
	if speed_mps >= 5.0:
		_run_sec = minf(10.0, _run_sec + delta)
		_settle_sec = 0.0
		_phase_sec = 0.0
	elif speed_mps > 0.05:
		if _settle_sec >= 6.0:  # 다 쉬고 다시 걸었으면 다음에 서도 헐떡이지 않는다
			_run_sec = 0.0
		_run_sec = maxf(0.0, _run_sec - 0.5 * delta)
		_settle_sec = 0.0
		_phase_sec = 0.0
	else:
		_settle_sec += delta
		_phase_sec += delta
	var exertion: float = clampf(_run_sec / 8.0, 0.0, 1.0)
	var amplitude_deg: float = 0.0
	var pitch_deg: float = 0.0
	var lift_m: float = 0.0
	if speed_mps <= 0.05:
		var env: float = clampf(1.0 - _settle_sec / 6.0, 0.0, 1.0)
		amplitude_deg = 4.0 * exertion * env
		var s: float = sin(TAU * 1.4 * _phase_sec)
		pitch_deg = amplitude_deg * s
		lift_m = 0.02 * exertion * env * (0.5 + 0.5 * s)
	if pitch_deg != 0.0 or lift_m != 0.0:
		skeleton.force_update_all_bone_transforms()
		var g_back: Transform3D = skeleton.get_bone_global_pose(back_idx)
		var g_chest: Transform3D = skeleton.get_bone_global_pose(chest_idx)
		var g_shoulder1: Transform3D = skeleton.get_bone_global_pose(shoulder1_idx)
		var g_shoulder_minus1: Transform3D = skeleton.get_bone_global_pose(shoulder_minus1_idx)
		var rot: Basis = Basis(Vector3.RIGHT, -deg_to_rad(pitch_deg))
		var lift: Vector3 = Vector3(0.0, lift_m, 0.0)
		_apply_global(skeleton, back_idx, Transform3D(rot * g_back.basis, g_back.origin))
		_apply_global(skeleton, chest_idx, Transform3D(rot * g_chest.basis, g_chest.origin))
		_apply_global(skeleton, shoulder1_idx, Transform3D(rot * g_shoulder1.basis, g_shoulder1.origin + lift))
		_apply_global(skeleton, shoulder_minus1_idx, Transform3D(rot * g_shoulder_minus1.basis, g_shoulder_minus1.origin + lift))
	return {
		"ok": true,
		"exertion": exertion,
		"run_seconds": _run_sec,
		"amplitude_deg": amplitude_deg,
		"pitch_deg": pitch_deg,
		"lift_m": lift_m,
	}


func _play(host: Object, delta: float) -> Dictionary:
	var body: Variant = host.get("_player")
	if not (body is CharacterBody3D) or not is_instance_valid(body) or delta <= 0.0:
		return {"ok": false}
	var view: Variant = host.get_meta("action_view", {})
	if not (is_instance_valid(_on) and _on.is_visible_in_tree()):
		_on = null
		for node: Node in (body as Node).find_children("*", "Skeleton3D", true, false):
			if (node as Skeleton3D).is_visible_in_tree() and (node as Skeleton3D).find_bone("chest") >= 0:
				_on = node
				break
	if _on == null or (view is Dictionary and bool(view.get("active", false))):
		return {"ok": false}
	return tick(_on, Vector2(body.velocity.x, body.velocity.z).length(), delta)


func _undo(skeleton: Skeleton3D) -> void:
	for bone: int in _set:
		if bone >= skeleton.get_bone_count():
			continue
		# 동작은 회전만 다시 쓰기도 한다. 통째로 견주면 내가 옮긴 위치가 남아 쌓이므로 따로 되돌린다
		var mine: Transform3D = _set[bone][0]
		var before: Transform3D = _set[bone][1]
		if skeleton.get_bone_pose_position(bone).is_equal_approx(mine.origin):
			skeleton.set_bone_pose_position(bone, before.origin)
		if skeleton.get_bone_pose_rotation(bone).is_equal_approx(mine.basis.get_rotation_quaternion()):
			skeleton.set_bone_pose_rotation(bone, before.basis.get_rotation_quaternion())
	_set.clear()


func _apply_global(skeleton: Skeleton3D, bone_idx: int, desired: Transform3D) -> void:
	var parent_idx: int = skeleton.get_bone_parent(bone_idx)
	var parent_global: Transform3D = Transform3D.IDENTITY
	if parent_idx != -1:
		parent_global = skeleton.get_bone_global_pose(parent_idx)
	var local: Transform3D = parent_global.affine_inverse() * desired
	var before: Transform3D = skeleton.get_bone_pose(bone_idx)
	skeleton.set_bone_pose_position(bone_idx, local.origin)
	skeleton.set_bone_pose_rotation(bone_idx, local.basis.get_rotation_quaternion())
	_set[bone_idx] = [skeleton.get_bone_pose(bone_idx), before]
	skeleton.force_update_all_bone_transforms()
