# file: ui/hud.gd
extends CanvasLayer

const ALL_SPECIES_IDS := ["P01", "P02", "P03", "P04", "P05", "P06", "P07", "P08", "A01", "A02", "A03", "A04", "A05", "A06", "A07", "A08", "A09", "A10"]
const WEATHER_LABELS := {"CLEAR": "맑음", "CLOUDY": "흐림", "RAIN": "비", "FOG": "짙은 안개", "GUST": "돌풍"}

signal craft_requested(recipe_id: String)
signal action_requested(action_kind: String, payload: Dictionary)
signal panel_toggled(panel_name: String, shown: bool)
signal use_item_requested(item_id: String)

var _top_bar: PanelContainer = null
var _clock_label: Label = null
var _weather_label: Label = null
var _status_label: Label = null
var _inventory_btn: Button = null
var _crafting_btn: Button = null
var _journal_btn: Button = null
var _inventory_panel: PanelContainer = null
var _crafting_panel: ScrollContainer = null
var _journal_panel: PanelContainer = null
var _inventory_list: ItemList = null
var _crafting_list: VBoxContainer = null
var _journal_list: ItemList = null
var _buttons_connected: bool = false
var _viewport_connected: bool = false
var _inventory_texts: Array[String] = []

const Water := preload("res://world/water.gd")
const Region := preload("res://world/region.gd")

const ITEM_LABELS := {"wood": "나무줄기", "stone": "돌조각", "fiber": "식물섬유", "leaf": "잎사귀", "berry": "야생열매", "plank": "목판", "clay": "점토", "koi_fish": "붕어", "sand": "모래", "axe": "도끼", "fishing_rod": "낚싯대",
	"shell": "조개껍데기", "bug_net": "채집망", "rope": "밧줄", "sapling_pine": "소나무 묘목", "wheat_seed": "강아지풀 씨앗", "garden_bed": "밭고랑", "log": "통나무", "branch": "가지", "shore_crab": "칠게",
	"firefly": "반딧불이", "butterfly": "배추흰나비", "berry_jam": "열매잼", "dried_fish": "말린물고기", "herb_bundle": "허브묶음", "woven_basket": "엮음 짐바구니", "stone_brick": "돌벽돌"}  # items.json의 이름과 같아야 한다(PATCH_item_labels가 본다)

var _recipe_signature: String = ""

func _ready() -> void:
	_ensure_nodes()
	sync_to_viewport()

func _on_viewport_size_changed() -> void:
	sync_to_viewport()

func _ensure_nodes() -> void:
	if _clock_label != null and _inventory_list != null and _crafting_list != null and _journal_list != null and _top_bar != null:
		if not _buttons_connected:
			_connect_buttons()
		return
	_top_bar = get_node_or_null("TopBar") as PanelContainer
	_clock_label = get_node_or_null("TopBar/Row/ClockLabel") as Label
	_weather_label = get_node_or_null("TopBar/Row/WeatherLabel") as Label
	_status_label = get_node_or_null("TopBar/Row/StatusLabel") as Label
	_inventory_btn = get_node_or_null("TopBar/Row/InventoryBtn") as Button
	_crafting_btn = get_node_or_null("TopBar/Row/CraftingBtn") as Button
	_journal_btn = get_node_or_null("TopBar/Row/JournalBtn") as Button
	_inventory_panel = get_node_or_null("InventoryPanel") as PanelContainer
	_crafting_panel = get_node_or_null("CraftingPanel") as ScrollContainer
	if _crafting_panel != null and not _crafting_panel.visibility_changed.is_connected(_focus_recipe):
		_crafting_panel.visibility_changed.connect(_focus_recipe, CONNECT_DEFERRED)
		_crafting_panel.add_theme_stylebox_override("panel", _crafting_panel.get_theme_stylebox("panel", "PanelContainer"))
	_journal_panel = get_node_or_null("JournalPanel") as PanelContainer
	_inventory_list = get_node_or_null("InventoryPanel/VBox/InventoryList") as ItemList
	_crafting_list = get_node_or_null("CraftingPanel/VBox/CraftingList") as VBoxContainer
	_journal_list = get_node_or_null("JournalPanel/VBox/JournalList") as ItemList
	if _status_label != null:
		_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_connect_buttons()

func _connect_buttons() -> void:
	if _buttons_connected:
		return
	_buttons_connected = true
	if _inventory_btn != null and not _inventory_btn.pressed.is_connected(_on_inventory_btn_pressed):
		_inventory_btn.pressed.connect(_on_inventory_btn_pressed)
	if _crafting_btn != null and not _crafting_btn.pressed.is_connected(_on_crafting_btn_pressed):
		_crafting_btn.pressed.connect(_on_crafting_btn_pressed)
	if _journal_btn != null and not _journal_btn.pressed.is_connected(_on_journal_btn_pressed):
		_journal_btn.pressed.connect(_on_journal_btn_pressed)

