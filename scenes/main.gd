extends Node3D
const Simulation = preload("res://core/simulation.gd")
const GameData = preload("res://core/game_data.gd")
const WorldBuilder = preload("res://world/world_builder.gd")
const Grid = preload("res://core/grid.gd")
const PlayerScene = preload("res://scenes/player.tscn")
const PlayerView = preload("res://render/player_view.gd")
const SkyLib = preload("res://render/sky.gd")
const PostGrade = preload("res://render/post_grade.gd")
const TerrainMesh = preload("res://render/terrain_mesh.gd")
const HudScene = preload("res://scenes/hud.tscn")
var _sim: RefCounted = null
var _world: RefCounted = null
var _player: CharacterBody3D = null
var _hud: CanvasLayer = null
var _sun: DirectionalLight3D = null
var _moon: DirectionalLight3D = null
var _env: Environment = null
var _sky_mat: ShaderMaterial = null
var _player_view: RefCounted = null
var _data: Dictionary = {}
var _names: Dictionary = {}
var _textures: Dictionary = {}
var _yaw: float = 0.0
var _pitch: float = -0.35
var _drive_active: bool = false
var _drive_dir: Vector2 = Vector2.ZERO
var _drive_sprint: bool = false
var _drive_yaw: float = 0.0
var _sky_timer: float = 0.0
var _hud_timer: float = 0.0
var _time_sec: float = 0.0
var _panels: Dictionary = {"inventory": false, "crafting": false, "journal": false}
const Hints := preload("res://play/hints.gd")
const SaveFile := preload("res://core/save_file.gd")
const SaveState := preload("res://play/save_state.gd")
const TitleScreen := preload("res://ui/title.gd")
const SettingsHost := preload("res://ui/settings_host.gd")
const SettingsPanel := preload("res://ui/settings_panel.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const MainKeys := preload("res://scenes/main_keys.gd")
func _ready() -> void:
	if not has_meta("boot_built"): start_game()  # 있으면 scenes/main_boot.gd가 이미 지었다
	if not preload("res://play/save_shape.gd").resume(self) and _wants_title():  # 섬 모양이 다른 저장을 이어 불러오는 중이면 시작 화면 없이
		_show_title()

func _headless() -> bool:
	return DisplayServer.get_name() == "headless"
func _p(key: Key) -> bool:
	return MainKeys.down(self, key)
func _wade(xz: Vector2, minute: int, weather: Dictionary) -> Dictionary:
	return _world.wade_water_at(xz, minute, weather) if _world.has_method("wade_water_at") else _world.water_at(xz, minute, weather)
func _current_minute() -> int:
	if _sim.has_method("get_total_minutes"):
		var total: int = int(_sim.get_total_minutes())
		preload("res://world/water.gd").day_start = total - total % 1440
		return total % 1440
	return int(_sim.get_state_view().get("minute_of_day", 0))

func start_game(seed_value: int = 2026) -> Dictionary:
	_data = GameData.load_data()
	_world = WorldBuilder.new()
	preload("res://play/save_shape.gd").prepare(self)
	var world: Dictionary = _world.generate_world(seed_value)
	if not bool(world.get("ok", false)):
		return {"ok": false}
	_sim = Simulation.new()
	var sim_result: Dictionary = _sim.new_game(seed_value, _data, world)
	if not bool(sim_result.get("ok", false)):
		return {"ok": false}
	var ecosystem: RefCounted = _sim.get_ecosystem()
	var homes: PackedInt32Array = PackedInt32Array()
	for land_id: int in ecosystem.get_land_cells():
		if int(ecosystem.get_cell_count(land_id, "A06")) > 0:
			homes.append(land_id)
	var pick: Dictionary = preload("res://play/start_spot.gd").pick(world["landmarks"]["passable"], _sim.get_plant_biomass_map(), homes)
	if not bool(pick.get("ok", false)):
		return {"ok": false}
	var center: Vector2 = pick.get("position", Vector2.ZERO)
	_sim.update_activation(center)
	_names = GameData.names(_data)
	_textures = GameData.ground_textures()
	if not _textures.is_empty():
		TerrainMesh.set_textures(_textures)
	var terrain_root: Node3D = Node3D.new()
	terrain_root.name = "TerrainRoot"
	add_child(terrain_root)
	var water_root: Node3D = Node3D.new()
	water_root.name = "WaterRoot"
	add_child(water_root)
	var settlement_root: Node3D = Node3D.new()
	settlement_root.name = "SettlementRoot"
	add_child(settlement_root)
	_world.attach(terrain_root, water_root, settlement_root)
	var scenery: Dictionary = get_meta("scenery_assets") if has_meta("scenery_assets") else GameData.scenery_assets()
	if not scenery.is_empty(): set_meta("scenery_assets", scenery); _world.set("_talus_assets", scenery)  # 돌무더기도 같은 것을 쓴다
	_sim.set_minute(390)  # 첫 물 조각과 날씨를 굽기 전에 시작 시각으로 (00:00 조수로 구웠다가 튀지 않게)
	var minute: int = _current_minute()
	var weather: Dictionary = _sim.get_weather()
	var attempts: int = 0
	while attempts < 200:
		var r: Dictionary = _world.update_stream(center, minute, weather, 4)
		if int(r.get("remaining_count", 1)) == 0 and int(r.get("pending_collisions", 1)) == 0:
			break
		attempts += 1
	var spawn: Vector3 = Vector3(center.x, _world.height_at(center) + 0.3, center.y)
	var cabin: Node3D = null
	for child_value: Node in settlement_root.get_children():
		var candidate: Node3D = child_value as Node3D
		if candidate != null and candidate.has_meta("structure_type") and String(candidate.get_meta("structure_type")) == "cabin":
			cabin = candidate
			break
	if cabin != null:
		var foundation: MeshInstance3D = cabin.get_node_or_null("Foundation") as MeshInstance3D
		if foundation != null and foundation.mesh != null:
			if foundation.get_node_or_null("CabinFloor") == null:
				var floor_body: StaticBody3D = StaticBody3D.new()
				floor_body.name = "CabinFloor"
				var floor_shape: CollisionShape3D = CollisionShape3D.new()
				floor_shape.shape = foundation.mesh.create_trimesh_shape()
				floor_body.add_child(floor_shape)
				foundation.add_child(floor_body)
			var cabin_local: Vector3 = cabin.transform.affine_inverse() * spawn
			if absf(cabin_local.x) < 2.33 and absf(cabin_local.z) < 1.93:
				spawn.y = cabin.position.y + 0.61
	_make_environment()
	_make_lights()
	_supply_assets()
	_make_player(spawn)
	_setup_effects(seed_value)
	_setup_settings()
	_update_cabin_camera()  # 반사가 저장된 화질 단계를 보고 만들어지게 설정 뒤에
	_setup_homestead(seed_value)
	set_meta("player_action", preload("res://play/player_action.gd").new())
	set_meta("action_view", {"active": false, "kind": "", "phase": 0.0, "contact": false, "target": Vector3.ZERO, "payload": {}, "cancelled": false})
	if has_meta("action_result"):
		remove_meta("action_result")
	_make_hud()
	if is_inside_tree(): _update_sky()
	return {"ok": true, "spawn": spawn}

func _make_environment() -> void:
	preload("res://scenes/main_sky.gd").new()._make_environment(self)
func _make_lights() -> void:
	preload("res://scenes/main_sky.gd").new()._make_lights(self)

func _make_player(spawn: Vector3) -> void:
	_player = PlayerScene.instantiate() as CharacterBody3D
	_player.position = spawn
	add_child(_player)
	_player.add_child(preload("res://player/camera_zoom.gd").new())
	_player_view = PlayerView.new()
	var visual: Node3D = _player_view.build(_player) as Node3D
	var lod0: Variant = get_meta("player_lod0") if has_meta("player_lod0") else null
	var lod1: Variant = get_meta("player_lod1") if has_meta("player_lod1") else null
	if _player_view.has_method("set_model"):
		_player_view.set_model(lod0, lod1)
	elif visual != null:
		var rig: Variant = preload("res://render/player_rig.gd").new()
		var result: Variant = rig.setup(lod0, lod1) if rig != null else {}
		if not (result is Dictionary) or not bool((result as Dictionary).get("ok", false)):
			if rig is Object:
				(rig as Object).free()
		else:
			for child in _player.get_children():
				if child != visual:
					(child as Node).hide()
			visual.position.y = 0.0
			(rig as Node3D).name = "PlayerRig"
			visual.add_child(rig as Node)
	_player.set_camera_angles(_yaw, _pitch)
func _make_hud() -> void:
	_hud = HudScene.instantiate() as CanvasLayer
	add_child(_hud)
	_hud.craft_requested.connect(_on_craft_requested)
	_hud.panel_toggled.connect(preload("res://scenes/main_panels.gd").hud_button.bind(self))
	preload("res://scenes/main_panels.gd").new().add_pause_menu(self)

func _on_craft_requested(id: String) -> void:
	preload("res://scenes/main_panels.gd").new().craft_begin(self, id)
func _process(delta: float) -> void:
	if _sim == null or _player == null:
		return
	_update_cabin_camera(); MainKeys.sync_mouse(self)
	var settings_open_now: bool = has_meta("settings_open") and bool(get_meta("settings_open"))
	if not settings_open_now:
		_time_sec += delta
		if _sky_mat != null:
			_sky_mat.set_shader_parameter("time_sec", _time_sec)
	var arg_count: int = int(get_meta("sim_advance_args", -1))
	if arg_count < 0:
		arg_count = 0
		for method_value in _sim.get_method_list():
			var method: Dictionary = method_value as Dictionary
			if String(method.get("name", "")) == "advance_seconds":
				arg_count = (method.get("args", []) as Array).size()
				break
		set_meta("sim_advance_args", arg_count)
	if arg_count == 3:
		_sim.advance_seconds(delta, 2000, false)
		_update_effects(delta)
		preload("res://play/field_sight.gd").new().watch(self, delta)
	else:
		_sim.advance_seconds(delta, 2000)
	var xz: Vector2 = Vector2(_player.position.x, _player.position.z)
	_world.update_stream(xz, _current_minute(), _sim.get_weather(), 1)
	_world.update_water_params(_current_minute(), _sim.get_weather(), Vector2(1.0, 0.3), null, 0.0, _time_sec)
	_world.update_structures(float(_current_minute()) / 1440.0 * 24.0, _time_sec)
	_update_view(delta); preload("res://render/bush_field.gd").new().follow(self); preload("res://render/player_tracks.gd").new().update(self, delta)
	var butterflies_v: Variant = get_meta("butterflies") if has_meta("butterflies") else null
	if not (butterflies_v is Object) or not is_instance_valid(butterflies_v) or not (butterflies_v as Object).has_method("update"):
		butterflies_v = preload("res://render/butterflies.gd").new()
		set_meta("butterflies", butterflies_v)
	if butterflies_v is Object and (butterflies_v as Object).has_method("update"):
		(butterflies_v as Object).call("update", self)
	var speed: float = Vector2(_player.velocity.x, _player.velocity.z).length()
	var normal: Vector3 = _player.get_floor_normal() if _player.is_on_floor() else Vector3.UP
	var spring: Node = _player_part("SpringArm3D")
	var camera: Node3D = _player_part("Camera3D") as Node3D
	var distance: float = camera.global_position.distance_to(_player.global_position) if camera != null else 0.0
	var inspect: bool = has_meta("player_inspect")
	if inspect:
		remove_meta("player_inspect")
	var visual: Node3D = _player.get_node_or_null("PlayerVisual") as Node3D
	_turn_visual(visual, _player.velocity, delta)
	var rig: Node = visual.get_node_or_null("PlayerRig") if visual != null else null
	if rig != null and rig.has_method("tick"):
		rig.tick(speed, delta, normal, distance, inspect)
	elif _player_view.has_method("set_model"):
		_player_view.update_animation(speed, delta, -1.0, normal, distance, inspect)
	else:
		_player_view.update_animation(speed, delta)
	_update_shade_exposure(delta)
	_sky_timer += delta
	if _sky_timer >= 0.5:
		_sky_timer = 0.0
		_update_sky()
	if delta > 0.0 and is_finite(delta):
		var disp_speed: float = xz.distance_to(get_meta("hint_last_xz") as Vector2) / delta if has_meta("hint_last_xz") else 0.0
		set_meta("hint_last_xz", xz)
		if (is_finite(speed) and speed >= 0.5) or (is_finite(disp_speed) and disp_speed >= 0.5 and disp_speed <= 20.0):
			set_meta("hint_walk_seconds", float(get_meta("hint_walk_seconds", 0.0)) + minf(delta, 1.0))
	_hud_timer += delta
	if _hud_timer >= 0.25:
		_hud_timer = 0.0
		_refresh_hud()
	_update_prompt(delta)

func _physics_process(_delta: float) -> void:
	if _player == null or _sim == null:
		return
	var action_view: Dictionary = preload("res://scenes/main_actions.gd").new().update(self, _delta)  # 자국으로 걷기가 주행 방향을 바꾸므로 입력보다 먼저
	var dir: Vector2 = Vector2.ZERO
	var sprint: bool = false
	var yaw: float = _yaw
	if _drive_active:
		dir = _drive_dir
		sprint = _drive_sprint
		yaw = _drive_yaw
	else:
		var x_move: float = (1.0 if _p(KEY_D) or _p(KEY_RIGHT) else 0.0) - (1.0 if _p(KEY_A) or _p(KEY_LEFT) else 0.0)
		var y_move: float = (1.0 if _p(KEY_W) or _p(KEY_UP) else 0.0) - (1.0 if _p(KEY_S) or _p(KEY_DOWN) else 0.0)
		dir = MainKeys.move(self, Vector2(x_move, y_move), _delta)
		if dir.length() > 1.0:
			dir = dir.normalized()
		sprint = _p(KEY_SHIFT)
	if preload("res://scenes/main_panels.gd").window_open(self):  # 창이 열려 있으면 걷지 않는다
		dir = Vector2.ZERO
		sprint = false
	if bool(action_view.get("active", false)):
		dir = Vector2.ZERO
		sprint = false
	var push: Vector2 = dir  # 앞을 보는 거리는 뒤로 걷기로 줄이기 전 입력으로 잰다
	dir *= preload("res://scenes/main_back.gd").pace(_player.get_node_or_null("PlayerVisual") as Node3D, dir, _player.compute_move_direction(dir, yaw), sprint, _delta)
	var minute: int = _current_minute()
	var weather: Dictionary = _sim.get_weather()
	var here: Dictionary = _wade(Vector2(_player.position.x, _player.position.z), minute, weather)
	var cur_depth: float = float(here.get("depth", 0.0))
	var ahead_depth: float = 0.0
	var decks := preload("res://scenes/main_deck.gd")  # 잔교, 다리, 습지 데크 위는 물이 아니다
	var on_deck: bool = decks.surface(self, _player.position, here) != ""
	if on_deck:
		cur_depth = 0.0
	if dir.length() > 0.01:
		var move: Vector3 = _player.compute_move_direction(push, yaw)
		var ahead: Vector2 = Vector2(_player.position.x + move.x * 1.2, _player.position.z + move.z * 1.2)
		var there: Dictionary = _wade(ahead, minute, weather)
		ahead_depth = 0.0 if decks.surface(self, _player.position + move * 1.2, there, 1.3, on_deck) != "" else float(there.get("depth", 0.0))
		if not on_deck and ahead_depth > 0.6:
			var way: Dictionary = preload("res://scenes/main_water_edge.gd").steer(self, push, yaw, cur_depth, ahead_depth, minute, weather, _delta)
			dir = dir.rotated(way["turn"]) * float(way["pace"])
			ahead_depth = way["depth"]
	_player.set_input(dir, sprint, yaw, cur_depth, ahead_depth)
	preload("res://scenes/main_rain_traces.gd").new().record(self)
	preload("res://play/idle_hint_clock.gd").new().tick(self, _delta)

func _input(event: InputEvent) -> void:
	var settings_open: bool = has_meta("settings_open") and bool(get_meta("settings_open"))
	if settings_open:
		var panel_value: Variant = get_meta("settings_panel") if has_meta("settings_panel") else null
		var settings_panel: Control = null
		if panel_value is Control and is_instance_valid(panel_value):
			settings_panel = panel_value as Control
		var capturing: bool = settings_panel != null and String(settings_panel.call("get_capture")) != ""
		var plain_escape: bool = event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo and (event as InputEventKey).keycode == KEY_ESCAPE
		if not (plain_escape and not capturing):
			if settings_panel != null:
				settings_panel.call("handle_input", event)
			return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion: InputEventMouseMotion = event as InputEventMouseMotion
		apply_mouse_look(motion.relative)
	elif event is InputEventMouseButton:
		var button: InputEventMouseButton = event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT and button.pressed and not _headless() and not preload("res://scenes/main_panels.gd").window_open(self):
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey or event is InputEventJoypadButton:
		var key: InputEventKey = MainKeys.canon(self, event)
		if key != null and key.pressed and not key.echo:
			if key.keycode == KEY_ESCAPE:
				var notebook_open: bool = false
				if has_meta("notebook_panel"):
					var panel_value: Variant = get_meta("notebook_panel")
					if panel_value is Control and is_instance_valid(panel_value) and (panel_value as Control).visible:
						(panel_value as Control).visible = false
						_panels["journal"] = false
						notebook_open = true
				if not notebook_open and not preload("res://scenes/main_panels.gd").new().close_old_journal(self):
					preload("res://scenes/main_panels.gd").new().escape_menu(self)
				return
			if bool(get_meta("settings_open", false)):
				return
			if key.keycode in [KEY_E, KEY_F, KEY_G] and preload("res://scenes/main_panels.gd").window_open(self):
				return  # 창이 열려 있으면 새 동작을 시작하지 않는다
			if key.keycode == KEY_E:
				var drink: Dictionary = _drink_target()
				if bool(drink.get("ok", false)):
					var drink_target_v: Variant = drink.get("target", Vector3.ZERO)
					var drink_target: Vector3 = Vector3.ZERO
					if drink_target_v is Vector3:
						drink_target = drink_target_v as Vector3
					preload("res://scenes/main_actions.gd").new().begin(self, "drink", drink_target, {})
				elif not preload("res://scenes/main_actions.gd").new().begin_tool(self) and _player != null and _sim != null:
					var cell: int = Grid.cell_id(Grid.world_to_cell(Vector2(_player.position.x, _player.position.z)))
					var biomass: Dictionary = _sim.get_plant_biomass_map()
					var p04: PackedFloat32Array = biomass.get("P04", PackedFloat32Array())
					var p03: PackedFloat32Array = biomass.get("P03", PackedFloat32Array())
					var grass: float = p04[cell] if cell >= 0 and cell < p04.size() else 0.0
					var bush: float = p03[cell] if cell >= 0 and cell < p03.size() else 0.0
					var kind: String = "pick_high" if bush >= 1.0 and bush > grass else "pick_low"
					var ground: float = float(_world.height_at(Vector2(_player.position.x, _player.position.z))) if _world != null else _player.position.y
					var offset_y: float = 0.95 if kind == "pick_high" else 0.05
					var target: Vector3 = Vector3(_player.position.x, ground + offset_y, _player.position.z)
					preload("res://scenes/main_actions.gd").new().begin(self, kind, target, {})
			elif key.keycode == KEY_TAB:
				_toggle_panel("inventory")
			elif key.keycode == KEY_C:
				_toggle_panel("crafting")
			elif key.keycode == KEY_J:
				_toggle_panel("journal")
			elif key.keycode == KEY_F:
				if _player != null and _sim != null:
					var ground_f: float = float(_world.height_at(Vector2(_player.position.x, _player.position.z))) if _world != null else _player.position.y
					var target_f: Vector3 = Vector3(_player.position.x, ground_f + 0.10, _player.position.z)
					preload("res://scenes/main_actions.gd").new().begin(self, "inspect", target_f, {})
			elif key.keycode == KEY_G:
				if not preload("res://scenes/main_actions.gd").new().sip_beside_fishing(self): preload("res://play/farm_actions.gd").new().act(self)
			elif key.keycode == KEY_F5:
				save_game()
			elif key.keycode == KEY_F9:
				load_game()

func _drink_target(peek: bool = false) -> Dictionary:  # peek: 안내문과 G용. 낚시 예정을 건드리지 않는다
	if _player == null or _sim == null or _world == null:
		return {"ok": false}
	var p: Vector3 = _player.position
	var yaw: float = _drive_yaw if _drive_active else _yaw
	var dir: Vector3 = _player.compute_move_direction(Vector2.DOWN, yaw)
	var f: Vector2 = Vector2(dir.x, dir.z)
	if f.length() < 0.001:
		return {"ok": false}
	f = f.normalized()
	var ahead: Vector2 = Vector2(p.x, p.z) + f * 1.5
	var water: Dictionary = _wade(ahead, _current_minute(), _sim.get_weather())
	var kind: String = str(water.get("kind", "DRY"))
	var fishing: bool = preload("res://play/fishing_spot.gd").ready(self) if kind == "LAKE" or kind == "RIVER" else false
	if not peek: set_meta("fish_first", fishing)
	var netting: bool = preload("res://play/fishing_spot.gd").netting(self) if kind == "LAKE" or kind == "RIVER" else false
	if (kind != "LAKE" and kind != "RIVER") or ((fishing or netting) and not peek):
		return {"ok": false}
	var sip: Dictionary = {"ok": true, "target": Vector3(ahead.x, float(water.get("surface_y", p.y)), ahead.y)}
	if peek: sip["fishing"] = fishing; sip["netting"] = netting
	return sip

func _toggle_panel(panel_name: String, paper: Texture2D = null, sketches: Dictionary = {}) -> Dictionary:
	return MainKeys.free_mouse(self, preload("res://scenes/main_panels.gd").new()._toggle_panel(self, panel_name, paper, sketches))
func _update_sky() -> void:
	preload("res://scenes/main_sky.gd").new()._update_sky(self)
	preload("res://render/crop_view.gd").new().update(self, _world, _sim)
func _refresh_hud() -> void:
	if _sim == null or _hud == null:
		return
	var lean: bool = _sim.has_method("get_inventory") and _sim.has_method("get_catalog") and _sim.has_method("get_journal")
	var view: Dictionary = _hud_view() if lean else _sim.get_state_view()
	_hud.update_clock(_sim.get_total_minutes())
	_hud.update_weather(view.get("weather", {}))
	_hud.update_inventory(view.get("inventory_slots", []), _names)
	if not lean or view.has("recipes"):
		_hud.update_recipes(view.get("recipes", []), view.get("craftable_map", {}), view.get("inventory_slots", []))
	_hud.update_journal(view.get("journal_entries", {}), _names)
	poll_hint()
	preload("res://ui/sight_note.gd").badge(self, _hud)
	preload("res://audio/nature_mood.gd").new().update(self, view, 0.25)
## get_state_view()는 토양 평균, 동물 합계, 지형 사전 복사까지 만든다. 화면 글에 쓰는 값만 읽는다.
## 제작 목록은 가방에만 달렸으므로 가방(이나 HUD, 판)이 바뀐 때만 "recipes"를 넣는다
func _hud_view() -> Dictionary:
	var inv: RefCounted = _sim.get_inventory()
	var slots: Array = inv.get_state() if inv != null else []
	var journal: RefCounted = _sim.get_journal()
	var view: Dictionary = {"minute_of_day": _sim.get_total_minutes() % 1440, "weather": _sim.get_weather(), "inventory_slots": slots, "journal_entries": journal.get_all_entries() if journal != null else {}}
	var key: Array = [slots, _hud.get_instance_id(), _sim.get_instance_id()]
	if has_meta("hud_recipe_key") and get_meta("hud_recipe_key") == key:
		return view
	set_meta("hud_recipe_key", key)
	var catalog: RefCounted = _sim.get_catalog()
	var recipes: Array = []
	var craftable: Dictionary = {}
	for rid: String in (_sim.get("_recipe_ids") if catalog != null else []):
		var recipe: Dictionary = catalog.get_recipe(rid)
		recipes.append(recipe)
		if inv != null:
			craftable[rid] = bool(preload("res://player/crafting.gd").can_craft(recipe, inv).get("ok", false))
	view["recipes"] = recipes
	view["craftable_map"] = craftable
	return view
func set_drive(dir: Vector2, sprint: bool, yaw: float) -> void:
	_drive_active = true
	_drive_dir = dir
	_drive_sprint = sprint
	_drive_yaw = yaw
func gather_here() -> Dictionary:
	if _player == null or _sim == null:
		return {"ok": false, "code": "NOTHING_HERE", "amount": 0}
	var cell: Vector2i = Grid.world_to_cell(Vector2(_player.position.x, _player.position.z))
	var id: int = int(get_meta("gather_cell")) if has_meta("gather_cell") else Grid.cell_id(cell)
	var biomass: Dictionary = _sim.get_plant_biomass_map()
	var best_id: String = ""
	var best_amount: float = 0.0
	for pair: Array in [["P04", "fiber"], ["P03", "berry"], ["P01", "wood"], ["P07", "stone"]]:
		var arr: PackedFloat32Array = biomass.get(pair[0], PackedFloat32Array())
		var amount: float = arr[id] if id >= 0 and id < arr.size() else 0.0
		if amount >= 1.0 and amount > best_amount:
			best_amount = amount
			best_id = pair[0]
	if best_id == "" or (get_meta("fish_first", false) and preload("res://play/fishing_spot.gd").ready(self)):
		var pxz: Vector2 = Vector2(_player.position.x, _player.position.z); var inv: RefCounted = _sim.get_inventory(); var eco: RefCounted = _sim.get_ecosystem() if inv != null and inv.count_item("fishing_rod") >= 1 and _world != null else null; var activation: RefCounted = _sim.get_activation() if inv != null and inv.count_item("bug_net") >= 1 else null; var fish_id: int = -1; var fish_dist: float = 0.0; var catch_agent_id: int = -1; var catch_home_id: int = -1; var catch_dist: float = 0.0; var _hud_ok: bool = false
		for off: Vector2i in ([Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1)] if eco != null else []): var cand_cell: Vector2i = Vector2i(cell.x + off.x, cell.y + off.y); var cand_id: int = Grid.cell_id(cand_cell); var center: Vector2 = Grid.cell_center(cand_cell); var dist: float = center.distance_to(pxz); var fish_ok: bool = cand_id >= 0 and dist <= 12.0 and eco.get_cell_count(cand_id, "A04") >= 1 and float(_world.water_at(center, _current_minute(), _sim.get_weather()).get("depth", 0.0)) >= 0.3 and (fish_id < 0 or dist < fish_dist or (dist == fish_dist and cand_id < fish_id)); fish_id = cand_id if fish_ok else fish_id; fish_dist = dist if fish_ok else fish_dist
		var swim: Dictionary = preload("res://play/fishing_spot.gd").swimming(self, pxz) if eco != null else {}
		if fish_id >= 0 or not swim.is_empty(): var fish_result: Dictionary = _sim.try_action({"kind": "fish", "item_id": "koi_fish", "species_id": "A04", "amount": 1}.merged(swim if not swim.is_empty() else {"cell_id": fish_id, "distance": fish_dist})); var fish_shown: Dictionary = fish_result.duplicate(true); fish_shown["item_id"] = "koi_fish"; _hud_ok = _hud != null and _hud.call("show_action_result", fish_shown) == null; return fish_result
		for entry_v: Variant in (activation.get_active_agents() if activation != null else []): var entry: Dictionary = entry_v as Dictionary if entry_v is Dictionary else {}; var pos_v: Variant = entry.get("position", null); var pos: Vector2 = pos_v as Vector2 if pos_v is Vector2 else Vector2.INF; var agent_id: int = int(entry.get("agent_id", 0)); var agent_dist: float = pos.distance_to(pxz); var agent_ok: bool = entry_v is Dictionary and str(entry.get("species_id", "")) == "A02" and agent_id > 0 and not activation.is_captured(agent_id) and pos_v is Vector2 and agent_dist <= 5.0 and (catch_agent_id < 0 or agent_dist < catch_dist or (agent_dist == catch_dist and agent_id < catch_agent_id)); catch_agent_id = agent_id if agent_ok else catch_agent_id; catch_home_id = int(entry.get("home_cell_id", -1)) if agent_ok else catch_home_id; catch_dist = agent_dist if agent_ok else catch_dist
		var catch_result: Dictionary = _sim.try_action({"kind": "catch", "item_id": "firefly", "species_id": "A02", "agent_id": catch_agent_id, "cell_id": catch_home_id, "amount": 1, "distance": catch_dist}) if catch_agent_id > 0 else {"ok": false, "code": "NOTHING_HERE", "amount": 0}; var catch_shown: Dictionary = catch_result.duplicate(true).merged({"item_id": "firefly"}, true) if catch_agent_id > 0 else catch_result; _hud_ok = _hud != null and _hud.call("show_action_result", catch_shown) == null; return catch_result
	var item_ids: Dictionary = {"P04": "fiber", "P03": "berry", "P01": "wood", "P07": "stone"}
	var item_id: String = str(item_ids.get(best_id, ""))
	var result: Dictionary = _sim.try_action({"kind": "gather", "item_id": item_id, "species_id": best_id, "cell_id": id, "amount": 1, "distance": 0.0})
	var shown: Dictionary = result.duplicate(true)
	shown["item_id"] = item_id
	_hud.show_action_result(shown)
	return result

