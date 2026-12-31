# file: play/gaze.gd
extends RefCounted


func _fail(host: Variant) -> Array:
	host.set_meta("watch_seconds", 0.0)
	return []


func gate(host: Variant, targets: Array, views: Dictionary) -> Array:
	var player: Variant = host._player
	var sim: Variant = host._sim
	if player == null or sim == null or not host.has_meta("case"):
		return targets

	var case_obj: Variant = host.get_meta("case")
	var state: Dictionary = case_obj.get_state()
	var actor: String = str(state.get("actor", ""))

	if int(state.get("count", 0)) < 2:
		return _fail(host)

	var found: Dictionary = {}
	for row: Variant in targets:
		if row is Dictionary and row.get("agent_id") is int and row["agent_id"] >= 0 and str(row["agent_id"]) == actor:
			found = row
			break
	if found.is_empty():
		return _fail(host)

	var view: Node3D = views.get(actor) as Node3D
	if view == null or not view.is_visible_in_tree():
		return _fail(host)

	var camera: Camera3D = player.get_node_or_null("SpringArm3D/Camera3D") as Camera3D
	if camera == null:
		return _fail(host)

	if player.global_position.distance_to(view.global_position) > 8.0:
		return _fail(host)

	var forward: Vector3 = -camera.global_transform.basis.z
	var to_view: Vector3 = view.global_position - camera.global_position
	if forward.angle_to(to_view) > deg_to_rad(15.0):
		return _fail(host)

	# 발끝이 아니라 몸통을 겨눈다(발은 땅에 딱 붙어 있다)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		camera.global_position, view.global_position + Vector3.UP * 0.25, 1, [player.get_rid()])
	var hit: Dictionary = player.get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var collider: Variant = hit["collider"]
		if collider is Node and collider != view and not view.is_ancestor_of(collider as Node):
			return _fail(host)

	var seconds: float = float(host.get_meta("watch_seconds", 0.0)) + float(host.get_meta("watch_delta", 0.0))
	host.set_meta("watch_seconds", seconds)
	if seconds >= 1.0:
		return [found]
	return []

