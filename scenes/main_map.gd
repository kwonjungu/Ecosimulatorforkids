# file: scenes/main_map.gd
# 섬 지도(Tab)와 오른쪽 위 나침반. 지도 그림은 구워 둔 data/island_map.res 를 쓴다(forge/map/bake.py).
# 가 본 곳은 host 메타 map_seen(128x128, 16m 칸)에 적고 저장에 남긴다. 동물 자리와 흔적은 그리지 않는다.
extends RefCounted

const ART := preload("res://data/island_map.res")
const ART2 := "res://data/island_map%d.res"  # 섬 모양 2와 다른 동네(3부터)의 지도. 아직 안 구웠으면 ART
const BLANK2 := "res://data/island_map%d_blank.res"  # 안 가 본 곳: 빈 종이에 옅은 등고선
const VEIL := """shader_type canvas_item;
uniform sampler2D seen : filter_linear, repeat_disable;
uniform vec4 region;
uniform float full = 0.84;
void fragment() {
	vec2 s = region.xy + UV * region.zw;
	// 16 m 칸 경계가 안 보이게: 둘레 아홉 곳을 평균하고 종이 결만큼 흔든다
	s += (vec2(fract(sin(dot(floor(UV * 190.0), vec2(12.99, 78.23))) * 43758.5), fract(sin(dot(floor(UV * 190.0), vec2(39.35, 11.14))) * 24634.6)) - 0.5) / 260.0;
	float a = 0.0;
	for (int x = -1; x <= 1; x++) {
		for (int y = -1; y <= 1; y++) {
			a += texture(seen, s + vec2(float(x), float(y)) / 128.0).a;
		}
	}
	COLOR = vec4(texture(TEXTURE, UV).rgb, smoothstep(0.12, 0.88, a / 9.0 / full));
}
"""
const CELLS := 128
const CELL_M := 16.0
const SEE_M := 56.0
const FOG := Color(0.80, 0.76, 0.66, 0.84)

## 그 섬 모양의 지도 그림
static func art_of(host: Object) -> Texture2D:
	var world: Variant = host.get("_world")
	var ways: Variant = (world as Object).get("_waterways") if world is Object else null
	var shape: int = int((ways as Dictionary).get("shape", 1)) if ways is Dictionary else 1
	if shape >= 2:
		var data: Object = preload("res://core/game_data.gd")
		var made: Variant = data.call("_asset", ART2 % shape) if data.has_method("_asset") else null
		if made is Texture2D and int(made.get_meta("shape", 1)) == shape:
			return made
	return ART

## 카메라가 보는 쪽(북에서 시계 방향, 라디안). 해가 뜨는 +X 가 동, -Z 가 북
static func heading_of(forward: Vector3) -> float:
	return atan2(forward.x, -forward.z)

static func seen(host: Object) -> PackedByteArray:
	var v: Variant = host.get_meta("map_seen") if host.has_meta("map_seen") else null
	if v is PackedByteArray and (v as PackedByteArray).size() == CELLS * CELLS:
		return v
	var made := PackedByteArray()
	made.resize(CELLS * CELLS)
	host.set_meta("map_seen", made)
	return made

## 저장에서 되살린다. 옛 저장(값 없음)은 빈 지도에서 시작한다
static func restore(host: Object, value: Variant) -> void:
	if host is Node and is_open(host):  # 지도를 편 채 불러오면 닫는다
		close(host as Node)
	if value is PackedByteArray and (value as PackedByteArray).size() == CELLS * CELLS:
		host.set_meta("map_seen", (value as PackedByteArray).duplicate())
	elif host.has_meta("map_seen"):
		host.remove_meta("map_seen")
	if host.has_meta("map_at"):
		host.remove_meta("map_at")
	# 안개 그림은 dirty 일 때만 다시 만든다. 앞 놀이에서 밝힌 곳이 남지 않게 한다
	host.set_meta("map_dirty", true)