func set_minute(minute: int) -> void:
	_sim.set_minute(minute)
	_update_sky()
func get_player() -> CharacterBody3D:
	return _player
func get_simulation() -> RefCounted:
	return _sim
func get_world_builder() -> RefCounted:
	return _world
func get_hud() -> CanvasLayer:
	return _hud
func get_sun() -> DirectionalLight3D:
	return _sun
func get_environment() -> Environment:
	return _env
func _setup_effects(seed_value: int) -> void:
	preload("res://scenes/main_effects.gd").new()._setup_effects(self, seed_value)
func _update_effects(delta: float) -> void:
	set_meta("watch_delta", delta)
	preload("res://scenes/main_effects.gd").new()._update_effects(self, delta)
	preload("res://scenes/main_air.gd").new().update(self, delta)
func inspect_trail() -> Dictionary:
	return preload("res://scenes/main_tracking.gd").new().inspect_trail(self)
func watch_animals(targets: Array, views: Dictionary) -> Dictionary:
	return preload("res://scenes/main_tracking.gd").new().watch_animals(self, preload("res://play/gaze.gd").new().gate(self, targets, views), views)
func poll_hint() -> Dictionary:
	return preload("res://scenes/main_tracking.gd").new().poll_hint(self)
func save_game(slot: String = "quick") -> Dictionary:
	return preload("res://scenes/main_slots.gd").new().save_game(self, slot)
