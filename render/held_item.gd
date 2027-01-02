# file: render/held_item.gd
extends Node3D

const HOLD_SECONDS: float = 0.3
const TRAVEL_SECONDS: float = 0.6
const PICKUP_SECONDS: float = 0.9
const RUN_SPEED: float = 3.6  # 이보다 빠르면 손을 반쯤 쥔다
const RUN_GRIP: float = 0.45
const ROD_LENGTH: float = 1.75
const BERRY_GRIP: float = 0.85  # 열매는 거의 움켜쥔다
const CUP_GRIP: float = 0.3  # 물을 뜰 때 손가락을 이만큼 굽힌다
# 손목에서 본 주먹 가운데(쉬는 자세, 뼈대 좌표. x 는 그 손 바깥쪽). action_pose 도 이 값을 쓴다
const GRIP := Vector3(-0.0165, -0.079, 0.056)  # 쥔 손가락 고리의 가운데(PATCH_hands_sub 가 메시에서 잰다)
const TIP := Vector3(-0.001, -0.164, 0.047)  # 손목에서 편 손의 손끝까지
const GRIP_GAP := 0.24  # 아래 손에서 위 손까지
const ROD_DIR := Vector3(0.0, 0.55, 0.835)  # 낚싯대가 뻗는 쪽(앞은 +z)
const Tools := preload("res://render/tool_meshes.gd")

var _skeleton: Skeleton3D = null
var _hand_index: int = -1
var _pack_index: int = -1
var _setup_done: bool = false
var _pickup_id: String = ""
var _pickup_time: float = 0.0
var _tool_id: String = ""
var _item_nodes: Dictionary = {}
var _hands: Array = []  # [MeshInstance3D, 오른손 모양 번호, 왼손 모양 번호]
var _grip: Vector2 = Vector2.ZERO
var _last_at: Vector3 = Vector3.INF
var _speed: float = 0.0
var _line: MeshInstance3D = null

func setup(skeleton: Skeleton3D) -> Dictionary:
	if _setup_done:
		return {"ok": false}
	if skeleton == null:
		return {"ok": false}
	var hand_idx: int = skeleton.find_bone("hand1")
	var pack_idx: int = skeleton.find_bone("pack")
	if hand_idx < 0 or pack_idx < 0:
		return {"ok": false}
	_skeleton = skeleton
	_hand_index = hand_idx
	_pack_index = pack_idx
	var ids: Array[String] = ["fiber", "berry", "branch", "stone", "axe", "rod"]
	for item_name in ids:
		var item_node: Node3D = _build_item(item_name)
		_item_nodes[item_name] = item_node
		add_child(item_node)
	for child: Node in skeleton.get_children():
		var body := child as MeshInstance3D
		if body != null and body.find_blend_shape_by_name(&"grip1") >= 0:
			_hands.append([body, body.find_blend_shape_by_name(&"grip1"), body.find_blend_shape_by_name(&"grip-1")])
	visible = false
	_setup_done = true
	return {"ok": true}

func play_pickup(item_id: String) -> Dictionary:
	if not _setup_done:
		return {"ok": false}
	if item_id != "fiber" and item_id != "berry" and item_id != "branch" and item_id != "stone":
		return {"ok": false}
	_pickup_id = item_id
	_pickup_time = 0.0
	return {"ok": true, "item_id": item_id}

func set_tool(item_id: String) -> Dictionary:
	if not _setup_done:
		return {"ok": false}
	if item_id != "axe" and item_id != "":
		return {"ok": false}
	_tool_id = item_id
	return {"ok": true, "item_id": item_id}

