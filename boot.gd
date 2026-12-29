extends Control
## 켤 때 처음 뜨는 불러오는 화면. 실행판의 boot.gd 로 복사되고 boot.tscn 이 첫 장면이다(show/boot_bake.py).
## 읽기와 만들기는 뒤 스레드에서 하고 이 화면은 계속 움직인다. 다 되면 놀이 장면을 붙이고, 그림이 안정되면 사라진다.

const MAIN := "res://scenes/main.tscn"
const AT_ONCE := 3
const BATCH_US := 5000  # 한 프레임에 붙이기에 쓰는 시간
const SETTLE_MS := 40.0  # 이보다 짧은 프레임이 이어지면 다 그려진 것으로 본다
const MODELS := ["res://assets/models/", "res://assets/ui/", "res://assets/textures/"]
const TEXT := {"read": "섬의 모습을 읽는 중", "world": "땅과 물길을 만드는 중", "plants": "풀과 나무를 심는 중", "show": "섬을 펼치는 중"}

signal opened(main: Node)
var main: Node = null
var _thread: Thread = null
var _reader: Thread = null
var _hold: Array = []
var _goal: float = 0.02
var _shown: float = 0.0
var _word: String = "read"
var _vsync: int = 0
var _max_fps: int = Engine.max_fps
var _built: bool = false
var _frame: int = 0
var _leaving: bool = false
var _opening: bool = false
var _auto_quit: bool = true
var _warmed: bool = DisplayServer.get_name() == "headless"
var _stage: Node3D = null
var _fill: ColorRect
var _rail: ColorRect
var _title: Label
var _label: Label
var _guard: Mutex = Mutex.new()

func _ready() -> void:
	var back: ColorRect = ColorRect.new()
	back.color = Color(0.055, 0.105, 0.125)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_title = Label.new()
	_title.text = "비온섬"
	add_child(_title)
	_label = Label.new()
	_label.modulate = Color(0.75, 0.83, 0.82)
	add_child(_label)
	_rail = ColorRect.new()
	_rail.color = Color(0.16, 0.24, 0.26)
	add_child(_rail)
	_fill = ColorRect.new()
	_fill.color = Color(0.72, 0.86, 0.62)
	add_child(_fill)
	_draw_state()
	_vsync = DisplayServer.window_get_vsync_mode()
	_auto_quit = get_tree().auto_accept_quit
	_start.call_deferred()

## 뒤 스레드가 도는 중에 끝내면 비정상 종료한다. 창을 닫으면 바로 내려 두고, 스레드가 끝나는 대로 끝낸다
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and not _opening and _thread != null:
		_leaving = true
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MINIMIZED)

func _start() -> void:
	get_tree().auto_accept_quit = false
	if DisplayServer.get_name() == "headless": await Engine.get_main_loop().process_frame
	else: await RenderingServer.frame_post_draw  # 첫 화면이 나온 뒤에 일을 시작한다
	# 뒤 스레드가 그래픽 서버의 답을 기다리는 일이 많아, 불러오는 동안만 화면 맞춤을 끄고 빨리 돈다
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 240
	_reader = Thread.new()
	_reader.start(_read)
	_thread = Thread.new()
	_thread.start(_build)
	_warm()

func _process(delta: float) -> void:
	_frame += 1
	if _leaving:
		if _built and not _reader.is_alive():
			_thread.wait_to_finish()
			_reader.wait_to_finish()
			main.free()
			get_tree().quit()
			_leaving = false
			set_process(false)
		return
	_guard.lock()
	var goal: float = _goal
	_guard.unlock()
	_shown = maxf(_shown, lerpf(_shown, goal, 1.0 - exp(-4.0 * delta)))
	_shown = minf(_shown + 0.004 * delta, 1.0)  # 긴 단계에서도 막대가 멈춰 보이지 않게 아주 조금씩 간다
	_draw_state()
	if _built and _warmed:
		_built = false
		_open()

