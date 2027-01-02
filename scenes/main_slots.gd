# file: scenes/main_slots.gd
# move_out.py가 원래 함수를 글자 그대로 옮겼다. host는 부른 장면이다.
extends RefCounted

const Hints := preload("res://play/hints.gd")
const SaveFile := preload("res://core/save_file.gd")
const SaveState := preload("res://play/save_state.gd")


func save_game(host: Variant, slot: String = "quick", later: PackedByteArray = PackedByteArray()) -> Dictionary:  # later: 쓰지 않고 묶음만("pack"). 자동 저장
	var case_obj: Variant = null
	if host.has_meta("case"):
		case_obj = host.get_meta("case")
	var result: Dictionary = {}
	if host._sim == null or host._player == null or not (case_obj is RefCounted):
		result = {"ok": false, "code": "NOT_READY"}
	else:
		var pack_result: Dictionary = SaveState.new().pack(host._sim, case_obj as RefCounted, host._player.position, host._yaw, host._pitch, later)
		pack_result["hint_memory"] = preload("res://play/hint_memory.gd").new().capture(host)
		if host.has_meta("camera_zoom_distance"):
			pack_result["camera_zoom"] = float(host.get_meta("camera_zoom_distance"))
		if host is Node:
			pack_result["stumps"] = preload("res://render/stumps.gd").pack(host); pack_result["felled"] = preload("res://render/tree_fall.gd").pack(host)
		pack_result["swim"] = host._player.swim_state() if host._player.has_method("swim_state") else {}; pack_result["saved_at"] = Time.get_unix_time_from_system(); pack_result["map_seen"] = preload("res://scenes/main_map.gd").seen(host).duplicate()  # saved_at: 새것 견주기
		if host.has_meta("case_book"):
			var book_value: Variant = host.get_meta("case_book")
			if book_value is RefCounted and (book_value as RefCounted).has_method("get_state"):
				var book_state_value: Variant = (book_value as RefCounted).call("get_state")
				if book_state_value is Dictionary:
					pack_result["case_book"] = (book_state_value as Dictionary).duplicate(true)
				else:
					pack_result["case_book"] = book_state_value
		if host.has_meta("notebook"):
			var notebook_value: Variant = host.get_meta("notebook")
			if notebook_value is RefCounted:
				var notebook_obj: RefCounted = notebook_value as RefCounted
				var notes_value: Variant = notebook_obj.get_meta("trace_notes", [])
				var note_value: Variant = notebook_obj.get_meta("trace_note", "")
				if notes_value is Array:
					notes_value = (notes_value as Array).duplicate(true)
				pack_result["notebook"] = {"trace_notes": notes_value, "trace_note": note_value}
				pack_result["kill_reads"] = (notebook_obj.get_meta("kill_reads", []) as Array).duplicate(true); pack_result["plant_seen"] = (notebook_obj.get_meta("plant_seen", []) as Array).duplicate()
		if not bool(pack_result.get("ok", false)):
			result = {"ok": false, "code": "PACK_FAILED"}
		else:
			var write_result: Dictionary = SaveFile.write(slot, pack_result) if later.is_empty() else {"ok": true}
			if not bool(write_result.get("ok", false)):
				result = {"ok": false, "code": String(write_result.get("code", "NO_WRITE"))}
			else:
				result = {"ok": true, "code": "OK", "slot": slot}.merged({} if later.is_empty() else {"pack": pack_result})
	if host._hud != null and later.is_empty():
		var display_code: String = String(result.get("code", ""))
		if bool(result.get("ok", false)):
			display_code = "저장했다"
		host._hud.show_action_result({"ok": bool(result.get("ok", false)), "code": display_code, "amount": 0})
	return result


