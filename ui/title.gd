# file: ui/title.gd
extends Control

signal chosen(action: String)

const SaveFile := preload("res://core/save_file.gd")
const SaveCodec := preload("res://persistence/save_codec.gd")
const Stage := preload("res://scenes/main_title.gd")
const WorldShape := preload("res://world/world_shape.gd")

const ITEMS: Array[String] = ["continue", "new", "settings", "exit"]
const BUTTON_TEXT: Dictionary = {
	"continue": "이어하기",
	"other": "다른 저장",
	"new": "새로 시작",
	"place": "어디로",
	"settings": "설정",
	"exit": "끝내기",
}
const SLOTS: Array[String] = ["quick", "auto_a", "auto_b", "keep"]  # keep: 새로 시작할 때 남겨 두는 자리
const SLOT_NAMES: Dictionary = {"quick": "직접 저장", "auto_a": "자동 저장", "auto_b": "자동 저장", "keep": "남겨 둔 저장"}
const PLACES: Dictionary = {"BEACH": "모래톱", "ROCKY_SHORE": "갯바위", "ESTUARY": "갯벌", "MEADOW": "풀밭", "LOWLAND_FOREST": "숲", "RIDGE": "산마루", "FRESHWATER": "물가"}
const CONFIRM := "새로 시작할까요? 한 번 더 누르면 시작합니다.\n지금 저장은 따로 남겨 두어 '다른 저장'에서 이어 할 수 있어요."
# 높이 자료의 이용 조건(6조 b, c)이 적으라고 한 글이라 낱말을 바꾸지 않는다
const SOURCE := "다른 동네의 땅 높이: produced using Copernicus WorldDEM-30 © DLR e.V. 2010-2014 and © Airbus Defence and Space GmbH 2014-2018 provided under COPERNICUS by the European Union and ESA; all rights reserved. The organisations in charge of the Copernicus programme by law or by delegation do not incur any liability for any use of the Copernicus WorldDEM-30."

var _selected: String = "new"
var _can_continue: bool = false
var _can_settings: bool = false
var _stick_dir: int = 0
var _built: bool = false
var _connected: bool = false
var _armed: bool = false  # 새로 시작을 한 번 눌러 묻는 중
var _busy: bool = false   # 화면이 어두워지는 중
var _saves: Array = []    # {"slot", "at", "state"} 새것부터
var _pick: int = 0
var _stage: Node = null

var _shade: ColorRect
var _title: Label
var _subtitle: Label
var _info: Label
var _message: Label
var _source: Label
var _buttons: Dictionary = {}


func _label(node_name: String, text: String, color: Color) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.add_theme_color_override("font_color", color)
	add_child(label)
	return label


func _box(bar: bool) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	box.border_color = Color(0.95, 0.55, 0.2, 1.0 if bar else 0.0)
	box.border_width_left = 4
	box.content_margin_left = 16.0
	return box


func _ensure_nodes() -> void:
	if _built:
		return
	_built = true
	_shade = ColorRect.new()
	_shade.name = "Shade"
	_shade.color = Color(0.02, 0.03, 0.04, 0.5)
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fade := Shader.new()
	fade.code = "shader_type canvas_item;\nvoid fragment() { COLOR.a *= 1.0 - smoothstep(0.08, 0.80, UV.x); }"
	var paint := ShaderMaterial.new()
	paint.shader = fade
	_shade.material = paint
	add_child(_shade)

	_title = _label("Title", "비온섬", Color(1.0, 1.0, 1.0))
	var serif := SystemFont.new()
	serif.font_names = PackedStringArray(["Noto Serif KR", "NanumMyeongjo", "Batang", "serif"])
	serif.font_weight = 700
	_title.add_theme_font_override("font", serif)
	_subtitle = _label("Subtitle", "흔적을 읽는 섬", Color(0.86, 0.88, 0.9))
	_subtitle.add_theme_font_override("font", serif)
	_message = _label("Message", "", Color(1.0, 0.93, 0.82))
	_info = _label("ContinueInfo", "", Color(0.78, 0.81, 0.85))
	_source = _label("Source", SOURCE, Color(0.78, 0.81, 0.85, 0.7))
	_source.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	for id: String in ITEMS:
		_add_button(id)
	_refresh()


func _add_button(id: String) -> Button:
	var button: Button = Button.new()
	button.name = id.capitalize()
	button.text = String(BUTTON_TEXT[id])
	button.focus_mode = Control.FOCUS_NONE
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.flat = true
	button.add_theme_stylebox_override("normal", _box(true))  # flat 이 아닌(고른) 단추만 왼쪽 세로 줄이 보인다
	for state: String in ["hover", "pressed", "hover_pressed", "disabled", "focus"]:
		button.add_theme_stylebox_override(state, _box(false))
	button.add_theme_color_override("font_disabled_color", Color(0.6, 0.62, 0.65, 0.55))
	button.pressed.connect(_on_button_pressed.bind(id))
	button.mouse_entered.connect(_on_hover.bind(id))
	add_child(button)
	_buttons[id] = button
	return button