func tick(delta: float) -> Dictionary:
	if not _setup_done:
		return {"ok": false}
	if delta < 0.0 or not is_finite(delta):
		return {"ok": false}
	if _pickup_id != "":
		_pickup_time += delta
		if _pickup_time >= PICKUP_SECONDS:
			_pickup_id = ""
			_pickup_time = 0.0
	var hand_pose: Transform3D = _skeleton.get_bone_global_pose(_hand_index)
	var fishing: bool = _fishing()
	_shape_hands(delta, fishing)
	if fishing:
		_hold_rod()
		return {"ok": true, "mode": "tool", "item_id": "rod", "phase": 0.0, "visible": true}
	if _pickup_id != "":
		var phase_value: float = clampf(_pickup_time / PICKUP_SECONDS, 0.0, 1.0)
		# 마디는 손 자세 그대로, 물건은 안쪽 마디에서 손바닥(쥔 고리 가운데)에 둔다. 배낭으로 갈수록 가운데로 모인다
		var palm: Vector3 = hand_pose.affine_inverse() * grip_of(_skeleton, _hand_index).origin
		var away: float = 1.0 - clampf((_pickup_time - HOLD_SECONDS) / TRAVEL_SECONDS, 0.0, 1.0)
		(_item_nodes[_pickup_id] as Node3D).position = palm * away
		if _pickup_id == "branch":  # 줄기(+y)를 손가락 고리의 축(도끼 자루와 같은 z)에 눕힌다
			(_item_nodes["branch"] as Node3D).basis = hand_pose.basis.orthonormalized().inverse() * grip_of(_skeleton, _hand_index).basis * Basis(Vector3.RIGHT, PI * 0.5)
		if _pickup_time < HOLD_SECONDS:
			transform = hand_pose
		else:
			var pack_pose: Transform3D = _skeleton.get_bone_global_pose(_pack_index)
			var travel_u: float = (_pickup_time - HOLD_SECONDS) / TRAVEL_SECONDS
			var travel_s: float = 1.0 - 0.75 * travel_u
			transform = Transform3D(hand_pose.basis.orthonormalized().scaled(Vector3.ONE * travel_s), hand_pose.origin.lerp(pack_pose.origin, travel_u))
		visible = true
		_show_only(_pickup_id)
		return {"ok": true, "mode": "pickup", "item_id": _pickup_id, "phase": phase_value, "visible": true}
	if _tool_id == "axe":
		transform = hand_pose  # 마디는 손 자세 그대로, 자루를 두 손에 맞추는 것은 안쪽 마디
		(_item_nodes["axe"] as Node3D).transform = hand_pose.affine_inverse() * _axe_at()
		visible = true
		_show_only("axe")
		return {"ok": true, "mode": "tool", "item_id": "axe", "phase": 0.0, "visible": true}
	visible = false
	_show_only("")
	return {"ok": true, "mode": "none", "item_id": "", "phase": 0.0, "visible": false}

## 낚시 중인가(player_rig 와 같은 기준)
func _fishing() -> bool:
	return fishing_from(get_parent())

static func fishing_from(at: Node) -> bool:
	while at != null and not at.has_meta("action_view"):
		at = at.get_parent()
	if at == null:
		return false
	var view: Variant = at.get_meta("action_view")
	return view is Dictionary and bool(view.get("active", false)) and view.get("kind", "") == "pick_low" and bool(at.get_meta("fish_first", false))

## 지금 하는 몸짓 이름(없으면 "")
static func doing_from(at: Node) -> String:
	while at != null and not at.has_meta("action_view"):
		at = at.get_parent()
	if at == null:
		return ""
	var view: Variant = at.get_meta("action_view")
	return str(view.get("kind", "")) if view is Dictionary and bool(view.get("active", false)) else ""

## 쉬는 손(0), 뛰는 손(반), 쥔 손(1)
func _shape_hands(delta: float, fishing: bool) -> void:
	if _skeleton.is_inside_tree() and delta > 0.0:
		var here: Vector3 = _skeleton.global_position
		if _last_at.is_finite():
			var v: float = Vector2(here.x - _last_at.x, here.z - _last_at.z).length() / delta
			_speed = lerpf(_speed, v if v < 20.0 else 0.0, 1.0 - exp(-delta / 0.15))
		_last_at = here
	var base: float = RUN_GRIP if _speed > RUN_SPEED else 0.0
	var want := Vector2(base, base)
	if _tool_id == "axe":
		want = Vector2.ONE
	elif fishing:
		want.x = 1.0
	elif _pickup_id != "":
		want.x = 1.0 if _pickup_id == "branch" else (BERRY_GRIP if _pickup_id == "berry" else 0.55)  # 나뭇가지는 감아쥔다
	elif doing_from(get_parent()) == "drink":
		want = Vector2(CUP_GRIP, CUP_GRIP)  # 오목하게 모은 두 손
	var next: Vector2 = _grip.move_toward(want, delta / 0.15) if delta > 0.0 else _grip
	if next == _grip:
		return  # 손 모양이 그대로면 다시 쓰지 않는다
	_grip = next
	for row: Array in _hands:
		if is_instance_valid(row[0]):
			row[0].set_blend_shape_value(row[1], _grip.x)
			if row[2] >= 0:
				row[0].set_blend_shape_value(row[2], _grip.y)

