# file: scenes/motion_breath.gd
extends RefCounted

var _run_sec: float = 0.0
var _settle_sec: float = 0.0
var _phase_sec: float = 0.0


func tick(skeleton: Skeleton3D, speed_mps: float, delta: float) -> Dictionary:
	if skeleton == null:
		return {"ok": false}
	if not is_finite(speed_mps) or speed_mps < 0.0:
		return {"ok": false}
	if not is_finite(delta) or delta <= 0.0:
		return {"ok": false}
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


func _apply_global(skeleton: Skeleton3D, bone_idx: int, desired: Transform3D) -> void:
	var parent_idx: int = skeleton.get_bone_parent(bone_idx)
	var parent_global: Transform3D = Transform3D.IDENTITY
	if parent_idx != -1:
		parent_global = skeleton.get_bone_global_pose(parent_idx)
	var local: Transform3D = parent_global.affine_inverse() * desired
	skeleton.set_bone_pose_position(bone_idx, local.origin)
	skeleton.set_bone_pose_rotation(bone_idx, local.basis.get_rotation_quaternion())
	skeleton.force_update_all_bone_transforms()
