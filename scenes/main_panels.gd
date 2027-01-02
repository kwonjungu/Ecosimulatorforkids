# file: scenes/main_panels.gd
# move_out.py가 원래 함수를 글자 그대로 옮겼다. host는 부른 장면이다.
extends RefCounted

const Grid = preload("res://core/grid.gd")


## 위쪽 막대 단추: 눌러서 뒤집힌 옛 창 보임을 되돌리고 키와 같은 길로 연다(마우스도 거기서 푼다)

func _toggle_panel(host: Variant, panel_name: String, paper: Texture2D = null, sketches: Dictionary = {}) -> Dictionary:
	if host is Node and bool((host as Node).get_meta("map_open", false)):  # 화면 단추로 열어도 지도 뒤에 겹치지 않게
		preload("res://scenes/main_map.gd").close(host as Node)
	if panel_name == "journal" and paper == null and host.has_meta("notebook_paper"):
		var paper_value: Variant = host.get_meta("notebook_paper")
		if paper_value is Texture2D:
			paper = paper_value as Texture2D
	if panel_name != "journal" or paper == null:
		if host._hud == null:
			return {"ok": false}
		var path: String = panel_name.to_lower().trim_suffix("panel").capitalize() + "Panel"
		var hud_panel: Control = host._hud.get_node_or_null(path) as Control
		var shown: bool = hud_panel == null or not hud_panel.visible
		host._panels[panel_name] = shown
		host._hud.set_panel_visible(panel_name, shown)
		# 공책은 화면을 덮으므로 다른 창을 열면 닫는다
		var book: Variant = host.get_meta("notebook_panel") if host.has_meta("notebook_panel") else null
		if shown and panel_name != "journal" and book is Control and is_instance_valid(book) and (book as Control).visible:
			(book as Control).visible = false
			host._panels["journal"] = false
		return {"ok": true, "open": shown}
	var panel: Control = null
	if host.has_meta("notebook_panel"):
		var panel_value: Variant = host.get_meta("notebook_panel")
		if panel_value is Control and is_instance_valid(panel_value):
			panel = panel_value as Control
	if panel != null and panel.visible:
		panel.visible = false
		host._panels["journal"] = false
		return {"ok": true, "open": false}
	if host._sim == null or not host.has_meta("notebook"):
		return {"ok": false}
	if not host.has_meta("case_book") and not host.has_meta("case"):
		return {"ok": false}
	if host._hud != null:  # 공책이 열리면 가방과 제작 창은 닫는다
		for other: String in ["inventory", "crafting", "journal"]:
			host._hud.set_panel_visible(other, false)
			host._panels[other] = false
	var notebook_obj: Variant = host.get_meta("notebook")
	if notebook_obj == null or not (notebook_obj is RefCounted):
		return {"ok": false}
	if not host._sim.has_method("get_journal"):
		return {"ok": false}
	var journal: Variant = host._sim.get_journal()
	if journal == null or not journal.has_method("get_all_entries"):
		return {"ok": false}
	var entries_value: Variant = journal.get_all_entries()
	if not (entries_value is Dictionary):
		return {"ok": false}
	var entries: Dictionary = entries_value as Dictionary
	var pages: Array = []
	if host.has_meta("case_book"):
		var book: Variant = host.get_meta("case_book")
		if book == null or not (book is RefCounted) or not (book as RefCounted).has_method("get_case") or not (book as RefCounted).has_method("get_pages") or not (notebook_obj as RefCounted).has_method("book_pages"):
			return {"ok": false}
		var book_pages_value: Variant = (notebook_obj as RefCounted).call("book_pages", book as RefCounted, entries)
		if not (book_pages_value is Array) or (book_pages_value as Array).is_empty():
			return {"ok": false}
		pages = (book_pages_value as Array).duplicate(true)
	else:
		var case_obj: Variant = host.get_meta("case")
		if case_obj == null or not (case_obj is RefCounted) or not (case_obj as RefCounted).has_method("get_state") or not (notebook_obj as RefCounted).has_method("page"):
			return {"ok": false}
		var state: Variant = (case_obj as RefCounted).call("get_state")
		if not (state is Dictionary):
			return {"ok": false}
		var base_page: Variant = (notebook_obj as RefCounted).call("page", state as Dictionary, entries)
		if not (base_page is Dictionary) or (base_page as Dictionary).is_empty():
			return {"ok": false}
		pages = [(base_page as Dictionary).duplicate(true)]
	var tags: Array = []  # 쪽마다 바뀌지 않는 이름표(pages 와 같은 차례)
	_name_pages(tags, pages, "case")
	if host.has_meta("hint_pages"):
		var hint_value: Variant = host.get_meta("hint_pages")
		if hint_value is Array:
			var hints: Array = (hint_value as Array).duplicate(true)
			_name_pages(tags, hints, "hint")
			pages.append_array(hints)
	if sketches.is_empty() and host.has_meta("notebook_sketches"):
		var sketches_value: Variant = host.get_meta("notebook_sketches")
		if sketches_value is Dictionary:
			sketches = sketches_value as Dictionary
	var kills: Array = preload("res://play/kill_sites.gd").pages(notebook_obj)
	_name_pages(tags, kills, "kill")
	pages.append_array(kills)
	var plants: Array = preload("res://play/plant_guide.gd").pages(notebook_obj)
	_name_pages(tags, plants, "plant")
	pages.append_array(plants)
	var guide: Array = preload("res://play/field_guide.gd").new().pages(entries, host._data, int(host._sim.get_total_minutes()), sketches)
	_name_pages(tags, guide, "guide")
	pages.append_array(guide)
	var ids := RegEx.create_from_string("\\([AP][0-9]{2}\\)")  # "(A05)" 같은 만든 이의 번호는 공책에 쓰지 않는다
	for i: int in pages.size():
		if pages[i] is Dictionary and (pages[i] as Dictionary).has("sentence"):
			pages[i] = (pages[i] as Dictionary).merged({"sentence": ids.sub(str(pages[i]["sentence"]), "", true)}, true)
	# 사건 기록, 힌트, 도감 쪽 번호가 겹치지 않게 차례로 다시 매긴다
	var numbers: Dictionary = {}
	for i: int in pages.size():
		if pages[i] is Dictionary and (pages[i] as Dictionary).has("page"):
			var number: int = int(pages[i]["page"])
			while numbers.has(number):
				number += 1
			numbers[number] = true
			if number != int(pages[i]["page"]):
				pages[i] = (pages[i] as Dictionary).merged({"page": number}, true)
	var pixels: Vector2 = Vector2(1280.0, 720.0)
	if host.get_viewport() != null:
		var vr: Vector2 = host.get_viewport().get_visible_rect().size
		if vr.x > 0.0 and vr.y > 0.0 and is_finite(vr.x) and is_finite(vr.y):
			pixels = vr
	if panel == null:
		var created: Variant = preload("res://ui/notebook_panel.gd").new()
		if not (created is Control):
			return {"ok": false}
		panel = created as Control
		panel.name = "NotebookPanel"
		if host._hud != null:
			host._hud.add_child(panel)
		else:
			host.add_child(panel)
		host.set_meta("notebook_panel", panel)
	panel.set_meta("page_tags", tags)
	var opened: Variant = panel.call("open_pages", pages, paper, sketches, pixels)
	if not (opened is Dictionary) or not bool((opened as Dictionary).get("ok", false)):
		panel.visible = false
		host._panels["journal"] = false
		return {"ok": false}
	panel.visible = true
	host._panels["journal"] = true
	if host._hud != null:
		host._hud.set_panel_visible("journal", false)
	var observations: int = 0
	if journal.has_method("get_total_observations"):
		observations = int(journal.get_total_observations())
	if observations > int(host.get_meta("notebook_seen_observations", observations)):  # 방금 적은 동물의 쪽부터 편다
		var newest: String = preload("res://ui/sight_note.gd").newest(host)
		for i: int in pages.size():
			if pages[i] is Dictionary and str((pages[i] as Dictionary).get("sketch", "")) == newest and newest != "A06":
				panel.set("_current", i)
				panel.call("_show_current")
				break
	host.set_meta("notebook_seen_observations", observations)
	if host.has_meta("observation_badge"):
		var badge_value: Variant = host.get_meta("observation_badge")
		if badge_value is Label and is_instance_valid(badge_value):
			(badge_value as Label).visible = false
	return {"ok": true, "open": true}

