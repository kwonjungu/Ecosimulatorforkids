# file: scenes/main_tracking.gd
# move_out.py가 원래 함수를 글자 그대로 옮겼다. host는 부른 장면이다.
extends RefCounted

const Hints := preload("res://play/hints.gd")


func inspect_trail(host: Variant) -> Dictionary:
	if host._sim == null or host._player == null:
		return {"ok": false}
	if not host.has_meta("case") or not host.has_meta("notebook") or not host.has_meta("trail"):
		return {"ok": false}
	var as_ref: Callable = func(value: Variant) -> Variant: return value if value is RefCounted else null
	var as_dict: Callable = func(value: Variant) -> Variant: return value if value is Dictionary else null
	var case_obj: RefCounted = as_ref.call(host.get_meta("case")) as RefCounted
	var notebook: RefCounted = as_ref.call(host.get_meta("notebook")) as RefCounted
	var trail: RefCounted = as_ref.call(host.get_meta("trail")) as RefCounted
	if case_obj == null or notebook == null or trail == null:
		return {"ok": false}
	var state: Dictionary = as_dict.call(case_obj.get_state()) as Dictionary
	if state == null:
		return {"ok": false}
	var count: int = int(state.get("count", 0))
	var found: Dictionary = choose(host, state, trail)
	if found.is_empty(): return {"ok": false}
	var events: Array = found["events"]
	var fail_code: String = "자국은 다 살폈다" if count >= 3 else ""
	var ok: bool = false
	var picked: Dictionary = found["pick"]
	if count < 3 and events.is_empty():
		fail_code = "아직 밤송꼬리 흔적이 없다" if count == 0 else "이어진 발자국이 없다"
	elif count < 3 and picked.is_empty():
		fail_code = _why_not(events, host._player.position, found["facing"])
	elif count < 3:
		ok = bool(case_obj.inspect(picked, "P03"))
		if ok:
			host.set_meta("player_inspect", true)
			notebook.set_meta("trace_note", trail.describe(picked, events))
			_close_solved(host, case_obj)
		else:
			fail_code = "이어진 발자국이 없다"
	var journal: RefCounted = as_ref.call(host._sim.get_journal()) as RefCounted
	if journal == null:
		return {"ok": ok}
	var latest: Dictionary = as_dict.call(case_obj.get_state()) as Dictionary
	if latest == null:
		return {"ok": ok}
	var entries: Dictionary = as_dict.call(journal.get_all_entries()) as Dictionary
	if entries == null:
		return {"ok": ok}
	var page: Dictionary = as_dict.call(notebook.page(latest, entries)) as Dictionary
	if page == null:
		return {"ok": ok}
	var sentence: String = String(page.get("sentence", ""))
	var code: String = preload("res://play/notebook.gd").short_line(sentence) if ok else (fail_code if fail_code != "" else "이어진 발자국이 없다")
	if host._hud != null:
		host._hud.show_action_result({"ok": ok, "code": code, "amount": int(latest.get("count", 0))})
	return {"ok": ok, "page": page}

## F 가 지금 읽을 자국. 걸어가는 곳(main_actions)과 조사가 같은 후보를 쓴다: 첫 단서는 먹은 자국, 그 뒤는 같은 개체의 이어지는 발자국이고 60분 안에 이어진 것이 먼저
func choose(host: Variant, state: Dictionary, trail: RefCounted) -> Dictionary:
	var rows: Variant = host._sim.get_trace_log().events() if host._sim.get_trace_log() is RefCounted else null
	if not (rows is Array): return {}
	var count: int = int(state.get("count", 0))
	var last_actor: String = String(state.get("actor", ""))
	var last_minute: int = int(state.get("last", -1))
	var prev: Dictionary = {"actor": last_actor, "minute": last_minute}
	var events: Array = []
	var event_actors: Array = []
	for row_value in (rows as Array) if count < 3 else []:
		if not (row_value is Dictionary): continue
		var row: Dictionary = row_value as Dictionary
		var actor: int = int(row.get("actor", -1))
		if String(row.get("species_id", "")) != "A06" or actor < 0: continue
		var actor_text: String = str(actor)
		var minute: int = int(row.get("minute", -1))
		var keep: bool = String(row.get("kind", "")) == "forage" if count == 0 else (actor_text == last_actor and String(row.get("kind", "")) == "move" and minute > last_minute and bool(trail.follows(prev, {"actor": actor_text, "minute": minute, "kind": "move"})))
		if keep: events.append(row); event_actors.append(actor_text)
	var facing: Vector3 = host._player.compute_move_direction(Vector2.DOWN, host._drive_yaw if host._drive_active else host._yaw)
	var origin: Vector3 = host._player.position
	var near: Array = events.filter(func(e: Dictionary) -> bool: return count > 0 and int(e.get("minute", -1)) <= last_minute + 60)  # 60분 안에 이어진 자국이 눈앞에 있으면 그것부터
	var picked: Variant = trail.pick(near, near.map(func(_e: Dictionary) -> String: return last_actor), origin, facing) if not near.is_empty() else null
	if not (picked is Dictionary) or (picked as Dictionary).is_empty(): picked = trail.pick(events, event_actors, origin, facing) if not events.is_empty() else {}
	return {"events": events, "pick": preload("res://scenes/main_actions.gd").aimed(host, events, picked), "facing": facing}

