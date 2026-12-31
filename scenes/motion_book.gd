# file: scenes/motion_book.gd
extends RefCounted

const TRANSITION_SECONDS: float = 0.3
const HEAD_TILT_DEGREES: float = 20.0
const REQUIRED_BONES: Array[String] = ["pelvis", "head", "upper1", "lower1", "hand1", "upper-1", "lower-1", "hand-1"]
const BENT_BONES: Array[String] = ["upper1", "lower1", "upper-1", "lower-1", "head"]

var _blend: float = 0.0
var _skeleton: Skeleton3D = null
var _base_local: Dictionary = {}
var _target_local: Dictionary = {}
var _on: Skeleton3D = null
var _grip: RefCounted = preload("res://scenes/book_grip.gd").new()


## (뼈대, 펼침, 시간) 또는 놀이에서 (main, 시간)
func tick(subject: Object, panel_visible: Variant = null, delta: float = -1.0) -> Dictionary:
	if subject == null:
		return {"ok": false}
	if not (subject is Skeleton3D):
		var panel: Variant = subject.get_meta("notebook_panel") if subject.has_meta("notebook_panel") else null
		var seen: Skeleton3D = _seen(subject)
		if seen == null or not (panel_visible is float):
			return {"ok": false}
		return _hold(seen, panel is Control and is_instance_valid(panel) and (panel as Control).visible, panel_visible)
	var skeleton: Skeleton3D = subject
	if not (panel_visible is bool) or delta < 0.0 or not is_finite(delta):
		return {"ok": false}
	for bone_name: String in REQUIRED_BONES:
		if skeleton.find_bone(bone_name) == -1:
			return {"ok": false}
	for suffix: String in ["1", "-1"]:
		var upper_idx: int = skeleton.find_bone("upper" + suffix)
		var lower_idx: int = skeleton.find_bone("lower" + suffix)
		var hand_idx: int = skeleton.find_bone("hand" + suffix)
		if skeleton.get_bone_parent(lower_idx) != upper_idx or skeleton.get_bone_parent(hand_idx) != lower_idx:
			return {"ok": false}
	var book: Node3D = _ensure_book(skeleton)
	var goal: float = 1.0 if panel_visible else 0.0
	if _blend <= 0.0 and goal <= 0.0:
		_blend = 0.0
		_skeleton = skeleton
		_base_local.clear()
		_target_local.clear()
		book.visible = false
		return _result(skeleton, book)
	if _base_local.is_empty() or _skeleton == null or not is_instance_valid(_skeleton) or _skeleton != skeleton:
		_capture(skeleton)
	_blend = clampf(float(move_toward(_blend, goal, delta / TRANSITION_SECONDS)), 0.0, 1.0)
	var w: float = smoothstep(0.0, 1.0, _blend)
	for bone_name: String in BENT_BONES:
		var bone_idx: int = skeleton.find_bone(bone_name)
		var base_q: Quaternion = _base_local[bone_name]
		var target_q: Quaternion = _target_local[bone_name]
		skeleton.set_bone_pose_rotation(bone_idx, base_q.slerp(target_q, w))
	skeleton.force_update_all_bone_transforms()
	var hand_idx_r: int = skeleton.find_bone("hand1")
	book.transform = skeleton.get_bone_global_pose(hand_idx_r)
	book.visible = _blend > 0.0
	if _blend <= 0.0:
		_base_local.clear()
		_target_local.clear()
	return _result(skeleton, book)


## 놀이 중: 두 손으로 쥐고 책을 본다
func _hold(skeleton: Skeleton3D, open: bool, delta: float) -> Dictionary:
	if delta < 0.0 or not is_finite(delta):
		return {"ok": false}
	_blend = move_toward(_blend, 1.0 if open else 0.0, delta / TRANSITION_SECONDS)
	var book: Node3D = skeleton.get_node_or_null("Book") as Node3D
	if _blend <= 0.0:
		_grip.undo(skeleton)
		if book != null:
			book.visible = false
		return {"ok": true, "blend": 0.0}
	var held: Dictionary = _grip.apply(skeleton, smoothstep(0.0, 1.0, _blend), _front(skeleton))
	if not held["ok"]:
		return held
	book = _ensure_book(skeleton)
	book.transform = held["book"]
	book.visible = true
	held["blend"] = _blend
	return held


