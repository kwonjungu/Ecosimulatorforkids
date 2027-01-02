# file: player/camera_zoom.gd
extends Node

const MIN_DISTANCE: float = 2.5
const MAX_DISTANCE: float = 8.0
const STEP_DISTANCE: float = 0.5
const DEFAULT_DISTANCE: float = 4.5
## 주인공이 한가운데 서면 보려는 것을 등으로 가린다. 카메라 팔을 어깨 쪽으로 이만큼(m) 옮긴다
const SHOULDER: float = 0.45
const META_NAME: String = "camera_zoom_distance"
const CABIN_FLOOR_PATH: String = "SettlementRoot/LM_settlement/Foundation/CabinFloor"

const DOOR_CLOSE_M: float = 0.6
const Steady := preload("res://player/camera_steady.gd")

static func _value_to_distance(value: Variant) -> float:
	var kind: int = typeof(value)
	if kind != TYPE_INT and kind != TYPE_FLOAT:
		return NAN
	var parsed: float = float(value)
	if not is_finite(parsed):
		return NAN
	return parsed

func _resolve_host() -> Node:
	var parent: Node = get_parent()
	if parent == null or not (parent is Node):
		return null
	var grand: Node = parent.get_parent()
	if grand == null or not (grand is Node):
		return null
	return grand

func _input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mouse: InputEventMouseButton = event as InputEventMouseButton
	if not mouse.pressed:
		return
	var delta: float = 0.0
	if mouse.button_index == MOUSE_BUTTON_WHEEL_UP:
		delta = -STEP_DISTANCE
	elif mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		delta = STEP_DISTANCE
	else:
		return
	var host: Node = _resolve_host()
	if host == null or preload("res://scenes/main_panels.gd").window_open(host):  # 창에서 굴린 휠은 목록 몫
		return
	var raw: Variant = host.get_meta(META_NAME) if host.has_meta(META_NAME) else null
	var current: float = _value_to_distance(raw)
	if not is_finite(current):
		current = DEFAULT_DISTANCE
	var next: float = clampf(current + delta, MIN_DISTANCE, MAX_DISTANCE)
	host.set_meta(META_NAME, next)

static func update(host: Variant) -> Dictionary:
	if host == null or not (host is Node):
		return {"ok": false}
	var host_node: Node = host as Node
	if not host_node.has_method("get_player"):
		return {"ok": false}
	var player: Variant = host_node.call("get_player")
	if player == null or not (player is Node):
		return {"ok": false}
	var player_node: Node = player as Node
	# main은 팔을 한 번 찾아 기억한다(_player_part). 있으면 그것을 쓴다
	var spring: SpringArm3D = (host_node.call("_player_part", "SpringArm3D") if host_node.has_method("_player_part") else player_node.find_child("SpringArm3D", true, false)) as SpringArm3D
	if spring == null:
		return {"ok": false}
	var raw: Variant = host_node.get_meta(META_NAME) if host_node.has_meta(META_NAME) else null
	var parsed: float = _value_to_distance(raw)
	var chosen: float = clampf(parsed, MIN_DISTANCE, MAX_DISTANCE) if is_finite(parsed) else DEFAULT_DISTANCE
	host_node.set_meta(META_NAME, chosen)
	var cabin: Node3D = null
	var floor_node: Node = host_node.get_node_or_null(CABIN_FLOOR_PATH) as Node
	if floor_node != null:
		var foundation: Node = floor_node.get_parent() as Node
		if foundation != null and foundation is Node3D:
			var cabin_candidate: Node = foundation.get_parent() as Node
			if cabin_candidate != null and cabin_candidate is Node3D:
				cabin = cabin_candidate as Node3D
	var inside: bool = false
	var local: Vector3 = Vector3.ZERO
	if cabin != null:
		# 새 게임을 만드는 동안에는 장면에 붙기 전이라 전역 위치를 읽을 수 없다
		if cabin.is_inside_tree() and player_node.is_inside_tree():
			local = cabin.global_transform.affine_inverse() * (player_node as Node3D).global_position
		else:
			local = cabin.transform.affine_inverse() * (player_node as Node3D).position
		inside = absf(local.x) < 2.33 and absf(local.z) < 1.93
	var final_length: float = chosen
	if inside:
		var limit: float = maxf(0.1, minf(2.2 - absf(local.x), 1.8 - absf(local.z)))
		if local.z > 1.4 and absf(local.x) < 1.0:  # 문간에는 벽이 없다. 여기서 0.1m 가 되면 카메라가 머리 속에 들어 다리만 보였다
			limit = maxf(limit, DOOR_CLOSE_M)
		final_length = minf(chosen, limit)
	Steady.rise(spring, player_node, spring.get_process_delta_time())
	if player_node is CollisionObject3D and spring.is_inside_tree():  # 줄기는 아래에서 직접 잰다. 팔이 스스로 줄면 스칠 때마다 튄다
		spring.collision_mask &= ~Steady.VIEW
	spring.spring_length = final_length
	_shoulder(spring, player_node, inside)
	spring.shape = null
	spring.spring_length = _over(spring, player_node, final_length, inside)
	spring.spring_length = _beside_trunk(spring, player_node, spring.spring_length, inside)
	if preload("res://world/water.gd").unified:
		_above_water(host_node, spring, player_node)
	_close(spring, player_node)
	_sight(spring, player_node)
	return {"ok": true, "distance": chosen, "inside": inside, "spring_length": spring.spring_length}