func _why_not(events: Array, origin: Vector3, facing: Vector3) -> String:
	var nearest: Vector3 = Vector3.INF
	for event_value in events:
		var to: Vector3 = ((event_value as Dictionary).get("position", Vector3.ZERO) as Vector3) - origin
		if to.length() < nearest.length(): nearest = to
	if nearest.length() > 12.0: return "살필 자국이 곁에 없다"
	var flat := Vector2(nearest.x, nearest.z)
	var turn: float = rad_to_deg(Vector2(facing.x, facing.z).angle_to(flat)) if flat.length() > 0.0 and facing.length() > 0.0 else 0.0
	var side: String = "앞쪽" if absf(turn) <= 45.0 else ("등 뒤쪽" if absf(turn) > 135.0 else ("오른쪽" if turn > 0.0 else "왼쪽"))
	return "자국은 %s으로 %d걸음쯤 떨어져 있다" % [side, ceili(nearest.length() / 0.7)] if nearest.length() > 2.5 else "자국이 %s에 있다. 그쪽을 보고 F" % side

func watch_animals(host: Variant, targets: Array, views: Dictionary) -> Dictionary:
	if host._sim == null or host._player == null or host._hud == null:
		return {"ok": false}
	if not host.has_meta("case") or not host.has_meta("notebook"):
		return {"ok": false}
	var case_value: Variant = host.get_meta("case")
	var notebook_value: Variant = host.get_meta("notebook")
	if not (case_value is RefCounted) or not (notebook_value is RefCounted):
		return {"ok": false}
	var case_obj: RefCounted = case_value as RefCounted
	var notebook: RefCounted = notebook_value as RefCounted
	_close_solved(host, case_obj)  # 풀린 채 저장된 판도 여기서 닫힌다
	var camera: Camera3D = null
	var stack: Array = []
	for child_value: Node in host._player.get_children():
		stack.append(child_value)
	while not stack.is_empty():
		var node_value: Variant = stack.pop_back()
		if node_value is Camera3D:
			camera = node_value as Camera3D
			break
		if node_value is Node:
			for grand_value: Node in (node_value as Node).get_children():
				stack.append(grand_value)
	if camera == null:
		return {"ok": false}
	var state_value: Variant = case_obj.get_state()
	if not (state_value is Dictionary):
		return {"ok": false}
	var state: Dictionary = state_value as Dictionary
	var seen_value: Variant = state.get("seen", [])
	var journal_value: Variant = host._sim.get_journal()
	if not (journal_value is RefCounted):
		return {"ok": false}
	var journal: RefCounted = journal_value as RefCounted
	var any_success: bool = false
	for target_value: Variant in targets:
		if not (target_value is Dictionary):
			continue
		var target: Dictionary = target_value as Dictionary
		var agent_id: int = int(target.get("agent_id", 0))
		if agent_id <= 0:
			continue
		var actor_key: String = str(agent_id)
		var already_seen: bool = false
		if seen_value is Dictionary:
			already_seen = (seen_value as Dictionary).has(actor_key)
		elif seen_value is Array:
			already_seen = (seen_value as Array).has(actor_key)
		if already_seen:
			continue
		var view_value: Variant = views.get(actor_key, null)
		if not (view_value is Node3D):
			continue
		var view_node: Node3D = view_value as Node3D
		if not view_node.is_visible_in_tree():
			continue
		var distance: float = host._player.global_position.distance_to(view_node.global_position)
		if distance > 8.0:
			continue
		if not camera.is_position_in_frustum(view_node.global_position):
			continue
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(camera.global_position, view_node.global_position + Vector3.UP * 0.25, 1, [host._player.get_rid()])
		var hit_value: Variant = host._player.get_world_3d().direct_space_state.intersect_ray(query)
		var blocked: bool = false
		if hit_value is Dictionary and not (hit_value as Dictionary).is_empty():
			var collider_value: Variant = (hit_value as Dictionary).get("collider", null)
			if collider_value is Node:
				var collider: Node = collider_value as Node
				if collider != view_node and not view_node.is_ancestor_of(collider):
					blocked = true
		if blocked:
			continue
		var species_id: String = String(target.get("species_id", ""))
		if species_id.is_empty():
			continue
		var position_value: Variant = target.get("position", null)
		if not (position_value is Vector2):
			continue
		var position: Vector2 = position_value as Vector2
		if bool(case_obj.sight(actor_key, species_id, distance, true, int(host._sim.get_total_minutes()), position, journal)):
			any_success = true
			break
	if not any_success:
		return {"ok": false}
	var latest_value: Variant = case_obj.get_state()
	if not (latest_value is Dictionary):
		return {"ok": true}
	var latest_state: Dictionary = latest_value as Dictionary
	var page: Dictionary = _close_solved(host, case_obj)
	if page.is_empty():
		var entries: Variant = journal.get_all_entries()
		if not (entries is Dictionary):
			return {"ok": true}
		var page_value: Variant = notebook.page(latest_state, entries as Dictionary)
		if not (page_value is Dictionary):
			return {"ok": true}
		page = page_value as Dictionary
	host._hud.show_action_result({"ok": true, "code": preload("res://play/notebook.gd").short_line(String(page.get("sentence", ""))), "amount": int(latest_state.get("count", 0))})
	return {"ok": true, "page": page}

