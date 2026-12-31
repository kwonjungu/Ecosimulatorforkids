# file: ui/sight_note.gd
# 동물을 바라보는 동안 곁에 차오르는 고리, 다 차면 이름. 구석의 "공책에 적었다" 알림도 여기서 만든다
extends Control

const RISE := 0.55  # 몸 위로 글을 올리는 높이(m)
const HOLD_SEC := 1.2  # 눈을 뗀 뒤 이름이 남는 시간
const FIRST_SEC := 3.5  # 처음 만난 동물은 더 오래 보인다
const BADGE_SEC := 6.0

var _at: Vector3 = Vector3.ZERO
var _name: String = ""
var _first: bool = false
var _sub: String = ""  # 이름 아래 작은 글
var _player: Node3D = null
var _ring: float = 0.0
var _left: float = 0.0
var _alpha: float = 0.0


## look = {} 이거나 {"at": 자리, "id": 종, "name": 이름, "known": 아는 동물인가, "progress": 0~1, "first": 지금 처음 적었나}
static func show_look(host: Object, look: Dictionary, delta: float) -> void:
	var hud: Variant = host.get("_hud")
	if not (hud is Node) or not is_instance_valid(hud):
		return
	var note: Control = (hud as Node).get_node_or_null("SightNote") as Control
	if note == null:
		if look.is_empty():
			return
		note = new() as Control
		note.name = "SightNote"
		note.mouse_filter = Control.MOUSE_FILTER_IGNORE
		(hud as Node).add_child(note)
	note.set("_player", host.get("_player") as Node3D)
	note.call("tick", look, delta)


func tick(look: Dictionary, delta: float) -> void:
	_left = maxf(0.0, _left - delta)
	if not look.is_empty():
		var shown: String = String(look.get("name", ""))
		if bool(look.get("first", false)):
			_first = true
			_sub = "처음 만난 동물"
			_name = shown
			_left = FIRST_SEC
			_ring = 0.0
			_at = look["at"]
		elif bool(look.get("known", false)):
			if shown != _name:
				_first = false
				_sub = ""
			_sub = String(look.get("sub", _sub))
			_name = shown
			_left = maxf(_left, HOLD_SEC)
			_ring = 0.0
			_at = look["at"]
		elif _left <= 0.0:  # 아직 모르는 동물: 이름 없이 고리만
			_name = ""
			_sub = ""
			_first = false
			_ring = clampf(float(look.get("progress", 0.0)), 0.0, 1.0)
			_at = look["at"]
	else:
		_ring = 0.0
	var on: bool = _left > 0.0 or _ring > 0.02
	_alpha = move_toward(_alpha, 1.0 if on else 0.0, delta * 5.0)
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	visible = _alpha > 0.0 and camera != null and not camera.is_position_behind(_at)
	if visible:
		position = _beside_player(camera, camera.unproject_position(_at + Vector3.UP * RISE))
		modulate.a = _alpha
		queue_redraw()


## 동물이 주인공 너머에 있으면 글이 등에 겹쳐 안 읽힌다. 그때는 모자 위로 올린다
func _beside_player(camera: Camera3D, at: Vector2) -> Vector2:
	if not is_instance_valid(_player) or not _player.is_inside_tree():
		return at
	var head: Vector3 = _player.global_position + Vector3.UP * 1.8
	if camera.is_position_behind(head) or camera.global_position.distance_to(head) < 1.0:
		return at
	var unit: float = get_viewport_rect().size.y / 1080.0
	var top: Vector2 = camera.unproject_position(head)
	var feet: Vector2 = camera.unproject_position(_player.global_position)
	var half: float = absf(camera.unproject_position(head + camera.global_transform.basis.x * 0.4).x - top.x) + 45.0 * unit
	if absf(at.x - top.x) < half and at.y > top.y - 26.0 * unit and at.y < feet.y:
		at.y = top.y - 26.0 * unit
	return at


func get_text() -> String:
	return _name if _left > 0.0 else ""


