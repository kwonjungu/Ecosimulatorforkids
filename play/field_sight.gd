# file: play/field_sight.gd
extends RefCounted

const NAME_FAR := 14.0  # 이미 아는 동물은 더 멀리서도 이름이 나온다
const NAME_CONE := 0.314  # 18도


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
	var solved: bool = _solved(host as Object)
	var journal: Variant = sim.get_journal() if sim.has_method("get_journal") else null
	var names: Variant = (host as Object).get("_names")
	var look: Dictionary = {}
	var look_angle: float = INF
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
		if species_id == "":
			seconds[k] = 0.0
			continue
		var known: bool = journal != null and journal.has_method("has_discovered") and journal.has_discovered(species_id)
		var hunted: bool = species_id == "A06"  # 흔적으로 찾는 동물. 보기만 해서는 이름도 기록도 없다
		if hunted:
			known = solved
		var angle: float = forward.angle_to(node3d.global_position + Vector3.UP * 0.25 - cam_pos)
		if known and angle < minf(NAME_CONE, look_angle) and player_pos.distance_to(node3d.global_position) <= NAME_FAR and _clear(player, cam_pos, node3d):
			look_angle = angle
			look = {"at": node3d.global_position, "id": species_id, "known": true}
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
		var blocked: bool = not _clear(player, cam_pos, node3d)
		if blocked:
			seconds[k] = 0.0
			continue
		var total: float = float(seconds.get(k, 0.0)) + delta
		seconds[k] = total
		if not known and angle < look_angle:
			look_angle = angle
			look = {"at": node3d.global_position, "id": species_id, "known": false, "progress": total}
		if total < 1.0:
			continue
		if hunted:
			if not known and look.get("id", "") == species_id:
				look["stranger"] = true
			continue
		if recorded.has(k) and now - int(recorded[k]) < 60:
			continue
		var result: Variant = sim.observe_species(species_id, Vector2(node3d.global_position.x, node3d.global_position.z))
		if result is Dictionary and bool((result as Dictionary).get("ok", false)):
			recorded[k] = now
			seconds[k] = 0.0
			recorded_now.append(species_id)
			if bool((result as Dictionary).get("is_new", not known)):
				look_angle = -1.0
				look = {"at": node3d.global_position, "id": species_id, "known": true, "first": true}
	for k in seconds.keys().duplicate():
		if not views.has(k):
			seconds.erase(k)
	if not look.is_empty():
		look["name"] = str((names as Dictionary).get(look["id"], "")) if names is Dictionary else ""
		if look.has("stranger"):
			look["name"] = "낯선 동물"
			look["known"] = true
			look["sub"] = "발자국과 먹은 자국을 살피면 이름을 알 수 있다"
	preload("res://ui/sight_note.gd").show_look(host as Object, look, delta)
	(host as Object).set_meta("field_sight_seconds", seconds)
	(host as Object).set_meta("field_sight_recorded", recorded)
	return {"ok": true, "recorded": recorded_now}


## 흔적을 끝까지 따라가 이름을 알아낸 적이 있나
func _solved(host: Object) -> bool:
	# 사건에서 이미 이름을 알아냈으면(자국을 읽고 눈으로 확인) 이름표도 그 이름이다
	var case_obj: Variant = host.get_meta("case") if host.has_meta("case") else null
	if case_obj is Object and (case_obj as Object).has_method("get_state") and str((case_obj.call("get_state") as Dictionary).get("name", "")) != "":
		return true
	var book: Variant = host.get_meta("case_book") if host.has_meta("case_book") else null
	return book is Object and (book as Object).has_method("get_records") and not (book.call("get_records") as Array).is_empty()


## 발은 땅에 딱 붙어 있어 발끝을 겨누면 땅에 먼저 닿는다. 몸통까지 가리는 것이 없는지 본다
func _clear(player: Variant, from: Vector3, node3d: Node3D) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from, node3d.global_position + Vector3.UP * 0.25, 1, [(player as Object).get_rid()])
	var hit: Dictionary = (player as Object).get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty() or not (hit.get("collider", null) is Node):
		return true
	var collider: Node = hit["collider"]
	return collider == node3d or node3d.is_ancestor_of(collider)