func load_game(slot: String = "quick") -> Dictionary:
	return preload("res://play/save_shape.gd").load_game(self, slot)
func _update_shade_exposure(delta: float) -> float:
	return preload("res://scenes/main_sky.gd").new()._update_shade_exposure(self, delta)
func _water_distance_m(xz: Vector2, biome: String) -> float:
	return preload("res://scenes/main_water.gd").new()._water_distance_m(self, xz, biome)
func _update_view(delta: float) -> void:
	if _player == null or _world == null:
		return
	var pxz: Vector2 = Vector2(_player.position.x, _player.position.z)
	if not has_meta("shallows_view"):
		set_meta("shallows_view", preload("res://render/shallows_view.gd").new())
	get_meta("shallows_view").update(self)
	preload("res://scenes/main_scatter.gd").new().update(self, delta)
	var stored: Variant = (get_meta("view_assets") if has_meta("view_assets") else null)
	if not (stored is Dictionary):
		stored = {"grove": GameData.grove_assets(), "bush": GameData.bush_assets(), "animals": GameData.animal_scenes(), "scenery": get_meta("scenery_assets") if has_meta("scenery_assets") else GameData.scenery_assets()}
		set_meta("view_assets", stored)
	var grove: Dictionary = (stored as Dictionary).get("grove", {}) if (stored as Dictionary).get("grove", {}) is Dictionary else {}
	var bush: Dictionary = (stored as Dictionary).get("bush", {}) if (stored as Dictionary).get("bush", {}) is Dictionary else {}
	var animals: Dictionary = (stored as Dictionary).get("animals", {}) if (stored as Dictionary).get("animals", {}) is Dictionary else {}
	var scenery: Dictionary = (stored as Dictionary).get("scenery", {}) if (stored as Dictionary).get("scenery", {}) is Dictionary else {}
	var scenery_minute: int = _current_minute() if _sim != null else 720
	var scenery_weather: Dictionary = _sim.get_weather() if _sim != null else {}
	preload("res://render/waterside_view.gd").new().update(self, _world, pxz, scenery, scenery_minute, scenery_weather)
	set_meta("flora_spread", true); preload("res://render/flora_view.gd").new().update(self, _sim, _world, pxz, _time_sec, scenery)
	if grove.is_empty() and bush.is_empty() and animals.is_empty():
		return
	var building: bool = bool(get_meta("view_building", false))
	if building:
		grove_tick.emit()
		building = bool(get_meta("view_building", false))
	var center_now_value: Variant = get_meta("view_center", pxz)
	var center_now: Vector2 = center_now_value as Vector2 if center_now_value is Vector2 else pxz
	var far: bool = pxz.distance_to(center_now) > 240.0
	var other_cell: Vector2 = _grove_cell_near(pxz, center_now) if far else Vector2.INF
	var stage: Variant = (get_meta("view_stage") if has_meta("view_stage") else null)
	var center: Vector2 = center_now
	var stage_ok: bool = typeof(stage) == TYPE_OBJECT and is_instance_valid(stage) and (stage as Node3D) != null
	if other_cell != Vector2.INF and not grove.is_empty() and stage_ok and (pxz.distance_to(center_now) <= 300.0 or is_equal_approx(pxz.distance_to(center_now), 320.0)):
		if not building:
			_grove_build(grove, pxz)
			building = true
		other_cell = Vector2.INF
	if not stage_ok and far and other_cell != Vector2.INF and not grove.is_empty():  # 지워진 먼 숲은 새 자리에서 나눠 다시 세운다
		set_meta("view_gone_sec", float(get_meta("view_gone_sec", 0.0)) + delta)
		if not building and float(get_meta("view_gone_sec")) >= 1.0:  # 1초 머물러야 세운다. 지나치는 자리는 짓지 않는다
			set_meta("view_gone_sec", 0.0)
			_grove_build(grove, pxz)
		return
	if not stage_ok or other_cell != Vector2.INF:
		if stage_ok:
			_view_clear((get_meta("view_zone") if has_meta("view_zone") else null), stage)
		if far and (not stage_ok or pxz.distance_to(center_now) > 300.0):
			return
		center = pxz
		var new_stage: Node3D = Node3D.new()
		new_stage.name = "ViewStage"
		add_child(new_stage)
		set_meta("view_stage", new_stage)
		set_meta("view_zone", null)
		set_meta("view_animals", [])
		if not grove.is_empty():
			var zone_v: Variant = preload("res://grove/zone.gd").new()
			var built: Variant = zone_v.build(new_stage, _world, pxz, grove, 7, _current_minute())
			if built is Dictionary and bool((built as Dictionary).get("ok", false)):
				var root: Variant = (built as Dictionary).get("root", null)
				if root is Node3D and is_instance_valid(root as Node3D):
					(root as Node3D).name = "GroveRoot"
				var built_center: Variant = (built as Dictionary).get("center", null)
				center = built_center as Vector2 if built_center is Vector2 else center
				set_meta("view_zone", zone_v)
			else:
				_view_clear(zone_v, null)
		set_meta("view_center", center)
	if pxz.distance_to(center) > 300.0 and not building:
		_view_clear((get_meta("view_zone") if has_meta("view_zone") else null), (get_meta("view_stage") if has_meta("view_stage") else null))
		return
	var zone_update: Variant = (get_meta("view_zone") if has_meta("view_zone") else null)
	if zone_update is Object and is_instance_valid(zone_update as Object) and (zone_update as Object).has_method("update_lod"):
		zone_update.call("update_lod", pxz)
	if not bush.is_empty():
		preload("res://render/bush_field.gd").new().update((get_meta("view_stage") if has_meta("view_stage") else null) as Node3D, _sim, _world, pxz, bush, 7)
	var view_animals: Variant = get_meta("view_animals", [])
	if view_animals is Array:
		for rig_value in view_animals as Array:
			if rig_value is Node3D and is_instance_valid(rig_value as Node3D):
				rig_value.call("tick", "idle", 0.0, 0.0, _player.global_position.distance_to((rig_value as Node3D).global_position), delta)

