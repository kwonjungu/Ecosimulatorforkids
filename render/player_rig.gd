# file: render/player_rig.gd
extends Node3D

const RIGGED_VIEW_SCRIPT = preload("res://render/rigged_view.gd")
const GATHER_SECONDS: float = 2.0
const LOD_DISTANCE: float = 20.0
const IDLE_MAX_SPEED: float = 0.05
const WALK_MAX_SPEED: float = 2.955 # jog 동작이 없는 옛 모델의 경계
const WALK_STRIDE: float = 1.407
const RUN_STRIDE: float = 4.503
const WALK_BACK_STRIDE: float = 1.0
# jog가 있는 모델(build_player.py의 GAITS): 동작 속도와 바꾸는 경계
const JOG_STRIDE: float = 3.2
const JOG_RUN_STRIDE: float = 5.8
const WALK_JOG_SPEED: float = 2.2
const JOG_RUN_SPEED: float = 4.4
const GAIT_MARGIN: float = 0.3
const REQUIRED_CLIPS: Array[String] = ["idle", "walk", "run", "gather"]
const FOOT_BONES: Array[String] = ["foot1", "foot-1"]

var _rigs: Array[Node3D] = []
var _skeletons: Array[Skeleton3D] = []
var _gather_remaining: float = 0.0
var _inspect_prev: bool = false
var _last_clip: String = ""
var _last_lod: int = -1


const PORTRAIT_MAP = preload("res://render/portrait_map.gd")

const PORTRAIT_SHAPE = preload("res://render/portrait_shape.gd")

const COAT_DETAIL = preload("res://render/coat_detail.gd")

const HELD_ITEM_SCRIPT = preload("res://render/held_item.gd")

var _held_items: Array[Node3D] = []

func setup(lod0: Variant, lod1: Variant = null) -> Dictionary:
	if not _rigs.is_empty() or not _make_rig(lod0):
		return {"ok": false}
	_make_rig(lod1)
	for skeleton_value: Skeleton3D in _skeletons:
		if skeleton_value == null or skeleton_value.find_bone("hand1") < 0 or skeleton_value.find_bone("pack") < 0:
			continue
		var held: Node3D = HELD_ITEM_SCRIPT.new()
		held.name = "HeldItem"
		skeleton_value.add_child(held)
		var held_result: Variant = held.call("setup", skeleton_value)
		if held_result is Dictionary and bool(held_result.get("ok", false)):
			_held_items.append(held)
		else:
			skeleton_value.remove_child(held)
			held.free()
	_apply_visibility(0)
	return {"ok": true}

func tick(speed: float, delta: float, normal: Vector3, distance: float, inspect: bool) -> Dictionary:
	if _rigs.is_empty() or speed < 0.0 or delta < 0.0 or distance < 0.0:
		return {"ok": false}
	var lod: int = 1 if distance >= LOD_DISTANCE and _rigs.size() > 1 else 0
	var clip: String = _select_clip(speed, delta, inspect)
	var selected: Node3D = _rigs[lod]
	var stride_speed: float = 0.0
	if clip == "walk":
		stride_speed = WALK_STRIDE
	elif clip == "walk_back":
		stride_speed = WALK_BACK_STRIDE
	elif clip == "jog":
		stride_speed = JOG_STRIDE
	elif clip == "run":
		stride_speed = JOG_RUN_STRIDE if _has_jog() else RUN_STRIDE
	_preserve_phase(selected, clip, lod)
	var result: Variant = selected.call("tick", clip, speed, stride_speed, 0.0, delta)
	if not (result is Dictionary) or not bool(result.get("ok", false)):
		return {"ok": false}
	var player: AnimationPlayer = _player_of(selected)
	_apply_visibility(lod)
	_align_to_ground(selected, _skeletons[lod], normal, clip)
	for held: Node3D in _held_items:
		if is_instance_valid(held):
			held.call("tick", delta)
	_last_clip = clip
	_last_lod = lod
	return {"ok": true, "clip": clip, "lod": lod, "rate": player.speed_scale}

