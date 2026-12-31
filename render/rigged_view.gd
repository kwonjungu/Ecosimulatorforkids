# file: render/rigged_view.gd
extends Node3D

var _player: AnimationPlayer = null
var _configured: bool = false
var _current_clip: String = ""
var _accum: float = 0.0
var _last_tier: int = -1
var _has_updated: bool = false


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

func has_animation(clip: String) -> bool:
	return _player != null and is_instance_valid(_player) and _player.has_animation(clip)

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
	if not should_update:
		return {"ok": true, "tier": tier, "updated": false}
	var scale_value: float = 1.0 if stride_speed == 0.0 else speed / stride_speed
	_player.speed_scale = scale_value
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