func _supply_assets() -> void:
	var scenes: Dictionary = GameData.player_scenes()
	var art: Dictionary = GameData.notebook_art()
	if not scenes.is_empty():
		if scenes.has("lod0") and not has_meta("player_lod0"):
			set_meta("player_lod0", scenes.get("lod0"))
		if scenes.has("lod1") and not has_meta("player_lod1"):
			set_meta("player_lod1", scenes.get("lod1"))
	if not art.is_empty():
		if art.has("paper") and not has_meta("notebook_paper"):
			set_meta("notebook_paper", art.get("paper"))
		if art.has("sketches") and not has_meta("notebook_sketches"):
			set_meta("notebook_sketches", art.get("sketches"))
func _update_cabin_camera() -> void:
	if _player == null:
		return
	preload("res://scenes/main_reflection_fx.gd").new().update(self)
	preload("res://player/camera_zoom.gd").update(self)
func _wants_title() -> bool:
	return has_meta("title_force") or (not _headless() and _interactive_run())
func _interactive_run() -> bool:
	return Engine.get_main_loop().get_script() == null
func _has_save() -> bool:
	var result: Dictionary = SaveFile.read("quick")
	return bool(result.get("ok", false)) or String(result.get("code", "")) != "NO_FILE"
func _show_title() -> void:
	if has_meta("title_layer"):
		return
	var layer: CanvasLayer = CanvasLayer.new()
	layer.name = "TitleLayer"
	layer.layer = 20
	add_child(layer)
	var screen: Control = TitleScreen.new()
	screen.name = "TitleScreen"
	screen.setup(_has_save(), true)
	layer.add_child(screen)
	screen.chosen.connect(_on_title_chosen)
	set_meta("title_layer", layer)
	_process(0.0)
	_set_title_pause(true)
