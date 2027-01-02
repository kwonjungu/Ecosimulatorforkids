# file: render/player_rig.gd
extends Node3D

const RIGGED_VIEW_SCRIPT = preload("res://render/rigged_view.gd")
const GATHER_SECONDS: float = 2.0
const LOD_DISTANCE: float = 20.0
const AIR_IDLE_SEC: float = 0.5
const IDLE_MAX_SPEED: float = 0.05
const WALK_MAX_SPEED: float = 2.955 # jog 동작이 없는 옛 모델의 경계
const WALK_STRIDE: float = 1.407
const WALK_REACH: float = 1.40  # 걷기 보폭: 동작보다 이만큼 긴 걸음(0.79m)으로 그만큼 천천히 튼다(1.8m/s 에서 분당 137걸음). 다리의 길은 walk_gait
const RUN_STRIDE: float = 4.503
const WALK_BACK_STRIDE: float = 1.0
const WALK_BACK_REACH: float = 1.1  # 뒷걸음 보폭 0.5m 남짓(1.1m/s). 앞걸음(0.79m)보다 짧다
# jog가 있는 모델(build_player.py의 GAITS): 동작 속도와 바꾸는 경계
const JOG_STRIDE: float = 3.2
const JOG_RUN_STRIDE: float = 5.8
const WALK_JOG_SPEED: float = 2.2
const JOG_RUN_SPEED: float = 4.4
const GAIT_MARGIN: float = 0.3
const REQUIRED_CLIPS: Array[String] = ["idle", "walk", "run", "gather"]
const FOOT_BONES: Array[String] = ["foot1", "foot-1"]
const LAYER_BONES: Array[String] = ["neck", "head", "shoulder1", "shoulder-1", "eye1", "eye-1"]

var _rigs: Array[Node3D] = []
var _skeletons: Array[Skeleton3D] = []
var _gather_remaining: float = 0.0
var _inspect_prev: bool = false
var _last_clip: String = ""
var _last_lod: int = -1
## 땅에서 떠 떨어진 시간(초). 내리막에서 잠깐 뜨는 것에는 동작을 바꾸지 않는다
var _air_sec: float = 0.0


const PORTRAIT_MAP = preload("res://render/portrait_map.gd")

const PORTRAIT_SHAPE = preload("res://render/portrait_shape.gd")

const COAT_DETAIL = preload("res://render/coat_detail.gd")
const COAT_DETAIL_MAX: int = 2048  # 이보다 큰 외투 그림에는 덧칠하지 않는다

const HELD_ITEM_SCRIPT = preload("res://render/held_item.gd")

const FOOT_PLANT = preload("res://render/foot_plant.gd")
var _plant: RefCounted = FOOT_PLANT.new()
var _wade: RefCounted = preload("res://render/wade_arms.gd").new()

# 손 몸짓: main 의 action_view 를 읽어 클립을 틀고, 대상 쪽으로 돌고, ActionPose 를 얹는다
const ACTION_POSE := preload("res://render/action_pose.gd")
const ACTION_CLIPS: Dictionary = {"pick_low": "gather", "pick_high": "gather", "plant": "gather", "drink": "gather", "craft": "gather", "chop": "gather", "inspect": "look"}
const ACTION_TURN_SEC := 0.2
# 쭈그리기 동작(forge/player/build_moves_crouch.py). 살피기와 줍기 클립은 시간 0..1 이 동작의 진행도다
const MOVES_PATH := "res://assets/models/player_moves_crouch.glb"
const LOOK_PATH := "res://assets/models/player_moves_look.glb"
# 점프, 넘기, 오르기(forge/player/build_moves_jump.py). 클립의 0..1 이 player/vault.gd 가 적는 진행도다

const MOVE_ACTION_CLIPS: Dictionary = {"inspect": "inspect_kneel", "pick_low": "pick_ground", "pick_high": "pick_waist", "drink": "drink_kneel"}
const KNEEL_CLIPS: Array[String] = ["inspect_kneel", "pick_ground", "drink_kneel"]  # 자세가 클립에 다 있어 손 뻗기는 어깨와 팔, 고개만 쓴다
const SNEAK_WALK_STRIDE: float = 0.492
const SIT_SEC := 1.1  # 앉는 데 걸리는 시간. 0.2초에 섞으면 걸상을 뚫고 툭 앉았다(m8)
const RISE_SEC := 0.45  # 일어서는 데
var _sit_k: float = 0.0
var _sit_at: Vector3 = Vector3.ZERO
var _sit_turn: float = 0.0
const FISH_HAND := Vector3(0.12, 0.85, 0.5)  # 낚시: 앞으로 내민 손(뼈대 좌표, 앞은 +z)
var _pose: RefCounted = null
var _action: Dictionary = {}
var _fishing: bool = false
var _turn_yaw: float = 0.0
var _turn_to: float = 0.0
var _turn_span: float = 0.0
var _turn_target: Variant = null