static func grip_of(skeleton: Skeleton3D, hand: int) -> Transform3D:
	var rest: Transform3D = skeleton.get_bone_global_rest(hand)
	var delta: Transform3D = skeleton.get_bone_global_pose(hand) * rest.affine_inverse()
	return Transform3D(delta.basis.orthonormalized(), delta * (rest.origin + Vector3(GRIP.x * signf(rest.origin.x), GRIP.y, GRIP.z)))

## 자루 끝(+y)과 날(+z) 방향을 두 손에서 정한다. 위 손은 늘 감개 자리에 두고, 두 손이 가까우면 자루를 아래 손 쪽으로 겨눈다
func _axe_at() -> Transform3D:
	var upper: Transform3D = grip_of(_skeleton, _hand_index)
	var dir: Vector3 = upper.basis.z
	var other: int = _skeleton.find_bone("hand-1")
	if other >= 0:
		var lower: Vector3 = grip_of(_skeleton, other).origin
		var span: Vector3 = upper.origin - lower
		var near: float = clampf((0.42 - span.length()) / 0.12, 0.0, 1.0)
		if near > 0.0 and span.length() > 0.05:
			dir = dir.slerp(span.normalized(), near)
	var edge: Vector3 = Vector3(0.0, -1.0, 1.0)
	edge = (edge - dir * edge.dot(dir)).normalized()
	return Transform3D(Basis(dir.cross(edge), dir, edge), upper.origin - dir * GRIP_GAP)

func _hold_rod() -> void:
	var grip: Vector3 = grip_of(_skeleton, _hand_index).origin
	var dir: Vector3 = ROD_DIR.normalized()
	var up: Vector3 = (Vector3.UP - dir * dir.y).normalized()
	transform = Transform3D(Basis(dir.cross(up), dir, up), grip)
	visible = true
	_show_only("rod")
	# 줄은 대 끝에서 곧게 아래로
	var drop: float = clampf(grip.y + dir.y * ROD_LENGTH, 0.3, 2.4)
	_line.transform = Transform3D(Basis(transform.basis.inverse()), Vector3(0.0, ROD_LENGTH, 0.0)) * Transform3D(Basis().scaled(Vector3(1.0, drop, 1.0)), Vector3(0.0, -drop * 0.5, 0.0))

func _show_only(item_name: String) -> void:
	for key in _item_nodes.keys():
		var node_id: String = str(key)
		var shown_node: Node3D = _item_nodes[key] as Node3D
		shown_node.visible = node_id == item_name

func _build_item(item_name: String) -> Node3D:
	var root_node: Node3D = Node3D.new()
	root_node.name = item_name
	root_node.visible = false
	match item_name:
		"fiber":
			_build_fiber(root_node)
		"berry":
			_build_berry(root_node)
		"branch":
			_build_branch(root_node)
		"stone":
			_build_stone(root_node)
		"axe":
			_build_tool(root_node, {"Handle": ["axe_wood"], "Seams": ["axe_wrap0", "axe_wrap1", "axe_wrap2"], "Blade": ["axe_steel", "axe_edge"]})
		"rod":
			_build_tool(root_node, {"Cork": ["rod_cork"], "Blank": ["rod_blank"], "Reel": ["rod_reel"]})
			_line = _instance("Line", _line_mesh(), _make_material(Color(0.82, 0.84, 0.86)))
			root_node.add_child(_line)
	return root_node

## 선 도형은 아무리 멀어도 화면에서 한 화소 너비로 그려진다(2mm 막대는 4m 에서 반 화소도 안 된다)
func _line_mesh() -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(0.0, -0.5, 0.0), Vector3(0.0, 0.5, 0.0)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	return mesh

