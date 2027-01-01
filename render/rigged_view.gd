# file: render/rigged_view.gd
extends Node3D

var _player: AnimationPlayer = null
var _configured: bool = false
var _current_clip: String = ""
var _accum: float = 0.0
var _last_tier: int = -1
var _has_updated: bool = false
var _every: int = 1     # 먼 것은 몇 번에 한 번만 자세를 고친다
var _skipped: int = 0
var _glints: Array[Node3D] = []
static var _eye_points: Dictionary = {}   # 눈 메시 id -> 꼭짓점. 메시를 되읽는 것은 한 번만   # 눈에 맺힌 빛 점(A09). 눈을 감고 자면 끈다


const LOOP_CLIPS: Array[String] = ["idle", "walk", "walk_back", "jog", "run", "trot", "hop", "eat", "sleep", "alert", "crouch_idle", "crouch_walk", "fly", "glide", "dive", "climb", "swim", "scatter"]

func _find_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		var ap: AnimationPlayer = node as AnimationPlayer
		if ap.get_animation_list().size() >= 1:
			return ap
	for child in node.get_children():
		var found: AnimationPlayer = _find_player(child)
		if found != null:
			return found
	return null


func setup(source: Variant) -> Dictionary:
	if _configured:
		return {"ok": false}
	if source == null:
		return {"ok": false}
	var root: Node3D = null
	var instantiated: bool = false
	if source is PackedScene:
		var scene: PackedScene = source
		if not scene.can_instantiate():
			return {"ok": false}
		var inst: Node = scene.instantiate()
		if inst == null:
			return {"ok": false}
		if not (inst is Node3D):
			inst.free()
			return {"ok": false}
		root = inst as Node3D
		instantiated = true
	elif source is Node3D:
		var n: Node3D = source
		if n.get_parent() != null:
			return {"ok": false}
		root = n
	else:
		return {"ok": false}
	var p: AnimationPlayer = _find_player(root)
	if p == null:
		if instantiated:
			root.free()
		return {"ok": false}
	add_child(root)
	_add_glints(root)
	p.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	p.pause()
	# 동작 자원은 같은 모델끼리 함께 쓴다. 되풀이는 이 모델만의 사본에 켠다
	if p.has_animation_library(""):
		var library: AnimationLibrary = p.get_animation_library("")
		var own: AnimationLibrary = AnimationLibrary.new()
		for clip_name: StringName in library.get_animation_list():
			var clip: Animation = library.get_animation(clip_name)
			if LOOP_CLIPS.has(String(clip_name)) and clip.loop_mode == Animation.LOOP_NONE:
				clip = clip.duplicate()
				clip.loop_mode = Animation.LOOP_LINEAR
			own.add_animation(clip_name, clip)
		p.remove_animation_library("")
		p.add_animation_library("", own)
	_player = p
	_configured = true
	_current_clip = ""
	_accum = 0.0
	_last_tier = -1
	_has_updated = false
	return {"ok": true}

## 눈알의 위 앞 바깥쪽에 작은 흰 점 하나. 햇빛 방향과 상관없이 눈이 살아 보인다. 6m 밖에서는 그리지 않는다
func _add_glints(model: Node3D) -> void:
	var eye: MeshInstance3D = model.find_child("A09_eye", true, false) as MeshInstance3D
	var bones: Array[Node] = model.find_children("*", "Skeleton3D", true, false)
	if eye == null or eye.mesh == null or bones.is_empty():
		return
	var skeleton: Skeleton3D = bones[0]
	var head: int = skeleton.find_bone("head")
	if head < 0:
		return
	var id: int = eye.mesh.get_instance_id()
	if not _eye_points.has(id):
		_eye_points[id] = eye.mesh.surface_get_arrays(0)
	var points: PackedVector3Array = _eye_points[id][Mesh.ARRAY_VERTEX]
	var normals := PackedVector3Array()
	if _eye_points[id][Mesh.ARRAY_NORMAL] != null:
		normals = _eye_points[id][Mesh.ARRAY_NORMAL]
	else:   # 법선이 없는 눈: 앞 바깥을 본다고 친다
		for v: Vector3 in points:
			normals.append(Vector3(0.5 * signf(v.x), 0.0, -0.85))
	var dot := SphereMesh.new()
	dot.radius = 0.0022
	dot.height = 0.0044
	dot.radial_segments = 6
	dot.rings = 3
	var white := StandardMaterial3D.new()
	white.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	white.albedo_color = Color(0.97, 0.98, 1.0)
	dot.material = white
	var hold := BoneAttachment3D.new()
	hold.name = "Glints"
	skeleton.add_child(hold)
	hold.bone_name = "head"
	var into: Transform3D = skeleton.get_bone_global_rest(head).affine_inverse()
	for side: float in [-1.0, 1.0]:
		# 눈동자가 보는 쪽(각막 법선의 평균)에서 조금 위를 향한 자리. 눈꺼풀에 묻히지 않게 살짝 띄운다
		var gaze := Vector3.ZERO
		for i: int in points.size():
			if points[i].x * side > 0.0:
				gaze += normals[i]
		if gaze == Vector3.ZERO:
			continue
		var way: Vector3 = (gaze.normalized() + Vector3(0.0, 0.3, 0.0)).normalized()
		var best := -1
		for i: int in points.size():
			if points[i].x * side > 0.0 and (best < 0 or normals[i].dot(way) > normals[best].dot(way)):
				best = i
		var mark := MeshInstance3D.new()
		mark.mesh = dot
		mark.position = into * (points[best] + way * 0.0022)
		mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mark.visibility_range_end = 6.0
		hold.add_child(mark)
		_glints.append(mark)