var _held_items: Array[Node3D] = []

const SWIM_PATH: String = "res://assets/models/player_moves_swim.glb"

const SWIM_LIFT: Dictionary = {"swim_idle": -0.08, "swim_breast": 0.29, "swim_crawl": 0.27}  # 물낯(발 자리 + 1.3)에 머리와 어깨, 배낭 반이 나오게

const SWIM_TILT: float = 7.0  # 평영은 머리 쪽이 높게 기운다(도). 엉덩이와 다리는 물에 잠긴다
var _swim_tilt: float = 0.0
const CRAWL_TILT: float = 6.0  # 자유형은 어깨 쪽이 조금 높다(도)
var _swim_saved: Dictionary = {}
var _swim_on: Skeleton3D = null
const SWIM_PACE: Dictionary = {"swim_breast": 0.9, "swim_crawl": 1.3}

const JUMP_PATH := "res://assets/models/player_moves_jump.glb"

func setup(lod0: Variant, lod1: Variant = null) -> Dictionary:
	if not _rigs.is_empty() or not _make_rig(lod0):
		return {"ok": false}
	_make_rig(lod1)
	add_moves(preload("res://core/game_data.gd")._asset(MOVES_PATH))
	add_moves(preload("res://core/game_data.gd")._asset(SWIM_PATH))
	add_moves(preload("res://core/game_data.gd")._asset(LOOK_PATH))
	add_moves(preload("res://core/game_data.gd")._asset(JUMP_PATH))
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

## 동작만 담은 장면의 클립을 모든 몸의 재생기에 더한다. 뼈대가 같은 자리(Armature/Skeleton3D)에 있어야 한다

func add_moves(source: Variant) -> int:
	if not (source is PackedScene) or _rigs.is_empty():
		return 0
	var scene: Node = (source as PackedScene).instantiate()
	var found: Array = scene.find_children("*", "AnimationPlayer", true, false)
	var added: int = 0
	if not found.is_empty():
		var from: AnimationPlayer = found[0]
		for rig: Node3D in _rigs:
			var library: AnimationLibrary = _player_of(rig).get_animation_library("")
			for clip: StringName in from.get_animation_list():
				if library.has_animation(clip):
					continue
				var copy: Animation = from.get_animation(clip).duplicate()
				copy.loop_mode = Animation.LOOP_LINEAR if String(clip).begins_with("crouch") or String(clip).begins_with("swim") or String(clip).begins_with("sit") or String(clip).begins_with("walk_c") else Animation.LOOP_NONE
				library.add_animation(clip, copy)
				added += 1
	scene.free()
	return added

## 헤엄 동작의 높이. 동작은 발 자리가 물낯 1.3m 아래라고 그리므로, 그보다 얕은 데서는 모자란 만큼 내려 가슴까지 잠근다
static func swim_lift(clip: String, swimmer: CharacterBody3D) -> float:
	var lift: float = float(SWIM_LIFT.get(clip, 0.0))
	if swimmer != null and swimmer.get("swim_surface") is float:
		lift -= clampf(1.26 - (float(swimmer.get("swim_surface")) - swimmer.global_position.y), 0.0, 1.2)
	return lift