func _select_clip(speed: float, delta: float, inspect: bool) -> String:
	var started: bool = inspect and not _inspect_prev
	_inspect_prev = inspect
	if speed > IDLE_MAX_SPEED:
		var body: CharacterBody3D = null
		var ancestor: Node = get_parent()
		while ancestor != null and body == null:
			if ancestor is CharacterBody3D:
				body = ancestor as CharacterBody3D
			else:
				ancestor = ancestor.get_parent()
		if body != null and body.velocity.y < -2.0 and not body.is_on_floor():
			_gather_remaining = 0.0
			_last_clip = "idle"
			return "idle"
		_gather_remaining = 0.0
		if _backing(body):
			_last_clip = "walk_back"
			return "walk_back"
		if _has_jog():
			var low: float = WALK_JOG_SPEED + (GAIT_MARGIN if _last_clip == "walk" else (-GAIT_MARGIN if _last_clip in ["jog", "run"] else 0.0))
			var high: float = JOG_RUN_SPEED + (GAIT_MARGIN if _last_clip in ["walk", "jog"] else (-GAIT_MARGIN if _last_clip == "run" else 0.0))
			if speed < low:
				_last_clip = "walk"
				return "walk"
			if speed < high:
				_last_clip = "jog"
				return "jog"
			_last_clip = "run"
			return "run"
		if speed >= WALK_MAX_SPEED or (_last_clip == "run" and speed >= WALK_MAX_SPEED - 1.0):
			_last_clip = "run"
			return "run"
		_last_clip = "walk"
		return "walk"
	if started:
		_gather_remaining = GATHER_SECONDS
	if _gather_remaining > 0.0:
		_gather_remaining = maxf(0.0, _gather_remaining - delta)
		_last_clip = "gather"
		return "gather"
	_last_clip = "idle"
	return "idle"

# 몸이 보는 쪽과 반대로 움직이면 뒤로 걷는 동작
func _backing(body: CharacterBody3D) -> bool:
	var visual: Node3D = get_parent() as Node3D
	if body == null or visual == null or _rigs.is_empty():
		return false
	var held: float = float(visual.get_meta("back_for", 0.0))  # scenes/main_back.gd가 적는다. 뛰며 돌아서는 동안은 뒤로 걷지 않는다
	if held <= 0.0 or held >= preload("res://scenes/main_back.gd").HOLD_S:
		return false
	for rig: Node3D in _rigs:
		if not _player_of(rig).has_animation("walk_back"):
			return false
	var move := Vector3(body.velocity.x, 0.0, body.velocity.z)
	return (-visual.global_basis.z).dot(move.normalized()) < -0.5

func _has_jog() -> bool:
	for rig: Node3D in _rigs:
		if not _player_of(rig).has_animation("jog"):
			return false
	return not _rigs.is_empty()


func _make_rig(source: Variant) -> bool:
	if source is PackedScene:
		if not source.can_instantiate():
			return false
	elif source is Node3D:
		if source.get_parent() != null or source == self or source.is_ancestor_of(self):
			return false
	else:
		return false
	var rig: Node3D = RIGGED_VIEW_SCRIPT.new()
	rig.visible = false
	add_child(rig)
	var result: Variant = rig.call("setup", source)
	if result is Dictionary and bool(result.get("ok", false)):
		var skeleton: Skeleton3D = _validate_rig(rig)
		if skeleton != null:
			_relax_idle(_player_of(rig), skeleton)
			if _rigs.is_empty():
				_finish_portrait(rig)
			_rigs.append(rig)
			_skeletons.append(skeleton)
			return true
	if source is Node3D and source.get_parent() != null:
		source.get_parent().remove_child(source)
	remove_child(rig)
	rig.free()
	return false

func _validate_rig(rig: Node3D) -> Skeleton3D:
	var player: AnimationPlayer = _player_of(rig)
	if player == null or not (rig.get("_current_clip") is String):
		return null
	for clip_name: String in REQUIRED_CLIPS:
		if not player.has_animation(clip_name):
			return null
	return _find_skeleton(rig)


func _player_of(rig: Node3D) -> AnimationPlayer:
	return rig.get("_player") as AnimationPlayer


