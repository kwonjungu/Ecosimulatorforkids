extends RefCounted

# 뼈 차례의 마지막: 목, 머리, 눈알, 눈꺼풀. 몸통, 팔을 만지는 모듈 뒤에 main_motion이 부른다.
const LATE: bool = true
const LookTarget = preload("res://render/look_target.gd")

const MAX_DIFF_DEG: float = 120.0
const CLAMP_DEG: float = 50.0
const RUN_CLAMP_DEG: float = 25.0
const RUN_SPEED: float = 4.4
const UP_DEG: float = 25.0
const DOWN_DEG: float = 35.0
const EYE_DEG: float = 20.0
const MAX_RATE_DEG_PER_SEC: float = 180.0
const HEAD_TAU: float = 0.08  # 0.24초면 95%
const SHOULDER_TAU: float = 0.15  # 0.45초
const NECK_SHARE: float = 0.40
const HEAD_SHARE: float = 0.60
const SHOULDER_SHARE: float = 0.20
const GLANCE_AFTER_SEC: float = 6.0

var target: RefCounted = LookTarget.new()
var _current_deg: float = 0.0
var _pitch_deg: float = 0.0
var _shoulder_deg: float = 0.0
var _last_skeleton_id: int = 0
var _kept: Dictionary = {}  # 뼈 -> [원래 회전, 우리가 준 회전]
var _idle: float = 0.0
var _found: Skeleton3D = null
var _face: MeshInstance3D = null  # 눈꺼풀 모양(blink·half)이 있는 얼굴
var _until_blink: float = 3.5
var _blink: float = -1.0
const BLINK_SEC: float = 0.18
const EYE_PITCH_DEG: float = 20.0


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
	if not (is_instance_valid(_found) and _found.is_visible_in_tree() and visual.is_ancestor_of(_found)):
		_found = _find_visible_skeleton(visual)
	var skeleton: Skeleton3D = _found
	if skeleton == null:
		return {"ok": false}
	var neck_idx: int = skeleton.find_bone("neck")
	var head_idx: int = skeleton.find_bone("head")
	if neck_idx < 0 or head_idx < 0:
		return {"ok": false}
	var speed: float = 0.0
	if player_value is CharacterBody3D:
		speed = Vector2((player_value as CharacterBody3D).velocity.x, (player_value as CharacterBody3D).velocity.z).length()
	var want := Vector2.ZERO  # (좌우, 위아래) 도
	if not _is_blocked(host_obj):
		want = _wanted(host_obj, visual, skeleton, head_idx, host_yaw, speed, delta)
	if skeleton.get_instance_id() != _last_skeleton_id:
		_kept.clear()
		_last_skeleton_id = skeleton.get_instance_id()
	var shoulders: Array = [skeleton.find_bone("shoulder1"), skeleton.find_bone("shoulder-1")]
	for bone: int in shoulders + [neck_idx, head_idx]:
		if bone >= 0:
			_undo(skeleton, bone)
	skeleton.force_update_all_bone_transforms()
	_current_deg = _follow(_current_deg, want.x, HEAD_TAU, delta)
	_pitch_deg = _follow(_pitch_deg, want.y, HEAD_TAU, delta)
	_shoulder_deg = _follow(_shoulder_deg, want.x * SHOULDER_SHARE if absf(want.x) > 15.0 else 0.0, SHOULDER_TAU, delta)
	var neck_deg: float = _current_deg * NECK_SHARE
	var head_deg: float = _current_deg * HEAD_SHARE
	for bone: int in shoulders:  # 어깨는 고개를 늦게 따라 돈다
		if bone >= 0 and absf(_shoulder_deg) > 0.01:
			_turn(skeleton, bone, Basis(Vector3.UP, deg_to_rad(_shoulder_deg)))
	var side: Vector3 = Vector3.UP.cross(_forward(skeleton)).normalized()
	_turn(skeleton, neck_idx, Basis(Vector3.UP, deg_to_rad(neck_deg)) * Basis(side, deg_to_rad(-_pitch_deg * NECK_SHARE)))
	_turn(skeleton, head_idx, Basis(Vector3.UP, deg_to_rad(head_deg)) * Basis(side, deg_to_rad(-_pitch_deg * HEAD_SHARE)))
	# 눈 뼈가 있는 머리는 고개가 아직 못 간 만큼을 눈이 먼저 본다
	for eye: String in ["eye1", "eye-1"]:
		var eye_idx: int = skeleton.find_bone(eye)
		if eye_idx >= 0:
			_undo(skeleton, eye_idx)
			_turn(skeleton, eye_idx, Basis(Vector3.UP, deg_to_rad(clampf(want.x - _current_deg, -EYE_DEG, EYE_DEG))) * Basis(side, deg_to_rad(-clampf(want.y - _pitch_deg, -EYE_PITCH_DEG, EYE_PITCH_DEG))))
	_lids(skeleton, clampf(want.y - _pitch_deg, -EYE_PITCH_DEG, EYE_PITCH_DEG), delta)
	return {"ok": true, "yaw_deg": _current_deg, "target_deg": want.x, "neck_deg": neck_deg, "head_deg": head_deg, "pitch_deg": _pitch_deg, "reason": String(target.current.get("reason", ""))}