func tick(speed: float, delta: float, normal: Vector3, distance: float, inspect: bool) -> Dictionary:
	if _rigs.is_empty() or speed < 0.0 or delta < 0.0 or distance < 0.0:
		return {"ok": false}
	var lod: int = 1 if distance >= LOD_DISTANCE and _rigs.size() > 1 else 0
	_read_action()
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
	elif clip == "crouch_walk":
		stride_speed = SNEAK_WALK_STRIDE
	stride_speed *= _plant.stride
	var gait: bool = (clip == "walk" or clip == "walk_back") and lod == 0 and _skeletons[0].find_bone("thigh1") >= 0
	if gait:
		stride_speed *= WALK_BACK_REACH if clip == "walk_back" else WALK_REACH
	if SWIM_PACE.has(clip):
		stride_speed = SWIM_PACE[clip]
	position.y = move_toward(position.y, swim_lift(clip, _body() if SWIM_LIFT.has(clip) else null), delta * 1.2)
	_swim_tilt = move_toward(_swim_tilt, SWIM_TILT if clip == "swim_breast" else (CRAWL_TILT if clip == "swim_crawl" else 0.0), delta * 30.0)
	if _pose != null and _pose.has_method("restore"):
		_pose.restore()
	_wade.restore()
	_swim_restore()
	_plant.restore()  # 지난 프레임의 발, 기울임 고침을 되돌린 뒤 동작을 튼다
	_preserve_phase(selected, clip, lod)
	for name: String in LAYER_BONES:  # 매 프레임 원래 자세에서: 동작에 트랙이 없는 뼈를 되돌린 뒤 동작 -> 골반·발 -> 팔·손 -> (MainMotion) 몸통 -> 목·머리
		var bone: int = _skeletons[lod].find_bone(name)
		if bone >= 0:
			_skeletons[lod].reset_bone_pose(bone)
	_sit_step(selected, clip, delta)
	var result: Variant = selected.call("tick", clip, speed, stride_speed, 0.0, delta)
	if not (result is Dictionary) or not bool(result.get("ok", false)):
		return {"ok": false}
	var player: AnimationPlayer = _player_of(selected)
	var stunt: Dictionary = _stunt()
	if not stunt.is_empty():
		player.seek(clampf(float(stunt["phase"]), 0.0, 1.0) * player.get_animation(clip).length, true)
	elif not _action.is_empty() and clip == MOVE_ACTION_CLIPS.get(_action["kind"], ""):
		player.seek(clampf(float(_action["phase"]), 0.0, 1.0) * player.get_animation(clip).length, true)
	_plant.phase = -1.0
	if gait and player.current_animation == clip:  # 걷는 다리의 길(walk_gait)이 동작의 걸음 위상을 따른다
		_plant.back = clip == "walk_back"
		var length: float = player.get_animation(clip).length
		_plant.phase = player.current_animation_position / length
		_plant.cycle = stride_speed * length
	_apply_visibility(lod)
	_turn_to_action(delta)
	var body: CharacterBody3D = _body()
	# 사람은 비탈에서도 곧게 선다. 땅에 맞추는 것은 foot_plant가 발마다 한다
	_align_to_ground(selected, _skeletons[lod], normal if body == null else stunt.get("up", Vector3.UP), clip)  # 사다리에서는 사다리만큼 기댄다
	var afloat: bool = SWIM_LIFT.has(clip) or not stunt.is_empty()  # 발이 땅에 없는 동안은 발을 땅에 맞추지 않는다
	if lod == 0 and body != null and (clip == "swim_crawl" or clip == "swim_breast") and body.get("swim_surface") is float:
		_swim_shape(_skeletons[lod], selected, clip, float(body.get("swim_surface")))
	if lod == 0 and body != null and clip.begins_with("sit_") and get_parent().has_meta("sit_at"):
		_plant.seat(_skeletons[lod], body)
	elif lod == 0 and body != null and not afloat:
		_plant.apply(_skeletons[lod], body, delta, body.is_on_floor())
	if lod == 0 and body != null:
		_wade.hold(_skeletons[lod], float(body.get_meta("wade_depth", 0.0)) if _action.is_empty() and not afloat else 0.0, delta, speed)
	if lod == 0 and not _action.is_empty() and stunt.is_empty():
		_apply_action(_skeletons[lod])
	for held: Node3D in _held_items:
		if is_instance_valid(held):
			held.call("tick", delta)
	_last_clip = clip
	_last_lod = lod
	return {"ok": true, "clip": clip, "lod": lod, "rate": player.speed_scale}

## 뛰거나 넘는 중이면 그 동작과 진행도. 동작이 없는 몸이면 빈 사전이라 예전처럼 움직인다