func _set_title_pause(paused: bool) -> void:
	set_process(not paused)
	set_physics_process(not paused)
	set_process_input(not paused)
	if _hud != null:
		_hud.visible = not paused
	if paused:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
func _close_title() -> void:
	if not has_meta("title_layer") or not preload("res://play/save_shape.gd").pending.is_empty():  # 다른 모양의 섬을 다시 여는 중이면 옛 섬을 드러내지 않는다
		return
	var layer: CanvasLayer = get_meta("title_layer") as CanvasLayer
	remove_meta("title_layer")
	layer.visible = false
	layer.queue_free()
	_set_title_pause(false); set_meta("mouse_want", true)
func _on_title_chosen(action: String) -> void:
	if action == "new":
		if not preload("res://play/save_shape.gd").new_game(self): _close_title()
	elif action == "continue":
		var result: Dictionary = load_game("quick")
		if bool(result.get("ok", false)):
			_close_title()
		elif has_meta("title_layer"):
			var layer: CanvasLayer = get_meta("title_layer") as CanvasLayer
			layer.get_node("TitleScreen").show_error(String(result.get("code", "")))
	elif action == "exit":
		var loop: Variant = Engine.get_main_loop()
		if loop != null and loop.has_method("qui" + "t"):
			loop.call("qui" + "t", 0)
	elif action == "settings":
		var menu: Control = null
		if has_meta("pause_menu"):
			var existing: Variant = get_meta("pause_menu")
			if existing is Control and is_instance_valid(existing as Control):
				menu = existing as Control
		if menu == null:
			var created: Variant = PauseMenu.new()
			if not created is Control:
				return
			menu = created as Control
			menu.name = "PauseMenu"
			if has_meta("title_layer") and get_meta("title_layer") is CanvasLayer:
				(get_meta("title_layer") as CanvasLayer).add_child(menu)
			else:
				add_child(menu)
			set_meta("pause_menu", menu)
			if not menu.has_meta("main_settings_hook"):
				menu.set_meta("main_settings_hook", true)
			if menu.has_signal("setting_changed"):
				menu.connect("setting_changed", Callable(self, "set_setting"))
		if menu != null:
			if not menu.is_connected("setting_changed", Callable(self, "set_setting")):
				menu.connect("setting_changed", Callable(self, "set_setting"))
			menu.call("open_menu", get_settings())
			for dead: String in ["SaveButton", "LoadButton"]:  # 타이틀에서 저장하면 새 섬이 옛 저장을 덮는다
				if menu.has_node(dead): (menu.get_node(dead) as Button).visible = false
	else:
		pass