## 3~6초마다 깜박이고, 눈이 아래를 보면 눈꺼풀이 따라 덮는다(흰자가 뜨지 않게)
func _lids(skeleton: Skeleton3D, eye_pitch: float, delta: float) -> void:
	if not (is_instance_valid(_face) and _face.get_parent() == skeleton):
		_face = null
		for child: Node in skeleton.get_children():
			var found := child as MeshInstance3D
			if found != null and found.find_blend_shape_by_name("blink") >= 0:
				_face = found
	if _face == null:
		return
	_until_blink -= delta
	if _until_blink <= 0.0 and _blink < 0.0:
		_blink = 0.0
		_until_blink = randf_range(3.0, 6.0)
	var shut := 0.0
	if _blink >= 0.0:
		_blink += delta
		shut = clampf(1.3 * sin(PI * minf(_blink / BLINK_SEC, 1.0)), 0.0, 1.0)
		if _blink >= BLINK_SEC:
			_blink = -1.0
			shut = 0.0
	_face.set_blend_shape_value(_face.find_blend_shape_by_name("blink"), shut)
	var half: int = _face.find_blend_shape_by_name("half")
	if half >= 0:
		_face.set_blend_shape_value(half, 0.55 * clampf(-eye_pitch / EYE_PITCH_DEG, 0.0, 1.0) * (1.0 - shut))


## 후보를 모아 하나를 고르고 (좌우, 위아래) 각으로 바꾼다
func _wanted(host_obj: Object, visual: Node3D, skeleton: Skeleton3D, head_idx: int, host_yaw: float, speed: float, delta: float) -> Vector2:
	var candidates: Array = []
	for key: String in ["gaze_pick", "gaze_notice"]:
		var found: Variant = (host_obj.get_meta(key) if host_obj.has_meta(key) else null)
		if found is Dictionary and not (found as Dictionary).is_empty():
			candidates.append(found)
	var diff: float = wrapf(host_yaw - visual.rotation.y, -PI, PI)
	if absf(rad_to_deg(diff)) > 8.0 and absf(rad_to_deg(diff)) <= MAX_DIFF_DEG:
		candidates.append({"id": "heading", "yaw": host_yaw, "reason": "heading", "score": 30.0})
	_idle = _idle + delta if speed < 0.05 and candidates.is_empty() else 0.0
	if _idle > GLANCE_AFTER_SEC:  # 두리번거림: 3초마다 좌우를 바꿔 본다
		var step: int = int((_idle - GLANCE_AFTER_SEC) / 3.0)
		candidates.append({"id": "glance%d" % step, "yaw": visual.rotation.y + deg_to_rad([22.0, 0.0, -18.0, 0.0][step % 4]), "reason": "glance", "score": 10.0})
	candidates.append({"id": "front", "yaw": visual.rotation.y, "reason": "heading", "score": 5.0})
	var chosen: Dictionary = target.choose(candidates, delta)
	var yaw: float = float(chosen.get("yaw", visual.rotation.y))
	var pitch: float = 0.0
	var pos: Variant = chosen.get("pos", null)
	if pos is Vector3 and skeleton.is_inside_tree():
		var head: Vector3 = skeleton.global_transform * skeleton.get_bone_global_pose(head_idx).origin
		var to: Vector3 = (pos as Vector3) - head
		yaw = atan2(-to.x, -to.z)
		pitch = rad_to_deg(atan2(to.y, Vector2(to.x, to.z).length()))
	var yaw_deg: float = rad_to_deg(wrapf(yaw - visual.rotation.y, -PI, PI))
	if absf(yaw_deg) > MAX_DIFF_DEG:  # 등 뒤의 것을 보느라 목이 뒤집히지 않는다
		return Vector2.ZERO
	var limit: float = RUN_CLAMP_DEG if speed >= RUN_SPEED else CLAMP_DEG
	return Vector2(clampf(yaw_deg, -limit, limit), clampf(pitch, -DOWN_DEG, UP_DEG) * (0.5 if speed >= RUN_SPEED else 1.0))


func _follow(from: float, to: float, tau: float, delta: float) -> float:
	return move_toward(from, lerpf(from, to, 1.0 - exp(-delta / tau)), MAX_RATE_DEG_PER_SEC * delta)


func _forward(skeleton: Skeleton3D) -> Vector3:
	var foot: int = skeleton.find_bone("foot1")
	var toe: int = skeleton.find_bone("toe1")
	if foot >= 0 and toe >= 0:
		var step: Vector3 = skeleton.get_bone_global_rest(toe).origin - skeleton.get_bone_global_rest(foot).origin
		step.y = 0.0
		if step.length() > 0.001:
			return step.normalized()
	return Vector3.BACK


func _is_blocked(host_obj: Object) -> bool:
	if host_obj.has_meta("notebook_panel"):  # 공책을 읽을 때의 고개는 motion_book이 숙인다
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


## 지난 프레임에 우리가 준 회전이 그대로면 원래 자세로 되돌린다. 동작에 목만 있고 머리는 없어 뼈마다 따로 본다
func _undo(skeleton: Skeleton3D, bone_idx: int) -> void:
	var now: Quaternion = skeleton.get_bone_pose_rotation(bone_idx)
	if _kept.has(bone_idx) and now.is_equal_approx(_kept[bone_idx][1]):
		now = _kept[bone_idx][0]
		skeleton.set_bone_pose_rotation(bone_idx, now)
	_kept[bone_idx] = [now, now]


## 뼈대 좌표의 회전을 지금 자세 위에 얹는다
func _turn(skeleton: Skeleton3D, bone_idx: int, turn: Basis) -> void:
	var pose: Transform3D = skeleton.get_bone_global_pose(bone_idx)
	var parent: int = skeleton.get_bone_parent(bone_idx)
	var above: Basis = skeleton.get_bone_global_pose(parent).basis if parent >= 0 else Basis.IDENTITY
	skeleton.set_bone_pose_rotation(bone_idx, (above.inverse() * turn * pose.basis).get_rotation_quaternion())
	_kept[bone_idx][1] = skeleton.get_bone_pose_rotation(bone_idx)
	skeleton.force_update_all_bone_transforms()