func _draw() -> void:
	if _ring > 0.02 and _left <= 0.0:
		draw_arc(Vector2.ZERO, 11.0, 0.0, TAU, 32, Color(0.0, 0.0, 0.0, 0.35), 4.0, true)
		draw_arc(Vector2.ZERO, 11.0, -PI * 0.5, -PI * 0.5 + TAU * _ring, 32, Color(0.97, 0.94, 0.84), 2.5, true)
	if _name.is_empty():
		return
	_write(_name, -4.0, 20, Color(0.98, 0.96, 0.88))
	if not _sub.is_empty():
		_write(_sub, 16.0, 14, Color(0.95, 0.84, 0.58))


func _write(text: String, y: float, px: int, color: Color) -> void:
	var font: Font = get_theme_default_font()
	var wide: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var from := Vector2(-wide * 0.5, y)
	draw_string_outline(font, from, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, 5, Color(0.05, 0.06, 0.05, 0.75))
	draw_string(font, from, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, color)


## 공책에 새로 적은 동물(가장 나중에 본 것). 없으면 ""
static func newest(host: Object) -> String:
	var sim: Variant = host.get("_sim")
	if sim == null or not sim.has_method("get_journal"):
		return ""
	var entries: Variant = sim.get_journal().get_all_entries()
	var best: String = ""
	var minute: int = -1
	if entries is Dictionary:
		for id: Variant in entries:
			var at: int = int((entries[id] as Dictionary).get("last_minute", 0))
			if at >= minute:
				minute = at
				best = str(id)
	return best


## 구석 알림. 처음에는 무엇을 적었는지, 몇 초 뒤에는 여는 키만 작게 남는다
static func badge(host: Node, hud: Node) -> void:
	var sim: Variant = host.get("_sim")
	var observations: int = 0
	if sim != null and sim.has_method("get_journal"):
		var journal: Variant = sim.get_journal()
		if journal != null and journal.has_method("get_total_observations"):
			observations = int(journal.get_total_observations())
	if not host.has_meta("notebook_seen_observations"):
		host.set_meta("notebook_seen_observations", observations)
	var fresh: bool = observations > int(host.get_meta("notebook_seen_observations"))
	var label: Label = hud.get_node_or_null("ObservationBadge") as Label
	if not fresh:
		if label != null:
			label.visible = false
		return
	if label == null:
		label = Label.new()
		label.name = "ObservationBadge"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.clip_text = true
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_color_override("font_outline_color", Color(0.05, 0.06, 0.05, 0.75))
		label.add_theme_constant_override("outline_size", 5)
		label.add_theme_constant_override("line_spacing", 0)
		hud.add_child(label)
		host.set_meta("observation_badge", label)
	var now: float = Time.get_ticks_msec() * 0.001
	if int(label.get_meta("count", -1)) != observations:
		label.set_meta("count", observations)
		label.set_meta("until", now + BADGE_SEC)
	if now >= float(label.get_meta("until", 0.0)):
		label.visible = false
		return
	var key: String = preload("res://scenes/main_keys.gd").label(host, "journal")
	var id: String = newest(host)
	var names: Variant = host.get("_names")
	var shown: String = str((names as Dictionary).get(id, "")) if names is Dictionary else ""
	var early: bool = now < float(label.get_meta("until", 0.0)) and not shown.is_empty()
	label.text = "%s\n공책에 적었다 · %s 키로 보기" % [shown, key] if early else "%s 공책" % key
	label.modulate.a = 1.0 if early else 0.6
	var screen := Vector2(1280.0, 720.0)
	if host.get_viewport() != null:
		var seen: Vector2 = host.get_viewport().get_visible_rect().size
		if seen.x > 0.0 and seen.y > 0.0:
			screen = seen
	label.add_theme_font_size_override("font_size", clampi(int(screen.y * 0.022), 4, 18))
	label.size = Vector2(screen.x * 0.22, screen.y * 0.18)
	label.position = Vector2(screen.x * 0.75, screen.y * 0.76)
	label.visible = true