func _draw_state() -> void:
	var s: Vector2 = get_viewport().get_visible_rect().size
	_title.add_theme_font_size_override("font_size", int(s.y * 0.11))
	_title.position = Vector2(s.x * 0.08, s.y * 0.14)
	_label.add_theme_font_size_override("font_size", int(s.y * 0.026))
	_label.position = Vector2(s.x * 0.08, s.y * 0.8)
	_guard.lock()
	_label.text = "%s  %d%%" % [str(TEXT[_word]), int(_shown * 100.0)]
	_guard.unlock()
	_rail.position = Vector2(s.x * 0.08, s.y * 0.86)
	_rail.size = Vector2(s.x * 0.84, maxf(3.0, s.y * 0.006))
	_fill.position = _rail.position
	_fill.size = Vector2(_rail.size.x * _shown, _rail.size.y)

## 놀이 장면이 뒤 스레드에서 부른다. part 는 그 단계에서 끝난 몫(0~1). "rest" 는 이 화면이 한 번 그려질 때까지 쉰다
func step(word: String, part: float) -> void:
	if word == "rest":
		var seen: int = _frame
		for n: int in 60:
			if _frame != seen or _leaving:
				break
			OS.delay_usec(500)
		return
	var from: Dictionary = {"read": [0.02, 0.2], "world": [0.2, 0.45], "plants": [0.45, 0.92], "show": [0.92, 1.0]}
	_guard.lock()
	_word = word
	_goal = lerpf(from[word][0], from[word][1], clampf(part, 0.0, 1.0))
	_guard.unlock()

func _read() -> void:
	var paths: Array = []
	var pack: GDScript = load("res://grove/boot_reader.gd")
	for f: Variant in pack.call("files"):
		paths.append(str(pack.DIR) + str(f))
	for dir: String in MODELS:
		for f: String in DirAccess.get_files_at(dir):
			if f.ends_with(".import"):
				paths.append(dir + f.trim_suffix(".import"))
	# 한꺼번에 다 부르면 그림을 올리느라 화면이 끊긴다. AT_ONCE 개씩만 겹친다
	paths = paths.filter(func(p: String) -> bool: return ResourceLoader.exists(p))
	for n: int in range(paths.size() + AT_ONCE):
		if n < paths.size():
			ResourceLoader.load_threaded_request(paths[n])
		if n >= AT_ONCE:
			_hold.append(ResourceLoader.load_threaded_get(paths[n - AT_ONCE]))
		_guard.lock()
		if _word == "read":  # 만드는 스레드가 먼저 다음 단계로 갔으면 건드리지 않는다
			_goal = lerpf(0.02, 0.2, float(n + 1) / float(paths.size() + AT_ONCE))
		_guard.unlock()

func _build() -> void:
	Thread.set_thread_safety_checks_enabled(false)
	var scene: PackedScene = load(MAIN)
	var made: Node = scene.instantiate()
	step("world", 0.0)
	load("res://scenes/main_boot.gd").new().work(made, step)
	main = made
	_built = true