func _select_clip(speed: float, delta: float, inspect: bool) -> String:
	var stunt: Dictionary = _stunt()
	if not stunt.is_empty():
		_gather_remaining = 0.0
		_last_clip = String(stunt["clip"])
		return _last_clip
	var swimmer: CharacterBody3D = _body()
	if swimmer != null and swimmer.get("swimming") == true and _player_of(_rigs[0]).has_animation("swim_idle"):
		_last_clip = "swim_idle" if speed < 0.15 else ("swim_crawl" if speed > 1.1 else "swim_breast")
		return _last_clip
	var seat: Node = get_parent()
	if seat != null and seat.has_meta("sit") and speed < 0.05 and _action.is_empty() and _player_of(_rigs[0]).has_animation("sit_idle"):
		_last_clip = str(seat.get_meta("sit"))
		return _last_clip
	var started: bool = inspect and not _inspect_prev
	_inspect_prev = inspect
	if not _action.is_empty():
		_gather_remaining = 0.0
		var wanted: String = ACTION_CLIPS[_action["kind"]]
		var player: AnimationPlayer = _player_of(_rigs[0])
		var moved: String = MOVE_ACTION_CLIPS.get(_action["kind"], "")
		if moved != "" and not _fishing and player != null and player.has_animation(moved):
			_last_clip = moved
			return moved
		_last_clip = wanted if player == null or player.has_animation(wanted) else "gather"
		return _last_clip
	var visual: Node = get_parent()
	if visual != null and bool(visual.get_meta("sneak", false)) and _player_of(_rigs[0]).has_animation("crouch_walk"):
		_gather_remaining = 0.0
		_last_clip = "crouch_walk" if speed > IDLE_MAX_SPEED else "crouch_idle"
		return _last_clip
	if speed > IDLE_MAX_SPEED:
		var body: CharacterBody3D = _body()
		_air_sec = _air_sec + delta if body != null and body.velocity.y < -2.0 and not body.is_on_floor() else 0.0
		var falling: bool = _air_sec > 0.0 and (_air_sec > AIR_IDLE_SEC or _last_clip not in ["walk", "jog", "run", "walk_back"])
		if falling:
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
	for rig: Node3D in _rigs:  # motion_look은 재생기를 직접 만지지 않고 여기에 부탁한다
		var wanted_look: String = str(rig.get_meta("look_clip", "look"))
		if rig.visible and rig.get_meta("look_wanted", false) and _player_of(rig) != null and _player_of(rig).has_animation(wanted_look):
			_last_clip = wanted_look
			return wanted_look
	_last_clip = "idle"
	return "idle"

## 진행 중인 동작(모르는 종류는 빼고). 없으면 빈 사전

func _read_action() -> void:
	_action = {}
	_fishing = false
	var at: Node = get_parent()
	while at != null and not at.has_meta("action_view"):
		at = at.get_parent()
	if at == null:
		return
	var view: Variant = at.get_meta("action_view")
	if view is Dictionary and bool(view.get("active", false)) and ACTION_CLIPS.has(view.get("kind", "")):
		_action = view
		_fishing = view["kind"] == "pick_low" and bool(at.get_meta("fish_first", false))

func _turn_to_action(delta: float) -> void:
	var target: Variant = _action.get("target", null)
	if not (target is Vector3) or not is_inside_tree():
		target = null
	if target != _turn_target:  # 대상이 바뀔 때 한 번 잰다. 돌아올 때도 0.2초
		_turn_target = target
		_turn_to = 0.0
		if target != null:
			var to: Vector3 = to_local(target)
			to.y = 0.0
			var front: Vector3 = Vector3.BACK if _skeletons[0].find_bone("pack") < 0 else Vector3.FORWARD
			_turn_to = front.signed_angle_to(to.normalized(), Vector3.UP) if to.length() > 0.05 else 0.0
		_turn_span = absf(_turn_to - _turn_yaw)
	_turn_yaw = move_toward(_turn_yaw, _turn_to, _turn_span * delta / (ACTION_TURN_SEC if _turn_target != null else ACTION_TURN_SEC * 0.5))

func _apply_action(skeleton: Skeleton3D) -> void:
	var target: Variant = _action.get("target", null)
	if not (target is Vector3) or not skeleton.is_inside_tree():
		return
	if _pose == null:
		_pose = ACTION_POSE.new()
		_pose.set("full_body", true)
	var local: Vector3 = FISH_HAND if _fishing else skeleton.global_transform.affine_inverse() * (target as Vector3)
	var phase: float = float(_action["phase"])
	if _action["kind"] == "chop":  # 대상 칸이 멀어도 몸 앞에서 휘두른다: 0.35 까지 머리 위로 들고, 닿는 때까지 내려친다
		var front := Vector3.BACK  # 뼈대 좌표의 앞(+z)
		var raised: Vector3 = skeleton.get_bone_global_rest(skeleton.find_bone("upper1")).origin + Vector3(0.0, 0.42, -0.05)
		local = raised.lerp(front * 0.45 + Vector3.UP * 0.9, smoothstep(0.35, 0.55, phase))
	_pose.set("posed", KNEEL_CLIPS.has(_last_clip))
	_pose.apply(skeleton, String(_action["kind"]), phase, local)

