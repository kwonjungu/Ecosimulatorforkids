# file: scenes/motion_head.gd
extends RefCounted

const MAX_DIFF_DEG: float = 120.0
const CLAMP_DEG: float = 50.0
const MAX_RATE_DEG_PER_SEC: float = 180.0
const NECK_SHARE: float = 0.40
const HEAD_SHARE: float = 0.60
const SAME_POSE_TOLERANCE_DEG: float = 1.0

var _current_deg: float = 0.0
var _has_last: bool = false
var _last_skeleton_id: int = 0
var _last_neck_deg: float = 0.0
var _last_head_deg: float = 0.0
var _last_neck_basis: Basis = Basis.IDENTITY
var _last_head_basis: Basis = Basis.IDENTITY


func tick(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Object) or not is_instance_valid(host):
		return {"ok": false}
	if delta <= 0.0 or not is_finite(delta):
		return {"ok": false}
	var host_obj: Object = host as Object
	var yaw_value: Variant = host_obj.get("_yaw")
	if not (yaw_value is float or yaw_value is int):
		return {"ok": false}
	var host_yaw: float = float(yaw_value)
	if not is_finite(host_yaw):
		return {"ok": false}
	var player_value: Variant = host_obj.get("_player")
	if not (player_value is Node) or not is_instance_valid(player_value):
		return {"ok": false}
	var visual: Node3D = (player_value as Node).get_node_or_null("PlayerVisual") as Node3D
	if visual == null:
		return {"ok": false}
	var skeleton: Skeleton3D = _find_visible_skeleton(visual)
	if skeleton == null:
		return {"ok": false}
	var neck_idx: int = skeleton.find_bone("neck")
	var head_idx: int = skeleton.find_bone("head")
	if neck_idx < 0 or head_idx < 0:
		return {"ok": false}
	var target_deg: float = 0.0
	if not _is_blocked(host_obj):
		var diff_deg: float = rad_to_deg(wrapf(host_yaw - visual.rotation.y, -PI, PI))
		if absf(diff_deg) <= MAX_DIFF_DEG:
			target_deg = clampf(diff_deg, -CLAMP_DEG, CLAMP_DEG)
	skeleton.force_update_all_bone_transforms()
	var neck_global: Transform3D = skeleton.get_bone_global_pose(neck_idx)
	var head_global: Transform3D = skeleton.get_bone_global_pose(head_idx)
	var base_neck_basis: Basis = neck_global.basis
	var leftover: bool = _has_last and skeleton.get_instance_id() == _last_skeleton_id and _basis_close(neck_global.basis, _last_neck_basis) and _basis_close(head_global.basis, _last_head_basis)
	if leftover:
		base_neck_basis = Basis(Vector3.UP, deg_to_rad(-_last_neck_deg)) * neck_global.basis
	_current_deg = move_toward(_current_deg, target_deg, MAX_RATE_DEG_PER_SEC * delta)
	var neck_deg: float = _current_deg * NECK_SHARE
	var head_deg: float = _current_deg * HEAD_SHARE
	_apply_global_yaw(skeleton, neck_idx, neck_deg, base_neck_basis, neck_global.origin)
	skeleton.force_update_all_bone_transforms()
	var head_after_neck: Transform3D = skeleton.get_bone_global_pose(head_idx)
	var base_head_basis: Basis = head_after_neck.basis
	if leftover:
		base_head_basis = Basis(Vector3.UP, deg_to_rad(-_last_head_deg)) * head_after_neck.basis
	_apply_global_yaw(skeleton, head_idx, head_deg, base_head_basis, head_after_neck.origin)
	skeleton.force_update_all_bone_transforms()
	_last_neck_basis = skeleton.get_bone_global_pose(neck_idx).basis
	_last_head_basis = skeleton.get_bone_global_pose(head_idx).basis
	_last_neck_deg = neck_deg
	_last_head_deg = head_deg
	_last_skeleton_id = skeleton.get_instance_id()
	_has_last = true
	return {"ok": true, "yaw_deg": _current_deg, "target_deg": target_deg, "neck_deg": neck_deg, "head_deg": head_deg}


func _is_blocked(host_obj: Object) -> bool:
	if host_obj.has_meta("notebook_panel"):
		var panel_value: Variant = host_obj.get_meta("notebook_panel")
		if panel_value is Control and is_instance_valid(panel_value) and (panel_value as Control).visible:
			return true
	if host_obj.has_meta("action_view"):
		var view_value: Variant = host_obj.get_meta("action_view")
		if view_value is Dictionary and bool((view_value as Dictionary).get("active", false)):
			return true
	return false


func _find_visible_skeleton(node: Node) -> Skeleton3D:
	if node is Node3D and not (node as Node3D).visible:
		return null
	if node is Skeleton3D:
		var sk: Skeleton3D = node as Skeleton3D
		if sk.find_bone("neck") >= 0 and sk.find_bone("head") >= 0:
			return sk
	for child: Node in node.get_children():
		var found: Skeleton3D = _find_visible_skeleton(child)
		if found != null:
			return found
	return null


func _basis_close(a: Basis, b: Basis) -> bool:
	return rad_to_deg(a.get_rotation_quaternion().angle_to(b.get_rotation_quaternion())) <= SAME_POSE_TOLERANCE_DEG


func _apply_global_yaw(skeleton: Skeleton3D, bone_idx: int, yaw_deg: float, base_basis: Basis, origin: Vector3) -> void:
	var desired_basis: Basis = Basis(Vector3.UP, deg_to_rad(yaw_deg)) * base_basis
	var parent_idx: int = skeleton.get_bone_parent(bone_idx)
	var parent_global: Transform3D = Transform3D.IDENTITY
	if parent_idx >= 0:
		parent_global = skeleton.get_bone_global_pose(parent_idx)
	var local_tf: Transform3D = parent_global.affine_inverse() * Transform3D(desired_basis, origin)
	skeleton.set_bone_pose_rotation(bone_idx, local_tf.basis.get_rotation_quaternion())