## 가방, 만들기, 도감, 공책, 설정, 일시정지 창이 하나라도 열려 있는가

## 쪽마다 바뀌지 않는 이름표. 앞에 다른 쪽이 끼어 번호가 밀려도 읽던 쪽을 다시 편다
static func _name_pages(tags: Array, added: Array, group: String) -> void:
	for i: int in added.size():
		tags.append("%s:%s" % [group, str(added[i].get("sketch", i)) if group == "guide" and added[i] is Dictionary else str(i)])

static func window_open(host: Variant) -> bool:
	if bool(host.get_meta("settings_open", false)) or bool(host.get_meta("map_open", false)):
		return true
	for key: String in ["notebook_panel", "settings_panel", "pause_menu", "game_pause_menu"]:
		var v: Variant = host.get_meta(key) if host.has_meta(key) else null  # 기본값 null은 엔진 오류를 낸다
		if is_instance_valid(v) and v is Control and (v as Control).visible and (not (v as Control).has_method("is_menu_open") or bool(v.call("is_menu_open"))):
			return true
	var hud: Variant = host.get("_hud")
	if hud is Node and is_instance_valid(hud):
		for name: String in ["InventoryPanel", "CraftingPanel", "JournalPanel"]:
			var p: Control = (hud as Node).get_node_or_null(name) as Control
			if p != null and p.visible:
				return true
	return false