func _on_inventory_btn_pressed() -> void:
	_ensure_nodes()
	if _inventory_panel == null:
		return
	var shown: bool = not _inventory_panel.visible
	_inventory_panel.visible = shown
	panel_toggled.emit("inventory", shown)

func _on_crafting_btn_pressed() -> void:
	_ensure_nodes()
	if _crafting_panel == null:
		return
	var shown: bool = not _crafting_panel.visible
	_crafting_panel.visible = shown
	panel_toggled.emit("crafting", shown)

func _on_journal_btn_pressed() -> void:
	_ensure_nodes()
	if _journal_panel == null:
		return
	var shown: bool = not _journal_panel.visible
	_journal_panel.visible = shown
	panel_toggled.emit("journal", shown)

func _set_rect(control: Control, pos: Vector2, sz: Vector2) -> void:
	if control == null:
		return
	control.anchor_left = 0.0
	control.anchor_top = 0.0
	control.anchor_right = 0.0
	control.anchor_bottom = 0.0
	control.offset_left = pos.x
	control.offset_top = pos.y
	control.offset_right = pos.x + sz.x
	control.offset_bottom = pos.y + sz.y

func apply_layout(viewport_size: Vector2) -> void:
	_ensure_nodes()
	var vs: Vector2 = viewport_size
	if vs.x <= 0.0 or vs.y <= 0.0:
		vs = Vector2(1280.0, 720.0)
	if _top_bar != null:
		_set_rect(_top_bar, Vector2(16.0, 0.0), Vector2(maxf(vs.x - 32.0, 1.0), 48.0))
	var pw: float = minf(320.0, maxf(floorf((vs.x - 48.0) * 0.5), 1.0))
	var ph: float = minf(300.0, maxf(vs.y - 80.0, 1.0))
	var left_ph: float = minf(300.0, maxf((vs.y - 64.0 - 16.0 - 16.0) * 0.5, 1.0))
	if _inventory_list != null:
		_inventory_list.custom_minimum_size = Vector2(0.0, 0.0)
	if _journal_list != null:
		_journal_list.custom_minimum_size = Vector2(0.0, 0.0)
	if _inventory_panel != null:
		_set_rect(_inventory_panel, Vector2(16.0, 64.0), Vector2(pw, left_ph))
	if _crafting_panel != null:
		_set_rect(_crafting_panel, Vector2(vs.x - pw - 16.0, 64.0), Vector2(pw, ph))
	if _journal_panel != null:
		_set_rect(_journal_panel, Vector2(16.0, 64.0 + left_ph + 16.0), Vector2(pw, left_ph))

func sync_to_viewport() -> Vector2:
	_ensure_nodes()
	var vs: Vector2 = Vector2(1280.0, 720.0)
	if get_viewport() != null:
		var vr: Vector2 = get_viewport().get_visible_rect().size
		if vr.x > 0.0 and vr.y > 0.0:
			vs = vr
		if not _viewport_connected:
			_viewport_connected = true
			if not get_viewport().size_changed.is_connected(_on_viewport_size_changed):
				get_viewport().size_changed.connect(_on_viewport_size_changed)
	apply_layout(vs)
	return vs

func get_core_controls() -> Array[Control]:
	_ensure_nodes()
	var result: Array[Control] = []
	if _top_bar != null:
		result.append(_top_bar)
	if _inventory_panel != null:
		result.append(_inventory_panel)
	if _crafting_panel != null:
		result.append(_crafting_panel)
	if _journal_panel != null:
		result.append(_journal_panel)
	return result

func update_clock(total_minutes: int) -> void:
	_ensure_nodes()
	var m: int = maxi(0, total_minutes)
	var day: int = m / 1440 + 1
	var hh: int = (m % 1440) / 60
	var mm: int = m % 60
	if _clock_label != null:
		_clock_label.text = "%d일차 %02d:%02d" % [day, hh, mm]

