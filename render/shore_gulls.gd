# file: render/shore_gulls.gd
extends RefCounted

const GullMesh := preload("res://render/shore_gull_mesh.gd")
const HEAD_AT := Vector3(0.15, 0.27, 0.0)
const BEAK_FROM_HEAD := Vector3(0.08, -0.005, 0.0)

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

static func _part(under: Node3D, label: String, mesh: Mesh, at: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = label
	mi.mesh = mesh
	mi.position = at
	mi.material_override = mat
	under.add_child(mi)
	return mi

# white head and belly, grey folded wings with black tips, yellow bill, pink webbed feet (shapes from Blender)
static func _gull() -> Node3D:
	var gull := Node3D.new()
	var white := _paint(Color(0.92, 0.92, 0.90))
	var grey := _paint(Color(0.36, 0.39, 0.44))  # 괭이갈매기: 짙은 잿빛 등
	var black := _paint(Color(0.07, 0.07, 0.08))
	var yellow := _paint(Color(0.93, 0.70, 0.13))
	var shank := _paint(Color(0.86, 0.74, 0.22))
	var red := _paint(Color(0.78, 0.10, 0.06))
	var body := _part(gull, "Body", GullMesh.mesh("body"), Vector3.ZERO, white)
	_part(body, "Back", GullMesh.mesh("back"), Vector3.ZERO, grey)
	var head := _part(gull, "Head", GullMesh.mesh("head"), HEAD_AT, white)
	_part(head, "Eyes", GullMesh.mesh("eyes"), Vector3.ZERO, black)
	var bill := _part(gull, "Beak", GullMesh.mesh("beak"), HEAD_AT + BEAK_FROM_HEAD, yellow)
	bill.rotation.z = -PI * 0.5
	# 부리 끝의 검은 띠와 붉은 점, 꽁지의 검은 띠
	var reach: float = bill.mesh.get_aabb().end.y
	for tip: Array in [["BillBand", 0.62, 0.0078, black], ["BillTip", 0.86, 0.0056, red]]:
		var dot := SphereMesh.new()
		dot.radius = tip[2]
		dot.height = float(tip[2]) * 1.6
		_part(bill, tip[0], dot, Vector3(0.0, reach * float(tip[1]), 0.0), tip[3])
	var fan := SphereMesh.new()
	fan.radius = 0.5
	fan.height = 1.0
	_part(body, "TailBand", fan, Vector3(-0.148, 0.188, 0.0), black).scale = Vector3(0.030, 0.016, 0.044)
	for side: float in [-1.0, 1.0]:
		var letter: String = "L" if side < 0.0 else "R"
		var wing := _part(gull, "Wing" + letter, GullMesh.mesh("fold", side), Vector3(0.04, 0.19, 0.058 * side), grey)
		_part(wing, "Tip", GullMesh.mesh("fold_tip", side), Vector3.ZERO, black)
		_part(gull, "Leg" + letter, GullMesh.mesh("leg"), Vector3(0.0, 0.05, 0.03 * side), shank)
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
		if dist_sq > alert * alert:
			_idle(gull, state, head, dt)
		else:
			_head_home(gull, head)
		return
	if mode == MODE_WAIT:
		_turn_toward_player(gull, head, local_player, home_yaw, dt, true)
		_head_home(gull, head)
		var remaining: float = float(state.get("wait", 0.0)) - dt
		if remaining > 0.0:
			state["wait"] = remaining
			return
		state["wait"] = 0.0
		var away: Vector3 = Vector3(home_pos.x - local_player.x, 0.0, home_pos.z - local_player.z)
		if away.length_squared() < 0.000001:
			away = Vector3(cos(home_yaw), 0.0, -sin(home_yaw))
		away = away.normalized()
		_head_home(gull, head)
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
			head.rotation = Vector3.ZERO
			_place_beak(gull, head)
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
		_place_beak(gull, head)


static func _place_beak(gull: Node3D, head: Node3D) -> void:
	var beak := gull.get_node_or_null("Beak") as Node3D
	if beak != null:
		beak.position = head.position + head.basis * BEAK_FROM_HEAD
		beak.basis = head.basis * Basis(Vector3.BACK, -PI * 0.5)


static func _head_home(gull: Node3D, head: Node3D) -> void:
	if head == null or (head.position.is_equal_approx(HEAD_AT) and head.rotation.z == 0.0):
		return
	head.position = HEAD_AT
	head.rotation.z = 0.0
	_place_beak(gull, head)


## 말뚝에 앉아 쉴 때: 가끔 둘레를 보고, 가끔 고개를 뒤로 돌려 어깨 깃을 부리로 고른다
static func _idle(gull: Node3D, state: Dictionary, head: Node3D, dt: float) -> void:
	if head == null:
		return
	var left: float = float(state.get("idle_left", 1.0 + 2.3 * float(gull.get_index()))) - dt
	var act: String = state.get("idle_act", "look")
	var turn: float = float(state.get("idle_turn", 0.0))
	if left <= 0.0:
		var count: int = int(state.get("idle_count", gull.get_index())) + 1
		state["idle_count"] = count
		act = "preen" if count % 3 == 0 else "look"
		var side: float = -1.0 if count % 2 == 0 else 1.0
		turn = 2.4 * side if act == "preen" else side * (0.3 + 0.25 * float(count % 4))
		left = 3.2 if act == "preen" else 2.5 + float(count % 5)
	state["idle_left"] = left
	state["idle_act"] = act
	state["idle_turn"] = turn
	var deep: float = move_toward(float(state.get("idle_deep", 0.0)), 1.0 if act == "preen" and left > 0.5 else 0.0, 2.2 * dt)
	state["idle_deep"] = deep
	var yaw: float = move_toward(float(state.get("idle_yaw", 0.0)), turn, 3.5 * dt)
	state["idle_yaw"] = yaw
	var nibble: float = sin(left * 17.0) * 0.16 * deep
	head.rotation = Vector3(0.0, yaw, -0.75 * deep + nibble)
	# the head comes down and back over the shoulder while the bill works through the feathers
	head.position = HEAD_AT.lerp(Vector3(0.085, 0.245, signf(turn) * -0.045), deep)
	_place_beak(gull, head)


static func _flap(state: Dictionary, phase: float) -> void:
	var angle: float = sin(phase * FLAP_RATE) * FLAP_ANGLE if phase != 0.0 else 0.0
	for row: Array in [["wing_l", -1.0], ["wing_r", 1.0]]:
		var wing: MeshInstance3D = state.get(row[0], null) as MeshInstance3D
		if wing == null or not is_instance_valid(wing):
			continue
		var side: float = row[1]
		wing.rotation.x = -angle * side
		var kind: String = "open" if phase != 0.0 else "fold"
		wing.mesh = GullMesh.mesh(kind, side)
		var tip := wing.get_node_or_null("Tip") as MeshInstance3D
		if tip != null:
			tip.mesh = GullMesh.mesh(kind + "_tip", side)
