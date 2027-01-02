# file: scenes/main_title.gd
# 시작 화면의 살아 있는 배경. ui/title.gd 가 붙인다. 놀이 계산은 멈춘 채로 화면만 움직이고,
# 주인공 자리와 하늘은 누르는 순간 되돌린다(저장과 놀이의 시각, 날씨는 바뀌지 않는다).
extends Node

const MINUTE := 385            # 맑은 해 뜰 녘
const SUN_RIGHT_DEG := 12.0    # 해가 화면 가운데에서 오른쪽으로
const REACH := 200.0           # 이보다 멀리 옮기면 숲을 다시 지어야 해서 시작 자리 둘레에서만 고른다
const READY_FRAMES := 40
const READY_LIMIT := 25.0


## 시각과 날씨만 바꿔 하늘을 맞출 때 host._sim 자리에 잠깐 끼운다
class DawnSim extends RefCounted:
	var total := 0

	func get_total_minutes() -> int:
		return total

	func get_weather() -> Dictionary:
		return {"kind": "CLEAR", "rain_mm_h": 0.0, "wind_mps": 3.0, "visibility_m": 25000.0, "minute": total, "minutes_since_rain": -1}

	func get_state_view() -> Dictionary:
		return {"minute_of_day": total % 1440}


var host: Node
var screen: Control
var camera: Camera3D
var ready_to_show := false
var released := true

var _spot := Vector2.ZERO
var _forward := Vector2(1.0, 0.0)
var _cover: ColorRect
var _fader: CanvasLayer
var _pine: MeshInstance3D
var _old_camera: Camera3D
var _old_position := Vector3.ZERO
var _old_turn := 0.0
var _old_physics := true
var _t := 0.0
var _sky_wait := 0.0
var _frames := 0


func begin(main: Node, title_screen: Control) -> void:
	host = main
	screen = title_screen
	process_mode = Node.PROCESS_MODE_ALWAYS  # 설정 창 뒤에서도 살아 있게
	var sun: Vector3 = preload("res://render/sky.gd").compute_sun_direction(float(MINUTE))
	_forward = Vector2(sun.x, sun.z).normalized().rotated(deg_to_rad(-SUN_RIGHT_DEG))
	var player: Node3D = host.get("_player")
	_spot = find_spot(host.get("_world"), Vector2(player.position.x, player.position.z), _forward)
	camera = Camera3D.new()
	camera.name = "TitleCamera"
	camera.fov = 50.0
	host.add_child(camera)
	_cover = ColorRect.new()
	_cover.name = "Loading"
	_cover.color = Color(0.03, 0.04, 0.05)
	_cover.set_anchors_preset(Control.PRESET_FULL_RECT)
	var note := Label.new()
	note.text = "불러오는 중"
	note.add_theme_color_override("font_color", Color(0.75, 0.77, 0.8))
	note.set_anchors_preset(Control.PRESET_CENTER)
	note.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_cover.add_child(note)
	screen.get_parent().add_child(_cover)
	screen.visible = false
	resume()


## 걸을 만하고, 해 뜨는 쪽이 낮게 트여 바다가 보이는 높은 자리. 없으면 시작 자리
static func find_spot(world: RefCounted, start: Vector2, forward: Vector2) -> Vector2:
	var best := start
	var best_score := -INF
	for ix: int in range(-20, 21):
		for iz: int in range(-20, 21):
			var p := start + Vector2(ix, iz) * (REACH / 20.0)
			var away := p.distance_to(start)
			if away > REACH:
				continue
			var h: float = world.height_at(p)
			if h < 3.0:
				continue
			var rough := 0.0
			for step: Vector2 in [Vector2(3, 0), Vector2(-3, 0), Vector2(0, 3), Vector2(0, -3)]:
				rough = maxf(rough, absf(float(world.height_at(p + step)) - h))
			if rough > 1.8:
				continue
			var blocked := 0.0  # 눈앞 땅이 시선 위로 솟은 만큼
			var low := 0.0
			for d: float in [10.0, 20.0, 40.0, 80.0, 160.0]:
				var there: float = world.height_at(p + forward * d)
				blocked = maxf(blocked, there - (h + 2.2 - d * 0.04))
				low += there / 5.0
			var sea := 0
			for d: float in [250.0, 350.0, 450.0, 600.0]:
				if float(world.height_at(p + forward * d)) < 0.5:
					sea += 1
			var biome: String = world.biome_at(p)
			var score := (h - low) + h * 0.25 + float(sea) * 4.0 - blocked * 4.0 - away * 0.02
			if biome == "RIDGE":
				score += 6.0
			elif biome == "LOWLAND_FOREST":
				score -= 5.0
			if score > best_score:
				best_score = score
				best = p
	return best