## 둘레를 본 것으로 적는다. 칸이 바뀔 때만 일한다
static func reveal(host: Object, xz: Vector2) -> bool:
	var cell := Vector2i(floori(xz.x / CELL_M) + CELLS / 2, floori(xz.y / CELL_M) + CELLS / 2)
	if host.has_meta("map_at") and host.get_meta("map_at") == cell and host.has_meta("map_seen"):
		return false
	host.set_meta("map_at", cell)
	var bytes: PackedByteArray = seen(host)
	var reach: int = ceili(SEE_M / CELL_M)
	var changed: bool = false
	for y: int in range(maxi(cell.y - reach, 0), mini(cell.y + reach + 1, CELLS)):
		for x: int in range(maxi(cell.x - reach, 0), mini(cell.x + reach + 1, CELLS)):
			if Vector2(x - cell.x, y - cell.y).length() * CELL_M <= SEE_M and bytes[y * CELLS + x] == 0:
				bytes[y * CELLS + x] = 1
				changed = true
	if changed:
		host.set_meta("map_seen", bytes)
		host.set_meta("map_dirty", true)
	return changed

static func is_open(host: Object) -> bool:
	return bool(host.get_meta("map_open", false))

static func toggle(host: Node) -> void:
	if is_open(host):
		close(host)
		return
	if host.has_meta("title_layer") or preload("res://scenes/main_panels.gd").window_open(host):
		return
	var ui: Layer = _layer(host)
	host.set_meta("map_open", true)
	ui.sheet.show_map(host)
	preload("res://scenes/main_keys.gd").free_mouse(host, {"ok": true, "open": true})  # 지도 뒤에서 시점이 돌지 않게

static func close(host: Node) -> void:
	host.set_meta("map_open", false)
	var ui: Variant = host.get_meta("map_layer") if host.has_meta("map_layer") else null
	if is_instance_valid(ui):
		(ui as Layer).sheet.visible = false

## 매 프레임
static func update(host: Node, player_pos: Vector3) -> void:
	reveal(host, Vector2(player_pos.x, player_pos.z))
	var ui: Layer = _layer(host)
	var hud: Variant = host.get("_hud")
	var shown: bool = not host.has_meta("title_layer") and not is_open(host) and (not (hud is CanvasLayer) or (hud as CanvasLayer).visible) and not preload("res://scenes/main_panels.gd").window_open(host)
	if ui.dial.visible != shown:
		ui.dial.visible = shown
	if shown:
		var camera: Camera3D = host.get_viewport().get_camera_3d() if host.is_inside_tree() else null
		if camera != null:
			ui.dial.point(heading_of(-camera.global_basis.z))

static func _layer(host: Node) -> Layer:
	var ui: Variant = host.get_meta("map_layer") if host.has_meta("map_layer") else null
	if is_instance_valid(ui):
		return ui
	var made := Layer.new()
	made.name = "MapLayer"
	made.layer = 2
	host.add_child(made)
	host.set_meta("map_layer", made)
	return made

class Layer extends CanvasLayer:
	var dial: Dial
	var sheet: Sheet
	func _init() -> void:
		dial = Dial.new()
		dial.name = "Compass"
		dial.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dial.anchor_left = 1.0
		dial.anchor_right = 1.0
		dial.offset_left = -108.0
		dial.offset_right = -20.0
		dial.offset_top = 60.0
		dial.offset_bottom = 148.0
		add_child(dial)
		sheet = Sheet.new()
		sheet.name = "MapSheet"
		sheet.visible = false
		sheet.mouse_filter = Control.MOUSE_FILTER_STOP  # 지도 아래 화면 단추가 눌리지 않게
		sheet.set_anchors_preset(Control.PRESET_FULL_RECT)
		add_child(sheet)

