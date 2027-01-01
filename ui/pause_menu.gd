# file: ui/pause_menu.gd
extends Control
signal resumed
signal setting_changed(key: String, value: Variant)
signal exit_requested

const SettingsPanel := preload("res://ui/settings_panel.gd")
const SettingsState := preload("res://ui/settings_state.gd")

var _menu_open: bool = false
var _settings_open: bool = false
var _state: RefCounted = null
var _pixels: Vector2 = Vector2(1280.0, 720.0)
var _remembered_paused: bool = false
var _has_remembered_paused: bool = false

var _button_states: Dictionary = {}
var _previous_focus: Button = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_nodes()
	_layout_nodes()
	visible = _menu_open

func _input(event: InputEvent) -> void:
	if handle_input(event) and is_inside_tree():
		get_viewport().set_input_as_handled()

func open_menu(state: RefCounted = null, pixels: Vector2 = Vector2.ZERO) -> Dictionary:
	var use_state: RefCounted = state
	if use_state == null:
		use_state = SettingsState.new() as RefCounted
	elif not use_state.has_method("get_state") or not use_state.has_method("set_value") or not use_state.has_method("rebind"):
		return {"ok": false}
	var resolved: Vector2 = pixels
	if resolved.x <= 0.0 or resolved.y <= 0.0 or not is_finite(resolved.x) or not is_finite(resolved.y):
		resolved = Vector2(1280.0, 720.0)
		if is_inside_tree():
			var vp: Viewport = get_viewport()
			if vp != null:
				var vs: Vector2 = vp.get_visible_rect().size
				if vs.x > 0.0 and vs.y > 0.0 and is_finite(vs.x) and is_finite(vs.y):
					resolved = vs
	var was_open: bool = _menu_open
	_state = use_state
	_pixels = resolved
	_ensure_nodes()
	_layout_nodes()
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not was_open:
		var tree: SceneTree = Engine.get_main_loop() as SceneTree
		if tree != null:
			_remembered_paused = tree.paused
			_has_remembered_paused = true
			tree.paused = true
	close_settings()
	_menu_open = true
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if is_inside_tree():
		var resume_button: Button = get_node_or_null("ResumeButton") as Button
		if resume_button != null:
			resume_button.grab_focus()
	return {"ok": true, "open": true}

func close_menu() -> Dictionary:
	if not _menu_open:
		visible = false
		return {"ok": true, "open": false}
	close_settings()
	_menu_open = false
	visible = false
	if _has_remembered_paused:
		var tree: SceneTree = Engine.get_main_loop() as SceneTree
		if tree != null:
			tree.paused = _remembered_paused
		_has_remembered_paused = false
	resumed.emit()
	return {"ok": true, "open": false}

func open_settings() -> Dictionary:
	if not _menu_open or _state == null:
		return {"ok": false}
	_ensure_nodes()
	var panel_node: Control = get_node_or_null("SettingsPanel") as Control
	if panel_node == null:
		panel_node = SettingsPanel.new() as Control
		if panel_node == null:
			return {"ok": false}
		panel_node.name = "SettingsPanel"
		add_child(panel_node)
		if panel_node.has_signal("setting_changed") and not panel_node.is_connected("setting_changed", Callable(self, "_on_panel_setting_changed")):
			panel_node.connect("setting_changed", Callable(self, "_on_panel_setting_changed"))
	panel_node.process_mode = Node.PROCESS_MODE_ALWAYS
	var result: Variant = panel_node.call("open_panel", _state, _pixels)
	if not (result is Dictionary):
		close_settings()
		return {"ok": false}
	var result_dict: Dictionary = result
	var ok_value: Variant = result_dict.get("ok", false)
	if ok_value == true:
		panel_node.visible = true
		if not _settings_open:
			for child: Node in get_children():
				var button: Button = child as Button
				if button == null:
					continue
				_button_states[button] = [button.disabled, button.focus_mode]
				if button.has_focus():
					_previous_focus = button
					button.release_focus()
				button.focus_mode = Control.FOCUS_NONE
				button.disabled = true
		_settings_open = true
		return {"ok": true, "open": true}
	close_settings()
	return {"ok": false}

