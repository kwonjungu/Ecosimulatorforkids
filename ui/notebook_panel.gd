# file: ui/notebook_panel.gd
extends Control

var _pages: Array = []
var _tags: Array = []
var _current: int = 0
var _paper: Texture2D = null
var _sketches: Dictionary = {}
var _pixels: Vector2 = Vector2.ZERO


func open_pages(pages: Array, paper: Texture2D, sketches: Dictionary, pixels: Vector2) -> Dictionary:
	if pages.is_empty() or paper == null or pixels.x <= 0.0 or pixels.y <= 0.0:
		_clear_children()
		visible = false
		_pages = []
		_current = 0
		return {"ok": false}
	for entry in pages:
		var page_data: Dictionary = entry
		var unknown: Array = page_data.get("unknown", [])
		if unknown.is_empty():
			var sketch_name: String = page_data.get("sketch", "")
			if not sketches.has(sketch_name) or sketches[sketch_name] == null:
				_clear_children()
				visible = false
				_pages = []
				_current = 0
				return {"ok": false}
	var previous: int = -1
	var previous_id: String = ""
	if _current >= 0 and _current < _pages.size():
		previous = int(_pages[_current].get("page", -1))
		previous_id = str(_tags[_current]) if _current < _tags.size() else ""
	_pages = pages
	_tags = get_meta("page_tags", [])
	remove_meta("page_tags")
	_paper = paper
	_sketches = sketches
	_pixels = pixels
	_current = 0
	var same: int = -1
	for i in _pages.size():
		if previous_id != "" and i < _tags.size() and str(_tags[i]) == previous_id:
			same = i
			break
		if same < 0 and int(_pages[i].get("page", -1)) == previous:
			same = i  # 이름표가 없는 쪽은 번호로
	_current = maxi(same, 0)
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = pixels
	visible = true
	_show_current()
	var first_data: Dictionary = _pages[0]
	return {"ok": true, "page": int(first_data.get("page", 0))}

func _unhandled_key_input(event: InputEvent) -> void:
	if not visible:
		return
	if not (event is InputEventKey):
		return
	var key_event: InputEventKey = event
	if not key_event.pressed or key_event.echo:
		return
	if _pages.is_empty():
		return
	if key_event.keycode == KEY_ESCAPE:
		if visible:
			visible = false
		return
	if key_event.keycode == KEY_RIGHT:
		if _current < _pages.size() - 1:
			_current += 1
			_show_current()
	elif key_event.keycode == KEY_LEFT:
		if _current > 0:
			_current -= 1
			_show_current()

func _clear_children() -> void:
	for child in get_children():
		remove_child(child)
		child.free()


func _place(control: Control, rect: Rect2) -> void:
	control.set_anchors_preset(Control.PRESET_TOP_LEFT)
	control.position = rect.position
	control.size = rect.size
	control.visible = true


func _scaled_rect(base: Rect2) -> Rect2:
	var factor: Vector2 = _pixels / Vector2(1280, 720)
	return Rect2(base.position * factor, base.size * factor)


func _make_label(text: String, rect: Rect2) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.clip_text = false
	label.add_theme_font_size_override("font_size", int(_pixels.y / 24.0))
	label.add_theme_color_override("font_color", Color(0.15, 0.12, 0.10))
	_place(label, rect)
	return label


func _show_current() -> void:
	_clear_children()
	var page_data: Dictionary = _pages[_current]
	var page_number: int = int(page_data.get("page", 0))
	var paper_rect: TextureRect = TextureRect.new()
	paper_rect.name = "Paper"
	paper_rect.texture = _paper
	paper_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	paper_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_place(paper_rect, Rect2(Vector2.ZERO, _pixels))
	add_child(paper_rect)
	var number_rect: Rect2 = _scaled_rect(Rect2(400, 60, 480, 70))
	var number_label: Label = _make_label("%d쪽" % page_number, number_rect)
	number_label.name = "Number"
	add_child(number_label)
	var sketch_rect: Rect2 = _scaled_rect(Rect2(460, 160, 360, 310))
	var unknown: Array = page_data.get("unknown", [])
	if unknown.is_empty():
		var sketch_name: String = page_data.get("sketch", "")
		var sketch_texture: Texture2D = _sketches[sketch_name]
		var sketch_control: TextureRect = TextureRect.new()
		sketch_control.name = "Sketch"
		sketch_control.texture = sketch_texture
		sketch_control.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		sketch_control.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_place(sketch_control, sketch_rect)
		add_child(sketch_control)
	else:
		var outline: ReferenceRect = ReferenceRect.new()
		outline.name = "Outline"
		outline.editor_only = false
		outline.border_width = 2
		outline.border_color = Color(0.15, 0.12, 0.10)
		_place(outline, sketch_rect)
		add_child(outline)
		var question_label: Label = _make_label("?", sketch_rect)
		question_label.name = "Question"
		add_child(question_label)
	var sentence_rect: Rect2 = _scaled_rect(Rect2(100, 490, 1080, 210))
	var sentence_label: Label = _make_label(String(page_data.get("sentence", "")), sentence_rect)
	sentence_label.name = "Sentence"
	sentence_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sentence_label.clip_text = true
	add_child(sentence_label)
	var font_size: int = sentence_label.get_theme_font_size("font_size")
	var font: Font = sentence_label.get_theme_font("font")
	while font_size > 1:
		sentence_label.size = sentence_rect.size
		var lines: int = sentence_label.get_line_count()
		var height: int = maxi(0, lines - 1) * maxi(0, sentence_label.get_theme_constant("line_spacing"))
		var minimum_line_height: int = ceili(font.get_height(font_size))
		for line: int in range(lines):
			height += maxi(minimum_line_height, sentence_label.get_line_height(line))
		if height <= sentence_rect.size.y and sentence_label.get_visible_line_count() == lines:
			break
		font_size -= 1
		sentence_label.add_theme_font_size_override("font_size", font_size)
	sentence_label.size = sentence_rect.size


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and not key_event.echo:
			var code: int = int(key_event.keycode)
			var host: Node = self
			while host != null and not host.has_method("get_settings"):
				host = host.get_parent()
			if host != null:
				var mapped: InputEventKey = preload("res://scenes/main_keys.gd").canon(host, key_event)
				if mapped != null:
					code = int(mapped.keycode)
			if key_event.keycode == KEY_ESCAPE or code == KEY_J:
				visible = false
			elif key_event.keycode == KEY_RIGHT:
				if not _pages.is_empty() and _current < _pages.size() - 1:
					_current += 1
					_show_current()
			elif key_event.keycode == KEY_LEFT:
				if not _pages.is_empty() and _current > 0:
					_current -= 1
					_show_current()
		if get_viewport() != null:
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		if get_viewport() != null:
			get_viewport().set_input_as_handled()

