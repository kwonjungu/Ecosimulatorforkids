# file: scenes/main_water_edge.gd
# 깊은 물 앞에서 벽에 막힌 듯 서지 않게: 얕은 쪽으로 비껴 걷고, 갈 곳이 없으면 짧게 알린다
extends RefCounted

const LOOK_M := 1.2
const TURNS: Array[float] = [0.45, 0.9, 1.35]  # 비껴 볼 각(라디안)
const STUCK_SEC := 0.45
const QUIET_SEC := 20.0


## 앞 깊이가 depth일 때 남는 빠르기(controller의 물가 감속과 같은 식)
static func room(depth: float, here: float, limit: float) -> float:
	if here > limit:  # 이미 깊으면 더 깊은 쪽만 막는다
		return 1.0 if depth <= here + 0.05 else 0.0
	if depth <= here and depth <= limit:
		return 1.0
	return clampf((limit - depth) / 0.3, 0.0, 1.0)


## {"turn": 비낄 각, "pace": 빠르기 배율, "depth": 그쪽 깊이}
static func steer(host: Object, push: Vector2, yaw: float, here: float, ahead: float, minute: int, weather: Dictionary, delta: float) -> Dictionary:
	var out := {"turn": 0.0, "pace": 1.0, "depth": ahead}
	var player: Object = host.get("_player")
	var known: Variant = player.get("max_water_depth")
	var limit: float = known if known is float else 1.2
	if player.get("swimming") == true:  # 헤엄칠 때는 비키지 않는다. 되미는 거리는 drift 가 맡는다
		return out
	if player.has_method("start_swim") and ahead > limit - 0.2:  # 깊은 쪽으로 곧장 미는 중. 비키지 않고 controller 가 헤엄으로 바꾼다
		if here >= 0.6:
			return out
		var from: Vector3 = player.get("position")  # 마른 둔덕이 물낯에서 0.8m 안이면 거기서도 들어간다
		var front: Vector3 = from + (player.call("compute_move_direction", push, yaw) as Vector3) * LOOK_M  # main.gd 처럼: 스틱을 덜 밀면 덜 멀리 본다
		var there: Dictionary = host.call("_wade", Vector2(front.x, front.z), minute, weather)
		if there.get("surface_y") is float and from.y - float(there["surface_y"]) < 0.8:
			player.set("water_top", float(there["surface_y"]))
			return out
	var straight: float = room(ahead, here, limit)
	if straight > 0.7:
		host.set_meta("water_stuck", 0.0)
		return out
	var best: float = straight
	for turn: float in TURNS:
		for side: float in [turn, -turn]:
			var move: Vector3 = player.call("compute_move_direction", push.rotated(side), yaw)
			var at: Vector3 = player.get("position") + move * LOOK_M
			var depth: float = float((host.call("_wade", Vector2(at.x, at.z), minute, weather) as Dictionary).get("depth", 0.0))
			var gain: float = room(depth, here, limit) * maxf(0.35, cos(turn))
			if gain > best + 0.05:
				best = gain
				out = {"turn": side, "pace": maxf(0.35, cos(turn)), "depth": depth}
	# 비껴 걸을 길이 있으면 막힌 것이 아니다. 키를 놓았다 다시 누르면(한 프레임이라도 거르면) 처음부터 센다
	var frame: int = Engine.get_physics_frames() if Engine.is_in_physics_frame() else Engine.get_process_frames()
	var kept: bool = frame - int(host.get_meta("water_stuck_frame", -10)) <= 1
	host.set_meta("water_stuck_frame", frame)
	var stuck: float = (float(host.get_meta("water_stuck", 0.0)) if kept else 0.0) + delta if best < 0.15 else 0.0
	host.set_meta("water_stuck", stuck)
	if stuck >= STUCK_SEC:
		_tell(host)
	return out


## 헤엄치는 동안 0.5초마다(motion_wade): 밤과 비바람에는 더 가까이서 되민다. 안내는 물살과 같은 수평 거리로 잰다
static func drift(host: Object, player: Object, minute: int, weather: Dictionary) -> void:
	var hour: int = posmod(minute, 1440)
	var dark: bool = hour < 360 or hour >= 1200 or float(weather.get("rain_mm_h", 0.0)) > 0.5 or float(weather.get("wind_mps", 0.0)) > 9.0
	player.set("swim_leash", 30.0 if dark else 60.0)
	var from: Variant = player.get("swim_from")
	if from is Vector3:
		var off: Vector3 = (player.get("position") as Vector3) - (from as Vector3)
		if Vector2(off.x, off.z).length() > float(player.get("swim_leash")):
			_say(host, "물살이 뭍 쪽으로 민다")


## 헤엄 정보가 없는 옛 저장을 깊은 물에서 불러올 때: 가장 가까운 뭍을 들어간 자리로, 그 자리의 수면으로 헤엄을 시작한다
static func resume(host: Object, minute: int, weather: Dictionary) -> void:
	var player: Object = host.get("_player")
	if not player.has_method("start_swim"):
		return
	var at: Vector3 = player.get("position")
	var here: Dictionary = host.call("_wade", Vector2(at.x, at.z), minute, weather)
	if host is Node and preload("res://scenes/main_deck.gd").surface(host as Node, at, here) != "":
		return
	if float(here.get("depth", 0.0)) <= float(player.get("max_water_depth")) + 0.25:
		return
	for ring: int in range(1, 101):
		var r: float = ring * 3.0
		for k: int in 24:
			var q: Vector2 = Vector2(at.x, at.z) + Vector2.from_angle(TAU * k / 24.0) * r
			if float((host.call("_wade", q, minute, weather) as Dictionary).get("depth", 0.0)) <= 0.0:
				player.call("start_swim", float(here.get("surface_y", at.y + float(here.get("depth", 0.0)))))
				player.set("swim_from", Vector3(q.x, at.y, q.y))
				return


static func _tell(host: Object) -> void:
	_say(host, "물이 깊어 더는 걸어갈 수 없다")

static func _say(host: Object, text: String) -> void:
	var now: float = Time.get_ticks_msec() * 0.001
	if now < float(host.get_meta("water_told", -INF)) + QUIET_SEC:
		return
	var hud: Variant = host.get("_hud")
	if not (hud is Node) or not is_instance_valid(hud):
		return
	host.set_meta("water_told", now)
	var label: Label = (hud as Node).get_node_or_null("WaterNote") as Label
	if label == null:
		label = Label.new()
		label.name = "WaterNote"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		label.offset_left = -240.0
		label.offset_right = 240.0
		label.offset_top = -196.0
		label.offset_bottom = -166.0
		label.add_theme_font_size_override("font_size", 18)
		label.add_theme_color_override("font_outline_color", Color(0.05, 0.06, 0.05, 0.75))
		label.add_theme_constant_override("outline_size", 5)
		(hud as Node).add_child(label)
	label.text = text
	label.visible = true
	label.modulate.a = 0.0
	if label.is_inside_tree():
		var tween: Tween = label.create_tween()
		tween.tween_property(label, "modulate:a", 1.0, 0.3)
		tween.tween_interval(2.5)
		tween.tween_property(label, "modulate:a", 0.0, 0.6)
		tween.tween_callback(label.hide)
