# file: scenes/motion_look.gd
extends RefCounted

const IDLE_MAX_SPEED: float = 0.05
const LOOK_THRESHOLD_SEC: float = 10.0
const LOOK_FALLBACK_LENGTH: float = 2.0
const VARIANTS: Array[String] = ["look", "look_listen", "look_far"]
const AGAIN_SEC: float = 45.0  # 같은 몸짓은 이 안에 다시 하지 않는다
const WONDER_SEC: float = 1.2  # 갸웃할 때는 look_far 의 앞부분만


## 공책을 펼쳐 읽는 중인가. 읽는 동안은 심심해서 둘러보는 것이 아니다
static func reading(host: Object) -> bool:
	var book: Variant = host.get_meta("notebook_panel") if host.has_meta("notebook_panel") else null
	return book is Control and is_instance_valid(book) and (book as Control).visible


func tick(host: Variant, delta: float) -> Dictionary:
	if not is_finite(delta) or delta <= 0.0:
		return {"ok": false}
	if host == null or not (host is Object) or not is_instance_valid(host):
		return {"ok": false}
	var host_obj: Object = host as Object
	var player_value: Variant = host_obj.get("_player")
	if not (player_value is CharacterBody3D) or not is_instance_valid(player_value):
		return {"ok": false}
	var body: CharacterBody3D = player_value as CharacterBody3D
	var rig_obj: Object = _find_visible_rig(body)
	if rig_obj == null:
		return {"ok": false}
	var clock: float = _read_nonneg_float_meta(host_obj, "motion_look_clock") + delta
	host_obj.set_meta("motion_look_clock", clock)
	var clip_name: String = str(rig_obj.get_meta("look_clip", "look")) if rig_obj.has_method("get_meta") else "look"
	var player: AnimationPlayer = _player_of(rig_obj)
	if player == null or not player.has_animation("look"):
		return {"ok": false}
	var idle_sec: float = _read_nonneg_float_meta(host_obj, "motion_look_idle_sec")
	var play_sec: float = _read_nonneg_float_meta(host_obj, "motion_look_play_sec")
	var playing: bool = false
	if host_obj.has_meta("motion_look_playing"):
		var playing_value: Variant = host_obj.get_meta("motion_look_playing")
		if playing_value is bool:
			playing = bool(playing_value)
	var target: Object = null
	if host_obj.has_meta("motion_look_target"):
		var target_value: Variant = host_obj.get_meta("motion_look_target")
		if target_value is Object and is_instance_valid(target_value):
			target = target_value as Object
	var velocity: Vector3 = body.velocity
	var speed: float = Vector2(velocity.x, velocity.z).length()
	var visual: Node = body.get_node_or_null("PlayerVisual")
	var acting: bool = body.get("swimming") == true or (visual != null and visual.has_meta("sit")) or reading(host_obj)  # 앉음, 헤엄, 공책 읽기도 동작 중이다
	if host_obj.has_meta("action_view"):
		var action_value: Variant = host_obj.get_meta("action_view")
		if action_value is Dictionary and bool((action_value as Dictionary).get("active", false)):
			acting = true
	if not acting:
		var clip_value: Variant = rig_obj.get("_current_clip")
		if clip_value == "gather":
			acting = true
	if playing:
		if speed > IDLE_MAX_SPEED or acting:
			_save_state(host_obj, 0.0, false, 0.0, null)
			return {"ok": true, "playing": false, "idle_sec": 0.0}
		if target != null and target != rig_obj:
			_save_state(host_obj, 0.0, false, 0.0, null)
			return {"ok": true, "playing": false, "idle_sec": 0.0}
		play_sec += delta
		_save_state(host_obj, idle_sec, true, play_sec, target)
		var length: float = LOOK_FALLBACK_LENGTH
		var look_animation: Animation = player.get_animation(clip_name) if player.has_animation(clip_name) else null
		if look_animation != null and is_finite(look_animation.length) and look_animation.length > 0.0:
			length = look_animation.length
		if bool(host_obj.get_meta("motion_wondering", false)):
			length = minf(length, WONDER_SEC)
		var finished: bool = play_sec >= length or (play_sec > 3.0 * delta and (str(player.current_animation) != clip_name or not player.is_playing()))
		if finished:
			rig_obj.set("_current_clip", "")
			_save_state(host_obj, 0.0, false, 0.0, null)
			return {"ok": true, "playing": false, "idle_sec": 0.0}
		return {"ok": true, "playing": true, "idle_sec": 0.0}
	if speed > IDLE_MAX_SPEED or acting:
		_save_state(host_obj, 0.0, false, 0.0, null)
		return {"ok": true, "playing": false, "idle_sec": 0.0}
	idle_sec += delta
	var wonder: bool = bool(host_obj.get_meta("motion_wonder", false)) and player.has_animation("look_far")
	if idle_sec < LOOK_THRESHOLD_SEC and not wonder:
		_save_state(host_obj, idle_sec, false, play_sec, target)
		return {"ok": true, "playing": false, "idle_sec": idle_sec}
	var pick: String = _pick(host_obj, player, clock) if not wonder else "look_far"
	host_obj.set_meta("motion_wondering", wonder)
	host_obj.remove_meta("motion_wonder")
	if pick == "":
		_save_state(host_obj, 0.0, false, 0.0, null)
		return {"ok": true, "playing": false, "idle_sec": 0.0}
	_prepare_look(rig_obj, player)
	rig_obj.set_meta("look_clip", pick)
	rig_obj.set_meta("look_wanted", true)  # 리그의 동작 보기에 부탁하고, 뒤로는 player_rig가 이어 튼다
	if rig_obj.has_method("tick"):
		rig_obj.call("tick", pick, 0.0, 0.0, 0.0, 0.0)
	else:
		player.play(pick, 0.3)  # 동작 보기가 없는 리그(tick 없음)만
	_save_state(host_obj, 0.0, true, 0.0, rig_obj)
	return {"ok": true, "playing": true, "idle_sec": 0.0}


