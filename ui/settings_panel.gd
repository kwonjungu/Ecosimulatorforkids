# file: ui/settings_panel.gd
extends Control
const SettingsState := preload("res://ui/settings_state.gd")
signal setting_changed(key: String, value: Variant)
const VALUE_KEYS: Array[String] = ["mouse_sensitivity", "master_volume", "ambience_volume", "effects_volume", "screen_shake", "motion_blur", "graphics_tier", "gamepad_enabled", "gamepad_deadzone"]
const VALUE_NAMES: Array[String] = ["마우스 빠르기", "전체 소리", "환경 소리", "효과 소리", "화면 흔들림", "화면 번짐", "그래픽 단계", "게임패드 켜기", "게임패드 데드존"]
const ACTION_NAMES: Array[String] = ["앞으로", "뒤로", "왼쪽", "오른쪽", "달리기", "채집", "지도", "가방", "제작", "도감", "조사", "저장", "불러오기"]
const KEY_NAMES: Dictionary = {KEY_SHIFT: "Shift", KEY_TAB: "Tab", KEY_CTRL: "Ctrl", KEY_ALT: "Alt", KEY_SPACE: "Space", KEY_ENTER: "Enter", KEY_ESCAPE: "Esc", KEY_UP: "Up", KEY_DOWN: "Down", KEY_LEFT: "Left", KEY_RIGHT: "Right"}
var _state: RefCounted = null
var _open: bool = false
var _focus: int = 0
var _capture: String = ""
var _scale: float = 1.0
var _rows: Array[String] = []
func open_panel(state: RefCounted, pixels: Vector2 = Vector2(1280.0, 720.0)) -> Dictionary:
	if state == null or not state.has_method("get_state") or not state.has_method("set_value") or not state.has_method("rebind") or pixels.x <= 0.0 or pixels.y <= 0.0:
		_state = null
		_open = false
		visible = false
		return {"ok": false}
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = pixels
	_state = state
	_focus = 0
	_capture = ""
	_scale = minf(pixels.x / 1280.0, pixels.y / 720.0)
	_rows.clear()
	for key: String in VALUE_KEYS:
		_rows.append(key)
	for action: String in SettingsState.ACTIONS:
		_rows.append("bind:" + action)
	_build()
	_open = true
	visible = true
	_refresh_values()
	return {"ok": true}
func get_focus() -> String:
	return "" if not _open or _rows.is_empty() else _rows[_focus]
func get_capture() -> String:
	return _capture
func handle_input(event: InputEvent) -> Dictionary:
	if event == null or not _open or _state == null:
		return {"ok": false}
	if _capture != "":
		return _handle_capture(event)
	var action: int = -1
	if event is InputEventKey:
		var e: InputEventKey = event
		if e.pressed and not e.echo:
			action = {KEY_UP: 0, KEY_DOWN: 1, KEY_LEFT: 2, KEY_RIGHT: 3, KEY_ENTER: 4, KEY_KP_ENTER: 4, KEY_SPACE: 4}.get(e.keycode, -1)
	elif event is InputEventJoypadButton:
		var j: InputEventJoypadButton = event
		if j.pressed:
			action = {JOY_BUTTON_DPAD_UP: 0, JOY_BUTTON_DPAD_DOWN: 1, JOY_BUTTON_DPAD_LEFT: 2, JOY_BUTTON_DPAD_RIGHT: 3, JOY_BUTTON_A: 4}.get(j.button_index, -1)
	if action >= 0:
		return _do_action(action)
	if event is InputEventMouseButton:
		var m: InputEventMouseButton = event
		if m.pressed and m.button_index == MOUSE_BUTTON_LEFT:
			return _handle_mouse(m.position)
	return _result(false, false)
func _result(handled: bool, changed: bool) -> Dictionary:
	return {"ok": true, "handled": handled, "changed": changed}