func update_weather(weather: Dictionary) -> void:
	_ensure_nodes()
	var kind: String = str(weather.get("kind", ""))
	var label: String = str(WEATHER_LABELS.get(kind, kind))
	if Region.here:  # 늪과 산에는 밀물과 썰물이 없다
		if _weather_label != null:
			_weather_label.text = "날씨: %s" % label
		return
	var minute: int = int(weather.get("minute", 0))
	var h: float = Water.tide_height(minute)
	var sign_text: String = "+" if h >= 0.0 else ""
	var amount: String = "%s%.2fm" % [sign_text, h]
	var tide_text: String = ""
	if absf(h) >= 0.83:
		if h > 0.0:
			tide_text = "%s 만조" % amount
		else:
			tide_text = "%s 간조" % amount
	elif posmod(minute + 180, 720) < 360:  # 물때 위상으로 정한다. 10분 뒤 높이와 견주면 정점 직전에 거꾸로 나온다
		tide_text = "드는 물 %s" % amount
	else:
		tide_text = "빠지는 물 %s" % amount
	if _weather_label != null:
		_weather_label.text = "날씨: %s · 물때 %s" % [label, tide_text]

func update_inventory(slots: Array, item_names: Dictionary = {}) -> void:
	_ensure_nodes()
	var sig: int = hash([slots, item_names])
	if has_meta("sig_inventory") and int(get_meta("sig_inventory")) == sig:
		return
	set_meta("sig_inventory", sig)
	_inventory_texts = []
	if _inventory_list != null:
		_inventory_list.clear()
	for slot in slots:
		if not (slot is Dictionary):
			continue
		var d: Dictionary = slot
		var id: String = str(d.get("id", ""))
		var count: int = int(d.get("count", 0))
		var display: String = str(item_names.get(id, id))
		var text: String = "%s x%d" % [display, count]
		_inventory_texts.append(text)
		if _inventory_list != null:
			_inventory_list.add_item(text)
	if _inventory_texts.is_empty():
		var empty_text: String = "아직 아무것도 없다"
		_inventory_texts.append(empty_text)
		if _inventory_list != null:
			_inventory_list.add_item(empty_text)

func update_recipes(recipes: Array, craftable_map: Dictionary = {}, inventory_slots: Array = []) -> void:
	_ensure_nodes()
	if _crafting_list == null:
		return
	var counts: Dictionary = {}
	for slot in inventory_slots:
		if not (slot is Dictionary):
			continue
		var slot_dict: Dictionary = slot
		var slot_id: String = str(slot_dict.get("id", ""))
		var slot_count: int = int(slot_dict.get("count", 0))
		counts[slot_id] = int(counts.get(slot_id, 0)) + slot_count
	var specs: Array = []
	for recipe in recipes:
		if not (recipe is Dictionary):
			continue
		var d: Dictionary = recipe
		var recipe_id: String = str(d.get("id", d.get("recipe_id", "")))
		var display: String = str(d.get("name", recipe_id))
		var inputs: Dictionary = {}
		if d.get("inputs", {}) is Dictionary:
			inputs = d.get("inputs", {})
		var item_parts: PackedStringArray = PackedStringArray()
		var shortfall: PackedStringArray = PackedStringArray()
		for item_id in inputs.keys():
			var item_key: String = str(item_id)
			var needed: int = int(inputs.get(item_id, 0))
			var have: int = int(counts.get(item_key, 0))
			var label: String = str(ITEM_LABELS.get(item_key, item_key))
			item_parts.append("%s %d/%d" % [label, have, needed])
			if have < needed:
				shortfall.append("%s %d" % [label, needed - have])
		var tools: Array = []
		if d.get("required_tools", []) is Array:
			tools = d.get("required_tools", [])
		for tool_id in tools:
			var tool_key: String = str(tool_id)
			if int(counts.get(tool_key, 0)) < 1:
				shortfall.append("%s 없음" % str(ITEM_LABELS.get(tool_key, tool_key)))
		var text: String = display
		var outputs: Variant = d.get("outputs", {})
		if outputs is Dictionary and outputs.size() == 1:  # 한 번에 몇 개가 나오는지
			text += " (%d개)" % int(outputs.values()[0])
		if item_parts.size() > 0:
			text += " — " + ", ".join(item_parts)
		if shortfall.size() > 0:
			text += " (부족: " + ", ".join(shortfall) + ")"
		var disabled: bool = not bool(craftable_map.get(recipe_id, false))
		if disabled and shortfall.is_empty() and craftable_map.has(recipe_id):
			text += " (가방 공간 부족)"
		specs.append({"id": recipe_id, "text": text, "disabled": disabled})
	var signature: String = "n%d" % specs.size()
	for spec in specs:
		var spec_dict: Dictionary = spec
		signature += "|%s|%s|%s" % [str(spec_dict.get("id", "")), str(spec_dict.get("text", "")), str(bool(spec_dict.get("disabled", false)))]
	if signature == _recipe_signature:
		return
	_recipe_signature = signature
	var held: int = -1  # 새로 그려도 고르던 자리를 지킨다
	for i in _crafting_list.get_child_count():
		if (_crafting_list.get_child(i) as Control).has_focus():
			held = i
	for child in _crafting_list.get_children():
		_crafting_list.remove_child(child)
		child.queue_free()
	for spec in specs:
		var spec_dict: Dictionary = spec
		var btn: Button = Button.new()
		btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		btn.text = str(spec_dict.get("text", ""))
		btn.disabled = bool(spec_dict.get("disabled", false))
		btn.pressed.connect(_on_recipe_pressed.bind(str(spec_dict.get("id", ""))))
		_crafting_list.add_child(btn)
	if held >= 0:
		_focus_recipe.call_deferred(held)

