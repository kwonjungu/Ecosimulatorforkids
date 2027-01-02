# file: scenes/motion_ripple.gd
extends RefCounted

const LIFE_SEC: float = 1.2
const MAX_RIPPLES: int = 24
const MIN_DEPTH_M: float = 0.05
const MOVE_M: float = 0.15
const RADIUS_MIN_M: float = 0.2
const RADIUS_MAX_M: float = 1.2
const ROOT_NAME: String = "MotionRippleRoot"
const ROOT_META: String = "motion_ripple_root"
const STATE_META: String = "motion_ripple_state"
const FISH_RING_M: float = 0.24      # 반지름. 지름이 몸길이(0.2m)의 2.4배
const FISH_RING_SEC: float = 1.1
const FISH_TURN_RAD: float = 0.7     # 0.3초 안에 이만큼 꺾으면 물낯이 인다
var _fx: Object = null               # 주인공 물보라(render/water_fx.gd). 있으면 그 부드러운 고리를 쓴다


## 불러온 뒤: 옛 자리의 물결을 지우고, 옛 자리에서 걸어온 것으로 보지 않는다
func reset(host: Variant) -> void:
	if not (host is Node):
		return
	var root: Node = (host as Node).get_node_or_null(ROOT_NAME)
	if root != null:
		for ring: Node in root.get_children():
			ring.free()
	if (host as Node).has_meta(STATE_META):
		(host as Node).remove_meta(STATE_META)


func tick(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Object) or not is_instance_valid(host) or not (host is Node3D):
		return {"ok": false}
	if not is_finite(delta) or delta < 0.0:
		return {"ok": false}
	var host_node: Node3D = host as Node3D
	var player_value: Variant = host_node.get("_player")
	var world_value: Variant = host_node.get("_world")
	var sim_value: Variant = host_node.get("_sim")
	if player_value == null or not (player_value is Node3D) or not is_instance_valid(player_value):
		return {"ok": false}
	if world_value == null or not (world_value is Object) or not is_instance_valid(world_value):
		return {"ok": false}
	if not (world_value as Object).has_method("water_at"):
		return {"ok": false}
	if sim_value == null or not (sim_value is Object) or not is_instance_valid(sim_value):
		return {"ok": false}
	var sim: Object = sim_value as Object
	if not sim.has_method("get_total_minutes") or not sim.has_method("get_weather"):
		return {"ok": false}
	var minute_value: Variant = sim.call("get_total_minutes")
	if not _is_number(minute_value):
		return {"ok": false}
	var minute: int = int(float(minute_value))
	var weather: Dictionary = {}
	var weather_value: Variant = sim.call("get_weather")
	if weather_value is Dictionary:
		weather = weather_value as Dictionary
	var player: Node3D = player_value as Node3D
	var root: Node3D = _ensure_root(host_node)
	if root == null:
		return {"ok": false}
	_age_ripples(root, delta)
	_fx = host_node.get_meta("water_fx") if host_node.has_meta("water_fx") else null
	var species: Dictionary = {}
	if host_node.has_meta("animal_renderer"):
		var known: Variant = (host_node.get_meta("animal_renderer") as Object).get("_species")
		if known is Dictionary:
			species = known
	var state: Dictionary = {}
	if host_node.has_meta(STATE_META):
		var state_value: Variant = host_node.get_meta(STATE_META)
		if state_value is Dictionary:
			state = state_value as Dictionary
	var animals_last: Dictionary = {}
	var animals_value: Variant = state.get("animals", null)
	if animals_value is Dictionary:
		animals_last = animals_value as Dictionary
	var spawned: int = 0
	var player_xz: Vector2 = Vector2(player.position.x, player.position.z)
	var player_surface: float = player.position.y
	var player_water_value: Variant = world_value.water_at(player_xz, minute, weather)
	if player_water_value is Dictionary:
		var player_surface_value: Variant = (player_water_value as Dictionary).get("surface_y", player.position.y)
		if _is_number(player_surface_value):
			player_surface = float(player_surface_value)
	var player_result: Array = [0, null]
	# 주인공의 물결은 발 닿음을 보는 motion_wade가 있으면 거기서 낸다
	if not host_node.has_meta("water_fx") and player.position.y <= player_surface + 0.5:
		player_result = _step_actor(world_value, root, player_xz, state.get("player_xz", null), minute, weather)
	spawned += int(player_result[0])
	var player_anchor: Variant = player_result[1]
	var views: Dictionary = {}
	if host_node.has_meta("animal_views"):
		var views_value: Variant = host_node.get_meta("animal_views")
		if views_value is Dictionary:
			views = views_value as Dictionary
	var new_animals: Dictionary = {}
	var fish_last: Dictionary = state.get("fish", {})
	var fish_next: Dictionary = {}
	for key_value: Variant in views.keys():
		var view_value: Variant = views.get(key_value, null)
		if view_value == null or not (view_value is Node3D) or not is_instance_valid(view_value):
			continue
		var view_node: Node3D = view_value as Node3D
		var animal_xz: Vector2 = Vector2(view_node.position.x, view_node.position.z)
		if not _finite_vec2(animal_xz):
			continue
		if _fx != null and str(species.get(str(key_value), "")) == "A04":
			# 물고기는 헤엄만으로는 고리를 안 남긴다. 물낯 바로 밑에서 꺾거나 튈 때만
			var turned: Array = _fish_turn(view_node, fish_last.get(str(key_value), {}), delta)
			fish_next[str(key_value)] = turned[1]
			spawned += int(turned[0])
			continue
		var animal_surface: float = view_node.position.y
		var animal_water_value: Variant = world_value.water_at(animal_xz, minute, weather)
		if animal_water_value is Dictionary:
			var animal_surface_value: Variant = (animal_water_value as Dictionary).get("surface_y", view_node.position.y)
			if _is_number(animal_surface_value):
				animal_surface = float(animal_surface_value)
		if view_node.position.y > animal_surface + 0.5:
			continue
		var key: String = str(key_value)
		var result: Array = _step_actor(world_value, root, animal_xz, animals_last.get(key, null), minute, weather)
		spawned += int(result[0])
		var new_anchor: Variant = result[1]
		if new_anchor is Vector2:
			new_animals[key] = new_anchor
	var new_state: Dictionary = {"animals": new_animals, "fish": fish_next}
	if player_anchor is Vector2:
		new_state["player_xz"] = player_anchor
	host_node.set_meta(STATE_META, new_state)
	return {"ok": true, "ripples": _live_count(root), "spawned": spawned}

