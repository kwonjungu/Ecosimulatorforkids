# file: player/camera_zoom.gd
extends Node

const MIN_DISTANCE: float = 2.5
const MAX_DISTANCE: float = 8.0
const STEP_DISTANCE: float = 0.5
const DEFAULT_DISTANCE: float = 4.5
const META_NAME: String = "camera_zoom_distance"
const CABIN_FLOOR_PATH: String = "SettlementRoot/LM_settlement/Foundation/CabinFloor"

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
		final_length = minf(chosen, limit)
	spring.spring_length = final_length
	return {"ok": true, "distance": chosen, "inside": inside, "spring_length": spring.spring_length}