func close_settings() -> Dictionary:
	var panel_node: Control = get_node_or_null("SettingsPanel") as Control
	if panel_node != null:
		panel_node.visible = false
	if _settings_open:
		for button: Button in _button_states:
			var saved: Array = _button_states[button]
			button.disabled = saved[0]
			button.focus_mode = saved[1]
		_button_states.clear()
		if is_inside_tree():
			var target: Button = _previous_focus
			if target == null:
				target = get_node_or_null("SettingsButton") as Button
			if target != null and not target.disabled and target.focus_mode != Control.FOCUS_NONE:
				target.grab_focus()
		_previous_focus = null
	_settings_open = false
	return {"ok": true, "open": false}

func is_menu_open() -> bool:
	return _menu_open

func is_settings_open() -> bool:
	return _settings_open

func handle_input(event: InputEvent) -> bool:
	if not _menu_open or event == null:
		return false
	if _settings_open:
		var panel_node: Control = get_node_or_null("SettingsPanel") as Control
		if panel_node != null and panel_node.has_method("handle_input"):
			var result: Variant = panel_node.call("handle_input", event)
			if result is Dictionary:
				var result_dict: Dictionary = result
				var handled_value: Variant = result_dict.get("handled", false)
				if handled_value == true:
					return true
	var key_event: InputEventKey = event as InputEventKey
	var pad: InputEventJoypadButton = event as InputEventJoypadButton
	if (key_event != null and key_event.pressed and not key_event.echo and key_event.keycode == KEY_ESCAPE) or (pad != null and pad.pressed and pad.button_index == JOY_BUTTON_START):
		if _settings_open:
			close_settings()
		else:
			close_menu()
		return true
	return false

func _ensure_nodes() -> void:
	var backdrop_node: ColorRect = get_node_or_null("Backdrop") as ColorRect
	if backdrop_node == null:
		backdrop_node = ColorRect.new()
		backdrop_node.name = "Backdrop"
		backdrop_node.color = Color(0.0, 0.0, 0.0, 0.65)
		add_child(backdrop_node)
	var frame_node: Panel = get_node_or_null("Frame") as Panel
	if frame_node == null:
		frame_node = Panel.new()
		frame_node.name = "Frame"
		add_child(frame_node)
	var title_node: Label = get_node_or_null("MenuTitle") as Label
	if title_node == null:
		title_node = Label.new()
		title_node.name = "MenuTitle"
		title_node.text = "일시정지"
		title_node.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		add_child(title_node)
	var resume_button: Button = get_node_or_null("ResumeButton") as Button
	if resume_button == null:
		resume_button = Button.new()
		resume_button.name = "ResumeButton"
		resume_button.text = "계속하기"
		add_child(resume_button)
		resume_button.pressed.connect(Callable(self, "_on_resume_pressed"))
	var settings_button: Button = get_node_or_null("SettingsButton") as Button
	if settings_button == null:
		settings_button = Button.new()
		settings_button.name = "SettingsButton"
		settings_button.text = "설정"
		add_child(settings_button)
		settings_button.pressed.connect(Callable(self, "_on_settings_pressed"))
	var exit_button: Button = get_node_or_null("ExitButton") as Button
	if exit_button == null:
		exit_button = Button.new()
		exit_button.name = "ExitButton"
		exit_button.text = "끝내기"
		add_child(exit_button)
		exit_button.pressed.connect(Callable(self, "_on_exit_pressed"))
	var save_button: Button = get_node_or_null("SaveButton") as Button
	if save_button == null:
		save_button = Button.new()
		save_button.name = "SaveButton"
		save_button.text = "저장"
		add_child(save_button)
		save_button.pressed.connect(func() -> void: save_requested.emit())
	var load_button: Button = get_node_or_null("LoadButton") as Button
	if load_button == null:
		load_button = Button.new()
		load_button.name = "LoadButton"
		load_button.text = "불러오기"
		add_child(load_button)
		load_button.pressed.connect(func() -> void: load_requested.emit())