func _on_button_pressed(id: String) -> void:
	activate(id)


func _on_hover(id: String) -> void:
	if _available(id) and id != _selected:
		_disarm()
		_selected = id
		_refresh()


func _available(id: String) -> bool:
	match id:
		"new", "exit":
			return true
		"continue":
			return _can_continue
		"other":
			return _saves.size() > 1
		"place":
			return WorldShape.open.size() > 1
		"settings":
			return _can_settings
	return false


func _order() -> Array[String]:
	var order: Array[String] = ITEMS.duplicate()
	if _saves.size() > 1:
		order.insert(1, "other")
	if WorldShape.open.size() > 1:
		order.insert(order.find("new") + 1, "place")
	return order


func _refresh() -> void:
	for id: String in _buttons:
		var button: Button = _buttons[id] as Button
		button.visible = _order().has(id)
		button.disabled = not _available(id)
		button.flat = id != _selected
		var color := Color(1.0, 1.0, 1.0) if id == _selected else Color(0.84, 0.86, 0.89, 0.82)
		for state: String in ["font_color", "font_hover_color", "font_pressed_color"]:
			button.add_theme_color_override(state, color)
	if _buttons.has("place"):
		(_buttons["place"] as Button).text = "어디로: " + String(WorldShape.PLACES.get(WorldShape.pick, "강화도"))
	_info.text = _info_text()
	_source.visible = WorldShape.open.size() > 1  # 강화도만 있을 때는 쓰지 않은 자료다


func setup(can_continue: bool, can_settings: bool = false) -> void:
	_ensure_nodes()
	_read_saves()
	_can_continue = can_continue or not _saves.is_empty()
	_can_settings = can_settings
	_armed = false
	(_buttons["new"] as Button).text = String(BUTTON_TEXT["new"])
	_message.text = ""
	_selected = "continue" if _can_continue else "new"
	if _saves.size() > 1 and not _buttons.has("other"):
		_add_button("other")
	if WorldShape.open.size() > 1 and not _buttons.has("place"):
		_add_button("place")
	_refresh()
	if is_inside_tree():
		apply_layout(get_viewport().get_visible_rect().size)


# 읽히는 저장을 새것부터. 남겨 둔 사본(keep)은 내용이 같은 원본이 있으면 숨긴다. 시각만 가까운 다른 저장은 숨기지 않는다
func _read_saves() -> void:
	_saves = []
	_pick = 0
	for slot: String in SLOTS:
		var read: Dictionary = SaveFile.read(slot)
		if not bool(read.get("ok", false)):
			continue
		var state: Dictionary = read["state"]
		var at: float = float(state.get("saved_at", 0.0))
		var twin: bool = false
		for other: Dictionary in _saves:
			twin = twin or (slot == "keep" and absf(float(other["at"]) - at) < 0.001 and hash(other["state"]) == hash(state))
		if not twin:
			_saves.append({"slot": slot, "at": at, "state": state})
	_saves.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["at"]) > float(b["at"]))


func _main() -> Node:
	var layer: Node = get_parent()
	return layer.get_parent() if layer != null else null


# "3일째 아침 · 솔숲 · 방금" 꼴
func _info_text() -> String:
	if _saves.is_empty():
		return ""
	var save: Dictionary = _saves[_pick]
	if save.has("text"):
		return save["text"]
	var state: Dictionary = save["state"]
	var parts: Array[String] = []
	var packed: Variant = state.get("simulation")
	var shape: int = 0
	if packed is PackedByteArray:
		var decoded: Dictionary = SaveCodec.decode(packed)
		shape = WorldShape.of(decoded.get("state", {}))
		if WorldShape.open.size() > 1:
			parts.append(String(WorldShape.PLACES.get(shape, "옛 섬")))
		var clock: Variant = (decoded.get("state", {}) as Dictionary).get("clock", {})
		if clock is Dictionary and (clock as Dictionary).has("total_minutes"):
			var total: int = int(clock["total_minutes"])
			parts.append("%d일째 %s" % [total / 1440 + 1, part_of_day(total % 1440)])
	var main: Node = _main()
	var world: Variant = main.get("_world") if main != null else null
	var position_v: Variant = state.get("position")
	var ways: Variant = (world as Object).get("_waterways") if world is Object else null
	var built: int = int((ways as Dictionary).get("shape", 1)) if ways is Dictionary else shape
	if world != null and position_v is Vector3 and (shape == 0 or built == shape):  # 지어진 땅이 이 저장의 곳이 아니면 자리를 읽지 않는다
		var biome: String = world.biome_at(Vector2(position_v.x, position_v.z))
		if PLACES.has(biome):
			parts.append(PLACES[biome])
	if float(save["at"]) > 0.0:
		parts.append(ago(Time.get_unix_time_from_system() - float(save["at"])))
	parts.append(SLOT_NAMES[save["slot"]])
	var text: String = " · ".join(parts)
	if main != null:  # 섬을 알기 전에 만든 글은 남기지 않는다
		save["text"] = text
	return text