func _build_fiber(root_node: Node3D) -> void:
	var fiber_mat: StandardMaterial3D = _make_material(Color(0.58, 0.66, 0.30))
	root_node.add_child(_instance("Strand0", _cuboid_mesh(Vector3(-0.035, 0.0, 0.0), Vector3(0.020, 0.26, 0.020), Vector3(0.10, 0.0, 0.42)), fiber_mat))
	root_node.add_child(_instance("Strand1", _cuboid_mesh(Vector3(-0.012, 0.015, 0.020), Vector3(0.018, 0.27, 0.018), Vector3(-0.18, 0.0, 0.14)), fiber_mat))
	root_node.add_child(_instance("Strand2", _cuboid_mesh(Vector3(0.014, 0.010, -0.018), Vector3(0.018, 0.25, 0.018), Vector3(0.28, 0.0, -0.16)), fiber_mat))
	root_node.add_child(_instance("Strand3", _cuboid_mesh(Vector3(0.038, -0.005, 0.004), Vector3(0.020, 0.24, 0.020), Vector3(-0.08, 0.0, -0.44)), fiber_mat))

func _build_berry(root_node: Node3D) -> void:
	var berry_mat: StandardMaterial3D = _make_material(Color(0.62, 0.16, 0.34))
	# 지름 2cm 안팎 열매 다섯 알이 쥔 손 안에 한 줌(3cm 알은 손 옆으로 비어졌다)
	var at: Array[Vector3] = [Vector3(0.0, 0.009, 0.0), Vector3(-0.011, 0.002, 0.004), Vector3(0.011, 0.001, -0.003), Vector3(-0.003, -0.007, 0.010), Vector3(0.006, -0.006, -0.010)]
	for i: int in at.size():
		var r: float = 0.010 - 0.0006 * float(i % 3)
		root_node.add_child(_instance("Berry%d" % i, _sphere_mesh(at[i], Vector3(r, r, r), Vector3.ZERO, 4, 8, 0.0), berry_mat))

func _build_branch(root_node: Node3D) -> void:
	var branch_mat: StandardMaterial3D = _make_material(Color(0.42, 0.28, 0.16))
	root_node.add_child(_instance("Stem", _cuboid_mesh(Vector3(0.0, 0.0, 0.0), Vector3(0.028, 0.30, 0.028), Vector3.ZERO), branch_mat))
	root_node.add_child(_instance("BranchA", _cuboid_mesh(Vector3(0.065, 0.075, 0.012), Vector3(0.022, 0.19, 0.022), Vector3(0.15, 0.0, -0.85)), branch_mat))
	root_node.add_child(_instance("BranchB", _cuboid_mesh(Vector3(-0.060, 0.085, -0.010), Vector3(0.018, 0.15, 0.018), Vector3(-0.55, 0.0, 0.95)), branch_mat))

func _build_stone(root_node: Node3D) -> void:
	var stone_mat: StandardMaterial3D = _make_material(Color(0.52, 0.52, 0.50))
	root_node.add_child(_instance("Rock", _sphere_mesh(Vector3.ZERO, Vector3(0.044, 0.032, 0.038), Vector3(0.35, 0.50, 0.20), 4, 7, 0.16), stone_mat))

## forge/player/tools.py 가 블렌더에서 만든 메시. 이름마다 마디 하나, 그 안의 부품마다 표면 하나
func _build_tool(root_node: Node3D, nodes: Dictionary) -> void:
	for node_name: String in nodes:
		var mesh := ArrayMesh.new()
		for name: String in nodes[node_name]:
			var row: Array = Tools.PARTS[name]
			var points := PackedVector3Array()
			var normals := PackedVector3Array()
			for i: int in range(0, (row[0] as Array).size(), 3):
				points.append(Vector3(row[0][i], row[0][i + 1], row[0][i + 2]))
				normals.append(Vector3(row[1][i], row[1][i + 1], row[1][i + 2]))
			var mat: StandardMaterial3D = _make_material(row[3])
			if name == "axe_steel" or name == "axe_edge" or name == "rod_reel":
				mat.metallic = 0.45
				mat.roughness = 0.4 if name == "axe_edge" else 0.62
			var arrays: Array = _mesh_from(points, normals, PackedInt32Array(row[2])).surface_get_arrays(0)
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
		root_node.add_child(_instance(node_name, mesh, null))