func _focus_recipe(index: int = 0) -> void:
	if _crafting_panel == null or not _crafting_panel.is_visible_in_tree() or _crafting_list.get_child_count() == 0:
		return
	# 고른 자리를 지금 만들 수 없으면 가장 가까운 만들 수 있는 것으로 옮긴다
	var best: int = clampi(index, 0, _crafting_list.get_child_count() - 1)
	var near: int = 1 << 20
	for i: int in _crafting_list.get_child_count():
		var button := _crafting_list.get_child(i) as Button
		if button != null and not button.disabled and absi(i - index) < near:
			near = absi(i - index)
			best = i
	(_crafting_list.get_child(best) as Control).grab_focus()

## 패드 A는 게임에서 줍기라서, 제작 단추에 초점이 있으면 여기서 먼저 받는다
func _input(event: InputEvent) -> void:
	var pad := event as InputEventJoypadButton
	if (pad == null and not (event is InputEventKey) and not (event is InputEventJoypadMotion)) or _crafting_panel == null or not _crafting_panel.is_visible_in_tree():
		return
	var host: Node = get_parent()
	while host != null and not host.has_method("get_settings"):
		host = host.get_parent()
	var held := get_viewport().gui_get_focus_owner() as Button
	var mine: bool = held != null and held.get_parent() == _crafting_list
	if host != null and host.has_meta("settings_open") and bool(host.get_meta("settings_open")):
		if mine:
			held.release_focus()  # 설정이 위에 열렸다. 엔터나 A가 뒤에 있는 제작 단추를 누르지 않게 한다
		return
	var keys: Dictionary = {} if host == null else preload("res://scenes/main_keys.gd")._state(host)
	if not (event is InputEventKey) and not bool(keys.get("gamepad_enabled", true)):
		get_viewport().set_input_as_handled()  # 패드를 껐으면 십자 단추와 막대로 초점도 옮기지 않는다
		return
	if not mine or pad == null or pad.button_index != JOY_BUTTON_A or not pad.pressed:
		return
	for action: String in keys.get("bindings", {}):
		# A를 다른 동작에 묶었다. 게임이 받게 두고, 엔진이 이 단추를 누르지 않도록 이번만 초점을 뗀다.
		# 줍기와 살피기는 창이 열린 동안 막혀 있으니 제작 확인으로 쓴다
		if int(keys["bindings"][action]) == 1000 + JOY_BUTTON_A and not action in ["gather", "inspect"]:
			held.release_focus()
			_focus_recipe.call_deferred(held.get_index())
			return
	get_viewport().set_input_as_handled()
	if not held.disabled:
		held.pressed.emit()

func _on_recipe_pressed(recipe_id: String) -> void:
	request_craft(recipe_id)

func update_journal(entries: Dictionary, species_names: Dictionary = {}) -> void:
	_ensure_nodes()
	var sig: int = hash([entries, species_names])
	if has_meta("sig_journal") and int(get_meta("sig_journal")) == sig:
		return
	set_meta("sig_journal", sig)
	if _journal_list != null:
		_journal_list.clear()
	for id in ALL_SPECIES_IDS:
		var display: String = str(species_names.get(id, id))
		var entry: Variant = entries.get(id, {})
		if entry is Dictionary and not (entry as Dictionary).is_empty():
			var e: Dictionary = entry
			var count: int = int(e.get("count", 0))
			if _journal_list != null:
				_journal_list.add_item("%s %d회" % [display, count])
		else:
			if _journal_list != null:
				_journal_list.add_item("???")