func _update_prompt(host: Variant, delta: float) -> void:
	if host.has_method("_update_key_guide"):
		host._update_key_guide(delta)
	if hide_hints_under_menu(host):
		return
	if host._sim == null or host._player == null:
		return
	var prompt: Control = null
	if host.has_meta("prompt"):
		var stored: Variant = host.get_meta("prompt")
		if stored is Control and is_instance_valid(stored):
			prompt = stored as Control
	if prompt == null:
		var created: Variant = preload("res://ui/prompt.gd").new()
		if not (created is Control):
			return
		prompt = created as Control
		prompt.name = "Prompt"
		if host._hud != null:
			host._hud.add_child(prompt)
		else:
			host.add_child(prompt)
		host.set_meta("prompt", prompt)
	if window_open(host):
		prompt.visible = false
		prompt.set("_alpha", 0.0)
		prompt.set("_text", "")
		return
	var look_wait: float = float(host.get_meta("prompt_look_wait", 1.0)) + delta
	var stand: int = Grid.cell_id(Grid.world_to_cell(Vector2(host._player.position.x, host._player.position.z)))
	if look_wait < 0.12 and host.has_meta("prompt_look") and int((host.get_meta("prompt_look") as Array)[2]) == stand:
		host.set_meta("prompt_look_wait", look_wait)
		var known: Array = host.get_meta("prompt_look") as Array
		var known_can_farm: bool = bool(known[3]) if known.size() > 3 else false
		if prompt.has_method("update_prompt"):
			prompt.set_meta("inspect_key", preload("res://scenes/main_keys.gd").label(host, "inspect"))
			prompt.set_meta("gather_key", preload("res://scenes/main_keys.gd").label(host, "gather"))
			_name_e(host, prompt)
			prompt.call("update_prompt", bool(known[0]), bool(known[1]), delta, known_can_farm)
		return
	host.set_meta("prompt_look_wait", 0.0)
	var can_gather: bool = false
	var cell: int = Grid.cell_id(Grid.world_to_cell(Vector2(host._player.position.x, host._player.position.z)))
	var biomass: Dictionary = host._sim.get_plant_biomass_map()
	for species_id: String in ["P04", "P03", "P01", "P07"]:
		var arr_variant: Variant = biomass.get(species_id, null)
		if arr_variant is PackedFloat32Array:
			var arr: PackedFloat32Array = arr_variant as PackedFloat32Array
			if cell >= 0 and cell < arr.size() and arr[cell] >= 1.0:
				can_gather = not preload("res://world/footprints.gd").in_cabin(host, Vector2(host._player.position.x, host._player.position.z))
				break
	var can_inspect: bool = false
	const KillSites := preload("res://play/kill_sites.gd")
	if host._player.has_method("compute_move_direction") and not KillSites.pick(KillSites.rows(host._sim), host._player.position, host._player.compute_move_direction(Vector2.DOWN, host._drive_yaw if host._drive_active else host._yaw)).is_empty():
		can_inspect = true
	if host.has_meta("trail") and host.has_meta("case") and host.get_meta("trail") is RefCounted and host.get_meta("case") is RefCounted:
		var trail: RefCounted = host.get_meta("trail") as RefCounted
		var case_obj: RefCounted = host.get_meta("case") as RefCounted
		var trace: RefCounted = host._sim.get_trace_log() as RefCounted
		if trail != null and case_obj != null and trace != null:
			var state_variant: Variant = case_obj.get_state()
			if state_variant is Dictionary:
				var state: Dictionary = state_variant as Dictionary
				var count: int = int(state.get("count", 0))
				var last_actor: String = String(state.get("actor", ""))
				var last_minute: int = int(state.get("last", -1))
				if count < 3:
					# 쓰는 줄은 청설모의 먹은 자리(첫 단서)나 발자국뿐이다. 그것만 받는다
					var events_result: Variant = trace.events_of("forage" if count == 0 else "move", "A06") if trace.has_method("events_of") else trace.events()
					if events_result is Array:
						var rows: Array = events_result as Array
						var events: Array = []
						var actors: Array = []
						var prev: Dictionary = {"actor": last_actor, "minute": last_minute}
						for row_variant: Variant in rows:
							if row_variant is Dictionary:
								var row: Dictionary = row_variant as Dictionary
								if String(row.get("species_id", "")) == "A06" and int(row.get("actor", -1)) >= 0:
									var actor_value: Variant = row.get("actor", -1)
									var minute: int = int(row.get("minute", -1))
									if count == 0 and String(row.get("kind", "")) == "forage":
										events.append(row)
										actors.append(str(actor_value))
									elif count > 0 and str(actor_value) == last_actor and String(row.get("kind", "")) == "move" and minute > last_minute and bool(trail.follows(prev, {"actor": str(actor_value), "minute": minute, "kind": "move"})):
										events.append(row)
										actors.append(str(actor_value))
						if not events.is_empty() and trail.has_method("pick"):
							var facing: Vector3 = host._player.compute_move_direction(Vector2.DOWN, host._drive_yaw if host._drive_active else host._yaw)
							var pick_result: Variant = trail.call("pick", events, actors, host._player.position, facing)
							if pick_result is Dictionary and not (pick_result as Dictionary).is_empty():
								can_inspect = true
	var can_farm: bool = false
	if host._world != null and host._world.has_method("get_world_data"):
		var world_data: Variant = host._world.get_world_data()
		if world_data is Dictionary:
			var landmarks_all: Variant = (world_data as Dictionary).get("landmarks", null)
			if landmarks_all is Dictionary:
				var lm: Variant = (landmarks_all as Dictionary).get("landmarks", null)
				if lm is Dictionary:
					var farm_cell: Variant = (lm as Dictionary).get("farmland", null)
					if farm_cell is Vector2i:
						var farm_center: Vector2 = Grid.cell_center(farm_cell as Vector2i)
						if farm_center.is_finite():
							var player_xz: Vector2 = Vector2(host._player.position.x, host._player.position.z)
							can_farm = player_xz.distance_to(farm_center) <= 4.0
	var what := "흔적"
	if not can_inspect and host._player.has_method("compute_move_direction") and not preload("res://world/footprints.gd").in_cabin(host, Vector2(host._player.position.x, host._player.position.z)):
		var plant: Dictionary = preload("res://play/plant_guide.gd").pick(host)
		if not plant.is_empty():
			can_inspect = true
			what = preload("res://play/plant_guide.gd").label(host, str(plant["id"]))
	if prompt != null:
		prompt.set_meta("inspect_what", what)
	host.set_meta("prompt_look", [can_inspect, can_gather, cell, can_farm])
	host.set_meta("water_look", host._drink_target(true) if host.has_method("_drink_target") else {})
	if prompt.has_method("update_prompt"):
		prompt.set_meta("inspect_key", preload("res://scenes/main_keys.gd").label(host, "inspect"))
		prompt.set_meta("gather_key", preload("res://scenes/main_keys.gd").label(host, "gather"))
		_name_e(host, prompt)
		prompt.call("update_prompt", can_inspect, can_gather, delta, can_farm)

