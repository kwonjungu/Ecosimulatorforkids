# 가만히 있거나 조심할 때의 몸짓: 긴 의자에 앉아 쉬고 쓰기, 둘째 단서 뒤 갸웃, 밤·안개·큰 포식자 앞의 조심스러운 윗몸, 추위에 어깨 떨기
extends RefCounted

const LATE: bool = true
const PREDATORS: Array[String] = ["A09", "A10"]
const SIT_AFTER_SEC := 8.0
const SEAT_REACH_M := 1.6
const SEAT_TOP_M := 0.44  # 통나무 의자의 윗면
const HIP_M := 0.415  # 앉은 동작에서 발바닥부터 엉덩이 밑까지
const SEAT_MID_Z := 2.65  # 의자 가운데(structures 의 의자 z 1.8~3.5)
const HIP_BACK_M := 0.4  # 앉은 동작에서 엉덩이는 발보다 이만큼 뒤에 있다
const WARY_WEIGHT := 0.6
const UPPER: Array[String] = ["back", "chest", "neck", "upper1", "lower1", "upper-1", "lower-1"]

var _idle: float = 0.0
var _sit: float = 0.0  # 앉은 시간
var _seat: Vector3 = Vector3.INF  # 세계 좌표
var _face: float = 0.0
var _slid: float = 0.0
var _wary: float = 0.0
var _phase: float = 0.0
var _shake: float = 0.0
var _clues: int = -1
var _looking: bool = false


func tick(host: Variant, delta: float) -> Dictionary:
	if not (host is Node) or delta <= 0.0 or not is_finite(delta):
		return {"ok": false}
	var player: Variant = host.get("_player")
	if not (player is CharacterBody3D):
		return {"ok": false}
	var body := player as CharacterBody3D
	var visual: Node3D = body.get_node_or_null("PlayerVisual") as Node3D
	var rig: Node3D = visual.get_node_or_null("PlayerRig") as Node3D if visual != null else null
	if rig == null:
		return {"ok": false}
	var speed: float = Vector2(body.velocity.x, body.velocity.z).length()
	var view: Variant = host.get_meta("action_view", {})
	var busy: bool = (view is Dictionary and bool(view.get("active", false))) or body.get("swimming") == true or bool(visual.get_meta("sneak", false))
	var minute: int = 720
	var weather: Dictionary = {}
	var sim: Variant = host.get("_sim")
	if sim != null:
		minute = int(sim.get_total_minutes())
		weather = sim.get_weather()
	var book: Variant = host.get_meta("notebook_panel") if host.has_meta("notebook_panel") else null
	busy = busy or (book is Control and is_instance_valid(book) and (book as Control).visible)  # 공책을 든 팔은 motion_book 것
	_wonder(host)
	_look_at_trace(host, body, sim)
	_idle = 0.0 if speed > 0.05 or busy else _idle + delta
	_rest(host, visual, delta)
	var skeleton: Skeleton3D = _visible_skeleton(rig)
	if skeleton == null:
		return {"ok": true}
	var want: float = WARY_WEIGHT if speed > 0.3 and speed < 2.5 and not busy and wary(host, body, minute, weather) else 0.0
	_wary = move_toward(_wary, want, delta * 1.5)
	if _wary > 0.001:
		_phase += delta * speed / 1.8
		_careful(rig, skeleton)
	var hour: int = posmod(minute, 1440)
	if _idle > 1.0 and (hour < 360 or hour >= 1200 or float(weather.get("rain_mm_h", 0.0)) > 0.5):  # 어깨만 약하게
		_shake += delta
		var angle: float = sin(_shake * TAU * 8.0) * 0.022 * clampf(sin(_shake * 0.9) * 2.0, 0.0, 1.0)
		for bone_name: String in ["shoulder1", "shoulder-1"]:
			var bone: int = skeleton.find_bone(bone_name)
			if bone >= 0:
				skeleton.set_bone_pose_rotation(bone, Quaternion(Vector3.BACK, angle) * skeleton.get_bone_pose_rotation(bone))
	return {"ok": true, "sitting": _seat.is_finite(), "wary": _wary}


## 불러오기: 옛 의자 자리와 앉은 몸, 옛 단서 수를 버린다
func reset(host: Variant) -> void:
	_idle = 0.0
	_sit = 0.0
	_slid = 0.0
	_wary = 0.0
	_clues = -1
	_looking = false
	_seat = Vector3.INF
	var player: Variant = host.get("_player")
	var visual: Node = (player as Node).get_node_or_null("PlayerVisual") if player is Node else null
	if visual != null:
		for key: String in ["sit", "sit_at", "sit_turn"]:
			if visual.has_meta(key):
				visual.remove_meta(key)
	if host.has_meta("motion_wonder"):
		host.remove_meta("motion_wonder")


## 밤, 짙은 안개, 40m 안의 큰 포식자
func wary(host: Object, body: Node3D, minute: int, weather: Dictionary) -> bool:
	var hour: int = posmod(minute, 1440)
	if hour < 360 or hour >= 1200 or float(weather.get("visibility_m", 1000.0)) < 80.0:
		return true
	for row: Variant in host.get_meta("targets", []):
		if row is Dictionary and str(row.get("species_id", "")) in PREDATORS and row.get("position") is Vector2:
			if (row["position"] as Vector2).distance_to(Vector2(body.position.x, body.position.z)) < 40.0:
				return true
	return false