func _step_actor(world_value: Variant, root: Node3D, xz: Vector2, anchor_value: Variant, minute: int, weather: Dictionary) -> Array:
	if not _finite_vec2(xz):
		return [0, anchor_value]
	if not (anchor_value is Vector2):
		return [0, xz]
	var anchor: Vector2 = anchor_value as Vector2
	if not _finite_vec2(anchor):
		return [0, xz]
	if xz.distance_to(anchor) <= MOVE_M:
		return [0, anchor]
	if xz.distance_to(anchor) > 2.0:
		return [0, xz]
	var water_value: Variant = world_value.water_at(xz, minute, weather)
	if not (water_value is Dictionary):
		return [0, xz]
	var water: Dictionary = water_value as Dictionary
	var depth_value: Variant = water.get("depth", 0.0)
	if not _is_number(depth_value):
		return [0, xz]
	if float(depth_value) <= MIN_DEPTH_M:
		return [0, xz]
	var surface_value: Variant = water.get("surface_y", NAN)
	if not _is_number(surface_value):
		return [0, xz]
	if _live_count(root) >= MAX_RIPPLES:
		return [0, anchor]
	_spawn(root, xz, float(surface_value))
	return [1, xz]

func _fish_turn(fish: Node3D, last: Dictionary, delta: float) -> Array:
	var ahead := Vector2(-fish.basis.z.x, -fish.basis.z.z).normalized()
	var from: Vector2 = last.get("from", ahead)
	var since: float = float(last.get("since", 0.0)) + delta
	var rings: Array = []
	for age: float in last.get("rings", []):
		if age + delta < FISH_RING_SEC:
			rings.append(age + delta)
	var made: int = 0
	var resting: bool = str(fish.get("_current_clip")) == "sleep"
	if not resting and rings.size() < 2 and (rings.is_empty() or rings[-1] > 0.35) and absf(from.angle_to(ahead)) > FISH_TURN_RAD:
		_fx.call("ring_at", fish.position + Vector3(0.0, 0.035, 0.0), 0.05, FISH_RING_M, FISH_RING_SEC, 0.9)
		rings.append(0.0)
		made = 1
		from = ahead
		since = 0.0
	elif since > 0.3:
		from = ahead
		since = 0.0
	return [made, {"from": from, "since": since, "rings": rings}]

