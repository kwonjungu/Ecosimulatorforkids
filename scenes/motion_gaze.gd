# 곁의 사람을 알아챈 짐승과 새가 머리를 돌려 본다(t70). 판단은 행동이 가진 값(mind, alert, 감각 거리)을 그대로 읽는다.
# 뼈는 동작이 놓인 뒤 한 번 얹고, 다음 프레임에 동작이 덮지 않은 것만 되돌린다.
extends RefCounted

const LATE := true
const Senses := preload("res://ecology/senses.gd")
const SquirrelFlee := preload("res://ecology/squirrel_flee.gd")

const HEADS := ["A05", "A06", "A08", "A09", "A10"]
const FROG := "A07"
const NECK := ["neck0", "neck1", "neck2", "neck3", "head"]
const FAR_M := 20.0
const RUN_MPS := 1.0
const YAW_MAX := deg_to_rad(55.0)
const PITCH_MAX := deg_to_rad(30.0)
const LIFT := deg_to_rad(12.0)   # 들음: 머리를 드는 만큼
const EAR := deg_to_rad(35.0)
const FROG_MAX := deg_to_rad(35.0)
const DELAY_S := 0.08
const SMOOTH_S := 0.13          # 0.25~0.5초에 돌고 부드럽게 멈춘다

var _last: Variant = null
var _speed := 0.0
var _turned: Dictionary = {}     # 보기 노드 id -> 상태


func tick(host: Variant, delta: float) -> Dictionary:
	if not (host is Node) or delta <= 0.0 or not is_finite(delta):
		return {"ok": false}
	var player: Variant = (host as Node).get("_player")
	var views: Variant = (host as Node).get_meta("animal_views") if (host as Node).has_meta("animal_views") else null
	var renderer: Variant = (host as Node).get_meta("animal_renderer") if (host as Node).has_meta("animal_renderer") else null
	if not (player is Node3D) or not (views is Dictionary) or not (renderer is Object):
		return {"ok": false}
	var species: Variant = (renderer as Object).get("_species")
	if not (species is Dictionary):
		return {"ok": false}
	var here: Vector3 = (player as Node3D).position
	if _last is Vector3:
		var moved: float = Vector2(here.x - _last.x, here.z - _last.z).length()
		_speed = lerpf(_speed, moved / delta if moved < 20.0 * maxf(delta, 0.05) else 0.0, minf(1.0, delta * 8.0))
	_last = here
	var camera: Camera3D = (host as Node).get_viewport().get_camera_3d() if (host as Node).is_inside_tree() else null
	var count := 0
	var seen_ids := {}
	for key: Variant in views:
		var node: Variant = views[key]
		var sid: String = str((species as Dictionary).get(key, ""))
		if (sid != FROG and not HEADS.has(sid)) or not is_instance_valid(node) or not (node is Node3D):
			continue
		var view: Node3D = node
		var id: int = view.get_instance_id()
		seen_ids[id] = true
		var far: float = view.position.distance_to(here)
		var shown: bool = view.visible and (camera == null or far < 3.0 or camera.is_position_in_frustum(view.position + Vector3.UP * 0.2))
		var state: Dictionary = _turned.get(id, {})
		var sk: Skeleton3D = state.get("sk") as Skeleton3D if not state.is_empty() else null
		_give_back(view, sk, state)
		var stage: int = _stage(view, far) if far <= FAR_M and shown else 0
		if state.is_empty():
			if stage == 0:
				continue
			sk = _skeleton(view)
			state = {"sk": sk, "kept": {}, "yaw": 0.0, "pitch": 0.0, "body": 0.0, "ear": 0.0, "vy": 0.0, "vp": 0.0, "vb": 0.0, "ve": 0.0, "wait": 0.0}
			_turned[id] = state
		if not shown:
			_turned.erase(id)
			continue
		var want_yaw := 0.0
		var want_pitch := 0.0
		var want_body := 0.0
		var want_ear := 0.0
		if stage > 0:
			state["wait"] = float(state["wait"]) + delta
			var at: Vector3 = view.transform.affine_inverse() * (here + Vector3.UP * 1.4)
			var yaw: float = atan2(-at.x, -at.z)
			want_ear = clampf(yaw, -EAR, EAR)
			if sid == FROG:
				want_body = clampf(yaw, -FROG_MAX, FROG_MAX) if stage == 2 else 0.0
			elif stage == 2:
				want_yaw = clampf(yaw, -YAW_MAX, YAW_MAX)
				want_body = yaw - want_yaw   # 목이 못 돌아가는 몫은 몸이 돈다
				want_pitch = clampf(atan2(at.y - 0.4, Vector2(at.x, at.z).length()), -PITCH_MAX, PITCH_MAX)
			else:
				want_pitch = LIFT
		else:
			state["wait"] = 0.0
		var late: bool = stage > 0 and float(state["wait"]) < DELAY_S
		if not late:
			_ease(state, "yaw", "vy", want_yaw, delta)
			_ease(state, "pitch", "vp", want_pitch, delta)
			_ease(state, "body", "vb", want_body, delta)
		_ease(state, "ear", "ve", want_ear, delta)   # 귀가 먼저 간다
		var yaw_now: float = state["yaw"]
		var pitch_now: float = state["pitch"]
		var body_now: float = state["body"]
		var ear_now: float = state["ear"]
		if stage == 0 and absf(yaw_now) + absf(pitch_now) + absf(body_now) + absf(ear_now) < 0.01:
			_turned.erase(id)
			continue
		if absf(body_now) > 0.001:
			state["basis"] = view.basis
			view.basis = view.basis * Basis(Vector3.UP, body_now)
			state["wrote_basis"] = view.basis
		if sk != null and sid != FROG:
			_apply(view, sk, state, yaw_now, pitch_now, ear_now)
		count += 1
	for id: int in _turned.keys():
		if not seen_ids.has(id):
			_turned.erase(id)
	return {"ok": true, "count": count}