func _body() -> CharacterBody3D:
	var ancestor: Node = get_parent()
	while ancestor != null:
		if ancestor is CharacterBody3D:
			return ancestor as CharacterBody3D
		ancestor = ancestor.get_parent()
	return null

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
	if _turn_yaw != 0.0:
		rig.basis = Basis(Vector3.UP, _turn_yaw) * rig.basis
	_apply_foot_offset(rig, skeleton, clip)
	if _sit_k > 0.0:  # 긴 의자에 앉은 몸(motion_rest). 앉고 일어서는 동안 그 자리와 선 자리를 잇는다
		var k: float = smoothstep(0.0, 1.0, _sit_k)
		rig.basis = Basis(Vector3.UP, _sit_turn * k) * rig.basis
		rig.position = rig.position.lerp(_sit_at, k)

# 앉고 일어설 때는 동작을 길게 섞고 자리도 천천히 옮긴다
func _sit_step(rig: Node3D, clip: String, delta: float) -> void:
	var seat: Node = get_parent()
	var sitting: bool = clip.begins_with("sit_")
	var seated: bool = sitting and seat != null and seat.has_meta("sit_at")
	if seated:
		_sit_at = seat.get_meta("sit_at")
		_sit_turn = float(seat.get_meta("sit_turn", 0.0))
	_sit_k = move_toward(_sit_k, 1.0 if seated else 0.0, delta / (SIT_SEC if seated else RISE_SEC))
	var now: String = str(rig.get("_current_clip"))
	if now != "" and now.begins_with("sit_") != sitting and _player_of(rig).has_animation(clip):
		_player_of(rig).play(clip, SIT_SEC if sitting else RISE_SEC)
		rig.set("_current_clip", clip)


func _swim_restore() -> void:
	if _swim_on != null and is_instance_valid(_swim_on):
		for bone: int in _swim_saved:
			_swim_on.set_bone_pose(bone, _swim_saved[bone])
	_swim_saved.clear()


# 헤엄 동작 위에 얹는다. 자유형: 다리를 물낯 바로 밑에 모아 작게 찬다(공중에 뜬 장화가 보였다).
# 평영: 손을 물낯 가까이 올려 모였다 벌어지는 것이 보이게 하고, 어깨가 오르내리는 폭을 키운다
func _swim_shape(skeleton: Skeleton3D, rig: Node3D, clip: String, surface: float) -> void:
	if not skeleton.is_inside_tree():
		return
	_swim_on = skeleton
	skeleton.force_update_all_bone_transforms()
	var pelvis: int = skeleton.find_bone("pelvis")
	if pelvis < 0:
		return
	if clip == "swim_breast":
		var top: int = skeleton.find_bone("upper1")
		if top >= 0:
			var high: float = (skeleton.global_basis * (skeleton.get_bone_global_pose(top).origin - skeleton.get_bone_global_pose(pelvis).origin)).y
			rig.position.y += clampf((high - 0.135) * 1.0, -0.03, 0.03)
		for n: String in ["1", "-1"]:
			var upper: int = skeleton.find_bone("upper" + n)
			var hand: int = skeleton.find_bone("hand" + n)
			if upper < 0 or hand < 0:
				continue
			var at: Vector3 = skeleton.global_transform * skeleton.get_bone_global_pose(hand).origin
			var to := Vector3(at.x, surface - 0.02 + (at.y - surface + 0.02) * 0.1, at.z)
			_swing_limb(skeleton, upper, -1, at, to)
		return
	var other: int = skeleton.find_bone("thigh-1")
	var one: int = skeleton.find_bone("thigh1")
	if one < 0 or other < 0:
		return
	var across: Vector3 = skeleton.global_basis * (skeleton.get_bone_global_pose(one).origin - skeleton.get_bone_global_pose(other).origin)
	across.y = 0.0
	across = across.normalized()
	var middle: Vector3 = skeleton.global_transform * skeleton.get_bone_global_pose(pelvis).origin
	for n: String in ["1", "-1"]:
		var thigh: int = skeleton.find_bone("thigh" + n)
		var shin: int = skeleton.find_bone("shin" + n)
		var foot: int = skeleton.find_bone("foot" + n)
		if thigh < 0 or shin < 0 or foot < 0:
			continue
		var at: Vector3 = skeleton.global_transform * (skeleton.get_bone_global_pose(shin) * (skeleton.get_bone_global_rest(shin).affine_inverse() * skeleton.get_bone_global_rest(foot).origin))
		var to: Vector3 = at - across * (at - middle).dot(across) * 0.4
		to.y = surface - 0.15 + (at.y - surface + 0.15) * 0.35
		_swing_limb(skeleton, thigh, foot if skeleton.get_bone_parent(foot) != shin else -1, at, to)