func _capture(skeleton: Skeleton3D) -> void:
	_skeleton = skeleton
	skeleton.force_update_all_bone_transforms()
	_base_local.clear()
	_target_local.clear()
	for bone_name: String in BENT_BONES:
		var bone_idx: int = skeleton.find_bone(bone_name)
		_base_local[bone_name] = skeleton.get_bone_pose_rotation(bone_idx)
		_target_local[bone_name] = _base_local[bone_name]
	var pelvis_pos: Vector3 = skeleton.get_bone_global_pose(skeleton.find_bone("pelvis")).origin
	var upper_r: Vector3 = skeleton.get_bone_global_pose(skeleton.find_bone("upper1")).origin
	var upper_l: Vector3 = skeleton.get_bone_global_pose(skeleton.find_bone("upper-1")).origin
	var chest_center: Vector3 = (upper_r + upper_l) * 0.5
	var target_center: Vector3 = Vector3(chest_center.x, maxf(chest_center.y - 0.15, pelvis_pos.y + 0.35), chest_center.z) + _front(skeleton) * 0.30
	_capture_arm(skeleton, "1", 1.0, target_center + Vector3(0.09, 0.0, 0.0))
	_capture_arm(skeleton, "-1", -1.0, target_center + Vector3(-0.09, 0.0, 0.0))
	var head_idx: int = skeleton.find_bone("head")
	var g_head: Transform3D = skeleton.get_bone_global_pose(head_idx)
	var head_parent: int = skeleton.get_bone_parent(head_idx)
	var g_head_parent: Transform3D = Transform3D.IDENTITY if head_parent == -1 else skeleton.get_bone_global_pose(head_parent)
	var desired_head: Basis = Basis(Vector3.UP.cross(_front(skeleton)).normalized(), deg_to_rad(HEAD_TILT_DEGREES)) * g_head.basis
	var g_head_new: Transform3D = Transform3D(desired_head, g_head.origin)
	_target_local["head"] = (g_head_parent.affine_inverse() * g_head_new).basis.get_rotation_quaternion()