## 둘러보기를 시작할 때 30m 안의 새 흔적(두 시간 안)이 있으면 그쪽을 본다. 움직이는 동물이 있으면 그것이 먼저(motion_notice)
func _look_at_trace(host: Object, body: Node3D, sim: Variant) -> void:
	var looking: bool = bool(host.get_meta("motion_look_playing", false))
	if looking and not _looking and sim != null and sim.has_method("get_trace_log") and (host.get_meta("gaze_notice", {}) as Dictionary).is_empty():
		var near: Dictionary = trace_near(sim.get_trace_log().events(), body.position)
		if not near.is_empty():
			host.set_meta("gaze_notice", near)
	_looking = looking


static func trace_near(events: Array, here: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var age: int = 121
	for event: Dictionary in events:
		var at: Vector3 = event.get("position", Vector3.INF)
		if str(event.get("kind", "")) != "rain" and int(event.get("age", age)) < age and at.distance_to(here) <= 30.0:
			age = int(event["age"])
			best = {"id": "trace%d" % int(event.get("minute", 0)), "pos": at, "reason": "notice", "score": 40.0}
	return best


## 사건의 두 번째 흔적을 읽으면 알림 글과 함께 고개를 갸웃한다(motion_look 이 튼다)
func _wonder(host: Object) -> void:
	var case_obj: Variant = host.get_meta("case") if host.has_meta("case") else null
	if case_obj == null:
		return
	var count: int = int(case_obj.get_state().get("count", 0))
	if count == 2 and _clues == 1:
		host.set_meta("motion_wonder", true)
	_clues = count


## 야영지의 긴 의자 곁에 8초 서 있으면 앉는다. 몸(충돌)은 그 자리에 두고 보이는 몸만 의자로 옮긴다(자리는 player_rig가 놓는다)
func _rest(host: Node, visual: Node3D, delta: float) -> void:
	if _idle >= SIT_AFTER_SEC and not _seat.is_finite():
		var camp: Node3D = host.get_node_or_null("SettlementRoot/LM_camp") as Node3D
		if camp != null:
			var local: Vector3 = camp.transform.affine_inverse() * visual.global_position
			var seat := Vector3(1.5 if local.x >= 0.0 else -1.5, SEAT_TOP_M, SEAT_MID_Z)
			var at: Vector3 = camp.transform * seat
			if Vector2(at.x - visual.global_position.x, at.z - visual.global_position.z).length() <= SEAT_REACH_M:
				_seat = at
				var fire: Vector3 = camp.transform * Vector3(0.0, SEAT_TOP_M, 2.6) - at
				_face = atan2(-fire.x, -fire.z)
				_seat += Vector3(fire.x, 0.0, fire.z).normalized() * HIP_BACK_M  # 원점은 발 자리
				_sit = 0.0
				_slid = 0.0
	if _seat.is_finite() and _idle >= SIT_AFTER_SEC:
		_sit += delta
		_slid = minf(1.0, _slid + delta * 2.0)
		var off: Vector3 = visual.global_transform.affine_inverse() * _seat
		# m16: 선 자리가 야영지 바닥보다 48cm 높으면 -0.11 에서 막혀 엉덩이가 24cm 떴다. 발은 foot_plant.seat 가 땅에 다시 놓는다
		off = Vector3(off.x * _slid, maxf(off.y - HIP_M, -0.5), off.z * _slid)
		visual.set_meta("sit", "sit_write" if fmod(_sit, 24.0) > 12.0 else "sit_idle")
		visual.set_meta("sit_at", off)
		visual.set_meta("sit_turn", wrapf(_face - visual.global_rotation.y, -PI, PI) * _slid)
	elif visual.has_meta("sit"):  # 이동 키를 누르면 곧바로 선다
		for key: String in ["sit", "sit_at", "sit_turn"]:
			visual.remove_meta(key)
		_seat = Vector3.INF


## 다리는 걷는 그대로 두고 윗몸과 팔에 조심 걷기 자세를 섞는다(빠르기가 달라도 발이 미끄러지지 않는다)
func _careful(rig: Node3D, skeleton: Skeleton3D) -> void:
	for view: Variant in rig.get("_rigs"):
		var player: AnimationPlayer = view.get("_player")
		if not view.visible or player == null or not player.has_animation("walk_cautious"):
			continue
		var clip: Animation = player.get_animation("walk_cautious")
		var time: float = fmod(_phase, 1.0) * clip.length
		for track: int in clip.get_track_count():
			if clip.track_get_type(track) != Animation.TYPE_ROTATION_3D:
				continue
			var path: NodePath = clip.track_get_path(track)
			if path.get_subname_count() == 0 or not str(path.get_subname(0)) in UPPER:
				continue
			var bone: int = skeleton.find_bone(str(path.get_subname(0)))
			if bone >= 0:
				skeleton.set_bone_pose_rotation(bone, skeleton.get_bone_pose_rotation(bone).slerp(clip.rotation_track_interpolate(track, time), _wary))


func _visible_skeleton(rig: Node3D) -> Skeleton3D:
	var views: Variant = rig.get("_rigs")
	var skeletons: Variant = rig.get("_skeletons")
	if views is Array and skeletons is Array:
		for i: int in mini(views.size(), skeletons.size()):
			if views[i].visible:
				return skeletons[i]
	return null