class Dial extends Control:
	const NAMES: Array[String] = ["북", "동", "남", "서"]
	var heading: float = INF

	func point(value: float) -> void:
		if heading == INF or absf(angle_difference(heading, value)) > 0.015:
			heading = value
			queue_redraw()

	## 그 방위 글자가 놓이는 자리(가운데에서). 보는 쪽이 위
	func spot(i: int) -> Vector2:
		var a: float = i * PI * 0.5 - (0.0 if heading == INF else heading)
		return Vector2(sin(a), -cos(a)) * 27.0

	func _draw() -> void:
		var mid: Vector2 = size * 0.5
		draw_circle(mid, 42.0, Color(0.08, 0.09, 0.08, 0.62), true, -1.0, true)
		draw_circle(mid, 42.0, Color(0.92, 0.88, 0.74, 0.9), false, 2.0, true)
		draw_colored_polygon(PackedVector2Array([mid + Vector2(-6, -46), mid + Vector2(6, -46), mid + Vector2(0, -34)]), Color(0.95, 0.91, 0.78))
		var font: Font = get_theme_default_font()
		for i: int in 4:
			var at: Vector2 = mid + spot(i)
			var color := Color(0.96, 0.42, 0.32) if i == 0 else Color(0.95, 0.93, 0.85)
			draw_string(font, at + Vector2(-12, 7), NAMES[i], HORIZONTAL_ALIGNMENT_CENTER, 24.0, 19, color)
			var tick: Vector2 = spot(i).rotated(PI * 0.25)
			draw_line(mid + tick * 1.15, mid + tick * 1.4, Color(0.92, 0.88, 0.74, 0.7), 2.0, true)

