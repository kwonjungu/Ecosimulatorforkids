# file: render/player_view.gd
extends RefCounted

const PART_NAMES := ["Torso", "Head", "ArmL", "ArmR", "LegL", "LegR", "Backpack"]
const DEFAULT_SIDES := 12
const _STRIDE_M := 1.4

var _root: Node3D = null
var _parts: Dictionary = {}
var _pivots: Dictionary = {}
var _phase: float = 0.0
var _breath_time: float = 0.0
var _cloth_mat: StandardMaterial3D = null
var _skin_mat: StandardMaterial3D = null
var _pack_mat: StandardMaterial3D = null


static func build_loft_arrays(rings: Array, sides: int = DEFAULT_SIDES, cap_bottom: bool = true, cap_top: bool = true) -> Array:
	if rings.size() < 2:
		return []
	var side_count: int = maxi(8, sides)
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var indices: PackedInt32Array = PackedInt32Array()
	for ring_v in rings:
		var ring: Array = ring_v
		if ring.size() < 5:
			return []
		var y: float = float(ring[0])
		var rx: float = maxf(0.001, float(ring[1]))
		var rz: float = maxf(0.001, float(ring[2]))
		var cx: float = float(ring[3])
		var cz: float = float(ring[4])
		for j in side_count:
			var a: float = TAU * float(j) / float(side_count)
			var c: float = cos(a)
			var s: float = sin(a)
			verts.append(Vector3(cx + rx * c, y, cz + rz * s))
			var n: Vector3 = Vector3(c / rx, 0.0, s / rz)
			normals.append(n.normalized())
	var bottom_index: int = -1
	var top_index: int = -1
	if cap_bottom:
		var r0: Array = rings[0]
		bottom_index = verts.size()
		verts.append(Vector3(float(r0[3]), float(r0[0]), float(r0[4])))
		normals.append(Vector3(0.0, -1.0, 0.0))
	if cap_top:
		var r1: Array = rings[rings.size() - 1]
		top_index = verts.size()
		verts.append(Vector3(float(r1[3]), float(r1[0]), float(r1[4])))
		normals.append(Vector3(0.0, 1.0, 0.0))
	for i in rings.size() - 1:
		for j in side_count:
			var jn: int = (j + 1) % side_count
			var a0: int = i * side_count + j
			var b0: int = i * side_count + jn
			var a1: int = (i + 1) * side_count + j
			var b1: int = (i + 1) * side_count + jn
			indices.append_array([a0, b0, a1, b0, b1, a1])
	if cap_bottom:
		for j in side_count:
			var jn: int = (j + 1) % side_count
			indices.append_array([bottom_index, jn, j])
	if cap_top:
		var base: int = (rings.size() - 1) * side_count
		for j in side_count:
			var jn: int = (j + 1) % side_count
			indices.append_array([top_index, base + j, base + jn])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays


static func build_loft_mesh(rings: Array, sides: int = DEFAULT_SIDES, cap_bottom: bool = true, cap_top: bool = true) -> ArrayMesh:
	var arrays: Array = build_loft_arrays(rings, sides, cap_bottom, cap_top)
	var mesh: ArrayMesh = ArrayMesh.new()
	if arrays.is_empty():
		return mesh
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


var _amp_scale: float = 1.0

func _make_material(color: Color) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.85
	return mat


func _add_part(part_name: String, holder: Node3D, rings: Array, mat: Material) -> MeshInstance3D:
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.name = part_name
	instance.mesh = build_loft_mesh(rings, DEFAULT_SIDES, true, true)
	instance.material_override = mat
	holder.add_child(instance)
	_parts[part_name] = instance
	return instance


func _add_pivot(pivot_name: String, pos: Vector3) -> Node3D:
	var pivot: Node3D = Node3D.new()
	pivot.name = pivot_name
	pivot.position = pos
	_root.add_child(pivot)
	_pivots[pivot_name] = pivot
	return pivot