## 하늘, 그림자, 후처리는 처음 그릴 때 한꺼번에 준비되며 몇백 ms 멈춘다. 불러오는 동안 이 화면 뒤에서 작은 상자 하나를 그리며 하나씩 미리 켠다.
## 놀이가 쓸 바로 그 화면(root)에서 하므로 화면 크기만 한 그림판도 미리 마련된다. 떨림막이는 셰이더가 몇 개 없을 때 켜야 짧다
func _warm() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var view: Viewport = get_viewport()
	var taa: bool = view.use_taa
	view.use_taa = false
	_stage = Node3D.new()
	var cam: Camera3D = Camera3D.new()
	var env: Environment = Environment.new()
	cam.position = Vector3(0, 1, 4)
	cam.environment = env
	_stage.add_child(cam)
	var body: MeshInstance3D = MeshInstance3D.new()
	body.mesh = BoxMesh.new()
	body.material_override = StandardMaterial3D.new()
	_stage.add_child(body)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation = Vector3(-0.8, 0.4, 0)
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_stage.add_child(sun)
	add_child(_stage)
	var box: Dictionary = {}
	var task: int = WorkerThreadPool.add_task(func() -> void: box["mat"] = load("res://render/sky.gd").make_material())
	var acts: Array = [func() -> void: pass,
		func() -> void: view.use_taa = taa,
		func() -> void: sun.shadow_enabled = true,
		func() -> void: env.tonemap_mode = Environment.TONE_MAPPER_AGX; env.adjustment_enabled = true,
		func() -> void: env.fog_enabled = true; env.fog_mode = Environment.FOG_MODE_DEPTH,
		func() -> void: env.glow_enabled = true; env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT,
		func() -> void: env.ssao_enabled = true,
		func() -> void:
			var sky: Sky = Sky.new()
			sky.sky_material = box.get("mat")
			env.sky = sky
			env.background_mode = Environment.BG_SKY]
	for n: int in range(acts.size()):
		if n == acts.size() - 1:
			while not WorkerThreadPool.is_task_completed(task):
				await get_tree().process_frame
			WorkerThreadPool.wait_for_task_completion(task)
		(acts[n] as Callable).call()
		for i: int in 3:
			await RenderingServer.frame_post_draw
	_warmed = true

func _open() -> void:
	_opening = true
	get_tree().auto_accept_quit = _auto_quit
	_thread.wait_to_finish()
	if _stage != null:
		_stage.queue_free()
	step("show", 0.0)
	var layer: CanvasLayer = CanvasLayer.new()
	layer.layer = 120
	var tree: SceneTree = get_tree()
	tree.root.add_child(layer)
	reparent(layer)
	# 한꺼번에 붙이면 몇백 ms 멈춘다. 큰 가지의 자식들을 잠시 떼어 두었다가 프레임마다 조금씩 붙인다
	var later: Array = _take_apart(main)
	main.process_mode = Node.PROCESS_MODE_DISABLED
	tree.root.add_child(main)
	tree.current_scene = main
	await tree.process_frame
	var all: int = later.size()
	while not later.is_empty():
		var a: int = Time.get_ticks_usec()
		while not later.is_empty() and Time.get_ticks_usec() - a < BATCH_US:
			var row: Array = later.pop_back()
			(row[0] as Node).add_child(row[1])
		step("show", 0.7 * (1.0 - float(later.size()) / float(all)))
		await tree.process_frame
	main.process_mode = Node.PROCESS_MODE_INHERIT
	var calm: int = 0
	var began: int = Time.get_ticks_msec()
	while calm < 6 and Time.get_ticks_msec() - began < 6000:
		var a: int = Time.get_ticks_usec()
		await tree.process_frame
		calm = calm + 1 if (Time.get_ticks_usec() - a) / 1000.0 < SETTLE_MS else 0
		step("show", 0.7 + 0.3 * calm / 6.0)
	if _reader != null:
		_reader.wait_to_finish()
	Engine.max_fps = _max_fps
	DisplayServer.window_set_vsync_mode(_vsync)
	opened.emit(main)
	layer.queue_free()

## 놀이 장면의 자식 가운데 손주가 많은 것의 손주를 떼어 [부모, 자식] 목록으로 돌려준다(뒤에서부터 꺼내면 원래 차례)
func _take_apart(from: Node) -> Array:
	var out: Array = []
	for branch: Node in from.get_children():
		for limb: Node in [branch] + branch.get_children():
			if limb is Node3D and not (limb is CharacterBody3D) and limb.get_child_count() >= 8:
				for leaf: Node in limb.get_children():
					limb.remove_child(leaf)
					out.append([limb, leaf])
	out.reverse()
	return out