func _do_action(action: int) -> Dictionary:
	var row: String = _rows[_focus]
	match action:
		0:
			_focus = (_focus - 1 + _rows.size()) % _rows.size()
			return _result(true, false)
		1:
			_focus = (_focus + 1) % _rows.size()
			return _result(true, false)
		2, 3:
			if row.begins_with("bind:"):
				return _result(false, false)
			var changed: bool = _adjust_value(row, -1 if action == 2 else 1)
			_refresh_values()
			return _result(true, changed)
		4:
			if row.begins_with("bind:"):
				_capture = row.substr(5)
				_refresh_values()
				return _result(true, false)
			if row in ["screen_shake", "motion_blur", "gamepad_enabled"]:
				var current: Variant = _state_get(row)
				_state.call("set_value", row, not (current is bool and current))
				var changed2: bool = _state_get(row) != current
				if changed2:
					setting_changed.emit(row, _state_get(row))
				_refresh_values()
				return _result(true, changed2)
			if row == "graphics_tier":
				var changed3: bool = _adjust_value(row, 1)
				_refresh_values()
				return _result(true, changed3)
			return _result(false, false)
	return _result(false, false)
func _build() -> void:
	var s: float = _scale
	var backdrop: ColorRect = ColorRect.new()
	backdrop.color = Color(0.0, 0.0, 0.0, 0.65)
	_place(backdrop, "Backdrop", Vector2.ZERO, size)
	_place(Panel.new(), "Frame", Vector2(24.0 * s, 16.0 * s), Vector2(1232.0 * s, 688.0 * s))
	_make("Title", "설정", Vector2(48.0 * s, 40.0 * s), Vector2(300.0 * s, 40.0 * s), 28.0 * s, false, false)
	_make("LeftHeader", "조작과 화면", Vector2(48.0 * s, 76.0 * s), Vector2(260.0 * s, 30.0 * s), 20.0 * s, false, false)
	_make("RightHeader", "키 바꾸기", Vector2(660.0 * s, 76.0 * s), Vector2(260.0 * s, 30.0 * s), 20.0 * s, false, false)
	for i: int in VALUE_KEYS.size():
		var key: String = VALUE_KEYS[i]
		var y: float = 112.0 * s + float(i) * 64.0 * s
		var h: float = 44.0 * s
		_make("Label_" + key, VALUE_NAMES[i], Vector2(48.0 * s, y), Vector2(210.0 * s, h), 20.0 * s, false, false)
		_make("Dec_" + key, "◀", Vector2(262.0 * s, y), Vector2(40.0 * s, h), 20.0 * s, true, false)
		_make("Value_" + key, "", Vector2(306.0 * s, y), Vector2(130.0 * s, h), 20.0 * s, false, true)
		_make("Inc_" + key, "▶", Vector2(440.0 * s, y), Vector2(40.0 * s, h), 20.0 * s, true, false)
	for i: int in SettingsState.ACTIONS.size():
		var action: String = SettingsState.ACTIONS[i]
		var y: float = 112.0 * s + float(i) * 44.0 * s
		var h: float = 38.0 * s
		_make("Label_" + action, ACTION_NAMES[i], Vector2(660.0 * s, y), Vector2(170.0 * s, h), 20.0 * s, false, false)
		_make("Value_" + action, "", Vector2(836.0 * s, y), Vector2(170.0 * s, h), 20.0 * s, false, true)
		_make("Bind_" + action, "바꾸기", Vector2(1120.0 * s, y), Vector2(120.0 * s, h), 20.0 * s, true, false)
	_make("Label_crouch", "살금살금   Ctrl (누르는 동안)", Vector2(660.0 * s, 678.0 * s), Vector2(420.0 * s, 26.0 * s), 18.0 * s, false, false)  # 바꿀 수 없는 고정 키
func _place(control: Control, node_name: String, pos: Vector2, sz: Vector2) -> void:
	control.name = node_name
	control.set_anchors_preset(Control.PRESET_TOP_LEFT)
	control.position = pos
	control.size = sz
	add_child(control)
func _make(node_name: String, text: String, pos: Vector2, sz: Vector2, font_size: float, is_button: bool, centered: bool) -> void:
	var control: Control
	if is_button:
		var button: Button = Button.new()
		button.text = text
		control = button
	else:
		var label: Label = Label.new()
		label.text = text
		label.autowrap_mode = TextServer.AUTOWRAP_OFF
		label.clip_text = false
		if centered:
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		control = label
	control.add_theme_font_size_override("font_size", roundi(font_size))
	_place(control, node_name, pos, sz)
func _state_get(key: String) -> Variant:
	return (_state.call("get_state") as Dictionary).get(key)
