# file: play/field_sight.gd
extends RefCounted


func watch(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Object):
		return {"ok": false}
	var sim: Variant = (host as Object).get("_sim")
	if sim == null:
		return {"ok": false}
	var player: Variant = (host as Object).get("_player")
	if player == null or not (player is Object):
		return {"ok": false}
	var camera: Camera3D = (player as Object).get_node_or_null("SpringArm3D/Camera3D") as Camera3D
	if camera == null:
		return {"ok": false}
	var now: int = int(sim.get_total_minutes())
	var views: Variant = (host as Object).get_meta("animal_views") if (host as Object).has_meta("animal_views") else {}
	if not (views is Dictionary):
		views = {}
	var species_map: Dictionary = {}
	var renderer: Variant = (host as Object).get_meta("animal_renderer") if (host as Object).has_meta("animal_renderer") else null
	if renderer is Object:
		var raw_species: Variant = (renderer as Object).get("_species")
		if raw_species is Dictionary:
			species_map = raw_species
	var seconds: Variant = (host as Object).get_meta("field_sight_seconds") if (host as Object).has_meta("field_sight_seconds") else {}
	if not (seconds is Dictionary):
		seconds = {}
	var recorded: Variant = (host as Object).get_meta("field_sight_recorded") if (host as Object).has_meta("field_sight_recorded") else {}
	if not (recorded is Dictionary):
		recorded = {}
	var recorded_now: Array = []
	var player_pos: Vector3 = (player as Object).get("global_position")
	var cam_pos: Vector3 = camera.global_position
	var forward: Vector3 = -camera.global_transform.basis.z
	for key in views.keys():
		var node: Variant = views[key]
		var k: String = str(key)
		if not is_instance_valid(node) or not (node is Node3D):
			seconds[k] = 0.0
			continue
		var node3d: Node3D = node as Node3D
		if not node3d.is_visible_in_tree():
			seconds[k] = 0.0
			continue
		var species_id: String = str(species_map.get(k, ""))
		if species_id == "" or species_id == "A06":
			seconds[k] = 0.0
			continue
		if player_pos.distance_to(node3d.global_position) > 8.0:
			seconds[k] = 0.0
			continue
		if not camera.is_position_in_frustum(node3d.global_position):
			seconds[k] = 0.0
			continue
		var to_node: Vector3 = node3d.global_position - cam_pos
		if forward.angle_to(to_node) > deg_to_rad(15.0):
			seconds[k] = 0.0
			continue
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(cam_pos, node3d.global_position, 1, [(player as Object).get_rid()])
		var hit: Dictionary = (player as Object).get_world_3d().direct_space_state.intersect_ray(query)
		var blocked: bool = false
		if not hit.is_empty():
			var collider: Variant = hit.get("collider", null)
			if collider is Node:
				var collider_node: Node = collider as Node
				if collider_node != node3d and not node3d.is_ancestor_of(collider_node):
					blocked = true
		if blocked:
			seconds[k] = 0.0
			continue
		var total: float = float(seconds.get(k, 0.0)) + delta
		seconds[k] = total
		if total < 1.0:
			continue
		if recorded.has(k) and now - int(recorded[k]) < 60:
			continue
		var result: Variant = sim.observe_species(species_id, Vector2(node3d.global_position.x, node3d.global_position.z))
		if result is Dictionary and bool((result as Dictionary).get("ok", false)):
			recorded[k] = now
			seconds[k] = 0.0
			recorded_now.append(species_id)
	for k in seconds.keys().duplicate():
		if not views.has(k):
			seconds.erase(k)
	(host as Object).set_meta("field_sight_seconds", seconds)
	(host as Object).set_meta("field_sight_recorded", recorded)
	return {"ok": true, "recorded": recorded_now}