func _make_material(tint: Color) -> StandardMaterial3D:
	var mat_out: StandardMaterial3D = StandardMaterial3D.new()
	mat_out.albedo_color = tint
	mat_out.roughness = 0.85
	mat_out.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat_out

func _instance(inst_name: String, mesh_res: ArrayMesh, mat_res: Material) -> MeshInstance3D:
	var inst: MeshInstance3D = MeshInstance3D.new()
	inst.name = inst_name
	inst.mesh = mesh_res
	inst.material_override = mat_res
	return inst

func _mesh_from(vtx: PackedVector3Array, nrm: PackedVector3Array, idx: PackedInt32Array) -> ArrayMesh:
	var arrs: Array = []
	arrs.resize(Mesh.ARRAY_MAX)
	arrs[Mesh.ARRAY_VERTEX] = vtx
	arrs[Mesh.ARRAY_NORMAL] = nrm
	arrs[Mesh.ARRAY_INDEX] = idx
	var mesh_out: ArrayMesh = ArrayMesh.new()
	mesh_out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrs)
	return mesh_out

func _cuboid_mesh(center: Vector3, size: Vector3, euler: Vector3) -> ArrayMesh:
	var xf: Transform3D = Transform3D(Basis.from_euler(euler), center)
	var hx: float = size.x * 0.5
	var hy: float = size.y * 0.5
	var hz: float = size.z * 0.5
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var indices: PackedInt32Array = PackedInt32Array()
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
	for face in faces:
		var face_data: Array = face
		var idx0: int = face_data[0]
		var idx1: int = face_data[1]
		var idx2: int = face_data[2]
		var idx3: int = face_data[3]
		var local_n: Vector3 = face_data[4]
		var base_idx: int = verts.size()
		verts.append(xf * corners[idx0])
		verts.append(xf * corners[idx1])
		verts.append(xf * corners[idx2])
		verts.append(xf * corners[idx3])
		var world_n: Vector3 = (xf.basis * local_n).normalized()
		for _copy in 4:
			normals.append(world_n)
		indices.append(base_idx)  # 밖에서 보아 시계 방향이 앞면이다(거꾸로면 속이 빈 그릇처럼 어둡게 보였다)
		indices.append(base_idx + 2)
		indices.append(base_idx + 1)
		indices.append(base_idx)
		indices.append(base_idx + 3)
		indices.append(base_idx + 2)
	return _mesh_from(verts, normals, indices)

func _sphere_mesh(center: Vector3, radii: Vector3, euler: Vector3, lat_steps: int, lon_steps: int, jagged: float) -> ArrayMesh:
	var xf: Transform3D = Transform3D(Basis.from_euler(euler), center)
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var indices: PackedInt32Array = PackedInt32Array()
	for lat_i in range(lat_steps + 1):
		var phi: float = -PI * 0.5 + PI * float(lat_i) / float(lat_steps)
		for lon_i in range(lon_steps + 1):
			var theta: float = TAU * float(lon_i) / float(lon_steps)
			var dir_v: Vector3 = Vector3(cos(phi) * cos(theta), sin(phi), cos(phi) * sin(theta))
			var bump: float = 1.0
			if jagged > 0.0:
				var round_at: float = 0.0 if lat_i == 0 or lat_i == lat_steps else theta  # 꼭짓점은 한 곳에 모인다(틈이 벌어졌다)
				bump = 1.0 + jagged * (0.6 * sin(round_at * 3.0 + phi * 4.0) + 0.4 * sin(round_at * 5.0 - phi * 3.0))
			var local_p: Vector3 = Vector3(dir_v.x * radii.x * bump, dir_v.y * radii.y * bump, dir_v.z * radii.z * bump)
			verts.append(xf * local_p)
			normals.append((xf.basis * dir_v).normalized())
	var row_stride: int = lon_steps + 1
	for lat_j in range(lat_steps):
		for lon_j in range(lon_steps):
			var a_idx: int = lat_j * row_stride + lon_j
			var b_idx: int = a_idx + 1
			var c_idx: int = a_idx + row_stride
			var d_idx: int = c_idx + 1
			indices.append(a_idx)
			indices.append(b_idx)
			indices.append(c_idx)
			indices.append(b_idx)
			indices.append(d_idx)
			indices.append(c_idx)
	return _mesh_from(verts, normals, indices)