## 0 모름, 1 들음, 2 봄. 뛰는 중, 달아나는 중, 먹는 중, 자는 중이면 0
func _stage(view: Node3D, far: float) -> int:
	var data: Array = view.get_meta("gaze_data", [])
	if data.size() < 6:
		return 0
	var mind: String = data[0]
	if mind == "flee" or float(data[2]) > RUN_MPS or str(data[3]) == "FLEE" or str(data[4]) == "flee":
		return 0
	var anim: AnimationPlayer = view.get("_player") as AnimationPlayer
	var clip: String = anim.current_animation if anim != null else ""
	if clip == "eat" or clip == "sleep" or clip == "run":
		return 0
	if bool(data[5]):   # 알아챔 값이 있는 종
		if mind == "look" or float(data[1]) >= 0.5:
			return 2
		return 1 if mind == "ear" or float(data[1]) >= 0.25 else 0
	# 알아챔 값이 없는 새: 감각 쪽이 쓰는 거리 그대로
	if far <= SquirrelFlee.notice_distance(_speed, 0.0):
		return 2
	return 1 if _speed > 0.5 and far <= Senses.STEP_M + Senses.STEP_PER_MPS * _speed else 0


func _ease(state: Dictionary, at: String, vel: String, goal: float, delta: float) -> void:
	var dt: float = minf(delta, 0.1)
	var w: float = 2.0 / SMOOTH_S
	var x: float = w * dt
	var k: float = 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x)
	var off: float = float(state[at]) - goal
	var tmp: float = (float(state[vel]) + w * off) * dt
	state[vel] = (float(state[vel]) - w * tmp) * k
	state[at] = goal + (off + tmp) * k


func _skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node
	for child: Node in node.get_children():
		var found: Skeleton3D = _skeleton(child)
		if found != null:
			return found
	return null


func _apply(view: Node3D, sk: Skeleton3D, state: Dictionary, yaw: float, pitch: float, ear: float) -> void:
	var into := Basis.IDENTITY
	var walk: Node = sk
	while walk != null and walk != view:
		if walk is Node3D:
			into = (walk as Node3D).basis * into
		walk = walk.get_parent()
	var s: Quaternion = into.get_rotation_quaternion()
	var bones: Array[int] = []
	for name: String in NECK:
		var b: int = sk.find_bone(name)
		if b >= 0:
			bones.append(b)
	if not bones.is_empty():
		var whole: Quaternion = Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.RIGHT, pitch)
		var share: Quaternion = s.inverse() * Quaternion.IDENTITY.slerp(whole, 1.0 / bones.size()) * s
		for b: int in bones:
			_turn(sk, state, b, share)
	var ears: Quaternion = s.inverse() * Quaternion(Vector3.UP, ear - yaw * 0.5) * s
	for name: String in ["ear0_L", "ear0_R"]:
		var b: int = sk.find_bone(name)
		if b >= 0:
			_turn(sk, state, b, ears)


func _turn(sk: Skeleton3D, state: Dictionary, b: int, by: Quaternion) -> void:
	var parent: int = sk.get_bone_parent(b)
	var above: Quaternion = sk.get_bone_global_pose(parent).basis.get_rotation_quaternion() if parent >= 0 else Quaternion.IDENTITY
	var now: Quaternion = sk.get_bone_global_pose(b).basis.get_rotation_quaternion()
	var was: Quaternion = sk.get_bone_pose_rotation(b)
	sk.set_bone_pose_rotation(b, (above.inverse() * by * now).normalized())
	(state["kept"] as Dictionary)[b] = [was, sk.get_bone_pose_rotation(b)]


# 먼 동물은 동작을 매 프레임 놓지 않는다. 내가 쓴 값이 그대로면 되돌리고, 동작이 새로 썼으면 둔다
func _give_back(view: Node3D, sk: Skeleton3D, state: Dictionary) -> void:
	if state.is_empty():
		return
	if state.has("wrote_basis"):
		if view.basis.is_equal_approx(state["wrote_basis"]):
			view.basis = state["basis"]
		state.erase("wrote_basis")
	if sk == null or not is_instance_valid(sk):
		return
	var kept: Dictionary = state["kept"]
	for b: int in kept:
		if sk.get_bone_pose_rotation(b).is_equal_approx(kept[b][1]):
			sk.set_bone_pose_rotation(b, kept[b][0])
	kept.clear()
