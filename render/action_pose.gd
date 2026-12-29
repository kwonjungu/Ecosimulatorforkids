# file: render/action_pose.gd
extends RefCounted

const CONTACT := {"pick_low": 0.50, "pick_high": 0.50, "inspect": 0.45, "chop": 0.55, "plant": 0.60, "craft": 0.85, "drink": 0.45}

func apply(skeleton: Skeleton3D, kind: String, phase: float, target_local: Vector3) -> Dictionary:
	if skeleton == null:
		return {"ok": false, "hand": Vector3.ZERO}
	if not CONTACT.has(kind):
		return {"ok": false, "hand": Vector3.ZERO}
	if is_nan(phase) or is_nan(target_local.x) or is_nan(target_local.y) or is_nan(target_local.z):
		return {"ok": false, "hand": Vector3.ZERO}
	var upper_idx: int = skeleton.find_bone("upper1")
	var lower_idx: int = skeleton.find_bone("lower1")
	var hand_idx: int = skeleton.find_bone("hand1")
	if upper_idx == -1 or lower_idx == -1 or hand_idx == -1:
		return {"ok": false, "hand": Vector3.ZERO}
	if skeleton.get_bone_parent(lower_idx) != upper_idx:
		return {"ok": false, "hand": Vector3.ZERO}
	if skeleton.get_bone_parent(hand_idx) != lower_idx:
		return {"ok": false, "hand": Vector3.ZERO}
	var parent_idx: int = skeleton.get_bone_parent(upper_idx)
	if parent_idx == -1:
		return {"ok": false, "hand": Vector3.ZERO}
	skeleton.force_update_all_bone_transforms()
	var w: float = 0.0
	if phase > 0.0 and phase < 1.0:
		var contact: float = float(CONTACT[kind])
		var t: float = 0.0
		if phase < contact:
			t = phase / contact
		else:
			t = (1.0 - phase) / (1.0 - contact)
		w = smoothstep(0.0, 1.0, t)
	if w == 0.0:
		return {"ok": true, "hand": skeleton.get_bone_global_pose(hand_idx).origin}
	var rest_lo: Transform3D = skeleton.get_bone_global_rest(lower_idx)
	var rest_up: Transform3D = skeleton.get_bone_global_rest(upper_idx)
	var rest_hand: Transform3D = skeleton.get_bone_global_rest(hand_idx)
	var l1: float = (rest_lo.origin - rest_up.origin).length()
	var l2: float = (rest_hand.origin - rest_lo.origin).length()
	if l1 < 0.001 or l2 < 0.001:
		return {"ok": false, "hand": Vector3.ZERO}
	var g_up: Transform3D = skeleton.get_bone_global_pose(upper_idx)
	var g_lo: Transform3D = skeleton.get_bone_global_pose(lower_idx)
	var g_par: Transform3D = skeleton.get_bone_global_pose(parent_idx)
	var s: Vector3 = g_up.origin
	var e: Vector3 = g_lo.origin
	var h: Vector3 = skeleton.get_bone_global_pose(hand_idx).origin
	var reach: Vector3 = target_local - s
	var dist: float = reach.length()
	if dist < 0.001:
		return {"ok": false, "hand": Vector3.ZERO}
	var dir: Vector3 = reach / dist
	dist = clampf(dist, absf(l1 - l2) + 0.01, l1 + l2 - 0.01)
	var t_eff: Vector3 = s + dir * dist
	var foot_idx: int = skeleton.find_bone("foot1")
	var toe_idx: int = skeleton.find_bone("toe1")
	var forward: Vector3 = Vector3(0.0, 0.0, -1.0)
	if foot_idx != -1 and toe_idx != -1:
		var step: Vector3 = skeleton.get_bone_global_rest(toe_idx).origin - skeleton.get_bone_global_rest(foot_idx).origin
		step.y = 0.0
		if step.length() > 0.001:
			forward = step.normalized()
	var pole: Vector3 = (Vector3(0.25, -0.35, 0.0) - forward).normalized()
	var side: Vector3 = pole - dir * pole.dot(dir)
	if side.length() < 0.01:
		side = dir.cross(Vector3.UP)
		if side.length() < 0.01:
			side = dir.cross(Vector3.RIGHT)
	side = side.normalized()
	var a: float = acos(clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0))
	var dir_se: Vector3 = dir * cos(a) + side * sin(a)
	var e_new: Vector3 = s + dir_se * l1
	var q1: Quaternion = Quaternion(s.direction_to(e), dir_se)
	var h_mid: Vector3 = s + q1 * (h - s)
	var q2: Quaternion = Quaternion((h_mid - e_new).normalized(), (t_eff - e_new).normalized())
	var b1: Quaternion = Quaternion.IDENTITY.slerp(q1, w)
	var b2: Quaternion = Quaternion.IDENTITY.slerp(q2, w)
	var e_blend: Vector3 = s + b1 * (e - s)
	var g_up_new: Transform3D = Transform3D(Basis(b1) * g_up.basis, s)
	var g_lo_new: Transform3D = Transform3D(Basis(b2) * Basis(b1) * g_lo.basis, e_blend)
	skeleton.set_bone_pose_rotation(upper_idx, (g_par.affine_inverse() * g_up_new).basis.get_rotation_quaternion())
	skeleton.set_bone_pose_rotation(lower_idx, (g_up_new.affine_inverse() * g_lo_new).basis.get_rotation_quaternion())
	skeleton.force_update_all_bone_transforms()
	return {"ok": true, "hand": skeleton.get_bone_global_pose(hand_idx).origin}

