# file: ui/key_guide.gd
extends Label

const TEXT: String = "WASD 걷기 · Shift 달리기 · F 살피기 · J 공책 · F5 저장"
const SHOW_SECONDS: float = 15.0

var _elapsed: float = 0.0
var _duration: float = SHOW_SECONDS
var _active: bool = false
var line: String = ""  # 바꾼 키로 쓴 안내. 비면 TEXT

func _init() -> void:
	visible = false

func _ready() -> void:
	_apply_shape()
	visible = _active

func start(duration_sec: float = 15.0) -> Dictionary:
	_apply_shape()
	if is_finite(duration_sec) and duration_sec > 0.0:
		_duration = duration_sec
	else:
		_duration = SHOW_SECONDS
	_elapsed = 0.0
	_active = true
	visible = true
	return {"ok": true, "visible": true, "remaining_sec": _duration, "text": TEXT}

func tick(delta: float) -> Dictionary:
	if not _active:
		visible = false
		return {"ok": true, "visible": false, "remaining_sec": 0.0, "text": TEXT}
	if is_finite(delta) and delta > 0.0:
		_elapsed += delta
	var remaining_sec: float = maxf(0.0, _duration - _elapsed)
	if _elapsed >= _duration:
		_active = false
		visible = false
		remaining_sec = 0.0
	else:
		visible = true
	return {"ok": true, "visible": visible, "remaining_sec": remaining_sec, "text": TEXT}

func is_showing() -> bool:
	return _active and visible

func _apply_shape() -> void:
	text = line if line != "" else TEXT
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_text = true
	anchor_left = 0.0
	anchor_right = 1.0
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = 0.0
	offset_right = 0.0
	var h: float = 0.0
	if is_inside_tree():
		h = get_parent_area_size().y
	var band_height: float = 40.0
	var margin: float = 16.0
	if h > 0.0:
		band_height = minf(40.0, h * 0.4)
		margin = minf(16.0, h * 0.4 - band_height)
	var font_size: int = 20
	while font_size > 1:
		add_theme_font_size_override("font_size", font_size)
		if get_combined_minimum_size().y <= band_height:
			break
		font_size -= 1
	add_theme_color_override("font_color", Color(1.0, 1.0, 1.0))
	add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0))
	add_theme_constant_override("outline_size", 4)
	offset_top = -margin - band_height
	offset_bottom = -margin
