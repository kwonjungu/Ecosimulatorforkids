# file: ui/title.gd
extends Control

signal chosen(action: String)

const ITEMS: Array[String] = ["new", "continue", "settings", "exit"]
const BUTTON_TEXT: Dictionary = {
	"new": "새로 시작",
	"continue": "이어하기",
	"settings": "설정",
	"exit": "끝내기",
}

var _selected: String = "new"
var _can_continue: bool = false
var _can_settings: bool = false
var _stick_dir: int = 0
var _built: bool = false
var _connected: bool = false

var _shade: ColorRect
var _title: Label
var _message: Label
var _buttons: Dictionary = {}


func _ensure_nodes() -> void:
	if _built:
		return
	_built = true
	_shade = ColorRect.new()
	_shade.name = "Shade"
	_shade.color = Color(0.0, 0.0, 0.0, 0.32)
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shade)

	_title = Label.new()
	_title.name = "Title"
	_title.text = "비온섬"
	_title.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0))
	_title.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0))
	_title.add_theme_constant_override("outline_size", 8)
	add_child(_title)

	_message = Label.new()
	_message.name = "Message"
	_message.text = ""
	_message.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0))
	_message.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0))
	_message.add_theme_constant_override("outline_size", 6)
	add_child(_message)

	for id: String in ITEMS:
		var button: Button = Button.new()
		button.name = id.capitalize()
		button.text = String(BUTTON_TEXT[id])
		button.focus_mode = Control.FOCUS_NONE
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.flat = true
		button.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0))
		button.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0))
		button.add_theme_constant_override("outline_size", 6)
		button.add_theme_color_override("font_disabled_color", Color(0.55, 0.55, 0.55))
		button.pressed.connect(_on_button_pressed.bind(id))
		add_child(button)
		_buttons[id] = button
	_refresh()


func _on_button_pressed(id: String) -> void:
	activate(id)


func _available(id: String) -> bool:
	match id:
		"new", "exit":
			return true
		"continue":
			return _can_continue
		"settings":
			return _can_settings
	return false


func _refresh() -> void:
	for id: String in ITEMS:
		var button: Button = _buttons[id] as Button
		if button == null:
			continue
		button.disabled = not _available(id)
		button.flat = id != _selected


func setup(can_continue: bool, can_settings: bool = false) -> void:
	_can_continue = can_continue
	_can_settings = can_settings
	_ensure_nodes()
	_selected = "continue" if can_continue else "new"
	_refresh()


func apply_layout(screen: Vector2) -> void:
	_ensure_nodes()
	position = Vector2.ZERO
	size = screen
	_shade.position = Vector2.ZERO
	_shade.size = screen
	_title.add_theme_font_size_override("font_size", int(screen.y * 0.11))
	_title.position = Vector2(screen.x * 0.08, screen.y * 0.14)
	_title.size = Vector2(screen.x * 0.5, screen.y * 0.18)
	for index: int in range(ITEMS.size()):
		var id: String = ITEMS[index]
		var button: Button = _buttons[id] as Button
		button.add_theme_font_size_override("font_size", int(screen.y * 0.038))
		button.position = Vector2(screen.x * 0.08, screen.y * (0.42 + 0.095 * float(index)))
		button.size = Vector2(screen.x * 0.24, screen.y * 0.075)
	_message.add_theme_font_size_override("font_size", int(screen.y * 0.026))
	_message.position = Vector2(screen.x * 0.08, screen.y * 0.84)
	_message.size = Vector2(screen.x * 0.84, screen.y * 0.06)


func get_selected() -> String:
	return _selected


func move(step: int) -> void:
	_ensure_nodes()
	var index: int = ITEMS.find(_selected)
	for attempt: int in range(ITEMS.size()):
		index = posmod(index + step, ITEMS.size())
		if _available(ITEMS[index]):
			_selected = ITEMS[index]
			_refresh()
			return


func activate(id: String) -> bool:
	_ensure_nodes()
	if not ITEMS.has(id) or not _available(id):
		return false
	_selected = id
	_refresh()
	chosen.emit(id)
	return true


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
	var joypad: InputEventJoypadButton = event as InputEventJoypadButton
	if event.is_action_pressed("ui_accept") or (joypad != null and joypad.pressed and joypad.button_index == JOY_BUTTON_A):
		activate(_selected)
		return true
	if event.is_action_pressed("ui_cancel") or (joypad != null and joypad.pressed and joypad.button_index == JOY_BUTTON_B):
		_ensure_nodes()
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


func _ready() -> void:
	_ensure_nodes()
	if not _connected:
		_connected = true
		get_viewport().size_changed.connect(_on_size_changed)
	apply_layout(get_viewport().get_visible_rect().size)