func has_animation(clip: String) -> bool:
	return _player != null and is_instance_valid(_player) and _player.has_animation(clip)

## 먼 것(물속 물고기): every 번에 한 번만 자세를 고치고 그림자를 끈다. 1 이면 보통
func slow(every: int) -> void:
	if every == _every:
		return
	_every = maxi(1, every)
	var shadow: int = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if _every > 1 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for mesh: Node in find_children("*", "GeometryInstance3D", true, false):
		(mesh as GeometryInstance3D).cast_shadow = shadow

## 떠난 동물의 모델을 숨기고 처음 만든 때처럼 비운다. 같은 종의 다른 동물이 이어 쓴다
func rest() -> void:
	visible = false
	slow(1)
	_skipped = 0
	_accum = 0.0
	_last_tier = -1
	_has_updated = false
	_current_clip = ""
	if _player != null and is_instance_valid(_player):
		_player.stop(true)
	for meta: StringName in get_meta_list():
		remove_meta(meta)
	var wings: Node = get_node_or_null("Wings")
	if wings is Node3D:
		(wings as Node3D).visible = false

## 동작의 정한 시각 자세를 그대로 잡는다(뜀처럼 이동과 한 시계를 쓰는 동작). 동작이 짧으면 되풀이한다
func pose_at(clip: String, time: float) -> bool:
	if not _configured or _player == null or not is_instance_valid(_player) or not _player.has_animation(clip):
		return false
	if _current_clip != clip:
		_player.speed_scale = 1.0
		_player.play(clip, 0.0)
		_current_clip = clip
		_has_updated = true
	var length: float = _player.get_animation(clip).length
	if length > 0.0:
		_player.seek(time if time <= length else fposmod(time, length), true)
	return true


func tick(clip: String, speed: float, stride_speed: float, distance: float, delta: float) -> Dictionary:
	if not _configured or _player == null or not is_instance_valid(_player):
		return {"ok": false}
	if clip == "":
		return {"ok": false}
	if speed < 0.0 or stride_speed < 0.0 or distance < 0.0 or delta < 0.0:
		return {"ok": false}
	if not _player.has_animation(clip):
		return {"ok": false}
	var tier: int = 0
	if distance >= 50.0:
		tier = 2
	elif distance >= 20.0:
		tier = 1
	var interval: float = 0.0
	if tier == 1:
		interval = 0.1
	elif tier == 2:
		interval = 0.25
	_accum += delta
	var should_update: bool = false
	if not _has_updated:
		should_update = true
	elif tier != _last_tier:
		should_update = true
	elif _accum >= interval:
		should_update = true
	if _every > 1 and interval == 0.0 and _has_updated and tier == _last_tier:  # 20m 밖은 이미 0.1초마다다
		_skipped += 1
		should_update = _skipped >= _every
	if not should_update:
		return {"ok": true, "tier": tier, "updated": false}
	_skipped = 0
	var scale_value: float = 1.0 if stride_speed == 0.0 else speed / stride_speed
	_player.speed_scale = scale_value
	for dot: Node3D in _glints:
		dot.visible = clip != "sleep"
	if not _has_updated or _current_clip != clip:
		var preserved_pos: float = -1.0
		if _has_updated and _current_clip in ["walk", "run"] and clip in ["walk", "run"] and _player.current_animation == _current_clip:
			var previous_animation: Animation = _player.get_animation(_current_clip)
			var next_animation: Animation = _player.get_animation(clip)
			if previous_animation != null and next_animation != null and previous_animation.length > 0.0 and next_animation.length > 0.0:
				var ratio: float = clampf(_player.current_animation_position / previous_animation.length, 0.0, 1.0)
				preserved_pos = ratio * next_animation.length
		_player.play(clip, 0.3 if _current_clip.begins_with("inspect") or _current_clip.begins_with("pick") or clip.begins_with("crouch") or _current_clip.begins_with("crouch") else 0.2)
		if preserved_pos >= 0.0:
			_player.seek(preserved_pos, true)
	_player.advance(_accum)
	_player.advance(0.0)
	_accum = 0.0
	_current_clip = clip
	_last_tier = tier
	_has_updated = true
	return {"ok": true, "tier": tier, "updated": true}