func _capture_arm(skeleton: Skeleton3D, suffix: String, side_sign: float, hand_target: Vector3) -> void:
	var upper_idx: int = skeleton.find_bone("upper" + suffix)
	var lower_idx: int = skeleton.find_bone("lower" + suffix)
	var hand_idx: int = skeleton.find_bone("hand" + suffix)
	var rest_upper: Transform3D = skeleton.get_bone_global_rest(upper_idx)
	var rest_lower: Transform3D = skeleton.get_bone_global_rest(lower_idx)
	var rest_hand: Transform3D = skeleton.get_bone_global_rest(hand_idx)
	var l1: float = rest_lower.origin.distance_to(rest_upper.origin)
	var l2: float = rest_hand.origin.distance_to(rest_lower.origin)
	var g_up: Transform3D = skeleton.get_bone_global_pose(upper_idx)
	var g_lo: Transform3D = skeleton.get_bone_global_pose(lower_idx)
	var g_hand: Transform3D = skeleton.get_bone_global_pose(hand_idx)
	var s_pos: Vector3 = g_up.origin
	var e_pos: Vector3 = g_lo.origin
	var h_pos: Vector3 = g_hand.origin
	if l1 < 0.001 or l2 < 0.001 or s_pos.distance_to(e_pos) < 0.001:
		return
	var reach: Vector3 = hand_target - s_pos
	var dist: float = reach.length()
	if dist < 0.001:
		return
	var lo_dist: float = absf(l1 - l2) + 0.01
	var hi_dist: float = l1 + l2 - 0.01
	if hi_dist <= lo_dist:
		return
	var dir: Vector3 = reach / dist
	var dist_c: float = clampf(dist, lo_dist, hi_dist)
	var t_eff: Vector3 = s_pos + dir * dist_c
	var pole: Vector3 = (Vector3(0.35 * side_sign, -0.45, 0.0) - _front(skeleton)).normalized()
	var side_v: Vector3 = pole - dir * pole.dot(dir)
	if side_v.length() < 0.01:
		side_v = dir.cross(Vector3.UP)
	if side_v.length() < 0.01:
		side_v = dir.cross(Vector3.RIGHT)
	side_v = side_v.normalized()
	var angle_a: float = acos(clampf((l1 * l1 + dist_c * dist_c - l2 * l2) / (2.0 * l1 * dist_c), -1.0, 1.0))
	var dir_se: Vector3 = dir * cos(angle_a) + side_v * sin(angle_a)
	var e_new: Vector3 = s_pos + dir_se * l1
	var q1: Quaternion = Quaternion(s_pos.direction_to(e_pos), dir_se)
	var h_mid: Vector3 = s_pos + q1 * (h_pos - s_pos)
	var from_v: Vector3 = h_mid - e_new
	var to_v: Vector3 = t_eff - e_new
	if from_v.length() < 0.001 or to_v.length() < 0.001:
		return
	var q2: Quaternion = Quaternion(from_v.normalized(), to_v.normalized())
	var g_up_new: Transform3D = Transform3D(Basis(q1) * g_up.basis, s_pos)
	var g_lo_new: Transform3D = Transform3D(Basis(q2) * Basis(q1) * g_lo.basis, e_new)
	var upper_parent: int = skeleton.get_bone_parent(upper_idx)
	var g_par: Transform3D = Transform3D.IDENTITY if upper_parent == -1 else skeleton.get_bone_global_pose(upper_parent)
	_target_local["upper" + suffix] = (g_par.affine_inverse() * g_up_new).basis.get_rotation_quaternion()
	_target_local["lower" + suffix] = (g_up_new.affine_inverse() * g_lo_new).basis.get_rotation_quaternion()


func _ensure_book(skeleton: Skeleton3D) -> Node3D:
	var existing: Node3D = skeleton.get_node_or_null("Book") as Node3D
	if existing != null:
		return existing
	var book: Node3D = Node3D.new()
	book.name = "Book"
	book.visible = false
	var cover_mat: StandardMaterial3D = _make_material(Color(0.40, 0.25, 0.14))
	var page_mat: StandardMaterial3D = _make_material(Color(0.92, 0.88, 0.75))
	_add_panel(book, "CoverLeft", Vector3(-0.092, 0.0, -0.008), Vector3(0.200, 0.252, 0.008), Vector3(0.0, 0.20, 0.0), cover_mat)
	_add_panel(book, "CoverRight", Vector3(0.092, 0.0, -0.008), Vector3(0.200, 0.252, 0.008), Vector3(0.0, -0.20, 0.0), cover_mat)
	_add_panel(book, "PageLeft", Vector3(-0.086, 0.0, 0.002), Vector3(0.172, 0.236, 0.005), Vector3(0.0, 0.20, 0.0), page_mat)
	_add_panel(book, "PageRight", Vector3(0.086, 0.0, 0.002), Vector3(0.172, 0.236, 0.005), Vector3(0.0, -0.20, 0.0), page_mat)
	skeleton.add_child(book)
	return book


func _add_panel(book: Node3D, panel_name: String, panel_pos: Vector3, panel_size: Vector3, panel_rot: Vector3, mat: Material) -> void:
	var inst: MeshInstance3D = MeshInstance3D.new()
	inst.name = panel_name
	inst.mesh = _box_mesh(panel_size)
	inst.material_override = mat
	inst.position = panel_pos
	inst.rotation = panel_rot
	book.add_child(inst)