## 카메라와 사람 사이를 가로막은 가지와 잎은 셰이더가 사람 둘레만 성기게 지운다. 그 자리를 알려 준다
const CHEST_M: float = 1.25
static var _has_sight: int = -1
static var sight_at: Vector4 = Vector4.ZERO  # 마지막에 알린 자리

static func _sight(spring: SpringArm3D, player_node: Node) -> void:
	if _has_sight < 0:  # 셰이더 값이 없는 실행판(화면 없는 시험)에서는 아무것도 하지 않는다
		_has_sight = 1 if RenderingServer.global_shader_parameter_get_list().has(&"sight_to") else 0
	if _has_sight == 0 or not spring.is_inside_tree():
		return
	var at: Vector3 = (player_node as Node3D).global_position
	sight_at = Vector4(at.x, at.y + CHEST_M, at.z, 1.0)
	RenderingServer.global_shader_parameter_set(&"sight_to", sight_at)

## 팔이 줄 하나만 재면 바위 면 3cm 곁에 서서 면이 화면을 가로지른다. 밖에서는 팔 끝의 공이 아무것에도 안 닿는 데까지만 뻗는다.
## 팔의 모양으로 공을 주면 처음부터 닿아 있는 바위를 무시하고 지나가므로 자리마다 직접 잰다
const KEEP_OFF_M: float = 0.2
const KEEP_STEP_M: float = 0.1
static var _ball: SphereShape3D = null

## through = true 면 가는 줄기를 없는 셈 치고 그 뒤의 바위와 벽까지 잰다
static func clear_length(spring: SpringArm3D, player_node: Node, length: float, through: bool = false) -> float:
	if not spring.is_inside_tree() or not (player_node is CollisionObject3D):
		return length
	if _ball == null:
		_ball = SphereShape3D.new()
		_ball.radius = KEEP_OFF_M
	var mask: int = spring.collision_mask | Steady.VIEW
	var space: PhysicsDirectSpaceState3D = spring.get_world_3d().direct_space_state
	var from: Vector3 = spring.global_position
	var back: Vector3 = spring.global_transform.basis.z
	var skip: Array[RID] = [(player_node as CollisionObject3D).get_rid()]
	var ray: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + back * length, mask, skip))
	for again: int in 6:  # 줄기 안에서 다시 쏘면 그 줄기는 맞지 않는다
		if not through or ray.is_empty() or not Steady.is_trunk(ray):
			break
		ray = space.intersect_ray(PhysicsRayQueryParameters3D.create((ray["position"] as Vector3) + back * 0.02, from + back * length, mask, skip))
	var top: float = length if ray.is_empty() else from.distance_to(ray["position"])
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _ball
	query.collision_mask = mask
	query.exclude = skip
	var at: float = top
	while at > 0.0:
		query.transform = Transform3D(Basis(), from + back * at)
		var touch: Array[Dictionary] = space.intersect_shape(query, 8 if through else 1)
		if through:
			touch = touch.filter(func(hit: Dictionary) -> bool: return not Steady.is_trunk(hit))
		if touch.is_empty():
			break
		at -= KEEP_STEP_M
	if at >= top and ray.is_empty():
		return length
	return maxf(at, KEEP_STEP_M)