func build(parent: Node3D = null) -> Node3D:
	if is_instance_valid(_root):
		dispose()
	_parts.clear()
	_pivots.clear()
	_phase = 0.0
	_breath_time = 0.0
	_cloth_mat = _make_material(Color(0.32, 0.45, 0.68))
	_skin_mat = _make_material(Color(0.85, 0.66, 0.52))
	_pack_mat = _make_material(Color(0.55, 0.38, 0.22))
	_root = Node3D.new()
	_root.name = "PlayerVisual"
	if parent != null:
		parent.add_child(_root)
	var torso_rings: Array = [
		[0.82, 0.13, 0.10, 0.0, 0.0],
		[1.02, 0.16, 0.12, 0.0, 0.0],
		[1.24, 0.15, 0.11, 0.0, 0.0],
		[1.38, 0.11, 0.09, 0.0, 0.0],
	]
	_add_part("Torso", _root, torso_rings, _cloth_mat)
	var head_pivot: Node3D = _add_pivot("HeadPivot", Vector3(0.0, 1.38, 0.0))
	var head_rings: Array = [
		[0.0, 0.09, 0.09, 0.0, 0.0],
		[0.12, 0.10, 0.10, 0.0, 0.0],
		[0.26, 0.09, 0.09, 0.0, 0.0],
		[0.34, 0.05, 0.05, 0.0, 0.0],
	]
	_add_part("Head", head_pivot, head_rings, _skin_mat)
	var arm_rings: Array = [
		[-0.62, 0.055, 0.055, 0.0, 0.0],
		[-0.30, 0.065, 0.065, 0.0, 0.0],
		[0.0, 0.07, 0.07, 0.0, 0.0],
	]
	var arm_l_pivot: Node3D = _add_pivot("ArmPivotL", Vector3(-0.24, 1.30, 0.0))
	_add_part("ArmL", arm_l_pivot, arm_rings, _cloth_mat)
	var arm_r_pivot: Node3D = _add_pivot("ArmPivotR", Vector3(0.24, 1.30, 0.0))
	_add_part("ArmR", arm_r_pivot, arm_rings, _cloth_mat)
	var leg_rings: Array = [
		[-0.85, 0.075, 0.075, 0.0, 0.0],
		[-0.45, 0.085, 0.085, 0.0, 0.0],
		[-0.10, 0.09, 0.09, 0.0, 0.0],
		[0.0, 0.075, 0.075, 0.0, 0.0],
	]
	var leg_l_pivot: Node3D = _add_pivot("LegPivotL", Vector3(-0.11, 0.86, 0.0))
	_add_part("LegL", leg_l_pivot, leg_rings, _cloth_mat)
	var leg_r_pivot: Node3D = _add_pivot("LegPivotR", Vector3(0.11, 0.86, 0.0))
	_add_part("LegR", leg_r_pivot, leg_rings, _cloth_mat)
	var pack_rings: Array = [
		[-0.28, 0.15, 0.06, 0.0, 0.0],
		[-0.12, 0.17, 0.075, 0.0, 0.0],
		[0.12, 0.17, 0.075, 0.0, 0.0],
		[0.28, 0.14, 0.055, 0.0, 0.0],
	]
	var backpack: MeshInstance3D = _add_part("Backpack", _root, pack_rings, _pack_mat)
	backpack.position = Vector3(0.0, 1.08, 0.17)
	return _root