func _make_material(tint: Color) -> StandardMaterial3D:
	var mat_out: StandardMaterial3D = StandardMaterial3D.new()
	mat_out.albedo_color = tint
	mat_out.roughness = 0.85
	mat_out.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat_out


func _box_mesh(size: Vector3) -> ArrayMesh:
	var hx: float = size.x * 0.5
	var hy: float = size.y * 0.5
	var hz: float = size.z * 0.5
	var corners: Array[Vector3] = [
		Vector3(-hx, -hy, -hz), Vector3(hx, -hy, -hz), Vector3(hx, hy, -hz), Vector3(-hx, hy, -hz),
		Vector3(-hx, -hy, hz), Vector3(hx, -hy, hz), Vector3(hx, hy, hz), Vector3(-hx, hy, hz)
	]
	var faces: Array = [
		[3, 7, 6, 2, Vector3(0.0, 1.0, 0.0)],
		[0, 1, 5, 4, Vector3(0.0, -1.0, 0.0)],
		[1, 2, 6, 5, Vector3(1.0, 0.0, 0.0)],
		[0, 4, 7, 3, Vector3(-1.0, 0.0, 0.0)],
		[4, 5, 6, 7, Vector3(0.0, 0.0, 1.0)],
		[1, 0, 3, 2, Vector3(0.0, 0.0, -1.0)]
	]
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	for face_value: Variant in faces:
		var face: Array = face_value
		var face_normal: Vector3 = face[4]
		var base_idx: int = verts.size()
		for corner_idx: int in [int(face[0]), int(face[1]), int(face[2]), int(face[3])]:
			verts.append(corners[corner_idx])
			normals.append(face_normal)
		indices.append(base_idx)
		indices.append(base_idx + 1)
		indices.append(base_idx + 2)
		indices.append(base_idx)
		indices.append(base_idx + 2)
		indices.append(base_idx + 3)
	return _mesh_from(verts, normals, indices)


func _mesh_from(vtx: PackedVector3Array, nrm: PackedVector3Array, idx: PackedInt32Array) -> ArrayMesh:
	var arrs: Array = []
	arrs.resize(Mesh.ARRAY_MAX)
	arrs[Mesh.ARRAY_VERTEX] = vtx
	arrs[Mesh.ARRAY_NORMAL] = nrm
	arrs[Mesh.ARRAY_INDEX] = idx
	var mesh_out: ArrayMesh = ArrayMesh.new()
	mesh_out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrs)
	return mesh_out


func _result(skeleton: Skeleton3D, book: Node3D) -> Dictionary:
	skeleton.force_update_all_bone_transforms()
	var hand_r: Vector3 = skeleton.get_bone_global_pose(skeleton.find_bone("hand1")).origin
	var hand_l: Vector3 = skeleton.get_bone_global_pose(skeleton.find_bone("hand-1")).origin
	return {"ok": true, "blend": _blend, "book_visible": book.visible, "hand1": hand_r, "hand-1": hand_l}


## 뼈대의 앞(발끝 방향). 발끝 뼈가 없으면 -Z
func _front(skeleton: Skeleton3D) -> Vector3:
	var foot: int = skeleton.find_bone("foot1")
	var toe: int = skeleton.find_bone("toe1")
	if foot >= 0 and toe >= 0:
		var step: Vector3 = skeleton.get_bone_global_rest(toe).origin - skeleton.get_bone_global_rest(foot).origin
		step.y = 0.0
		if step.length() > 0.001:
			return step.normalized()
	return Vector3.FORWARD


## 놀이에서 (main, 시간): 보이는 주인공 뼈대
func _seen(host: Object) -> Skeleton3D:
	var body: Variant = host.get("_player")
	if not (body is Node):
		return null
	if not (is_instance_valid(_on) and _on.is_visible_in_tree()):
		_on = null
		for node: Node in (body as Node).find_children("*", "Skeleton3D", true, false):
			if (node as Skeleton3D).is_visible_in_tree() and (node as Skeleton3D).find_bone("chest") >= 0:
				_on = node
				break
	return _on