func resume() -> void:
	if not released:
		return
	released = false
	var player: Node3D = host.get("_player")
	_old_position = player.position
	_old_physics = player.is_physics_processing()
	player.set_physics_process(false)
	var ground: float = host.get("_world").height_at(_spot)
	player.position = Vector3(_spot.x, ground + 0.02, _spot.y)
	var visual: Node3D = player.get_node_or_null("PlayerVisual")
	if visual != null:
		_old_turn = visual.rotation.y
		visual.rotation.y = atan2(-_forward.x, -_forward.y)  # 등을 보인다
	_old_camera = host.get_viewport().get_camera_3d()
	if _old_camera != null and _old_camera != camera:
		camera.far = _old_camera.far
		camera.attributes = _old_camera.attributes
	_place_camera()
	camera.make_current()
	_place_pine()
	_sky_wait = 0.0
	set_process(true)


## 놀이로 넘어가기 전에 빌린 것을 모두 돌려준다
func release() -> void:
	if released:
		return
	released = true
	set_process(false)
	if not is_instance_valid(host):
		return
	var player: Node3D = host.get("_player")
	if player != null:
		player.position = _old_position
		player.set_physics_process(_old_physics)
		var visual: Node3D = player.get_node_or_null("PlayerVisual")
		if visual != null:
			visual.rotation.y = _old_turn
	if is_instance_valid(_old_camera) and _old_camera.is_inside_tree():
		_old_camera.make_current()
	if is_instance_valid(_pine):
		_pine.visible = false
	_forget_sky()
	if host.is_inside_tree():
		host.call("_update_sky")  # 진짜 시각과 날씨로


## 화면이 어두워진다. 끝나면 돌아온다
func darken(seconds: float = 0.3) -> void:
	if not is_instance_valid(_fader):
		_fader = CanvasLayer.new()
		_fader.name = "TitleFade"
		_fader.layer = 25
		_fader.process_mode = Node.PROCESS_MODE_ALWAYS
		var black := ColorRect.new()
		black.color = Color(0.0, 0.0, 0.0, 0.0)
		black.set_anchors_preset(Control.PRESET_FULL_RECT)
		_fader.add_child(black)
		host.add_child(_fader)
	var tween := _fader.create_tween()
	tween.tween_property(_fader.get_child(0), "color:a", 1.0, seconds)
	await tween.finished


## 다시 밝아진다. 이 마디가 먼저 지워져도 끝까지 간다
func lighten(seconds: float = 0.8) -> void:
	if not is_instance_valid(_fader):
		return
	var tween := _fader.create_tween()
	tween.tween_interval(0.15)  # 옮겨 간 자리가 첫 프레임을 그릴 틈
	tween.tween_property(_fader.get_child(0), "color:a", 0.0, seconds)
	tween.tween_callback(_fader.queue_free)
	_fader = null


func _process(delta: float) -> void:
	if released or not is_instance_valid(host) or host.get("_player") == null:
		return
	_t += delta
	host.set("_time_sec", float(host.get("_time_sec")) + delta)
	var time_sec: float = host.get("_time_sec")
	var sky: ShaderMaterial = host.get("_sky_mat")
	if sky != null:
		sky.set_shader_parameter("time_sec", time_sec)
	var player: Node3D = host.get("_player")
	var world: RefCounted = host.get("_world")
	var xz := Vector2(player.position.x, player.position.z)
	var dawn := _dawn()
	world.update_stream(xz, MINUTE, dawn.get_weather(), 1)
	world.update_water_params(MINUTE, dawn.get_weather(), Vector2(1.0, 0.3), null, 0.0, time_sec)
	host.call("_update_view", delta)
	_breathe(player, delta)
	_place_camera()
	_sky_wait -= delta
	if _sky_wait <= 0.0:
		_sky_wait = 0.5
		_sky(dawn)
	preload("res://scenes/main_sky.gd").face(host)
	if not ready_to_show:
		_frames += 1
		var view: Variant = host.get_meta("scatter_view") if host.has_meta("scatter_view") else null
		var waiting: Variant = view.get("_pending") if view is Object else null
		var laid: bool = not (waiting is Array) or (waiting as Array).is_empty()
		if (_frames >= READY_FRAMES and laid) or _t >= READY_LIMIT:
			_show()