func load_game(host: Variant, slot: String = "quick") -> Dictionary:
	var case_obj: Variant = host.get_meta("case") if host.has_meta("case") else null
	var result: Dictionary = {}
	if host._sim == null or host._player == null or host._world == null or not (case_obj is RefCounted):
		result = {"ok": false, "code": "NOT_READY"}
	else:
		if host.has_meta("autosave"):
			host.get_meta("autosave").drop()  # 돌던 자동 저장이 불러오기 전 상태를 남기지 않게
		var read_result: Dictionary = SaveFile.read(slot)
		if not bool(read_result.get("ok", false)):
			result = {"ok": false, "code": String(read_result.get("code", "NO_FILE"))}
		else:
			var state_dict: Dictionary = {}
			if read_result.get("state") is Dictionary:
				state_dict = preload("res://play/case.gd").renamed(read_result.get("state") as Dictionary)
			var has_saved_book: bool = false
			var saved_book_raw: Variant = null
			for book_key: String in ["case_book", "case_book_state", "casebook", "book_state"]:
				if state_dict.has(book_key):
					has_saved_book = true
					saved_book_raw = state_dict[book_key]
					break
			var empty_state: Dictionary = {"version": 1, "case": state_dict.get("incident"), "records": [], "closed": false}
			var temp_book: RefCounted = null
			var book_valid: bool = true
			if has_saved_book:
				if saved_book_raw is Dictionary:
					temp_book = preload("res://play/case_book.gd").new()
					var probe_ok: Variant = (temp_book as RefCounted).call("restore", (saved_book_raw as Dictionary).duplicate(true))
					if typeof(probe_ok) != TYPE_BOOL or not bool(probe_ok):
						book_valid = false
					else:
						var probe_state_value: Variant = (temp_book as RefCounted).call("get_state")
						if not (probe_state_value is Dictionary) or (probe_state_value as Dictionary).get("case") != state_dict.get("incident"):
							book_valid = false
				else:
					book_valid = false
			elif state_dict.get("incident") is Dictionary:
				temp_book = preload("res://play/case_book.gd").new()
				(temp_book as RefCounted).call("restore", empty_state.duplicate(true))
			var has_saved_notes: bool = false
			var saved_notes: Array = []
			var saved_note: String = ""
			var notes_valid: bool = true
			var notes_source: Dictionary = {}
			if state_dict.get("notebook") is Dictionary:
				has_saved_notes = true
				notes_source = state_dict["notebook"] as Dictionary
			elif state_dict.has("notebook"):
				notes_valid = false
			elif state_dict.has("trace_notes") or state_dict.has("trace_note"):
				has_saved_notes = true
				notes_source = state_dict
			if has_saved_notes and notes_valid:
				if notes_source.has("trace_notes"):
					if notes_source["trace_notes"] is Array:
						saved_notes = (notes_source["trace_notes"] as Array).duplicate(true)
					else:
						notes_valid = false
				if notes_source.has("trace_note"):
					if notes_source["trace_note"] is String:
						saved_note = String(notes_source["trace_note"])
					else:
						notes_valid = false
			var unpack_result: Dictionary = {"ok": false}
			if book_valid and notes_valid:
				unpack_result = SaveState.new().unpack(read_result.get("state"), host._sim, case_obj as RefCounted)
			if not bool(unpack_result.get("ok", false)):
				result = {"ok": false, "code": "BAD_SAVE"}
			else:
				var sound_obj: RefCounted = null
				if host.has_meta("sound"):
					var raw_sound: Variant = host.get_meta("sound")
					if raw_sound is RefCounted:
						sound_obj = raw_sound as RefCounted
				if sound_obj != null and sound_obj.has_method("reset"):
					sound_obj.reset()
				var pos: Vector3 = unpack_result.get("position", Vector3.ZERO)
				var attempts: int = 0
				while attempts < 200:
					var stream_result: Dictionary = host._world.update_stream(Vector2(pos.x, pos.z), host._current_minute(), host._sim.get_weather(), 4)
					if int(stream_result.get("remaining_count", 1)) == 0 and int(stream_result.get("pending_collisions", 1)) == 0:
						break
					attempts += 1
				host._yaw = float(unpack_result.get("yaw", 0.0))
				host._pitch = float(unpack_result.get("pitch", 0.0))
				host._player.position = preload("res://world/shape2.gd").above_ground(host._world, pos)
				host._player.velocity = Vector3.ZERO
				host._player.set_camera_angles(host._yaw, host._pitch); preload("res://scenes/main_map.gd").restore(host, (read_result.get("state") as Dictionary).get("map_seen"))
				if host._player.has_method("restore_swim"):
					var saved: Dictionary = read_result.get("state")
					host._player.restore_swim(saved.get("swim"))
					if not saved.has("swim"):
						preload("res://scenes/main_water_edge.gd").resume(host, host._current_minute(), host._sim.get_weather())
				host.set_meta("marks", [])
				host.set_meta("actors", [])
				host.set_meta("targets", [])
				host.set_meta("tracking_minute", -1)
				host.set_meta("walked", {}); preload("res://scenes/main_effects.gd").clear_steps(host)  # 옛 발자국, 발먼지도 치운다. 앞 플레이의 걸음이 불러온 섬의 첫 발자국에 섞이지 않게
				host.set_meta("hint_pages", [])
				# 펼친 공책은 불러오기 전의 기록을 보이므로 덮는다. 다시 펴면 불러온 기록이 나온다
				var open_book: Variant = host.get_meta("notebook_panel") if host.has_meta("notebook_panel") else null
				if is_instance_valid(open_book) and open_book is Control and (open_book as Control).visible:
					(open_book as Control).visible = false
					host._panels["journal"] = false
				var final_book: RefCounted = temp_book
				if host.has_meta("case_book"):
					var existing_value: Variant = host.get_meta("case_book")
					if existing_value is RefCounted and (existing_value as RefCounted).has_method("restore") and existing_value != final_book:
						var existing_book: RefCounted = existing_value as RefCounted
						var adopt_state: Dictionary = {}
						if has_saved_book:
							adopt_state = (saved_book_raw as Dictionary).duplicate(true)
						else:
							adopt_state = empty_state.duplicate(true)
						var adopt_ok: Variant = existing_book.call("restore", adopt_state)
						if typeof(adopt_ok) == TYPE_BOOL and bool(adopt_ok):
							final_book = existing_book
				final_book.set("_active", case_obj)
				var restored_case_value: Variant = final_book.call("get_case")
				var restored_case: RefCounted = null
				if restored_case_value is RefCounted:
					restored_case = restored_case_value as RefCounted
				else:
					restored_case = case_obj as RefCounted
				host.set_meta("case_book", final_book)
				host.set_meta("case", restored_case)
				host.set_meta("hints_case", restored_case)
				var notebook_obj: RefCounted = null
				if host.has_meta("notebook"):
					var notebook_value: Variant = host.get_meta("notebook")
					if notebook_value is RefCounted:
						notebook_obj = notebook_value as RefCounted
				if notebook_obj == null:
					notebook_obj = preload("res://play/notebook.gd").new()
					host.set_meta("notebook", notebook_obj)
				preload("res://play/kill_sites.gd").restore(notebook_obj, (read_result.get("state") as Dictionary).get("kill_reads")); preload("res://play/plant_guide.gd").restore(notebook_obj, (read_result.get("state") as Dictionary).get("plant_seen"))
				if has_saved_notes:
					notebook_obj.set_meta("trace_notes", saved_notes.duplicate(true))
					notebook_obj.set_meta("trace_note", saved_note)
				else:
					notebook_obj.set_meta("trace_notes", [])
					notebook_obj.set_meta("trace_note", "")
				host.set_meta("hints", Hints.new())
				host.set_meta("hints_case", restored_case)
				preload("res://play/hint_memory.gd").new().apply(host, (read_result.get("state") as Dictionary).get("hint_memory", {}))
				host.set_meta("log", host._sim.get_trace_log())
				if host.has_meta("trace_elapsed"):
					host.set_meta("trace_elapsed", 0.5)
				preload("res://scenes/main_actions.gd").stop_approach(host)  # 불러오기 전의 자국으로 걸어가지 않게
				if host.has_meta("player_action"):
					var action_value: Variant = host.get_meta("player_action")
					if action_value is Object and is_instance_valid(action_value as Object) and (action_value as Object).has_method("cancel"):
						(action_value as Object).call("cancel")
				host.set_meta("action_view", {"active": false, "kind": "", "phase": 0.0, "contact": false, "target": Vector3.ZERO, "payload": {}, "cancelled": false}); preload("res://scenes/main_air.gd").forget_shore(host)  # 옛 자리의 물보라
				for stale_key: String in ["shade_exposure", "canopy_left", "canopy_cover", "action_result", "player_inspect", "field_sight_recorded", "field_sight_seconds", "watch_seconds", "rain_trace_minute", "foot_pos", "foot_pos_3d", "live_totals", "live_totals_wait", "inspect_next", "rain_dim", "sky_overcast", "sky_overcast_total", "sky_overcast_time", "prompt_look", "wildlife_traces"]:  # 발자리를 남기면 불러온 첫 프레임에 헛발소리가 난다
					if host.has_meta(stale_key):
						host.remove_meta(stale_key)
				var stumps: Node = host.get_node_or_null("Stumps") if host is Node else null
				if stumps != null:
					stumps.free()
				if host is Node3D:  # 그루터기는 저장의 것으로 다시 세운다. 옛 저장에는 없다
					preload("res://render/stumps.gd").restore(host, state_dict.get("stumps")); preload("res://render/tree_fall.gd").restore(host, state_dict.get("felled"))
				# 포식 흔적의 기준값을 불러온 장부에 맞춘다. 안 그러면 지난 죽음이 지금 것으로 한꺼번에 남거나, 새 죽음이 안 남는다
				var eco: Variant = host._sim.get_ecosystem() if host._sim.has_method("get_ecosystem") else null
				if eco != null and eco.has_method("get_ledger"):
					var deaths: Dictionary = {}
					var ledger: Dictionary = eco.get_ledger()
					for sid: Variant in ledger:
						deaths[sid] = int((ledger[sid] as Dictionary).get("predation_deaths", 0))
					host.set_meta("wildlife_predation_deaths", deaths)
				var zoom: Variant = state_dict.get("camera_zoom")  # 없는 옛 저장은 기본 거리
				host.set_meta("camera_zoom_distance", clampf(float(zoom), 2.5, 8.0) if zoom is float else 4.5)
				host.set_meta("hint_walk_seconds", 0.0)
				var observations: int = 0
				if host._sim.has_method("get_journal"):
					var journal_value: Variant = host._sim.get_journal()
					if journal_value is Object and is_instance_valid(journal_value as Object) and (journal_value as Object).has_method("get_total_observations"):
						observations = int((journal_value as Object).call("get_total_observations"))
				host.set_meta("notebook_seen_observations", observations)
				host._update_sky()
				host._refresh_hud()
				host.set_meta("case_book", final_book)
				host.set_meta("case", restored_case)
				host.set_meta("hints_case", restored_case)
				result = {"ok": true, "code": "OK", "slot": slot, "from_backup": bool(read_result.get("from_backup", false))}
	if host._hud != null:
		var display_code: String = String(result.get("code", ""))
		if bool(result.get("ok", false)):
			display_code = "불러왔다"
		host._hud.show_action_result({"ok": bool(result.get("ok", false)), "code": display_code, "amount": 0})
	return result