## 카메라 바로 옆에 선 줄기: 둘레의 기둥꼴 막는 모양을 모아 팔 길이를 줄인다
static func _beside_trunk(spring: SpringArm3D, player_node: Node, length: float, inside: bool) -> float:
	if inside or not spring.is_inside_tree() or not (player_node is CollisionObject3D):
		return length
	var from: Vector3 = spring.global_position
	var back: Vector3 = spring.global_transform.basis.z
	var flat := Vector2(back.x, back.z)
	if flat.length() < 0.2:
		return length
	var way: Vector2 = flat.normalized()
	var ball := SphereShape3D.new()
	ball.radius = length * 0.5 + 1.2
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = ball
	query.transform = Transform3D(Basis(), from + back * length * 0.6)
	query.collision_mask = Steady.VIEW
	query.exclude = [(player_node as CollisionObject3D).get_rid()]
	var trunks: Array = []
	for hit: Dictionary in spring.get_world_3d().direct_space_state.intersect_shape(query, 32):
		var other := hit.get("collider") as CollisionObject3D
		if other == null:
			continue
		var owner_id: int = other.shape_find_owner(int(hit["shape"]))
		var shape: Shape3D = other.shape_owner_get_shape(owner_id, 0)
		var radius: float = 0.0
		var height: float = 0.0
		if shape is CapsuleShape3D:
			radius = (shape as CapsuleShape3D).radius
			height = (shape as CapsuleShape3D).height
		elif shape is BoxShape3D:
			var size: Vector3 = (shape as BoxShape3D).size
			if size.y < 1.1 or minf(size.x, size.z) < 0.5 or maxf(size.x, size.z) > 0.7:  # 굵은 네모 기둥(전망대)만. 벽은 팔이 따로 피한다
				continue
			radius = maxf(size.x, size.z) * 0.5
			height = size.y
		else:
			continue
		var place: Transform3D = other.global_transform * other.shape_owner_get_transform(owner_id)
		if absf(place.basis.y.normalized().y) < 0.7:  # 누운 통나무는 두고 선 줄기만
			continue
		var rel := Vector2(place.origin.x - from.x, place.origin.z - from.z)
		var along: float = rel.dot(way) / flat.length()
		var eye_y: float = from.y + back.y * clampf(along, 0.0, length)
		if along <= 0.0 or place.origin.y + height * 0.5 < eye_y - 0.3 or place.origin.y - height * 0.5 > eye_y + 0.3:
			continue
		trunks.append([along, absf(rel.x * way.y - rel.y * way.x), radius])
	if player_node is CharacterBody3D:
		var speed: Vector3 = (player_node as CharacterBody3D).velocity
		if Vector2(speed.x, speed.z).length() > 1.0:  # 걷고 뛰는 동안 줄기는 지나가 버린다. 따라 당기면 화면이 울렁인다
			trunks.clear()
	return Steady.beside(spring, length, trunks, spring.get_process_delta_time())

## 떨리지 않게 다듬은 길이
static func _steady_length(spring: SpringArm3D, player_node: Node, length: float) -> float:
	var near: float = clear_length(spring, player_node, length)
	if not spring.is_inside_tree() or not (player_node is CollisionObject3D):
		return near
	var past: float = clear_length(spring, player_node, length, true) if near < length else length
	return Steady.reach(spring, length, near, past, spring.get_process_delta_time())

## 바위를 등지면 팔이 0.1m 로 붙어 주인공이 안 보였다. 그때만 어깨 위에서 내려다본다. 보는 쪽(걷는 앞)은 그대로고,
## 사람이 고른 숙임은 따로 기억했다가 바위를 벗어나면 되돌린다. 뻗는 길이는 언제나 clear_length 로 잰다
const OVER_FROM: float = 0.57  # 이보다 짧으면 몸이 옅어진다(GONE_M + FADE_SPAN_M)
const OVER_WANT: float = 0.8
const OVER_PITCHES: Array[float] = [-0.7, -1.0, -1.25, -1.45]
const OVER_MAX_M: float = 2.0
const OVER_SPEED: float = 3.0  # rad/s

