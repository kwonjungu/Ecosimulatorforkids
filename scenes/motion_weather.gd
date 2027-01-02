# file: scenes/motion_weather.gd
extends RefCounted

const WIND_THRESHOLD: float = 0.6
const WIND_FULL_STRENGTH: float = 1.2
const WIND_MAX_DEG: float = 8.0
const HEAD_BOW_DEG: float = 10.0
const SHOULDER_SHRUG_DEG: float = 6.0
const RAIN_FADE_SEC: float = 1.0
const REQUIRED_BONES: Array[String] = ["back", "chest", "neck", "head", "shoulder1", "shoulder-1"]

var _rain_amount: float = 0.0
var _on: Skeleton3D = null
var _covered: bool = false
var _wait: float = 0.0

## 불러온 뒤: 앞 판의 비에 움츠린 몸을 펴고, 지붕은 바로 다시 본다
func reset(_host: Variant) -> void:
	_rain_amount = 0.0
	_covered = false
	_wait = 0.0

func _num(value: Variant) -> float:
	if typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT:
		var f: float = float(value)
		return f if is_finite(f) else 0.0
	return 0.0

func _apply_global_rotation(skeleton: Skeleton3D, bone_name: String, axis: Vector3, angle_deg: float) -> void:
	if angle_deg == 0.0 or not is_finite(angle_deg):
		return
	var bone_idx: int = skeleton.find_bone(bone_name)
	if bone_idx < 0:
		return
	var axis_len: float = axis.length()
	if axis_len <= 0.0 or not is_finite(axis_len) or not is_finite(angle_deg):
		return
	skeleton.force_update_all_bone_transforms()
	var current: Transform3D = skeleton.get_bone_global_pose(bone_idx)
	var desired: Transform3D = Transform3D(Basis(axis / axis_len, deg_to_rad(angle_deg)) * current.basis, current.origin)
	var local: Transform3D = desired
	var parent_idx: int = skeleton.get_bone_parent(bone_idx)
	if parent_idx >= 0:
		var parent_global: Transform3D = skeleton.get_bone_global_pose(parent_idx)
		local = parent_global.affine_inverse() * desired
	skeleton.set_bone_pose_rotation(bone_idx, local.basis.get_rotation_quaternion())
	skeleton.force_update_all_bone_transforms()

## (뼈대, 바람, 날씨, 시간, 지붕) 또는 놀이에서 (main, 시간)
func tick(subject: Object, wind_now: Variant = null, weather: Variant = null, delta: float = -1.0, sheltered: bool = false) -> Dictionary:
	if subject == null:
		return {"ok": false}
	if not (subject is Skeleton3D):
		return _play(subject, wind_now)
	var skeleton: Skeleton3D = subject
	if not (wind_now is Dictionary) or not (weather is Dictionary):
		return {"ok": false}
	for bone_name: String in REQUIRED_BONES:
		if skeleton.find_bone(bone_name) < 0:
			return {"ok": false}
	var dt: float = delta if is_finite(delta) and delta > 0.0 else 0.0
	var rain_mm_h: float = _num(weather.get("rain_mm_h", 0.0))
	var rain_target: float = 1.0 if rain_mm_h > 0.0 and not sheltered else 0.0
	_rain_amount = clampf(move_toward(_rain_amount, rain_target, dt / RAIN_FADE_SEC), 0.0, 1.0)
	var head_bow_deg: float = HEAD_BOW_DEG * _rain_amount
	var shoulder_shrug_deg: float = SHOULDER_SHRUG_DEG * _rain_amount
	var wind_lean_deg: float = 0.0
	var wind_axis: Vector3 = Vector3.ZERO
	if not sheltered:
		var strength: float = clampf(_num(wind_now.get("strength", 0.0)), 0.0, 1.5)
		if strength >= WIND_THRESHOLD:
			var dir_value: Variant = wind_now.get("dir", Vector2.ZERO)
			if dir_value is Vector2:
				var wind_dir: Vector2 = dir_value as Vector2
				if is_finite(wind_dir.x) and is_finite(wind_dir.y) and wind_dir.length() > 0.001:
					var travel: Vector2 = wind_dir.normalized()
					var lean_dir: Vector3 = Vector3(-travel.x, 0.0, -travel.y)
					var axis_value: Vector3 = Vector3.UP.cross(lean_dir)
					if axis_value.length() > 0.001 and is_finite(axis_value.x) and is_finite(axis_value.y) and is_finite(axis_value.z):
						wind_axis = axis_value.normalized()
						var t: float = clampf((strength - WIND_THRESHOLD) / (WIND_FULL_STRENGTH - WIND_THRESHOLD), 0.0, 1.0)
						wind_lean_deg = WIND_MAX_DEG * t
	if wind_lean_deg > 0.0:
		_apply_global_rotation(skeleton, "back", wind_axis, wind_lean_deg * 0.5)
		_apply_global_rotation(skeleton, "chest", wind_axis, wind_lean_deg * 0.5)
	if head_bow_deg > 0.0:
		var head_axis: Vector3 = Vector3.UP.cross(_front(skeleton)).normalized()
		_apply_global_rotation(skeleton, "head", head_axis, head_bow_deg)
	if shoulder_shrug_deg > 0.0:
		_apply_global_rotation(skeleton, "shoulder1", Vector3.BACK, shoulder_shrug_deg)
		_apply_global_rotation(skeleton, "shoulder-1", Vector3.BACK, -shoulder_shrug_deg)
	return {"ok": true, "wind_lean_deg": wind_lean_deg, "rain_amount": _rain_amount, "head_bow_deg": head_bow_deg, "shoulder_shrug_deg": shoulder_shrug_deg}