func _ensure_root(host_node: Node3D) -> Node3D:
	if host_node.has_meta(ROOT_META):
		var existing_value: Variant = host_node.get_meta(ROOT_META)
		if existing_value is Node3D and is_instance_valid(existing_value):
			var existing: Node3D = existing_value as Node3D
			if existing.get_parent() == host_node:
				return existing
	var named_node: Node = host_node.get_node_or_null(ROOT_NAME)
	if named_node is Node3D:
		host_node.set_meta(ROOT_META, named_node)
		return named_node as Node3D
	var root: Node3D = Node3D.new()
	root.name = ROOT_NAME
	root.position = Vector3.ZERO
	host_node.add_child(root)
	host_node.set_meta(ROOT_META, root)
	return root


func _age_ripples(root: Node3D, delta: float) -> void:
	for child_value: Node in root.get_children():
		if not (child_value is MeshInstance3D):
			continue
		var inst: MeshInstance3D = child_value as MeshInstance3D
		if not inst.has_meta("motion_ripple") or not bool(inst.get_meta("motion_ripple")):
			continue
		var age: float = 0.0
		if inst.has_meta("motion_ripple_age"):
			var age_value: Variant = inst.get_meta("motion_ripple_age")
			if _is_number(age_value):
				age = float(age_value)
		age += delta
		if age >= LIFE_SEC:
			inst.free()
			continue
		var frac: float = clampf(age / LIFE_SEC, 0.0, 1.0)
		var radius: float = lerpf(RADIUS_MIN_M, RADIUS_MAX_M, frac)
		inst.scale = Vector3(radius, 1.0, radius)
		inst.set_meta("motion_ripple_age", age)
		var mat_value: Variant = inst.material_override
		if mat_value is StandardMaterial3D:
			var mat: StandardMaterial3D = mat_value as StandardMaterial3D
			var col: Color = mat.albedo_color
			col.a = 0.20 * (1.0 - frac) * (1.0 - frac)
			mat.albedo_color = col

func _live_count(root: Node3D) -> int:
	var count: int = 0
	for child_value: Node in root.get_children():
		if child_value is MeshInstance3D and child_value.has_meta("motion_ripple") and bool(child_value.get_meta("motion_ripple")):
			count += 1
	return count


func _spawn(root: Node3D, xz: Vector2, surface_y: float) -> void:
	if _fx != null:
		_fx.call("ring_at", Vector3(xz.x, surface_y, xz.y), 0.05, FISH_RING_M, 1.0, 0.8)
		return
	var inst: MeshInstance3D = MeshInstance3D.new()
	inst.name = "MotionRipple"
	inst.mesh = _ring_mesh()
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(0.62, 0.74, 0.82, 0.20)
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.position = Vector3(xz.x, surface_y + 0.01, xz.y)
	inst.scale = Vector3(RADIUS_MIN_M, 1.0, RADIUS_MIN_M)
	inst.set_meta("motion_ripple", true)
	inst.set_meta("motion_ripple_age", 0.0)
	root.add_child(inst)

func _ring_mesh() -> ArrayMesh:
	var segments: int = 32
	var inner: float = 0.94
	var outer: float = 1.0
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var indices: PackedInt32Array = PackedInt32Array()
	for i: int in segments:
		var a0: float = TAU * float(i) / float(segments)
		var a1: float = TAU * float(i + 1) / float(segments)
		verts.append(Vector3(cos(a0) * inner, 0.0, sin(a0) * inner))
		verts.append(Vector3(cos(a0) * outer, 0.0, sin(a0) * outer))
		verts.append(Vector3(cos(a1) * inner, 0.0, sin(a1) * inner))
		verts.append(Vector3(cos(a1) * outer, 0.0, sin(a1) * outer))
		for _n: int in 4:
			normals.append(Vector3.UP)
		var b: int = i * 4
		indices.append(b)
		indices.append(b + 1)
		indices.append(b + 2)
		indices.append(b + 2)
		indices.append(b + 1)
		indices.append(b + 3)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _is_number(value: Variant) -> bool:
	if value is int or value is float:
		return is_finite(float(value))
	return false


func _finite_vec2(value: Vector2) -> bool:
	return is_finite(value.x) and is_finite(value.y)