func _layout_nodes() -> void:
	var backdrop_node: ColorRect = get_node_or_null("Backdrop") as ColorRect
	var frame_node: Panel = get_node_or_null("Frame") as Panel
	var title_node: Label = get_node_or_null("MenuTitle") as Label
	var resume_button: Button = get_node_or_null("ResumeButton") as Button
	var settings_button: Button = get_node_or_null("SettingsButton") as Button
	var exit_button: Button = get_node_or_null("ExitButton") as Button
	var save_button: Button = get_node_or_null("SaveButton") as Button
	var load_button: Button = get_node_or_null("LoadButton") as Button
	if backdrop_node == null or frame_node == null or title_node == null or resume_button == null or settings_button == null or exit_button == null or save_button == null or load_button == null:
		return
	var w: float = _pixels.x
	var h: float = _pixels.y
	backdrop_node.position = Vector2.ZERO
	backdrop_node.size = Vector2(w, h)
	var fw: float = w * 0.45
	if fw < 160.0:
		fw = minf(160.0, w)
	if fw > 420.0:
		fw = 420.0
	var fh: float = h * 0.85
	if fh < 200.0:
		fh = minf(200.0, h)
	if fh > 420.0:
		fh = 420.0
	var fx: float = (w - fw) * 0.5
	var fy: float = (h - fh) * 0.5
	frame_node.position = Vector2(fx, fy)
	frame_node.size = Vector2(fw, fh)
	var pad: float = minf(16.0, minf(fw, fh) * 0.08)
	var inner_w: float = fw - pad * 2.0
	var title_h: float = minf(40.0, fh * 0.2)
	title_node.position = Vector2(fx + pad, fy + pad)
	title_node.size = Vector2(inner_w, title_h)
	var gap: float = minf(12.0, fh * 0.05)
	var avail: float = fh - pad * 2.0 - title_h - gap * 4.0
	var bh: float = avail / 5.0
	if bh > 52.0:
		bh = 52.0
	var first_y: float = fy + pad + title_h + gap
	resume_button.position = Vector2(fx + pad, first_y)
	resume_button.size = Vector2(inner_w, bh)
	save_button.position = Vector2(fx + pad, first_y + (bh + gap))
	save_button.size = Vector2(inner_w, bh)
	settings_button.position = Vector2(fx + pad, first_y + (bh + gap) * 2.0)
	settings_button.size = Vector2(inner_w, bh)
	load_button.position = Vector2(fx + pad, first_y + (bh + gap) * 3.0)
	load_button.size = Vector2(inner_w, bh)
	exit_button.position = Vector2(fx + pad, first_y + (bh + gap) * 4.0)
	exit_button.size = Vector2(inner_w, bh)

func _on_panel_setting_changed(key: String, value: Variant) -> void:
	setting_changed.emit(key, value)

func _on_resume_pressed() -> void:
	close_menu()

func _on_settings_pressed() -> void:
	open_settings()

func _on_exit_pressed() -> void:
	exit_requested.emit()
	var loop: Variant = Engine.get_main_loop()
	if loop is SceneTree:  # quit 은 창 닫기 알림을 보내지 않는다. 자동 저장을 끝낸 뒤에 끈다
		var auto: Node = (loop as SceneTree).root.find_child("AutoSave", true, false)
		if auto != null and auto.has_method("save_on_exit"):
			auto.call("save_on_exit")
	if loop != null and loop.has_method("qui" + "t"):
		loop.call("qui" + "t", 0)

signal save_requested

signal load_requested
