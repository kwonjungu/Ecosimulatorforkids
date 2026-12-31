# file: render/shore_gulls.gd
extends RefCounted

static func build(dock: Node3D) -> Dictionary:
	if dock == null or not dock.has_meta("length_m") or not dock.has_meta("deck_y"):
		return {"ok": false}
	var length: float = dock.get_meta("length_m")
	var intervals: int = ceili(length / 2.5)
	if intervals < 2:
		return {"ok": false}
	var old: Node = dock.get_node_or_null("ShoreGulls")
	if old != null:
		dock.remove_child(old)
		old.free()
	var holder := Node3D.new()
	holder.name = "ShoreGulls"
	dock.add_child(holder)
	var top: float = float(dock.get_meta("deck_y")) + 0.95
	var seats: Array = [[intervals, -1.08, 0.4], [intervals - 1, 1.08, -1.9], [intervals - 2, -1.08, 2.6]]
	for n: int in 3:
		var gull := _gull()
		gull.name = "Gull_%d" % n
		gull.position = Vector3(seats[n][1], top, minf(seats[n][0] * 2.5, length))
		gull.rotation.y = seats[n][2]
		holder.add_child(gull)
	return {"ok": true, "count": 3}

static func _paint(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.9
	return mat

static func _part(gull: Node3D, label: String, mesh: Mesh, at: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = label
	mi.mesh = mesh
	mi.position = at
	mi.scale = size
	mi.material_override = mat
	gull.add_child(mi)
	return mi

static func _gull() -> Node3D:
	var gull := Node3D.new()
	var ball := SphereMesh.new()
	ball.radius = 0.5
	ball.height = 1.0
	var white := _paint(Color(0.93, 0.93, 0.91))
	var grey := _paint(Color(0.52, 0.55, 0.60))
	var orange := _paint(Color(0.92, 0.66, 0.16))
	_part(gull, "Body", ball, Vector3(0.0, 0.16, 0.0), Vector3(0.34, 0.17, 0.15), white)
	_part(gull, "Head", ball, Vector3(0.15, 0.27, 0.0), Vector3(0.11, 0.10, 0.09), white)
	_part(gull, "WingL", ball, Vector3(-0.05, 0.18, -0.065), Vector3(0.34, 0.10, 0.04), grey)
	_part(gull, "WingR", ball, Vector3(-0.05, 0.18, 0.065), Vector3(0.34, 0.10, 0.04), grey)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.018
	cone.height = 0.08
	var beak := _part(gull, "Beak", cone, Vector3(0.23, 0.265, 0.0), Vector3.ONE, orange)
	beak.rotation.z = -PI * 0.5
	var leg := CylinderMesh.new()
	leg.top_radius = 0.01
	leg.bottom_radius = 0.01
	leg.height = 0.1
	_part(gull, "LegL", leg, Vector3(0.0, 0.05, -0.03), Vector3.ONE, orange)
	_part(gull, "LegR", leg, Vector3(0.0, 0.05, 0.03), Vector3.ONE, orange)
	return gull


const SKIP_DISTANCE_M: float = 60.0
const LEAVE_DISTANCE_M: float = 25.0
const WALK_RADIUS_M: float = 6.0
const RUN_RADIUS_M: float = 11.0
const RUN_SPEED_MPS: float = 4.4
const PRE_ALERT_SEC: float = 0.5
const TAKEOFF_MIN_DELAY: float = 0.1
const TAKEOFF_MAX_DELAY: float = 0.55
const RETURN_MIN_DELAY: float = 21.0
const RETURN_MAX_DELAY: float = 33.0
const FLY_SPEED_MPS: float = 9.0
const FLY_START_SPEED_MPS: float = 2.5
const FLY_ACCEL_MPS2: float = 4.0
const RETURN_SPEED_MPS: float = 14.0
const MAX_SPEED_MPS: float = 30.0
const SOAR_AWAY_M: float = 35.0
const SOAR_UP_M: float = 16.0
const TURN_RATE: float = 3.5
const HEAD_TURN_LIMIT: float = 1.0
const FLAP_RATE: float = 18.0
const FLAP_ANGLE: float = 0.75
const MODE_SIT: int = 0
const MODE_WAIT: int = 1
const MODE_FLY: int = 2
const MODE_RETURN: int = 3


static func update(host: Node, player_pos: Vector3, player_speed: float, delta: float) -> void:
	if host == null:
		return
	var holder: Node3D = _holder_of(host)
	if holder == null:
		return
	var holder_xf: Transform3D = _world_transform(holder)
	var dock_dx: float = holder_xf.origin.x - player_pos.x
	var dock_dz: float = holder_xf.origin.z - player_pos.z
	if dock_dx * dock_dx + dock_dz * dock_dz > SKIP_DISTANCE_M * SKIP_DISTANCE_M:
		holder.set_meta("shore_gull_was_far", true)
		return
	var was_far: bool = bool(holder.get_meta("shore_gull_was_far", false))
	if was_far:
		holder.set_meta("shore_gull_was_far", false)
	var dt: float = delta if is_finite(delta) and delta > 0.0 else 0.0
	var speed: float = player_speed if is_finite(player_speed) and player_speed > 0.0 else 0.0
	var trigger: float = RUN_RADIUS_M if speed >= RUN_SPEED_MPS else WALK_RADIUS_M
	var alert: float = trigger + speed * PRE_ALERT_SEC
	var local_player: Vector3 = holder_xf.affine_inverse() * player_pos
	var gulls: Array = holder.get_children()
	var count: int = gulls.size()
	var group_close: bool = false
	for index: int in count:
		var other: Node3D = gulls[index] as Node3D
		if other == null:
			continue
		var other_world: Vector3 = holder_xf * other.position
		var ox: float = other_world.x - player_pos.x
		var oz: float = other_world.z - player_pos.z
		if ox * ox + oz * oz <= trigger * trigger:
			group_close = true
			break
	for index: int in count:
		var gull: Node3D = gulls[index] as Node3D
		if gull == null:
			continue
		var state: Dictionary = _gull_state(gull, index, count)
		_step_gull(gull, state, holder_xf, local_player, player_pos, dt, group_close, alert, was_far)


static func _holder_of(host: Node) -> Node3D:
	if host.has_meta("shore_gulls_ref"):
		var cached: Variant = host.get_meta("shore_gulls_ref")
		if cached is bool and not bool(cached):
			return null
		if cached is WeakRef:
			var existing: Node3D = (cached as WeakRef).get_ref() as Node3D
			if existing != null and is_instance_valid(existing):
				return existing
	var holder: Node3D = null
	if host is Node3D and String(host.name) == "ShoreGulls":
		holder = host as Node3D
	else:
		var found: Node = host.find_child("ShoreGulls", true, false)
		if found is Node3D:
			holder = found as Node3D
	if holder == null:
		host.set_meta("shore_gulls_ref", false)
		return null
	host.set_meta("shore_gulls_ref", weakref(holder))
	return holder


static func _world_transform(node: Node3D) -> Transform3D:
	var xf: Transform3D = node.transform
	var parent: Node = node.get_parent()
	while parent is Node3D:
		xf = (parent as Node3D).transform * xf
		parent = parent.get_parent()
	return xf


static func _gull_state(gull: Node3D, index: int, count: int) -> Dictionary:
	if gull.has_meta("shore_gull_state"):
		var stored: Variant = gull.get_meta("shore_gull_state")
		if stored is Dictionary:
			return stored as Dictionary
	var frac: float = 0.0 if count <= 1 else float(index) / float(count - 1)
	var state: Dictionary = {
		"home_pos": gull.position,
		"home_yaw": gull.rotation.y,
		"mode": MODE_SIT,
		"wait": 0.0,
		"air_time": 0.0,
		"away_time": 0.0,
		"away_started": false,
		"takeoff_delay": lerpf(TAKEOFF_MIN_DELAY, TAKEOFF_MAX_DELAY, frac),
		"return_delay": lerpf(RETURN_MIN_DELAY, RETURN_MAX_DELAY, frac),
		"target": Vector3.ZERO,
		"fly_yaw": gull.rotation.y,
		"head": gull.get_node_or_null("Head") as Node3D,
		"wing_l": gull.get_node_or_null("WingL") as Node3D,
		"wing_r": gull.get_node_or_null("WingR") as Node3D
	}
	gull.set_meta("shore_gull_state", state)
	return state


static func _step_gull(gull: Node3D, state: Dictionary, holder_xf: Transform3D, local_player: Vector3, player_pos: Vector3, dt: float, group_close: bool, alert: float, was_far: bool) -> void:
	var home_pos: Vector3 = state.get("home_pos", gull.position)
	var home_yaw: float = float(state.get("home_yaw", gull.rotation.y))
	var mode: int = int(state.get("mode", MODE_SIT))
	var head: Node3D = state.get("head", null) as Node3D
	var gull_world: Vector3 = holder_xf * gull.position
	var dx: float = gull_world.x - player_pos.x
	var dz: float = gull_world.z - player_pos.z
	var dist_sq: float = dx * dx + dz * dz
	var home_world: Vector3 = holder_xf * home_pos
	var hx: float = home_world.x - player_pos.x
	var hz: float = home_world.z - player_pos.z
	var leave_sq: float = hx * hx + hz * hz
	if mode == MODE_SIT:
		if group_close:
			state["mode"] = MODE_WAIT
			state["wait"] = float(state.get("takeoff_delay", TAKEOFF_MIN_DELAY))
			_turn_toward_player(gull, head, local_player, home_yaw, dt, true)
			return
		_turn_toward_player(gull, head, local_player, home_yaw, dt, dist_sq <= alert * alert)
		return
	if mode == MODE_WAIT:
		_turn_toward_player(gull, head, local_player, home_yaw, dt, true)
		var remaining: float = float(state.get("wait", 0.0)) - dt
		if remaining > 0.0:
			state["wait"] = remaining
			return
		state["wait"] = 0.0
		var away: Vector3 = Vector3(home_pos.x - local_player.x, 0.0, home_pos.z - local_player.z)
		if away.length_squared() < 0.000001:
			away = Vector3(cos(home_yaw), 0.0, -sin(home_yaw))
		away = away.normalized()
		state["target"] = home_pos + away * SOAR_AWAY_M + Vector3.UP * SOAR_UP_M
		state["fly_yaw"] = atan2(-away.z, away.x)
		state["mode"] = MODE_FLY
		state["air_time"] = 0.0
		state["away_time"] = 0.0
		state["away_started"] = false
		return
	if mode == MODE_FLY:
		var air_time: float = float(state.get("air_time", 0.0)) + dt
		state["air_time"] = air_time
		var target: Vector3 = state.get("target", home_pos)
		var to_target: Vector3 = target - gull.position
		var dist3: float = to_target.length()
		var fly_speed: float = minf(FLY_SPEED_MPS, FLY_START_SPEED_MPS + air_time * FLY_ACCEL_MPS2)
		var step: float = minf(dist3, minf(fly_speed * dt, MAX_SPEED_MPS * dt))
		if dist3 > 0.000001 and step > 0.0:
			gull.position += to_target / dist3 * step
		var fly_yaw: float = float(state.get("fly_yaw", home_yaw))
		var target_yaw: float = fly_yaw
		if absf(to_target.x) + absf(to_target.z) > 0.001:
			target_yaw = atan2(-to_target.z, to_target.x)
		_turn_toward_yaw(gull, head, target_yaw, dt)
		_flap(state, air_time)
		if leave_sq > LEAVE_DISTANCE_M * LEAVE_DISTANCE_M or was_far:
			state["away_started"] = true
		if bool(state.get("away_started", false)):
			var away_time: float = float(state.get("away_time", 0.0)) + dt
			state["away_time"] = away_time
			if away_time >= float(state.get("return_delay", RETURN_MIN_DELAY)):
				state["mode"] = MODE_RETURN
		return
	if group_close:
		state["mode"] = MODE_FLY
		state["away_time"] = 0.0
		state["away_started"] = false
		return
	var home_vec: Vector3 = home_pos - gull.position
	var home_dist: float = home_vec.length()
	var return_step: float = minf(home_dist, minf(RETURN_SPEED_MPS * dt, MAX_SPEED_MPS * dt))
	if home_dist <= 0.000001 or return_step >= home_dist - 0.000001:
		gull.position = home_pos
		gull.rotation.y = home_yaw
		if head != null and is_instance_valid(head):
			head.rotation.y = 0.0
			var beak := gull.get_node_or_null("Beak") as Node3D
			if beak != null:
				beak.position = head.position + Vector3(0.08, -0.005, 0.0)
				beak.rotation.y = 0.0
		_flap(state, 0.0)
		state["mode"] = MODE_SIT
		state["wait"] = 0.0
		state["air_time"] = 0.0
		state["away_time"] = 0.0
		state["away_started"] = false
		return
	gull.position += home_vec / home_dist * return_step
	var land_yaw: float = atan2(-home_vec.z, home_vec.x)
	_turn_toward_yaw(gull, head, land_yaw, dt)
	var land_time: float = float(state.get("air_time", 0.0)) + dt
	state["air_time"] = land_time
	_flap(state, land_time)

static func _turn_toward_player(gull: Node3D, head: Node3D, local_player: Vector3, home_yaw: float, dt: float, alert: bool) -> void:
	if not alert:
		_turn_toward_yaw(gull, head, home_yaw, dt)
		return
	var dx: float = local_player.x - gull.position.x
	var dz: float = local_player.z - gull.position.z
	if dx * dx + dz * dz < 0.000001:
		_turn_toward_yaw(gull, head, home_yaw, dt)
		return
	_turn_toward_yaw(gull, head, atan2(-dz, dx), dt)


static func _turn_toward_yaw(gull: Node3D, head: Node3D, target_yaw: float, dt: float) -> void:
	var factor: float = 1.0 - exp(-TURN_RATE * dt)
	var next_yaw: float = lerp_angle(gull.rotation.y, target_yaw, factor)
	gull.rotation.y = next_yaw
	if head != null and is_instance_valid(head):
		var remain: float = angle_difference(next_yaw, target_yaw)
		var head_target: float = clampf(remain * 0.7, -HEAD_TURN_LIMIT, HEAD_TURN_LIMIT)
		head.rotation.y = lerp_angle(head.rotation.y, head_target, factor)
		var beak := gull.get_node_or_null("Beak") as Node3D
		if beak != null:
			beak.position = head.position + Vector3(0.08, -0.005, 0.0).rotated(Vector3.UP, head.rotation.y)
			beak.rotation.y = head.rotation.y

static func _flap(state: Dictionary, phase: float) -> void:
	var wing_l: Node3D = state.get("wing_l", null) as Node3D
	var wing_r: Node3D = state.get("wing_r", null) as Node3D
	var angle: float = sin(phase * FLAP_RATE) * FLAP_ANGLE if phase != 0.0 else 0.0
	if wing_l != null and is_instance_valid(wing_l):
		wing_l.rotation.x = angle
	if wing_r != null and is_instance_valid(wing_r):
		wing_r.rotation.x = -angle