func _play(host: Object, delta: Variant) -> Dictionary:
	var body: Variant = host.get("_player")
	var sim: Variant = host.get("_sim")
	if not (delta is float) or not (body is Node3D) or not (sim is Object) or not (sim as Object).has_method("get_weather"):
		return {"ok": false}
	var sky: Variant = (sim as Object).call("get_weather")
	var gale: Variant = host.get_meta("wind_now") if host.has_meta("wind_now") else null
	if _rain_amount <= 0.0 and float((sky as Dictionary).get("rain_mm_h", 0.0) if sky is Dictionary else 0.0) <= 0.0 and float((gale as Dictionary).get("strength", 0.0) if gale is Dictionary else 0.0) < WIND_THRESHOLD:
		return {"ok": true, "rain_amount": 0.0}  # 맑고 잔잔하면 아무것도 안 한다
	var view: Variant = host.get_meta("action_view") if host.has_meta("action_view") else null
	if view is Dictionary and bool(view.get("active", false)):
		return {"ok": false}
	var seen: Skeleton3D = _seen(host)
	if seen == null or (body is CharacterBody3D and Vector2(body.velocity.x, body.velocity.z).length() >= 4.4):
		return {"ok": false}  # 달릴 때는 동작에 맡긴다
	_wait -= delta
	if _wait <= 0.0 and (body as Node3D).is_inside_tree() and body is CollisionObject3D:
		_wait = 0.5
		var from: Vector3 = (body as Node3D).global_position + Vector3(0, 1.8, 0)
		var ray := PhysicsRayQueryParameters3D.create(from, from + Vector3(0, 4.0, 0))
		ray.exclude = [(body as CollisionObject3D).get_rid()]
		_covered = not (body as Node3D).get_world_3d().direct_space_state.intersect_ray(ray).is_empty()
	var now: Variant = (sim as Object).call("get_weather")
	var blow: Variant = host.get_meta("wind_now") if host.has_meta("wind_now") else null
	var wind := {"strength": 0.0, "dir": Vector2.ZERO}
	if blow is Dictionary and blow.get("dir") is Vector2:  # 바람 방향을 뼈대 좌표로
		var side: Vector3 = seen.global_transform.basis.inverse() * Vector3(blow["dir"].x, 0.0, blow["dir"].y)
		wind = {"strength": float(blow.get("strength", 0.0)), "dir": Vector2(side.x, side.z)}
	return tick(seen, wind, now if now is Dictionary else {}, delta, _covered or (host.has_meta("in_cabin") and bool(host.get_meta("in_cabin"))))


## 뼈대의 앞(발끝 방향). 발끝 뼈가 없으면 -Z
func _front(skeleton: Skeleton3D) -> Vector3:
	var foot: int = skeleton.find_bone("foot1")
	var toe: int = skeleton.find_bone("toe1")
	if foot >= 0 and toe >= 0:
		var step: Vector3 = skeleton.get_bone_global_rest(toe).origin - skeleton.get_bone_global_rest(foot).origin
		step.y = 0.0
		if step.length() > 0.001:
			return step.normalized()
	return Vector3.FORWARD


## 놀이에서 (main, 시간): 보이는 주인공 뼈대
func _seen(host: Object) -> Skeleton3D:
	var body: Variant = host.get("_player")
	if not (body is Node):
		return null
	if not (is_instance_valid(_on) and _on.is_visible_in_tree()):
		_on = null
		for node: Node in (body as Node).find_children("*", "Skeleton3D", true, false):
			if (node as Skeleton3D).is_visible_in_tree() and (node as Skeleton3D).find_bone("chest") >= 0:
				_on = node
				break
	return _on