## 게임 시작 뒤 15초 동안 화면 아래에 키 안내를 보인다
func _update_key_guide(main: Node, delta: float) -> void:
	var guide: Label = main.get_meta("key_guide") as Label if main.has_meta("key_guide") else null
	if guide == null:
		guide = preload("res://ui/key_guide.gd").new()
		guide.name = "KeyGuide"
		var hud: Node = main.get("_hud")
		(hud if hud != null else main).add_child(guide)
		main.set_meta("key_guide", guide)
		guide.call("start", 15.0)
	var line: String = preload("res://scenes/main_keys.gd").guide(main)
	if String(guide.get("line")) != line:
		guide.set("line", line)
		guide.set("text", line)
	guide.call("tick", delta)

## 종이가 없어 J가 연 옛 도감 창이 열려 있으면 닫고 참
func close_old_journal(main: Node) -> bool:
	var panels: Dictionary = main.get("_panels")
	var hud: Node = main.get("_hud")
	panels["journal"] = false
	var journal: Control = hud.get_node_or_null("JournalPanel") as Control if hud != null else null
	if journal == null or not journal.visible:
		return false
	hud.set_panel_visible("journal", false)
	return true

# 게임 중 Esc 일시정지 메뉴. 타이틀 화면이 쓰는 메타 "pause_menu"와 섞지 않는다
func add_pause_menu(main: Node) -> void:
	var hud: Node = main.get("_hud") as Node
	var held: Variant = main.get_meta("game_pause_menu") if main.has_meta("game_pause_menu") else null
	if held is Control and is_instance_valid(held):  # HUD를 다시 지어도 메뉴는 하나
		if (held as Control).get_parent() != hud:
			(held as Control).reparent(hud, false)
		return
	var menu: Control = preload("res://ui/pause_menu.gd").new() as Control
	menu.name = "PauseMenu"
	hud.add_child(menu)
	main.set_meta("game_pause_menu", menu)
	menu.process_mode = Node.PROCESS_MODE_ALWAYS
	menu.connect("setting_changed", Callable(main, "set_setting"))
	menu.connect("save_requested", Callable(main, "save_game"))
	menu.connect("load_requested", Callable(main, "load_game"))