func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		var skeleton: Skeleton3D = node
		if skeleton.find_bone(FOOT_BONES[0]) >= 0 and skeleton.find_bone(FOOT_BONES[1]) >= 0:
			return skeleton
	for child: Node in node.get_children():
		var found: Skeleton3D = _find_skeleton(child)
		if found != null:
			return found
	return null


func _preserve_phase(selected: Node3D, clip: String, lod: int) -> void:
	if _last_lod < 0 or (_last_clip == clip and _last_lod == lod):
		return
	if _last_clip != clip and (_last_clip not in ["walk", "jog", "run"] or clip not in ["walk", "jog", "run"]):
		return
	var previous: AnimationPlayer = _player_of(_rigs[_last_lod])
	if previous.current_animation != _last_clip:
		return
	var previous_length: float = previous.get_animation(_last_clip).length
	if previous_length <= 0.0:
		return
	var ratio: float = previous.current_animation_position / previous_length
	var player: AnimationPlayer = _player_of(selected)
	player.play(clip, 0.2)
	player.seek(ratio * player.get_animation(clip).length, true)
	selected.set("_current_clip", clip)


func _apply_visibility(lod: int) -> void:
	for index: int in _rigs.size():
		_rigs[index].visible = index == lod


func _align_to_ground(rig: Node3D, skeleton: Skeleton3D, normal: Vector3, clip: String) -> void:
	var up_axis: Vector3 = normal.normalized() if normal.y > 0.0 else Vector3.UP
	if is_inside_tree():
		up_axis = (global_basis.orthonormalized().inverse() * up_axis).normalized()
	rig.basis = Basis(Quaternion(Vector3.UP, up_axis))
	if skeleton.find_bone("pack") >= 0:
		rig.basis = rig.basis * Basis(Quaternion(Vector3.UP, PI))
	_apply_foot_offset(rig, skeleton, clip)

func _apply_foot_offset(rig: Node3D, skeleton: Skeleton3D, clip: String) -> void:
	var lowest_y: float = INF
	for bone_name: String in FOOT_BONES:
		var index: int = skeleton.find_bone(bone_name)
		var rest: Transform3D = skeleton.get_bone_global_rest(index)
		var pose: Transform3D = skeleton.get_bone_global_pose(index)
		var sole: Vector3 = rest.origin
		sole.y = 0.0
		var point: Vector3 = pose * (rest.affine_inverse() * sole)
		lowest_y = minf(lowest_y, point.y)
	var offset: float = -lowest_y
	if clip in ["run", "jog"] and lowest_y > 0.0:
		offset = 0.0
	rig.position = rig.basis.y * offset

