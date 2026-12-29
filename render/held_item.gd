# file: render/held_item.gd
extends Node3D

const HOLD_SECONDS: float = 0.3
const TRAVEL_SECONDS: float = 0.6
const PICKUP_SECONDS: float = 0.9

var _skeleton: Skeleton3D = null
var _hand_index: int = -1
var _pack_index: int = -1
var _setup_done: bool = false
var _pickup_id: String = ""
var _pickup_time: float = 0.0
var _tool_id: String = ""
var _item_nodes: Dictionary = {}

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
	var ids: Array[String] = ["fiber", "berry", "branch", "stone", "axe"]
	for item_name in ids:
		var item_node: Node3D = _build_item(item_name)
		_item_nodes[item_name] = item_node
		add_child(item_node)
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
	if _pickup_id != "":
		var phase_value: float = clampf(_pickup_time / PICKUP_SECONDS, 0.0, 1.0)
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
		transform = hand_pose
		visible = true
		_show_only("axe")
		return {"ok": true, "mode": "tool", "item_id": "axe", "phase": 0.0, "visible": true}
	visible = false
	_show_only("")
	return {"ok": true, "mode": "none", "item_id": "", "phase": 0.0, "visible": false}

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
			_build_axe(root_node)
	return root_node

func _build_fiber(root_node: Node3D) -> void:
	var fiber_mat: StandardMaterial3D = _make_material(Color(0.58, 0.66, 0.30))
	root_node.add_child(_instance("Strand0", _cuboid_mesh(Vector3(-0.035, 0.0, 0.0), Vector3(0.020, 0.26, 0.020), Vector3(0.10, 0.0, 0.42)), fiber_mat))
	root_node.add_child(_instance("Strand1", _cuboid_mesh(Vector3(-0.012, 0.015, 0.020), Vector3(0.018, 0.27, 0.018), Vector3(-0.18, 0.0, 0.14)), fiber_mat))
	root_node.add_child(_instance("Strand2", _cuboid_mesh(Vector3(0.014, 0.010, -0.018), Vector3(0.018, 0.25, 0.018), Vector3(0.28, 0.0, -0.16)), fiber_mat))
	root_node.add_child(_instance("Strand3", _cuboid_mesh(Vector3(0.038, -0.005, 0.004), Vector3(0.020, 0.24, 0.020), Vector3(-0.08, 0.0, -0.44)), fiber_mat))

func _build_berry(root_node: Node3D) -> void:
	var berry_mat: StandardMaterial3D = _make_material(Color(0.62, 0.16, 0.34))
	root_node.add_child(_instance("Berry0", _sphere_mesh(Vector3(0.0, 0.050, 0.0), Vector3(0.048, 0.048, 0.048), Vector3.ZERO, 4, 8, 0.0), berry_mat))
	root_node.add_child(_instance("Berry1", _sphere_mesh(Vector3(-0.050, 0.010, 0.015), Vector3(0.042, 0.042, 0.042), Vector3.ZERO, 4, 8, 0.0), berry_mat))
	root_node.add_child(_instance("Berry2", _sphere_mesh(Vector3(0.052, 0.005, -0.010), Vector3(0.044, 0.044, 0.044), Vector3.ZERO, 4, 8, 0.0), berry_mat))
	root_node.add_child(_instance("Berry3", _sphere_mesh(Vector3(-0.018, -0.045, 0.030), Vector3(0.040, 0.040, 0.040), Vector3.ZERO, 4, 8, 0.0), berry_mat))
	root_node.add_child(_instance("Berry4", _sphere_mesh(Vector3(0.025, -0.040, -0.032), Vector3(0.041, 0.041, 0.041), Vector3.ZERO, 4, 8, 0.0), berry_mat))

func _build_branch(root_node: Node3D) -> void:
	var branch_mat: StandardMaterial3D = _make_material(Color(0.42, 0.28, 0.16))
	root_node.add_child(_instance("Stem", _cuboid_mesh(Vector3(0.0, 0.0, 0.0), Vector3(0.032, 0.30, 0.032), Vector3(0.0, 0.0, 0.48)), branch_mat))
	root_node.add_child(_instance("BranchA", _cuboid_mesh(Vector3(0.065, 0.075, 0.012), Vector3(0.022, 0.19, 0.022), Vector3(0.15, 0.0, -0.85)), branch_mat))
	root_node.add_child(_instance("BranchB", _cuboid_mesh(Vector3(-0.060, 0.085, -0.010), Vector3(0.018, 0.15, 0.018), Vector3(-0.55, 0.0, 0.95)), branch_mat))

func _build_stone(root_node: Node3D) -> void:
	var stone_mat: StandardMaterial3D = _make_material(Color(0.52, 0.52, 0.50))
	root_node.add_child(_instance("Rock", _sphere_mesh(Vector3.ZERO, Vector3(0.078, 0.056, 0.066), Vector3(0.35, 0.50, 0.20), 4, 7, 0.16), stone_mat))

func _build_axe(root_node: Node3D) -> void:
	var wood_mat: StandardMaterial3D = _make_material(Color(0.45, 0.30, 0.17))
	var seam_mat: StandardMaterial3D = _make_material(Color(0.72, 0.55, 0.32))
	var steel_mat: StandardMaterial3D = _make_material(Color(0.62, 0.65, 0.68))
	root_node.add_child(_instance("Handle", _cuboid_mesh(Vector3.ZERO, Vector3(0.045, 0.34, 0.045), Vector3.ZERO), wood_mat))
	var seams_mesh: ArrayMesh = ArrayMesh.new()
	seams_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _cuboid_mesh(Vector3(0.0, -0.11, 0.0), Vector3(0.064, 0.022, 0.064), Vector3.ZERO).surface_get_arrays(0))
	seams_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _cuboid_mesh(Vector3(0.0, 0.0, 0.0), Vector3(0.064, 0.022, 0.064), Vector3.ZERO).surface_get_arrays(0))
	seams_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _cuboid_mesh(Vector3(0.0, 0.11, 0.0), Vector3(0.064, 0.022, 0.064), Vector3.ZERO).surface_get_arrays(0))
	root_node.add_child(_instance("Seams", seams_mesh, seam_mat))
	root_node.add_child(_instance("Blade", _cuboid_mesh(Vector3(0.105, 0.125, 0.0), Vector3(0.20, 0.17, 0.020), Vector3(0.0, 0.0, -0.12)), steel_mat))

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
		indices.append(base_idx)
		indices.append(base_idx + 1)
		indices.append(base_idx + 2)
		indices.append(base_idx)
		indices.append(base_idx + 2)
		indices.append(base_idx + 3)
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
				bump = 1.0 + jagged * (0.6 * sin(theta * 3.0 + phi * 4.0) + 0.4 * sin(theta * 5.0 - phi * 3.0))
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
			indices.append(c_idx)
			indices.append(b_idx)
			indices.append(b_idx)
			indices.append(c_idx)
			indices.append(d_idx)
	return _mesh_from(verts, normals, indices)