func _show() -> void:
	ready_to_show = true
	if is_instance_valid(_cover):
		var tween := _cover.create_tween()
		tween.tween_property(_cover, "modulate:a", 0.0, 0.6)
		tween.tween_callback(_cover.queue_free)
	if is_instance_valid(screen):
		screen.visible = true


func _dawn() -> DawnSim:
	var dawn := DawnSim.new()
	var now: int = host.get("_sim").get_total_minutes()
	dawn.total = now - now % 1440 + MINUTE
	return dawn


func _sky(dawn: DawnSim) -> void:
	var real: RefCounted = host.get("_sim")
	_forget_sky()
	host.set("_sim", dawn)
	host.call("_update_sky")
	host.set("_sim", real)
	preload("res://world/water.gd").day_start = real.get_total_minutes() - real.get_total_minutes() % 1440


func _forget_sky() -> void:
	for key: String in ["sky_overcast", "sky_overcast_total", "sky_overcast_time", "sky_overcast_goal", "sky_weather", "fog_shift", "grade_shift"]:
		if host.has_meta(key):
			host.remove_meta(key)


func _breathe(player: Node3D, delta: float) -> void:
	var visual: Node3D = player.get_node_or_null("PlayerVisual")
	var rig: Node = visual.get_node_or_null("PlayerRig") if visual != null else null
	var far: float = camera.global_position.distance_to(player.global_position)
	var view: Variant = host.get("_player_view")
	if rig != null and rig.has_method("tick"):
		rig.tick(0.0, delta, Vector3.UP, far, false)
	elif view != null and view.has_method("set_model"):
		view.update_animation(0.0, delta, -1.0, Vector3.UP, far, false)
	elif view != null:
		view.update_animation(0.0, delta)


## 뒤 왼쪽에서 본다(주인공은 오른쪽 1/3). 옆으로 20초에 1.5m 쯤 아주 천천히 오간다
func _place_camera() -> void:
	var world: RefCounted = host.get("_world")
	var f := Vector3(_forward.x, 0.0, _forward.y)
	var right := Vector3(-_forward.y, 0.0, _forward.x)
	var player: Node3D = host.get("_player")
	var at: Vector3 = player.position - f * 5.5 - right * (2.3 + 0.8 * sin(_t * 0.094))
	at.y = maxf(player.position.y + 2.2, float(world.height_at(Vector2(at.x, at.z))) + 1.2)
	camera.position = at
	camera.basis = Basis.looking_at((f + Vector3(0.0, -0.07, 0.0)).normalized(), Vector3.UP)


## 주인공 곁의 굽은 소나무. 에셋이 없으면 세우지 않는다
func _place_pine() -> void:
	if is_instance_valid(_pine):
		_pine.visible = true
		return
	var assets: Variant = host.get_meta("view_assets") if host.has_meta("view_assets") else null
	var scenery: Variant = (assets as Dictionary).get("scenery", {}) if assets is Dictionary else {}
	var rows: Array = (scenery as Dictionary).get("wind_pine", []) if scenery is Dictionary else []
	if rows.is_empty():
		return
	var row: Dictionary = rows[0]
	var right := Vector2(-_forward.y, _forward.x)
	var at: Vector2 = _spot + right * 1.4 + _forward * 0.6
	_pine = MeshInstance3D.new()
	_pine.name = "TitlePine"
	_pine.mesh = row["lods"][0]
	var size: float = 4.5 / maxf(float(row.get("height", 4.5)), 0.5)
	_pine.basis = Basis(Vector3(right.x, 0.0, right.y), deg_to_rad(-10.0)) * Basis.from_scale(Vector3.ONE * size)
	_pine.position = Vector3(at.x, float(host.get("_world").height_at(at)) - 0.1, at.y)
	host.add_child(_pine)


func _exit_tree() -> void:
	release()
	if is_instance_valid(_pine):
		_pine.queue_free()
	if is_instance_valid(camera):
		camera.queue_free()