func _finish_portrait(root: Node3D) -> Dictionary:
	if root == null:
		return {"ok": false}
	var any_success: bool = false
	var found: Array[Node] = root.find_children("*", "MeshInstance3D", true, false)
	for node: Node in found:
		var mesh_instance: MeshInstance3D = node as MeshInstance3D
		if mesh_instance == null:
			continue
		if mesh_instance.name != "Head" and mesh_instance.name != "Player":
			continue
		var mesh: ArrayMesh = mesh_instance.mesh as ArrayMesh
		if mesh == null or mesh.get_surface_count() != 1:
			continue
		if mesh.surface_get_primitive_type(0) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var standard: StandardMaterial3D = mesh_instance.get_active_material(0) as StandardMaterial3D
		if standard == null or standard.albedo_texture == null:
			continue
		var source_image: Image = standard.albedo_texture.get_image()
		if source_image == null or source_image.is_empty():
			continue
		var source_arrays: Array = mesh.surface_get_arrays(0)
		if mesh_instance.name == "Player":
			var refined: Variant = COAT_DETAIL.refine(source_image, source_arrays)
			if refined is Dictionary and bool((refined as Dictionary).get("ok", false)):
				var refined_image: Image = (refined as Dictionary).get("image") as Image
				if refined_image != null and not refined_image.is_empty():
					var copied_player: StandardMaterial3D = standard.duplicate() as StandardMaterial3D
					if copied_player != null:
						copied_player.albedo_texture = ImageTexture.create_from_image(refined_image)
						mesh_instance.material_override = copied_player
						any_success = true
			continue
		var painted: Variant = PORTRAIT_MAP.paint(source_image)
		if not (painted is Dictionary) or not bool((painted as Dictionary).get("ok", false)):
			continue
		var painted_image: Image = (painted as Dictionary).get("image") as Image
		if painted_image == null or painted_image.is_empty():
			continue
		var shaped: Variant = PORTRAIT_SHAPE.new().shape(source_arrays)
		if not (shaped is Dictionary) or not bool((shaped as Dictionary).get("ok", false)):
			continue
		var shaped_arrays: Array = (shaped as Dictionary).get("arrays") as Array
		if shaped_arrays == null or shaped_arrays.size() <= Mesh.ARRAY_VERTEX:
			continue
		if not (shaped_arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array):
			continue
		var n: int = (shaped_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		if n <= 0:
			continue
		var new_arrays: Array = []
		new_arrays.resize(Mesh.ARRAY_MAX)
		new_arrays[Mesh.ARRAY_VERTEX] = shaped_arrays[Mesh.ARRAY_VERTEX]
		if Mesh.ARRAY_NORMAL < shaped_arrays.size() and shaped_arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array and (shaped_arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == n:
			new_arrays[Mesh.ARRAY_NORMAL] = shaped_arrays[Mesh.ARRAY_NORMAL]
		if Mesh.ARRAY_TANGENT < shaped_arrays.size() and shaped_arrays[Mesh.ARRAY_TANGENT] is PackedVector4Array and (shaped_arrays[Mesh.ARRAY_TANGENT] as PackedVector4Array).size() == 4 * n:
			new_arrays[Mesh.ARRAY_TANGENT] = shaped_arrays[Mesh.ARRAY_TANGENT]
		if Mesh.ARRAY_TEX_UV < shaped_arrays.size() and shaped_arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array and (shaped_arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == n:
			new_arrays[Mesh.ARRAY_TEX_UV] = shaped_arrays[Mesh.ARRAY_TEX_UV]
		if Mesh.ARRAY_TEX_UV2 < shaped_arrays.size() and shaped_arrays[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and (shaped_arrays[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == n:
			new_arrays[Mesh.ARRAY_TEX_UV2] = shaped_arrays[Mesh.ARRAY_TEX_UV2]
		if Mesh.ARRAY_COLOR < shaped_arrays.size() and shaped_arrays[Mesh.ARRAY_COLOR] is PackedColorArray and (shaped_arrays[Mesh.ARRAY_COLOR] as PackedColorArray).size() == n:
			new_arrays[Mesh.ARRAY_COLOR] = shaped_arrays[Mesh.ARRAY_COLOR]
		if Mesh.ARRAY_INDEX < shaped_arrays.size() and shaped_arrays[Mesh.ARRAY_INDEX] is PackedInt32Array:
			var shaped_index: PackedInt32Array = shaped_arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
			var index_valid: bool = shaped_index.size() % 3 == 0
			for idx: int in shaped_index:
				if idx < 0 or idx >= n:
					index_valid = false
					break
			if index_valid:
				new_arrays[Mesh.ARRAY_INDEX] = shaped_index
		var src_uniform: bool = false
		var src_bones: PackedInt32Array = PackedInt32Array()
		var src_weights: PackedFloat32Array = PackedFloat32Array()
		if source_arrays.size() > Mesh.ARRAY_WEIGHTS and source_arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array and source_arrays[Mesh.ARRAY_BONES] is PackedInt32Array and source_arrays[Mesh.ARRAY_WEIGHTS] is PackedFloat32Array:
			var src_count: int = (source_arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			if src_count > 0 and (source_arrays[Mesh.ARRAY_BONES] as PackedInt32Array).size() == 4 * src_count and (source_arrays[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array).size() == 4 * src_count:
				src_bones = source_arrays[Mesh.ARRAY_BONES] as PackedInt32Array
				src_weights = source_arrays[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array
				src_uniform = true
				for i: int in range(src_count):
					for k: int in range(4):
						if src_bones[i * 4 + k] != src_bones[k] or src_weights[i * 4 + k] != src_weights[k]:
							src_uniform = false
		if src_uniform:
			var new_bones: PackedInt32Array = PackedInt32Array()
			new_bones.resize(4 * n)
			var new_weights: PackedFloat32Array = PackedFloat32Array()
			new_weights.resize(4 * n)
			for i: int in range(n):
				for k: int in range(4):
					new_bones[i * 4 + k] = src_bones[k]
					new_weights[i * 4 + k] = src_weights[k]
			new_arrays[Mesh.ARRAY_BONES] = new_bones
			new_arrays[Mesh.ARRAY_WEIGHTS] = new_weights
		elif Mesh.ARRAY_WEIGHTS < shaped_arrays.size() and Mesh.ARRAY_BONES < shaped_arrays.size() and shaped_arrays[Mesh.ARRAY_BONES] is PackedInt32Array and shaped_arrays[Mesh.ARRAY_WEIGHTS] is PackedFloat32Array and (shaped_arrays[Mesh.ARRAY_BONES] as PackedInt32Array).size() == 4 * n and (shaped_arrays[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array).size() == 4 * n:
			new_arrays[Mesh.ARRAY_BONES] = shaped_arrays[Mesh.ARRAY_BONES]
			new_arrays[Mesh.ARRAY_WEIGHTS] = shaped_arrays[Mesh.ARRAY_WEIGHTS]
		var new_mesh: ArrayMesh = ArrayMesh.new()
		new_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, new_arrays)
		if new_mesh.get_surface_count() == 1:
			mesh_instance.mesh = new_mesh
			var copied: StandardMaterial3D = standard.duplicate() as StandardMaterial3D
			if copied != null:
				copied.albedo_texture = ImageTexture.create_from_image(painted_image)
				mesh_instance.material_override = copied
				any_success = true
	return {"ok": any_success}

func _relax_idle(player: AnimationPlayer, skeleton: Skeleton3D) -> void:
	if player == null or skeleton == null:
		return
	var library: AnimationLibrary = player.get_animation_library("")
	if library == null or not library.has_animation("idle"):
		return
	var idle: Animation = library.get_animation("idle").duplicate()
	idle.loop_mode = Animation.LOOP_LINEAR
	var new_library: AnimationLibrary = AnimationLibrary.new()
	for animation_name: String in library.get_animation_list():
		if animation_name == "idle":
			new_library.add_animation(animation_name, idle)
		else:
			new_library.add_animation(animation_name, library.get_animation(animation_name))
	player.remove_animation_library("")
	player.add_animation_library("", new_library)
	for track: int in idle.get_track_count():
		if idle.track_get_type(track) != Animation.TYPE_ROTATION_3D:
			continue
		var path: NodePath = idle.track_get_path(track)
		if path.get_subname_count() <= 0:
			continue
		var bone_name: String = path.get_subname(0)
		if bone_name != "upper1" and bone_name != "upper-1":
			continue
		var bone_id: int = skeleton.find_bone(bone_name)
		if bone_id == -1:
			continue
		var angle_degrees: float = -22.0 if bone_name == "upper1" else 22.0
		var parent_id: int = skeleton.get_bone_parent(bone_id)
		var axis: Vector3 = Vector3.BACK
		if parent_id != -1:
			axis = skeleton.get_bone_global_rest(parent_id).basis.inverse() * Vector3.BACK
		axis = axis.normalized()
		var correction: Quaternion = Quaternion(axis, deg_to_rad(angle_degrees))
		for key: int in idle.track_get_key_count(track):
			var value: Quaternion = idle.track_get_key_value(track, key)
			idle.track_set_key_value(track, key, correction * value)

func play_pickup(item_id: String) -> Dictionary:
	var succeeded: bool = false
	for held: Node3D in _held_items:
		if not is_instance_valid(held):
			continue
		var result: Variant = held.call("play_pickup", item_id)
		if result is Dictionary and bool(result.get("ok", false)):
			succeeded = true
	if succeeded:
		return {"ok": true, "item_id": item_id}
	return {"ok": false}

func set_tool(item_id: String) -> Dictionary:
	var succeeded: bool = false
	for held: Node3D in _held_items:
		if not is_instance_valid(held):
			continue
		var result: Variant = held.call("set_tool", item_id)
		if result is Dictionary and bool(result.get("ok", false)):
			succeeded = true
	if succeeded:
		return {"ok": true, "item_id": item_id}
	return {"ok": false}