static func part_of_day(minute: int) -> String:
	if minute < 300 or minute >= 1200:
		return "밤"
	if minute < 420:
		return "새벽"
	if minute < 660:
		return "아침"
	if minute < 1020:
		return "낮"
	return "저녁"


static func ago(seconds: float) -> String:
	if seconds < 90.0:
		return "방금"
	if seconds < 3600.0:
		return "%d분 전" % int(seconds / 60.0)
	if seconds < 86400.0:
		return "%d시간 전" % int(seconds / 3600.0)
	return "%d일 전" % int(seconds / 86400.0)


func apply_layout(screen: Vector2) -> void:
	_ensure_nodes()
	position = Vector2.ZERO
	size = screen
	_shade.position = Vector2.ZERO
	_shade.size = screen
	var left: float = screen.x * 0.07
	var small: int = int(screen.y * 0.038)
	_place(_title, int(screen.y * 0.11), left, screen.y * 0.11, screen.x * 0.4, screen.y * 0.18)
	_place(_subtitle, int(screen.y * 0.028), left, screen.y * 0.30, screen.x * 0.3, screen.y * 0.05)
	_place(_buttons["continue"], small, left, screen.y * 0.43, screen.x * 0.22, screen.y * 0.07)
	_place(_info, int(screen.y * 0.021), left + 20.0, screen.y * 0.502, screen.x * 0.32, screen.y * 0.04)
	var y: float = 0.56
	for id: String in ["new", "settings", "exit"]:
		_place(_buttons[id], small, left, screen.y * y, screen.x * 0.24, screen.y * 0.07)
		y += 0.09
	if _buttons.has("other"):
		_place(_buttons["other"], int(screen.y * 0.024), left + screen.x * 0.23, screen.y * 0.44, screen.x * 0.1, screen.y * 0.05)
	if _buttons.has("place"):
		_place(_buttons["place"], int(screen.y * 0.024), left + screen.x * 0.23, screen.y * 0.57, screen.x * 0.18, screen.y * 0.05)
	_place(_message, int(screen.y * 0.024), left, screen.y * 0.85, screen.x * 0.84, screen.y * 0.09)
	_place(_source, maxi(int(screen.y * 0.0125), 9), left, screen.y * 0.945, screen.x * 0.86, screen.y * 0.045)


func _place(control: Control, font: int, x: float, y: float, w: float, h: float) -> void:
	control.add_theme_font_size_override("font_size", font)
	control.position = Vector2(x, y)
	control.size = Vector2(w, h)


func get_selected() -> String:
	return _selected


func move(step: int) -> void:
	_ensure_nodes()
	_disarm()
	var order: Array[String] = _order()
	var index: int = order.find(_selected)
	for attempt: int in range(order.size()):
		index = posmod(index + step, order.size())
		if _available(order[index]):
			_selected = order[index]
			_refresh()
			return


func _disarm() -> void:
	if not _armed:
		return
	_armed = false
	_message.text = ""
	(_buttons["new"] as Button).text = String(BUTTON_TEXT["new"])


func activate(id: String) -> bool:
	_ensure_nodes()
	if _busy or not _order().has(id) or not _available(id):
		return false
	if id != "new":
		_disarm()
	_selected = id
	_refresh()
	match id:
		"other":
			_pick = (_pick + 1) % _saves.size()
			_refresh()
		"place":
			WorldShape.pick = WorldShape.open[(WorldShape.open.find(WorldShape.pick) + 1) % WorldShape.open.size()]
			_refresh()
		"continue":
			var slot: String = "quick" if _saves.is_empty() else String(_saves[_pick]["slot"])
			_leave(_continue_with.bind(slot))
		"new":
			if _can_continue and not _armed:
				_armed = true
				_message.text = CONFIRM
				(_buttons["new"] as Button).text = "정말 새로 시작"
				return true
			if _armed and not _keep_current():
				_message.text = "지금 저장을 남기지 못해 시작하지 않았습니다"
				return true
			_leave(chosen.emit.bind("new"))
		_:
			chosen.emit(id)
	return true