static func _over(spring: SpringArm3D, player_node: Node, length: float, inside: bool) -> float:
	var extra: float = float(spring.get_meta("over_pitch", 0.0))
	var base: float = spring.rotation.x
	if spring.has_meta("over_set") and is_equal_approx(base, float(spring.get_meta("over_set"))):
		base -= extra  # 마우스가 다시 놓지 않았으면 내가 숙여 둔 것이다
	spring.rotation.x = base
	var reach: float = length if inside else _steady_length(spring, player_node, length)
	var target: float = 0.0
	if not inside and base <= 0.3 and (reach < OVER_FROM or (extra < 0.0 and reach < OVER_WANT)):
		var best: float = reach + 0.2
		for pitch: float in OVER_PITCHES:
			if pitch >= base:
				continue
			spring.rotation.x = pitch
			var got: float = clear_length(spring, player_node, minf(length, OVER_MAX_M))
			if got > best:
				best = got
				target = pitch - base
			if got >= OVER_WANT:
				break
	extra = 0.0 if inside else move_toward(extra, target, OVER_SPEED * spring.get_process_delta_time())
	spring.rotation.x = base + extra
	spring.set_meta("over_pitch", extra)
	spring.set_meta("over_set", spring.rotation.x)
	if extra == 0.0:
		return reach
	return clear_length(spring, player_node, minf(length, OVER_MAX_M))

## 헤엄치지 않는 동안 카메라가 물낯 아래로 들어가지 않게 화면을 물 위로 든다 (팔과 시선 계산은 그대로)
const ABOVE_WATER: float = 0.2

static func _above_water(host_node: Node, spring: SpringArm3D, player_node: Node) -> void:
	var camera: Camera3D = spring.get_node_or_null("Camera3D") as Camera3D
	if camera == null or not camera.is_inside_tree():
		return
	var lift: float = 0.0
	var world: Variant = host_node.get("_world")
	if player_node.get("swimming") != true and world is Object and (world as Object).has_method("wade_water_at") and host_node.has_method("_current_minute"):
		var at: Vector3 = camera.global_position
		var water: Dictionary = (world as Object).call("wade_water_at", Vector2(at.x, at.z), host_node.call("_current_minute"), host_node.get("_sim").get_weather())
		if float(water.get("depth", 0.0)) > 0.0:
			lift = maxf(0.0, float(water["surface_y"]) + ABOVE_WATER - at.y)
	camera.v_offset = lift

## 팔 자체를 옮긴다(카메라만 비키면 물에 비친 모습과 시선 계산이 어긋난다). 집 안과 벽 곁에서는 가운데로 돌아온다
static func _shoulder(spring: SpringArm3D, player_node: Node, inside: bool) -> void:
	if not spring.is_inside_tree() or not (player_node is CollisionObject3D):
		return
	var side := Vector3(cos(spring.rotation.y), 0.0, -sin(spring.rotation.y))
	var now: float = Vector2(spring.position.x, spring.position.z).length()
	var want: float = 0.0 if inside else SHOULDER
	if want > 0.0:
		var from: Vector3 = (player_node as Node3D).global_position + Vector3.UP * spring.position.y
		var query := PhysicsRayQueryParameters3D.create(from, from + side * (want + 0.25), spring.collision_mask | Steady.VIEW, [(player_node as CollisionObject3D).get_rid()])
		var hit: Dictionary = spring.get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty() and not Steady.is_trunk(hit):  # 줄기 곁을 달릴 때마다 옆으로 밀렸다 돌아오면 어지럽다
			want = clampf(from.distance_to(hit["position"]) - 0.25, 0.0, want)
	var step: float = (4.0 if want < now else 0.8) * spring.get_process_delta_time()  # 막히면 얼른, 트이면 천천히
	var out: Vector3 = side * move_toward(now, want, step)
	spring.position = Vector3(out.x, spring.position.y, out.z)

## 팔이 바짝 붙으면 카메라를 어깨 위로 조금 올리고, 주인공을 점 무늬로 비치게 한다. 그림자는 그대로다
const LIFT_FROM: float = 0.9
const LIFT_M: float = 0.22
const LIFT_GAP_M: float = 0.35
const GONE_M: float = 0.35
const FADE_SPAN_M: float = 0.22  # 0.57m 부터 옅어진다
const GAP_M: float = 0.03  # 되돌아올 때 깜빡이지 않게 둔 틈