func _update_prompt(delta: float) -> void:
	preload("res://scenes/main_panels.gd").new()._update_prompt(self, delta)
func _setup_settings() -> void:
	var host: RefCounted = SettingsHost.new()
	var sound: RefCounted = (get_meta("sound") if has_meta("sound") else null) as RefCounted
	host.load_saved(sound)
	set_meta("settings_host", host)
	set_meta("settings", host.state)
	set_meta("shake_strength", host.shake_strength())
	set_meta("settings_open", false)
func get_settings() -> RefCounted:
	var host_value: Variant = (get_meta("settings_host") if has_meta("settings_host") else null)
	if host_value is RefCounted and host_value.state is RefCounted:
		return host_value.state as RefCounted
	return null
func set_setting(key: String, value: Variant) -> Dictionary:
	var host_value: Variant = (get_meta("settings_host") if has_meta("settings_host") else null)
	if not host_value is RefCounted:
		return {"ok": false, "code": "NOT_READY"}
	var host: RefCounted = host_value as RefCounted
	var sound: RefCounted = (get_meta("sound") if has_meta("sound") else null) as RefCounted
	var result: Dictionary = host.set_value(key, value, sound)
	if bool(result.get("ok", false)):
		set_meta("shake_strength", host.shake_strength())
		host.apply_sound(sound)
		host.save_state()
	return result