# 메뉴를 열고 닫는다. 메뉴가 없으면 예전처럼 설정을 열고, 그것도 없으면 마우스만 푼다
func escape_menu(main: Node) -> void:
	var held: Variant = main.get_meta("game_pause_menu") if main.has_meta("game_pause_menu") else null
	if bool(main.get_meta("settings_open", false)) and not (held is Control and is_instance_valid(held) and bool((held as Control).call("is_menu_open"))):
		main.call("_toggle_settings")  # 열린 설정 창만 닫는다. 멈춤 메뉴를 그 위에 겹치지 않는다
		return
	if held is Control and is_instance_valid(held):
		var menu: Control = held as Control
		if bool(menu.call("is_menu_open")):
			menu.call("close_menu")
		else:
			menu.call("open_menu", main.call("get_settings"))
			hide_hints_under_menu(main)  # 메뉴는 장면을 멈추므로 열 때 바로 숨긴다
	elif main.has_meta("settings_host"):
		main.call("_toggle_settings")
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

# 메뉴나 설정이 열려 있으면 조작 안내와 줍기 안내를 숨기고 참
func hide_hints_under_menu(main: Node) -> bool:
	var menu: Variant = main.get_meta("game_pause_menu") if main.has_meta("game_pause_menu") else null
	var open: bool = menu is Control and is_instance_valid(menu) and bool((menu as Control).call("is_menu_open"))
	if not open and not (main.has_meta("settings_open") and bool(main.get_meta("settings_open"))):
		return false
	for key: String in ["key_guide", "prompt"]:
		var node: Variant = main.get_meta(key) if main.has_meta(key) else null
		if node is Control and is_instance_valid(node):
			(node as Control).visible = false
	var compass: Variant = main.get_meta("map_layer") if main.has_meta("map_layer") else null
	if is_instance_valid(compass) and (compass as Object).get("dial") is Control:  # 설정 창의 첫 단추를 가렸다. 메뉴를 닫으면 main_map 이 다시 켠다
		((compass as Object).get("dial") as Control).visible = false
	return true