static func _close(spring: SpringArm3D, player_node: Node) -> void:
	var length: float = spring.get_hit_length()
	if not spring.is_inside_tree() or length <= 0.0:  # 첫 물리 틱 전에는 0 이다
		return
	var held: float = held_length(float(player_node.get_meta("close_len", length)), length)
	player_node.set_meta("close_len", held)
	var camera: Camera3D = spring.get_node_or_null("Camera3D") as Camera3D
	if camera != null:
		var up: float = clampf((LIFT_FROM - held) / (LIFT_FROM - GONE_M), 0.0, 1.0) * LIFT_M
		if up > 0.0 and player_node is CollisionObject3D:  # 위에 바위나 천장이 있으면 그 밑까지만
			var from: Vector3 = camera.global_position
			var above: Vector3 = camera.global_transform.basis.y
			var query := PhysicsRayQueryParameters3D.create(from, from + above * (up + LIFT_GAP_M), spring.collision_mask | Steady.VIEW, [(player_node as CollisionObject3D).get_rid()])
			var hit: Dictionary = spring.get_world_3d().direct_space_state.intersect_ray(query)
			if not hit.is_empty():
				up = clampf(from.distance_to(hit["position"]) - LIFT_GAP_M, 0.0, up)
		camera.v_offset = maxf(camera.v_offset, up) if preload("res://world/water.gd").unified else up
	var target: float = clampf((held - GONE_M) / FADE_SPAN_M, 0.0, 1.0)
	var was: float = float(player_node.get_meta("close_seen", 1.0))
	var seen: float = move_toward(was, target, 8.0 * spring.get_process_delta_time())
	if seen < 1.0 or was < 1.0:
		player_node.set_meta("close_seen", seen)
		fade(player_node, spring, seen)

static func held_length(held: float, length: float) -> float:
	return clampf(held, length - GAP_M, length)

## seen 0 = 안 보임, 1 = 원래대로. 몸, 옷, 가방, 손에 든 것이 모두 같은 값을 쓴다
static func fade(player_node: Node, spring: Node, seen: float) -> void:
	# 알파 해시는 점을 버릴 뿐 섞지 않는다. 남는 점의 비율이 seen 에 가깝게 거듭제곱으로 편다(perf/fade_shadow 로 잼)
	var alpha: float = pow(clampf(seen, 0.0, 1.0), 0.6)
	for found: Node in player_node.find_children("*", "MeshInstance3D", true, false):
		if not is_instance_valid(found):  # 앞에서 지운 쌍둥이
			continue
		var mesh := found as MeshInstance3D
		if mesh.has_meta("close_twin") or mesh.mesh == null or (spring != null and spring.is_ancestor_of(mesh)):
			continue
		if seen >= 1.0:
			_unfade(mesh)
			continue
		if not mesh.has_meta("close_saved"):
			_start_fade(mesh)
		var saved: Dictionary = mesh.get_meta("close_saved")
		for mat: StandardMaterial3D in saved["faded"]:
			mat.albedo_color.a = float(mat.get_meta("close_alpha", 1.0)) * alpha
		var twin: MeshInstance3D = saved.get("twin")
		if twin != null:
			twin.visible = mesh.visible

## 처음 옅어질 때 한 번: 그림자만 드리우는 쌍둥이를 두고, 본래 것에는 옅어지는 재질 사본을 입힌다
static func _start_fade(mesh: MeshInstance3D) -> void:
	var saved := {"whole": mesh.material_override, "shadow": mesh.cast_shadow, "surfaces": [], "faded": []}
	var sources: Array = []
	for i: int in mesh.mesh.get_surface_count():
		saved["surfaces"].append(mesh.get_surface_override_material(i))
		sources.append(mesh.get_active_material(i))
	if mesh.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
		var twin := mesh.duplicate(0) as MeshInstance3D
		twin.set_meta("close_twin", true)
		twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		mesh.get_parent().add_child(twin)
		saved["twin"] = twin
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.material_override = null
	for i: int in sources.size():
		var source := sources[i] as StandardMaterial3D
		if source == null:
			mesh.set_surface_override_material(i, sources[i])
			continue
		if not source.has_meta("close_copy"):  # 재질마다 한 번만 만든다
			var copy := source.duplicate() as StandardMaterial3D
			copy.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
			copy.set_meta("close_alpha", source.albedo_color.a)
			source.set_meta("close_copy", copy)
		mesh.set_surface_override_material(i, source.get_meta("close_copy"))
		saved["faded"].append(source.get_meta("close_copy"))
	mesh.set_meta("close_saved", saved)

static func _unfade(mesh: MeshInstance3D) -> void:
	if not mesh.has_meta("close_saved"):
		return
	var saved: Dictionary = mesh.get_meta("close_saved")
	for i: int in (saved["surfaces"] as Array).size():
		mesh.set_surface_override_material(i, saved["surfaces"][i])
	mesh.material_override = saved["whole"]
	mesh.cast_shadow = saved["shadow"]
	var twin: MeshInstance3D = saved.get("twin")
	if twin != null:
		twin.free()
	mesh.remove_meta("close_saved")