func get_shake_strength() -> float:
	return float(get_meta("shake_strength", 1.0))
func apply_mouse_look(relative: Vector2) -> void:
	var sensitivity: float = 0.0028
	var host_value: Variant = (get_meta("settings_host") if has_meta("settings_host") else null)
	if host_value is RefCounted:
		sensitivity = (host_value as RefCounted).mouse_sensitivity()
	_yaw -= relative.x * sensitivity
	_pitch = clampf(_pitch - relative.y * sensitivity, deg_to_rad(-60.0), deg_to_rad(55.0))
	if _player != null:
		_player.set_camera_angles(_yaw, _pitch)
func _toggle_settings() -> Dictionary:
	var host_value: Variant = (get_meta("settings_host") if has_meta("settings_host") else null)
	if not host_value is RefCounted:
		return {"ok": false}
	var host: RefCounted = host_value as RefCounted
	var open: bool = not bool(get_meta("settings_open", false))
	if not open:
		if has_meta("settings_panel"):
			var panel_value: Variant = get_meta("settings_panel")
			if panel_value is Control and is_instance_valid(panel_value):
				(panel_value as Control).visible = false
		set_meta("settings_open", false)
		return {"ok": true, "open": false}
	var panel: Control = null
	if has_meta("settings_panel"):
		var existing_value: Variant = get_meta("settings_panel")
		if existing_value is Control and is_instance_valid(existing_value):
			panel = existing_value as Control
	if panel == null:
		var created: Variant = SettingsPanel.new()
		if not created is Control:
			return {"ok": false}
		panel = created as Control
		panel.name = "SettingsPanel"
		if _hud != null:
			_hud.add_child(panel)
		else:
			add_child(panel)
		set_meta("settings_panel", panel)
	var pixels: Vector2 = Vector2(1280.0, 720.0)
	if get_viewport() != null:
		var vr: Vector2 = get_viewport().get_visible_rect().size
		if vr.x >= 640.0 and vr.y >= 360.0 and is_finite(vr.x) and is_finite(vr.y):
			pixels = vr
	var state: RefCounted = get_settings()
	var opened: Variant = panel.call("open_panel", state, pixels)
	if not opened is Dictionary or not bool((opened as Dictionary).get("ok", false)):
		panel.visible = false
		return {"ok": false}
	panel.visible = true
	set_meta("settings_open", true)
	if not panel.is_connected("setting_changed", Callable(self, "set_setting")):
		panel.connect("setting_changed", Callable(self, "set_setting"))
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	return {"ok": true, "open": true}
func _view_clear(zone: Variant, stage: Variant) -> void:
	if zone is Object and is_instance_valid(zone as Object) and (zone as Object).has_method("clear"):
		zone.call("clear")
	var had: bool = stage != null
	if stage is Node and is_instance_valid(stage as Node):
		(stage as Node).free()
	if had:
		set_meta("view_stage", null)
	set_meta("view_zone", null)
	set_meta("view_animals", [])