# 새 놀이의 자동 저장이 auto_a, auto_b 를 차례로 덮으므로 가장 새것을 따로 옮겨 적는다
func _keep_current() -> bool:
	if _saves.is_empty() or String(_saves[0]["slot"]) == "keep":
		return true
	return bool(SaveFile.write("keep", _saves[0]["state"]).get("ok", false))


# 배경이 있으면 어두워진 뒤 빌린 것을 돌려주고 넘어간다. 없으면 바로
func _leave(then: Callable) -> void:
	if not is_instance_valid(_stage):
		then.call()
		return
	_busy = true
	var stage: Node = _stage
	await stage.darken()
	stage.release()
	then.call()
	stage = _stage if is_instance_valid(_stage) else stage
	var main: Node = _main()
	if main != null and main.has_meta("title_layer") and is_instance_valid(stage) and not is_queued_for_deletion():
		stage.resume()  # 불러오기에 실패했다: 시작 화면에 머문다
	if is_instance_valid(stage):
		stage.lighten()
	_busy = false


func _continue_with(slot: String) -> void:
	var main: Node = _main()
	if slot == "quick" or main == null or not main.has_method("load_game"):
		chosen.emit("continue")
		return
	var result: Dictionary = main.call("load_game", slot)
	if bool(result.get("ok", false)):
		main.call("_close_title")
	else:
		show_error(String(result.get("code", "")))


func show_error(code: String) -> void:
	_ensure_nodes()
	match code:
		" BROKEN", "BROKEN", "BAD_SAVE":
			_message.text = "저장 파일이 망가져 이어할 수 없습니다"
		"NO_FILE":
			_message.text = "저장한 게임이 없습니다"
		_:
			_message.text = "이어하기에 실패했습니다 (" + code + ")"


func handle_input(event: InputEvent) -> bool:
	if event is InputEventJoypadMotion:
		var motion: InputEventJoypadMotion = event as InputEventJoypadMotion
		if motion.axis != JOY_AXIS_LEFT_Y:
			return false
		var value: float = motion.axis_value
		if absf(value) < 0.3:
			_stick_dir = 0
		elif absf(value) >= 0.5:
			var direction: int = 1 if value > 0.0 else -1
			if direction != _stick_dir:
				_stick_dir = direction
				move(direction)
		return true
	if event.is_action_pressed("ui_up"):
		move(-1)
		return true
	if event.is_action_pressed("ui_down"):
		move(1)
		return true
	if event.is_action_pressed("ui_right") and _selected == "continue" and _available("other"):
		_selected = "other"
		_refresh()
		return true
	if event.is_action_pressed("ui_right") and _selected == "new" and _available("place"):
		_disarm()
		_selected = "place"
		_refresh()
		return true
	if event.is_action_pressed("ui_left") and _selected in ["other", "place"]:
		_selected = "continue" if _selected == "other" else "new"
		_refresh()
		return true
	var joypad: InputEventJoypadButton = event as InputEventJoypadButton
	if event.is_action_pressed("ui_accept") or (joypad != null and joypad.pressed and joypad.button_index == JOY_BUTTON_A):
		activate(_selected)
		return true
	if event.is_action_pressed("ui_cancel") or (joypad != null and joypad.pressed and joypad.button_index == JOY_BUTTON_B):
		_ensure_nodes()
		if _armed:
			_disarm()
			return true
		_selected = "exit"
		_refresh()
		return true
	return false


## 설정 창이 위에 열려 있으면 뒤의 시작 화면은 키를 받지 않는다. 받으면 새 게임이 멈춘 채로 시작된다
func _covered() -> bool:
	for other: Node in get_parent().get_children():
		if other != self and other.has_method("is_menu_open") and bool(other.call("is_menu_open")):
			return true
	return false


func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and not _covered() and handle_input(event):
		get_viewport().set_input_as_handled()


func _on_size_changed() -> void:
	apply_layout(get_viewport().get_visible_rect().size)


# 놀이 장면 위에 뜬 때에만 배경을 짓는다. 화면 없는 시험은 title_stage_force 로 켠다
func _start_stage() -> void:
	var main: Node = _main()
	if main == null or not main.has_method("_show_title") or main.get("_world") == null or main.get("_player") == null:
		return
	if DisplayServer.get_name() == "headless" and not main.has_meta("title_stage_force"):
		return
	_stage = Stage.new()
	_stage.name = "TitleStage"
	get_parent().add_child(_stage)
	_stage.begin(main, self)


func _ready() -> void:
	_ensure_nodes()
	if not _connected:
		_connected = true
		get_viewport().size_changed.connect(_on_size_changed)
	_refresh()
	apply_layout(get_viewport().get_visible_rect().size)
	_start_stage.call_deferred()