func update_animation(speed_mps: float, delta: float, time_sec: float = -1.0, normal: Vector3 = Vector3.UP, distance: float = 0.0, inspect: bool = false) -> Dictionary:
	if is_instance_valid(_root):
		var rig_node: Variant = _root.get_node_or_null("PlayerRig")
		if rig_node != null and is_instance_valid(rig_node):
			var rig_result: Dictionary = rig_node.tick(speed_mps, delta, normal, distance, inspect)
			return rig_result
	if time_sec < 0.0:
		_breath_time += delta
	var t: float = time_sec if time_sec >= 0.0 else _breath_time
	if speed_mps > 0.05:
		_phase += speed_mps * delta / _STRIDE_M * TAU
	var amp_target: float = 1.0 if speed_mps > 0.05 else 0.0
	_amp_scale = move_toward(_amp_scale, amp_target, 8.0 * maxf(delta, 0.0))
	var run_t: float = clampf((speed_mps - 3.2) / 2.6, 0.0, 1.0)
	var leg_amp: float = lerpf(0.65, 0.95, run_t) * _amp_scale
	var arm_amp: float = lerpf(0.5, 0.75, run_t) * _amp_scale
	var leg_l: float = sin(_phase) * leg_amp
	var leg_r: float = sin(_phase + PI) * leg_amp
	var arm_l: float = sin(_phase + PI) * arm_amp
	var arm_r: float = sin(_phase) * arm_amp
	var breath: float = sin(t * 1.6)
	var torso_bob: float = breath * 0.008
	if speed_mps > 0.05:
		torso_bob = sin(_phase * 2.0) * 0.015 + breath * 0.004
	if _pivots.has("LegPivotL"):
		var pl: Node3D = _pivots["LegPivotL"]
		if is_instance_valid(pl):
			pl.rotation.x = leg_l
	if _pivots.has("LegPivotR"):
		var pr: Node3D = _pivots["LegPivotR"]
		if is_instance_valid(pr):
			pr.rotation.x = leg_r
	if _pivots.has("ArmPivotL"):
		var al: Node3D = _pivots["ArmPivotL"]
		if is_instance_valid(al):
			al.rotation.x = arm_l
	if _pivots.has("ArmPivotR"):
		var ar: Node3D = _pivots["ArmPivotR"]
		if is_instance_valid(ar):
			ar.rotation.x = arm_r
	if _pivots.has("HeadPivot"):
		var hp: Node3D = _pivots["HeadPivot"]
		if is_instance_valid(hp):
			hp.rotation.x = breath * 0.03
	if is_instance_valid(_root):
		_root.position.y = torso_bob
	return {
		"phase": _phase,
		"leg_l": leg_l,
		"leg_r": leg_r,
		"arm_l": arm_l,
		"arm_r": arm_r,
		"torso_bob": torso_bob,
		"breath": breath,
	}

func _apply_texture(mat: StandardMaterial3D, key: String, textures: Dictionary, is_normal: bool) -> void:
	if mat == null or not textures.has(key):
		return
	var tex: Variant = textures[key]
	if not (tex is Texture2D):
		return
	if is_normal:
		mat.normal_texture = tex
	else:
		mat.albedo_texture = tex


func set_textures(textures: Dictionary) -> void:
	if textures == null:
		return
	_apply_texture(_cloth_mat, "cloth_albedo", textures, false)
	_apply_texture(_cloth_mat, "cloth_normal", textures, true)
	_apply_texture(_skin_mat, "skin_albedo", textures, false)
	_apply_texture(_skin_mat, "skin_normal", textures, true)
	_apply_texture(_pack_mat, "pack_albedo", textures, false)
	_apply_texture(_pack_mat, "pack_normal", textures, true)


func get_root() -> Node3D:
	if is_instance_valid(_root):
		return _root
	return null


func get_part_names() -> Array[String]:
	var names: Array[String] = []
	for n in PART_NAMES:
		names.append(n)
	return names


func get_phase() -> float:
	return _phase


func get_part_node(part_name: String) -> Node3D:
	if _parts.has(part_name):
		var node: Node3D = _parts[part_name]
		if is_instance_valid(node):
			return node
	return null


func dispose() -> void:
	if is_instance_valid(_root):
		var parent_node: Node = _root.get_parent()
		if parent_node != null:
			parent_node.remove_child(_root)
		_root.free()
	_root = null
	_parts.clear()
	_pivots.clear()
	_cloth_mat = null
	_skin_mat = null
	_pack_mat = null

func set_model(lod0: Variant, lod1: Variant = null) -> Dictionary:
	if not is_instance_valid(_root):
		return {"ok": false}
	if _root.get_node_or_null("PlayerRig") != null:
		return {"ok": false}
	var rig: Variant = preload("res://render/player_rig.gd").new()
	var setup_result: Dictionary = rig.setup(lod0, lod1)
	if not bool(setup_result.get("ok", false)):
		if is_instance_valid(rig):
			rig.free()
		return {"ok": false}
	for child in _root.get_children():
		var child_node: Node3D = child as Node3D
		if child_node != null:
			child_node.visible = false
	_root.position.y = 0.0
	rig.name = "PlayerRig"
	_root.add_child(rig)
	return {"ok": true}