class Sheet extends Control:
	var art: Texture2D
	var fog: ImageTexture
	var area := Rect2(-1024, -1024, 2048, 2048)  # 그림이 덮는 섬의 네모(m)
	var me := Vector2.ZERO
	var heading: float = 0.0
	var cabin := Vector2.INF
	var close_key := "Tab"
	var blank: Texture2D
	var veil: Control
	var marks: Control

	func show_map(host: Node) -> void:
		close_key = preload("res://scenes/main_keys.gd").label(host, "map")
		if art == null:
			art = preload("res://scenes/main_map.gd").art_of(host)
			area = art.get_meta("rect", area)
			_make_layers()
		if fog == null or bool(host.get_meta("map_dirty", false)):
			var bytes: PackedByteArray = host.get_meta("map_seen", PackedByteArray())
			var rgba := PackedByteArray()
			rgba.resize(CELLS * CELLS * 4)
			for i: int in CELLS * CELLS:
				rgba[i * 4] = FOG.r8
				rgba[i * 4 + 1] = FOG.g8
				rgba[i * 4 + 2] = FOG.b8
				rgba[i * 4 + 3] = 0 if i < bytes.size() and bytes[i] != 0 else FOG.a8
			var img := Image.create_from_data(CELLS, CELLS, false, Image.FORMAT_RGBA8, rgba)
			if fog == null:
				fog = ImageTexture.create_from_image(img)
			else:
				fog.update(img)
			host.set_meta("map_dirty", false)
		var player: Variant = host.get("_player")
		if player is Node3D:
			me = Vector2((player as Node3D).position.x, (player as Node3D).position.z)
		var camera: Camera3D = host.get_viewport().get_camera_3d() if host.is_inside_tree() else null
		if camera != null:
			heading = preload("res://scenes/main_map.gd").heading_of(-camera.global_basis.z)
		var home: Node = host.get_node_or_null("SettlementRoot/LM_settlement")
		cabin = Vector2((home as Node3D).position.x, (home as Node3D).position.z) if home is Node3D else Vector2.INF
		if home is Node3D and (home as Node3D).is_inside_tree():
			cabin = Vector2((home as Node3D).global_position.x, (home as Node3D).global_position.z)
		visible = true
		queue_redraw()
		if veil != null:
			veil.queue_redraw()
			marks.queue_redraw()

	## 지도 위에 안 가 본 곳 종이, 그 위에 표시. 빈 종이 그림이 없는 섬(모양 1)은 칸 안개 그대로
	func _make_layers() -> void:
		marks = Control.new()
		marks.name = "Marks"
		veil = Control.new()
		veil.name = "Veil"
		var data: Object = preload("res://core/game_data.gd")
		var script: Script = preload("res://scenes/main_map.gd")
		var made: Variant = data.call("_asset", script.BLANK2 % int(art.get_meta("shape", 2))) if art.get_width() >= 1536 and data.has_method("_asset") else null
		blank = made as Texture2D
		if blank != null:
			var shader := Shader.new()
			shader.code = script.VEIL
			var mat := ShaderMaterial.new()
			mat.shader = shader
			veil.material = mat
		for layer: Control in [veil, marks]:
			layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
			layer.set_anchors_preset(Control.PRESET_FULL_RECT)
			add_child(layer)
		veil.draw.connect(func() -> void:
			if blank != null and fog != null:
				var cells := Rect2((area.position + Vector2(1024, 1024)) / CELL_M, area.size / CELL_M)
				(veil.material as ShaderMaterial).set_shader_parameter("seen", fog)
				(veil.material as ShaderMaterial).set_shader_parameter("region", Vector4(cells.position.x, cells.position.y, cells.size.x, cells.size.y) / float(CELLS))
				veil.draw_texture_rect(blank, frame(), false))
		marks.draw.connect(_draw_marks)

	func frame() -> Rect2:
		var side: float = minf(size.x, size.y) * 0.86
		return Rect2((size - Vector2(side, side)) * 0.5, Vector2(side, side))

	## 섬의 자리(m)가 화면에서 놓이는 곳
	func at(world: Vector2) -> Vector2:
		var box: Rect2 = frame()
		return box.position + (world - area.position) / area.size * box.size

	func _draw() -> void:
		var box: Rect2 = frame()
		var ink := Color(0.24, 0.2, 0.15)
		var font: Font = get_theme_default_font()
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.03, 0.04, 0.04, 0.62))
		draw_rect(box.grow(18.0), Color(0.91, 0.86, 0.73))
		draw_rect(box.grow(18.0), ink, false, 2.0)
		if art != null:
			draw_texture_rect(art, box, false)
		if fog != null and blank == null:
			var cells := Rect2((area.position + Vector2(1024, 1024)) / CELL_M, area.size / CELL_M)
			draw_texture_rect_region(fog, box, cells)
		draw_rect(box, ink, false, 1.5)
		draw_string(font, Vector2(box.position.x, box.end.y + 15.0), "%s / Esc 닫기" % close_key, HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 14, ink)

	func _draw_marks() -> void:
		var box: Rect2 = frame()
		var ink := Color(0.24, 0.2, 0.15)
		var paper := Color(0.94, 0.91, 0.82, 0.92)
		var font: Font = get_theme_default_font()
		if cabin != Vector2.INF:
			var c: Vector2 = at(cabin)
			marks.draw_colored_polygon(PackedVector2Array([c + Vector2(-9, -2), c + Vector2(0, -11), c + Vector2(9, -2)]), Color(0.55, 0.22, 0.14))
			marks.draw_rect(Rect2(c + Vector2(-6, -2), Vector2(12, 9)), Color(0.36, 0.24, 0.14))
			marks.draw_string_outline(font, c + Vector2(-94, 2), "오두막", HORIZONTAL_ALIGNMENT_CENTER, 80.0, 15, 5, paper)
			marks.draw_string(font, c + Vector2(-94, 2), "오두막", HORIZONTAL_ALIGNMENT_CENTER, 80.0, 15, ink)
		var p: Vector2 = at(me)
		var nose := Vector2(sin(heading), -cos(heading))
		var side: Vector2 = nose.orthogonal()
		var arrow := PackedVector2Array([p + nose * 14.0, p - nose * 8.0 + side * 8.0, p - nose * 3.0, p - nose * 8.0 - side * 8.0])
		marks.draw_colored_polygon(arrow, Color(0.85, 0.2, 0.12))
		marks.draw_polyline(arrow + PackedVector2Array([arrow[0]]), Color(1, 0.97, 0.9), 1.5, true)
		var corner: Vector2 = box.position + Vector2(box.size.x - 34.0, 54.0)
		marks.draw_circle(corner + Vector2(0, -12), 33.0, paper, true, -1.0, true)
		marks.draw_line(corner + Vector2(0, 18), corner + Vector2(0, -18), ink, 2.0, true)
		marks.draw_colored_polygon(PackedVector2Array([corner + Vector2(-6, -10), corner + Vector2(0, -24), corner + Vector2(6, -10)]), ink)
		marks.draw_string(font, corner + Vector2(-12, -28), "북", HORIZONTAL_ALIGNMENT_CENTER, 24.0, 17, ink)
		marks.draw_string_outline(font, box.position + Vector2(16, 30), "비온섬", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 24, 6, paper)
		marks.draw_string(font, box.position + Vector2(16, 30), "비온섬", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 24, ink)
