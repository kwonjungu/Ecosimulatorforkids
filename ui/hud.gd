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
var _crafting_panel: PanelContainer = null
var _journal_panel: PanelContainer = null
var _inventory_list: ItemList = null
var _crafting_list: VBoxContainer = null
var _journal_list: ItemList = null
var _buttons_connected: bool = false
var _viewport_connected: bool = false
var _inventory_texts: Array[String] = []

const Water := preload("res://world/water.gd")

const ITEM_LABELS := {"wood": "나무줄기", "stone": "돌조각", "fiber": "식물섬유", "leaf": "잎사귀", "berry": "야생열매", "plank": "목판", "clay": "점토", "koi_fish": "물방울치", "sand": "모래", "axe": "도끼", "fishing_rod": "낚싯대"}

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
	_crafting_panel = get_node_or_null("CraftingPanel") as PanelContainer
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
	var pw: float = minf(320.0, maxf(vs.x - 32.0, 1.0))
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
	var minute: int = int(weather.get("minute", 0))
	var h: float = Water.tide_height(minute)
	var h_next: float = Water.tide_height(minute + 10)
	var sign_text: String = "+" if h >= 0.0 else ""
	var amount: String = "%s%.2fm" % [sign_text, h]
	var tide_text: String = ""
	if absf(h) >= 0.83:
		if h > 0.0:
			tide_text = "%s 만조" % amount
		else:
			tide_text = "%s 간조" % amount
	elif h_next > h:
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
		if item_parts.size() > 0:
			text += " — " + ", ".join(item_parts)
		if shortfall.size() > 0:
			text += " (부족: " + ", ".join(shortfall) + ")"
		var disabled: bool = not bool(craftable_map.get(recipe_id, false))
		specs.append({"id": recipe_id, "text": text, "disabled": disabled})
	var signature: String = "n%d" % specs.size()
	for spec in specs:
		var spec_dict: Dictionary = spec
		signature += "|%s|%s|%s" % [str(spec_dict.get("id", "")), str(spec_dict.get("text", "")), str(bool(spec_dict.get("disabled", false)))]
	if signature == _recipe_signature:
		return
	_recipe_signature = signature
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
		if item_id == "berry":
			text = "열매를 주웠다"
		elif item_id == "fiber":
			text = "섬유를 주웠다"
		elif item_id == "koi_fish":
			text = "물고기를 잡았다"
		elif item_id == "firefly":
			text = "등불실이를 잡았다"
		else:
			text = "해냈다"
	elif code == "NOTHING_HERE":
		text = "여기에는 주울 것이 없다"
	elif code == "MISSING_TOOL":
		text = "맞는 도구가 없다"
	elif code == "MISSING_INPUT":
		text = "재료가 모자라다"
	elif code == "MISSING_ITEM":
		text = "필요한 물건이 없다"
	elif code == "NOT_ENOUGH_RESOURCE":
		text = "남은 것이 없다"
	elif code == "OUT_OF_RANGE":
		text = "너무 멀다"
	elif code == "NO_FILE":
		text = "저장한 게임이 없다"
	elif code == "BAD_SAVE":
		text = "저장 파일이 망가졌다"
	elif code == "NO_WRITE":
		text = "저장하지 못했다"
	elif code == "PACK_FAILED":
		text = "저장하지 못했다"
	elif code == "NOT_READY":
		text = "아직 할 수 없다"
	if _status_label != null:
		_status_label.text = text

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