# 팔다리를 뿌리에서 통째로 돌려 끝(world from)을 to 쪽으로 보낸다. loose 는 그 사슬에 매달리지 않은 끝 뼈(발)
func _swing_limb(skeleton: Skeleton3D, first: int, loose: int, from: Vector3, to: Vector3) -> void:
	var inverse: Transform3D = skeleton.global_transform.affine_inverse()
	var root_at: Vector3 = skeleton.get_bone_global_pose(first).origin
	var a: Vector3 = inverse * from - root_at
	var b: Vector3 = inverse * to - root_at
	if a.length() < 0.01 or b.length() < 0.01:
		return
	var turn := Basis(Quaternion(a.normalized(), b.normalized()))
	var tip: Transform3D = skeleton.get_bone_global_pose(loose) if loose >= 0 else Transform3D.IDENTITY
	for bone: int in [first, loose]:
		if bone >= 0:
			_swim_saved[bone] = skeleton.get_bone_pose(bone)
	var parent: int = skeleton.get_bone_parent(first)
	var above: Transform3D = skeleton.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
	skeleton.set_bone_pose_rotation(first, (above.basis.inverse() * turn * skeleton.get_bone_global_pose(first).basis).get_rotation_quaternion())
	skeleton.force_update_all_bone_transforms()
	if loose >= 0:
		var held: int = skeleton.get_bone_parent(loose)
		var base: Transform3D = skeleton.get_bone_global_pose(held) if held >= 0 else Transform3D.IDENTITY
		skeleton.set_bone_pose(loose, base.affine_inverse() * Transform3D(turn * tip.basis, root_at + turn * (tip.origin - root_at)))
		skeleton.force_update_all_bone_transforms()


func _apply_foot_offset(rig: Node3D, skeleton: Skeleton3D, clip: String) -> void:
	if not _stunt().is_empty():  # 뛰거나 오르는 동작은 몸의 길이 따로 있다. 발을 땅에 맞추면 무릎을 굽힌 만큼 바위 속으로 가라앉는다
		rig.position = Vector3.ZERO
		return
	if SWIM_LIFT.has(clip):  # 누운 몸의 발을 땅에 맞추면 1m 가까이 가라앉는다
		rig.position = Vector3.ZERO
		var pelvis: int = skeleton.find_bone("pelvis")
		var head: int = skeleton.find_bone("head")
		if _swim_tilt > 0.0 and pelvis >= 0 and head >= 0:  # 골반은 제자리에 두고 머리 쪽만 든다
			var hip: Vector3 = skeleton.get_bone_global_pose(pelvis).origin
			var ahead: Vector3 = rig.basis * (skeleton.get_bone_global_pose(head).origin - hip)
			var side: Vector3 = Vector3(ahead.x, 0.0, ahead.z).cross(Vector3.UP)
			if side.length() > 0.01:
				var around: Vector3 = rig.basis * hip
				var tilt := Basis(side.normalized(), deg_to_rad(_swim_tilt))
				rig.basis = tilt * rig.basis
				rig.position = around - tilt * around
		return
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
		if mesh_instance.name == "Player":  # 천은 하늘을 되비치지 않는다. 걸을 때 가랑이의 늘어난 면이 남색 덩어리로 보였다
			standard.metallic_specular = 0.08  # 덧칠 재질을 씌우지 않고 원래 재질의 값만
		if mesh_instance.name == "Player" and standard.albedo_texture.get_width() > COAT_DETAIL_MAX:
			continue  # 큰 그림에는 바늘땀과 깃이 이미 그려져 있다. 덧칠하면 압축이 풀린 그림이 하나 더 올라간다
		if mesh_instance.name == "Player" and standard.normal_texture != null:
			continue  # 천 굴곡 지도가 있는 새 그림에는 덧칠하지 않는다(LOD1 2048)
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

func _stunt() -> Dictionary:
	var body: CharacterBody3D = _body()
	if body == null or not body.has_meta("stunt"):
		return {}
	var row: Dictionary = body.get_meta("stunt")
	return row if _player_of(_rigs[0]).has_animation(String(row["clip"])) else {}