# 만들기 창의 요청은 craft 동작만 시작한다. 물건은 동작의 contact에서 craft_now로만 생긴다

func craft_begin(main: Node, id: String) -> void:
	var player: Node3D = main.get("_player") as Node3D
	if player == null or main.get("_sim") == null:
		return
	var at: Vector3 = player.position
	var world: Variant = main.get("_world")
	var ground: float = float(world.height_at(Vector2(at.x, at.z))) if world != null else at.y
	preload("res://scenes/main_actions.gd").new().begin(main, "craft", Vector3(at.x, ground + 0.8, at.z), {"recipe_id": id})

# 결과 함수: try_craft 결과를 그대로 돌려주고, HUD와 만들기 소리에 알린다
func craft_now(main: Node, recipe_id: String) -> Dictionary:
	var sim: Variant = main.get("_sim")
	if sim == null:
		return {"ok": false, "code": "INVALID_RECIPE", "missing": {}}
	var result: Dictionary = sim.try_craft(recipe_id)
	var hud: Variant = main.get("_hud")
	if hud != null and is_instance_valid(hud):
		hud.show_action_result(result)
	var sound: Variant = main.get_meta("sound") if main.has_meta("sound") else null
	if sound is RefCounted and (sound as RefCounted).has_method("play_craft"):
		(sound as RefCounted).call("play_craft", recipe_id, bool(result.get("ok", false)))
	return result

## E 줄에 적을 이름. 물가에서는 마시기가 도구보다 먼저고, 낚시 자리에서는 낚시와 G 마시기다
func _name_e(host: Variant, prompt: Control) -> void:
	var name: String = String(preload("res://scenes/main_actions.gd").new().tool_here(host).get("name", ""))
	var water: Dictionary = host.get_meta("water_look", {})
	var fishing: bool = bool(water.get("fishing", false))
	var netting: bool = bool(water.get("netting", false))
	if bool(water.get("ok", false)):
		if not (fishing or netting):
			name = "물 마시기"
		elif name == "":
			var loose: bool = host.has_meta("prompt_look") and bool((host.get_meta("prompt_look") as Array)[1])
			name = "낚시" if fishing else ("" if loose else "반딧불이 잡기")  # 줍기보다 먼저인 것은 낚시뿐이다(gather_here)
	elif name == "" and host.has_meta("prompt_look") and not bool((host.get_meta("prompt_look") as Array)[1]) and not preload("res://scenes/main_actions.gd")._indoors(host):
		# 물을 등지거나 물가를 벗어나도 E 는 곁의 고기와 반딧불이를 잡는다(gather_here). 안내도 같은 판정
		name = {"fish": "낚시", "net": "반딧불이 잡기"}.get(preload("res://play/fishing_spot.gd").catch_kind(host), "")
	prompt.set_meta("sip", fishing or netting)
	prompt.set_meta("tool_name", name)

static func hud_button(panel_name: String, shown: bool, main: Node) -> void:
	main.get("_hud").set_panel_visible(panel_name, not shown)
	main.call("_toggle_panel", panel_name)