## 45초 안에 하지 않은 몸짓을 차례로
func _pick(host_obj: Object, player: AnimationPlayer, clock: float) -> String:
	var used: Dictionary = host_obj.get_meta("motion_look_used", {})
	var have: Array = VARIANTS.filter(func(name: String) -> bool: return player.has_animation(name))
	for name: String in have:
		if have.size() == 1 or clock - float(used.get(name, -AGAIN_SEC)) >= AGAIN_SEC:  # 하나뿐이면 예전처럼
			used[name] = clock
			host_obj.set_meta("motion_look_used", used)
			return name
	return ""


func _find_visible_rig(body: CharacterBody3D) -> Object:
	if body == null or not is_instance_valid(body):
		return null
	var visual: Node = body.get_node_or_null("PlayerVisual")
	if visual == null:
		return null
	var rig: Node = visual.get_node_or_null("PlayerRig")
	if rig == null:
		return null
	var rigs_value: Variant = rig.get("_rigs")
	if not (rigs_value is Array):
		return null
	var rigs: Array = rigs_value as Array
	for entry: Variant in rigs:
		if entry == null or not (entry is Object) or not is_instance_valid(entry):
			continue
		var entry_obj: Object = entry as Object
		var visible_value: Variant = entry_obj.get("visible")
		if visible_value is bool and bool(visible_value):
			return entry_obj
	return null


func _player_of(rig_obj: Object) -> AnimationPlayer:
	if rig_obj == null or not is_instance_valid(rig_obj):
		return null
	var value: Variant = rig_obj.get("_player")
	if value is AnimationPlayer and is_instance_valid(value):
		return value as AnimationPlayer
	return null


func _read_nonneg_float_meta(host_obj: Object, meta_name: String) -> float:
	if not host_obj.has_meta(meta_name):
		return 0.0
	var value: Variant = host_obj.get_meta(meta_name)
	if (value is float or value is int) and is_finite(float(value)) and float(value) >= 0.0:
		return float(value)
	return 0.0


func _save_state(host_obj: Object, idle_sec: float, playing: bool, play_sec: float, target: Object) -> void:
	var before: Variant = (host_obj.get_meta("motion_look_target") if host_obj.has_meta("motion_look_target") else null)
	if not playing and before is Object and is_instance_valid(before):
		(before as Object).remove_meta("look_wanted")
	host_obj.set_meta("motion_look_idle_sec", idle_sec)
	host_obj.set_meta("motion_look_playing", playing)
	host_obj.set_meta("motion_look_play_sec", play_sec)
	host_obj.set_meta("motion_look_target", target)


func _prepare_look(rig_obj: Object, player: AnimationPlayer) -> void:
	if rig_obj.has_meta("motion_look_prepared"):
		var prepared_value: Variant = rig_obj.get_meta("motion_look_prepared")
		if prepared_value == true:
			return
	var library: AnimationLibrary = player.get_animation_library("")
	if library == null or not library.has_animation("look"):
		return
	if not (rig_obj is Node):
		return
	var skeleton: Skeleton3D = _find_upper_skeleton(rig_obj as Node)
	if skeleton == null:
		return
	var original: Animation = library.get_animation("look")
	if original == null:
		return
	var look_copy: Animation = original.duplicate() as Animation
	if look_copy == null:
		return
	for track: int in look_copy.get_track_count():
		if look_copy.track_get_type(track) != Animation.TYPE_ROTATION_3D:
			continue
		var path: NodePath = look_copy.track_get_path(track)
		if path.get_subname_count() <= 0:
			continue
		var bone_name: String = str(path.get_subname(0))
		if bone_name != "upper1" and bone_name != "upper-1":
			continue
		var bone_id: int = skeleton.find_bone(bone_name)
		if bone_id < 0:
			continue
		var angle_degrees: float = -22.0 if bone_name == "upper1" else 22.0
		var parent_id: int = skeleton.get_bone_parent(bone_id)
		var axis: Vector3 = Vector3.BACK
		if parent_id != -1:
			axis = skeleton.get_bone_global_rest(parent_id).basis.inverse() * Vector3.BACK
		axis = axis.normalized()
		var correction: Quaternion = Quaternion(axis, deg_to_rad(angle_degrees))
		for key_index: int in look_copy.track_get_key_count(track):
			var value: Quaternion = look_copy.track_get_key_value(track, key_index)
			look_copy.track_set_key_value(track, key_index, correction * value)
	var new_library: AnimationLibrary = AnimationLibrary.new()
	for animation_name: String in library.get_animation_list():
		if animation_name == "look":
			new_library.add_animation(animation_name, look_copy)
		else:
			new_library.add_animation(animation_name, library.get_animation(animation_name))
	player.remove_animation_library("")
	player.add_animation_library("", new_library)
	rig_obj.set_meta("motion_look_prepared", true)


func _find_upper_skeleton(node: Node) -> Skeleton3D:
	if node == null:
		return null
	if node is Skeleton3D:
		var skeleton: Skeleton3D = node as Skeleton3D
		if skeleton.find_bone("upper1") >= 0 and skeleton.find_bone("upper-1") >= 0:
			return skeleton
	for child: Node in node.get_children():
		var found: Skeleton3D = _find_upper_skeleton(child)
		if found != null:
			return found
	return null