func show_action_result(result: Dictionary) -> void:
	_ensure_nodes()
	var code: String = str(result.get("code", ""))
	var item_id: String = str(result.get("item_id", ""))
	var text: String = code
	if code == "OK":
		var made: Dictionary = result.get("outputs_added", {})
		if not made.is_empty():
			var ids := made.keys()
			ids.sort()
			var parts := PackedStringArray()
			for id in ids:
				parts.append("%s %d개" % [ITEM_LABELS.get(id, id), int(made[id])])
			text = ", ".join(parts) + " 만들었다"
		elif item_id == "wheat_seed":
			text = "강아지풀 씨앗을 심었다"
		elif item_id in ["wood", "stone", "log"]:
			text = "%s %d개를 얻었다" % [ITEM_LABELS[item_id], int(result.get("amount", 1))]
		elif item_id == "berry":
			text = "열매를 주웠다"
		elif item_id == "fiber":
			text = "섬유를 주웠다"
		elif item_id == "koi_fish":
			text = "물고기를 잡았다"
		elif item_id == "firefly":
			text = "반딧불이를 잡았다"
		else:
			text = "해냈다"
	elif item_id == "koi_fish" and code in ["NOT_ENOUGH_RESOURCE", "NOTHING_HERE"]:
		text = "이곳에는 잡을 물고기가 없다"
	elif code == "NOTHING_HERE":
		text = "여기에는 주울 것이 없다"
	elif item_id == "firefly" and code == "INVALID_TARGET":
		text = "반딧불이를 놓쳤다"
	elif code == "MISSING_TOOL":
		text = "맞는 도구가 없다"
		var tools: Dictionary = result.get("missing", {})
		var labels := PackedStringArray()
		for key in tools:
			if ITEM_LABELS.has(key):
				labels.append(ITEM_LABELS[key])
		if not labels.is_empty():
			labels.sort()
			text = ", ".join(labels) + " 필요"
	elif code == "MISSING_INPUT":
		text = "재료가 모자라다"
		var missing: Dictionary = result.get("missing", {})
		if not missing.is_empty():
			var keys := missing.keys()
			keys.sort()
			var needs := PackedStringArray()
			for key in keys:
				needs.append("%s %d개" % [ITEM_LABELS.get(key, key), int(missing[key])])
			text = ", ".join(needs) + " 더 필요하다"
	elif code == "MISSING_ITEM":
		text = "필요한 물건이 없다"
	elif code == "NOT_ENOUGH_RESOURCE":
		text = "남은 것이 없다"
	elif code == "NO_SPACE":
		text = "가방이 가득 찼다"
	elif code == "OUT_OF_RANGE":
		text = "너무 멀다"
	elif code == "NO_FILE":
		text = "저장한 게임이 없다"
	elif code == "BAD_SAVE":
		text = "저장 파일이 망가졌다"
	elif code == "NO_WRITE" or code == "NO_DIR" or code == "NO_RENAME":
		text = "저장하지 못했다"
	elif code == "TOO_BIG":
		text = "저장 파일이 너무 크다"
	elif code == "BROKEN":
		text = "저장 파일이 망가졌다"
	elif code == "PACK_FAILED":
		text = "저장하지 못했다"
	elif code == "NOT_READY":
		text = "아직 할 수 없다"
	if _status_label != null:
		_status_label.text = text.replace("\n", " ")
		_fade_status()

var _status_fade: Tween = null

## 읽을 시간(글이 길수록 길게) 동안 두었다가 옅어지며 사라진다. 글 자체는 남긴다
func _fade_status() -> void:
	if _status_fade != null:
		_status_fade.kill()
		_status_fade = null
	_status_label.modulate.a = 1.0
	if not is_inside_tree():
		return
	_status_fade = create_tween()
	_status_fade.tween_interval(clampf(2.5 + 0.08 * _status_label.text.length(), 3.0, 8.0))
	_status_fade.tween_property(_status_label, "modulate:a", 0.0, 0.8)

func set_panel_visible(panel_name: String, shown: bool) -> void:
	_ensure_nodes()
	var key: String = panel_name.to_lower()
	if key == "inventory" or key == "inventorypanel":
		if _inventory_panel != null:
			_inventory_panel.visible = shown
	elif key == "crafting" or key == "craftingpanel":
		if _crafting_panel != null:
			_crafting_panel.visible = shown
	elif key == "journal" or key == "journalpanel":
		if _journal_panel != null:
			_journal_panel.visible = shown

func get_journal_row_count() -> int:
	_ensure_nodes()
	if _journal_list == null:
		return 0
	return _journal_list.item_count

func get_inventory_text() -> String:
	_ensure_nodes()
	var result: String = ""
	var first: bool = true
	for text in _inventory_texts:
		if first:
			result = text
			first = false
		else:
			result += "\n" + text
	return result

func request_craft(recipe_id: String) -> void:
	craft_requested.emit(recipe_id)

func request_action(action_kind: String, payload: Dictionary = {}) -> void:
	action_requested.emit(action_kind, payload.duplicate(true))