func _grove_cell_near(pxz: Vector2, old_center: Vector2) -> Vector2:
	if _world == null or not _world.has_method("get_world_data"):
		return Vector2.INF
	var world_data: Variant = _world.get_world_data()
	var biomes: Variant = (world_data as Dictionary).get("biomes", null) if world_data is Dictionary else null
	var ids_value: Variant = (biomes as Dictionary).get("biome_ids", null) if biomes is Dictionary else null
	if not (ids_value is PackedByteArray):
		return Vector2.INF
	var ids: PackedByteArray = ids_value as PackedByteArray
	var base: Vector2i = Grid.world_to_cell(pxz)
	if base.x < 0 or base.y < 0:
		return Vector2.INF
	var old_cell: Vector2i = Grid.world_to_cell(old_center)
	var best_center: Vector2 = Vector2.INF
	var best_dist: float = INF
	var best_id: int = -1
	for dy: int in range(-6, 7):
		for dx: int in range(-6, 7):
			var cell: Vector2i = Vector2i(base.x + dx, base.y + dy)
			var cid: int = Grid.cell_id(cell)
			var c: Vector2 = Grid.cell_center(cell)
			var d: float = c.distance_to(pxz)
			if cid >= 0 and cid < ids.size() and d <= 80.0 and ids[cid] == 4 and cell != old_cell and (best_id < 0 or d < best_dist or (d == best_dist and cid < best_id)):
				best_id = cid
				best_dist = d
				best_center = c
	return best_center
func _setup_homestead(seed_value: int) -> Dictionary:
	if _world == null: return {"ok": false}
	var settlement_root: Node3D = get_node_or_null("SettlementRoot") as Node3D
	if settlement_root == null: return {"ok": false}
	if has_meta("homestead_root"):
		var old_root: Variant = get_meta("homestead_root") if has_meta("homestead_root") else null
		if old_root is Node:
			var old_node: Node = old_root as Node
			if is_instance_valid(old_node): old_node.free()
		remove_meta("homestead_root")
	var assets: Dictionary = {}
	if has_meta("scenery_assets"):
		var stored_assets: Variant = get_meta("scenery_assets") if has_meta("scenery_assets") else null
		assets = (stored_assets as Dictionary) if stored_assets is Dictionary else GameData.scenery_assets()
	else:
		assets = GameData.scenery_assets()
	if assets.is_empty(): return {"ok": false}
	set_meta("scenery_assets", assets)
	var result: Dictionary = preload("res://world/homestead.gd").new().build(settlement_root, _world, assets, seed_value)
	if bool(result.get("ok", false)):
		set_meta("homestead_root", result.get("root"))
		set_meta("homestead_keep_out", result.get("keep_out", []))
		set_meta("homestead_paths", result.get("paths", {}))
		var trails: Dictionary = preload("res://world/landmark_trails.gd").new().build(settlement_root, _world, assets, _textures)
		if bool(trails.get("ok", false)):
			set_meta("landmark_trails_root", trails.get("root"))
			set_meta("landmark_trails_paths", trails.get("paths", {}))
			set_meta("landmark_trails_keep_out", trails.get("keep_out", []))
		preload("res://world/signposts.gd").build(settlement_root, _world, result.get("paths", {}))
	return result
signal grove_tick

func _grove_build(grove: Dictionary, pxz: Vector2) -> void:
	set_meta("view_building", true)
	var zone_v: Variant = preload("res://grove/zone.gd").new()
	var new_stage: Node3D = Node3D.new()
	new_stage.name = "ViewStageNext"
	add_child(new_stage)
	var built: Variant = await zone_v.build_tick(new_stage, _world, pxz, grove, 7, _current_minute(), grove_tick)
	set_meta("view_building", false)
	if not (built is Dictionary and bool((built as Dictionary).get("ok", false))):
		zone_v.call("clear")  # 옛 숲의 거리 단계와 동물은 그대로 둔다
		if is_instance_valid(new_stage):
			new_stage.free()
		return
	_view_clear((get_meta("view_zone") if has_meta("view_zone") else null), (get_meta("view_stage") if has_meta("view_stage") else null))
	new_stage.name = "ViewStage"
	var root: Variant = (built as Dictionary).get("root", null)
	if root is Node3D and is_instance_valid(root as Node3D):
		(root as Node3D).name = "GroveRoot"
	set_meta("view_stage", new_stage)
	set_meta("view_zone", zone_v)
	var built_center: Variant = (built as Dictionary).get("center", null)
	var center: Vector2 = built_center as Vector2 if built_center is Vector2 else pxz
	set_meta("view_center", center)
func _player_part(part: String) -> Node:
	if _player == null or not is_instance_valid(_player):
		return null
	var meta_key: String = "player_" + part
	if has_meta(meta_key):
		var cached: Variant = get_meta(meta_key)
		if cached != null and is_instance_valid(cached):
			var cached_node: Node = cached as Node
			if cached_node != null and _player.is_ancestor_of(cached_node):
				return cached_node
		remove_meta(meta_key)
	var found: Node = _player.find_child(part, true, false)
	if found != null:
		set_meta(meta_key, found)
	return found
func _turn_visual(visual: Node3D, velocity: Vector3, delta: float) -> void:
	preload("res://scenes/main_back.gd").new().turn(visual, velocity, delta)
func _update_key_guide(delta: float) -> void: preload("res://scenes/main_panels.gd").new()._update_key_guide(self, delta)
func craft_here(recipe_id: String) -> Dictionary:
	return preload("res://scenes/main_panels.gd").new().craft_now(self, recipe_id)
