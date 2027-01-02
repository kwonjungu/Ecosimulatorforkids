# file: ui/prompt.gd
extends Control

const FADE_SEC: float = 0.3

var _alpha: float = 0.0
var _text: String = ""

func _ensure() -> void:
	var label: Label = get_node_or_null("PromptLabel") as Label
	if label == null:
		label = Label.new()
		label.name = "PromptLabel"
		add_child(label)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.anchor_left = 0.0
	label.anchor_top = 0.0
	label.anchor_right = 1.0
	label.anchor_bottom = 1.0
	label.offset_left = 0.0
	label.offset_top = 0.0
	label.offset_right = 0.0
	label.offset_bottom = 0.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = -180.0
	offset_right = 180.0
	# 화면 맨 아래 56px는 조작 안내(ui/key_guide.gd) 자리라 그 위에 아래부터 쌓는다
	offset_top = -152.0
	offset_bottom = -64.0
	label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM

func _ready() -> void:
	_ensure()
	visible = false
	_alpha = 0.0
	_text = ""
	modulate = Color(1.0, 1.0, 1.0, 0.0)
	var label: Label = get_node_or_null("PromptLabel") as Label
	if label != null:
		label.text = ""

func update_prompt(can_inspect: bool, can_gather: bool, delta: float, action_or_farm: Variant = "") -> Dictionary:
	_ensure()
	# 네 번째 인자: 글자면 E 줄의 동작 이름, 참/거짓이면 밭 가꾸기(G) 여부
	var action_name: String = action_or_farm if action_or_farm is String else String(get_meta("tool_name", ""))  # 베기, 심기
	var can_farm: bool = action_or_farm is bool and bool(action_or_farm)
	var sip: bool = bool(get_meta("sip", false))
	var host := get_parent()
	if host is CanvasLayer:
		host = host.get_parent()
	if host != null and host.has_method("_drink_target"):
		var player: Variant = host.get("_player")
		if player is Object and player.get("swimming") == true:
			can_inspect = false
			can_gather = false
			action_name = ""
			if sip:
				can_farm = false
			sip = false
			_text = ""
			_alpha = 0.0
			visible = false
	var active: bool = can_inspect or can_gather or action_name != "" or can_farm or sip
	if active:
		var lines: PackedStringArray = PackedStringArray()
		if can_inspect:
			lines.append(String(get_meta("inspect_key", "F")) + " " + String(get_meta("inspect_what", "흔적")) + " 살피기")
		if can_gather or action_name != "":
			var e_name: String = action_name if action_name != "" else "줍기"
			lines.append(String(get_meta("gather_key", "E")) + " " + e_name)
		if sip:
			lines.append("G 물 마시기")
		elif can_farm:
			lines.append("G 밭 가꾸기")
		_text = "\n".join(lines)
		_alpha = 1.0
		visible = true
	else:
		var dt: float = delta if (is_finite(delta) and delta > 0.0) else 0.0
		if _alpha > 0.0:
			_alpha = maxf(0.0, _alpha - dt / FADE_SEC)
			if _alpha <= 0.000001:
				_alpha = 0.0
				_text = ""
				visible = false
			else:
				visible = true
	var label: Label = get_node_or_null("PromptLabel") as Label
	if label != null:
		label.text = _text
	modulate = Color(1.0, 1.0, 1.0, _alpha)
	return {"ok": true, "text": _text, "alpha": _alpha, "visible": visible, "active": active}

func get_text() -> String:
	_ensure()
	return _text

func get_alpha() -> float:
	_ensure()
	return _alpha

func is_showing() -> bool:
	_ensure()
	return visible