func poll_hint(host: Variant) -> Dictionary:
	if host._sim == null or host._hud == null:
		return {"ok": false}
	if not host.has_meta("case") or not host.has_meta("notebook"):
		return {"ok": false}
	var case_obj: RefCounted = host.get_meta("case") as RefCounted
	var notebook: RefCounted = host.get_meta("notebook") as RefCounted
	var journal: RefCounted = host._sim.get_journal() as RefCounted
	if case_obj == null or notebook == null or journal == null:
		return {"ok": false}
	var state: Dictionary = case_obj.get_state() as Dictionary
	var base_page: Dictionary = notebook.page(state, journal.get_all_entries()) as Dictionary
	var weather: Dictionary = host._sim.get_weather() as Dictionary
	var prev_case: Variant = null
	if host.has_meta("hints_case"):
		prev_case = host.get_meta("hints_case")
	if not host.has_meta("hints") or prev_case != case_obj:
		if prev_case != null:
			host.set_meta("hint_walk_seconds", 0.0)
		var new_hints: RefCounted = Hints.new()
		new_hints.update(state, 0, [base_page], weather, int(host._sim.get_total_minutes()))
		host.set_meta("hints", new_hints)
		host.set_meta("hints_case", case_obj)
		host.set_meta("hint_pages", [])
	var hints: RefCounted = null
	if host.has_meta("hints"):
		hints = host.get_meta("hints") as RefCounted
	if hints == null:
		return {"ok": false}
	var hint_pages: Array = []
	if host.has_meta("hint_pages"):
		hint_pages = host.get_meta("hint_pages") as Array
	var pages: Array = [base_page]
	pages.append_array(hint_pages)
	var walk_seconds: float = float(host.get_meta("hint_walk_seconds", 0.0))
	if not is_finite(walk_seconds) or walk_seconds < 0.0:
		walk_seconds = 0.0
	var walk_minutes: int = floori(walk_seconds / 1.5)
	var past: int = int(hints.get_meta("minute_base")) if hints.has_meta("minute_base") else 0  # 걸은 시간은 0으로 돌아가거나 600초에서 멈춘다. 지난 분은 따로 쌓는다
	past = maxi(past, int(hints.get_state().get("last_minute", -1)) - walk_minutes)
	hints.set_meta("minute_base", past)
	walk_minutes += past
	var result: Dictionary = hints.update(state, walk_minutes, pages, weather, int(host._sim.get_total_minutes())) as Dictionary
	if bool(result.get("ok", false)) and bool(result.get("added", false)):
		hint_pages.append((result["page"] as Dictionary).duplicate(true))
		host.set_meta("hint_pages", hint_pages)
	return result

func _close_solved(host: Variant, case_obj: RefCounted) -> Dictionary:  # 자국과 목격의 순서와 상관없이 책을 닫는다
	if not host.has_meta("case_book") or not bool(case_obj.get_state().get("solved", false)):
		return {}
	var done: Dictionary = host.get_meta("case_book").call("finish", int(host._sim.get_total_minutes()), host._sim.get_weather())
	return done.get("page", {}) if bool(done.get("ok", false)) else {}