func _handle_capture(event: InputEvent) -> Dictionary:
	var code: int = -1
	if event is InputEventKey:
		var ke: InputEventKey = event
		if not ke.pressed or ke.echo:
			return _result(false, false)
		if ke.keycode == KEY_ESCAPE:
			_capture = ""
			_refresh_values()
			return _result(true, false)
		code = ke.keycode
	elif event is InputEventJoypadButton:
		var je: InputEventJoypadButton = event
		if not je.pressed:
			return _result(false, false)
		code = 1000 + je.button_index
	else:
		return _result(false, false)
	if code <= 0:
		return _result(false, false)
	var changed: bool = _do_rebind(_capture, code)
	_capture = ""
	_refresh_values()
	return _result(true, changed)
func _handle_mouse(pos: Vector2) -> Dictionary:
	for child: Node in get_children():
		if not (child is Button):
			continue
		var button: Button = child
		if not Rect2(button.position, button.size).has_point(pos):
			continue
		if button.name.begins_with("Dec_") or button.name.begins_with("Inc_"):
			var key: String = button.name.substr(4)
			_focus = _rows.find(key)
			var changed: bool = _adjust_value(key, -1 if button.name.begins_with("Dec_") else 1)
			_refresh_values()
			return _result(true, changed)
		if button.name.begins_with("Bind_"):
			var action: String = button.name.substr(5)
			_focus = _rows.find("bind:" + action)
			_capture = action
			_refresh_values()
			return _result(true, false)
	return _result(false, false)
func _adjust_value(key: String, dir: int) -> bool:
	var current: Variant = _state_get(key)
	var new_value: Variant = current
	if key == "graphics_tier":
		var tiers: Array = SettingsState.GRAPHICS_TIERS
		new_value = tiers[(tiers.find(current) + dir + tiers.size()) % tiers.size()]
	elif key in ["screen_shake", "motion_blur", "gamepad_enabled"]:
		new_value = dir > 0
	else:
		var step: float = {"mouse_sensitivity": 0.0005, "master_volume": 0.1, "ambience_volume": 0.1, "effects_volume": 0.1, "gamepad_deadzone": 0.05}.get(key, 0.0)
		if step == 0.0:
			return false
		new_value = float(current) + step * float(dir)
		if key in ["master_volume", "ambience_volume", "effects_volume"]:
			new_value = snappedf(float(new_value), 0.1)
	_state.call("set_value", key, new_value)
	var updated: Variant = _state_get(key)
	if updated != current:
		setting_changed.emit(key, updated)
		return true
	return false

func _do_rebind(action: String, keycode: int) -> bool:
	var before: Dictionary = (_state_get("bindings") as Dictionary).duplicate(true)
	_state.call("rebind", action, keycode)
	var after: Dictionary = (_state_get("bindings") as Dictionary).duplicate(true)
	if after != before:
		setting_changed.emit("bindings", after)
		return true
	return false
func _refresh_values() -> void:
	for key: String in VALUE_KEYS:
		(get_node("Value_" + key) as Label).text = _format_value(key, _state_get(key))
	var bindings: Dictionary = _state_get("bindings") as Dictionary
	for action: String in SettingsState.ACTIONS:
		(get_node("Value_" + action) as Label).text = "입력 대기" if _capture == action else _key_name(int(bindings.get(action, 0)))
func _format_value(key: String, value: Variant) -> String:
	if key == "mouse_sensitivity":
		return "%.4f" % float(value)
	if key == "master_volume" or key == "ambience_volume" or key == "effects_volume":
		return "%d%%" % roundi(float(value) * 100.0)
	if key == "gamepad_deadzone":
		return "%.2f" % float(value)
	if key == "screen_shake" or key == "motion_blur" or key == "gamepad_enabled":
		return "켬" if (value is bool and value) else "끔"
	return String(value)
func _key_name(code: int) -> String:
	if code >= KEY_A and code <= KEY_Z:
		return String.chr(code)
	if code >= KEY_0 and code <= KEY_9:
		return String.chr(code)
	if code >= KEY_F1 and code <= KEY_F12:
		return "F%d" % (code - KEY_F1 + 1)
	if KEY_NAMES.has(code):
		return String(KEY_NAMES[code])
	if code >= 1000 and code <= 1063:
		return "Pad%d" % (code - 1000)
	var ev: InputEventKey = InputEventKey.new()
	ev.keycode = code as Key
	var name: String = ev.as_text_keycode()
	if name.is_empty():
		return "Key%d" % code
	return name

