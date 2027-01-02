# file: render/heron_wade.gd
# t95: 땅이나 여울에 내려앉은 왜가리는 오래 서 있다가 몇 걸음 아주 느리게 걷는다.
# 동작(forge/rig/wade_clip.py)의 땅 빠르기와 똑같이 몸을 밀어 딛는 발이 미끄러지지 않는다.
extends RefCounted

const GameData := preload("res://core/game_data.gd")
const PATH := "res://assets/models/A08_wade.glb"
const SPEED := 0.10      # 동작의 땅 빠르기(m/s)
const CYCLE := 2.8       # 두 걸음
const STEP := 1.4        # 한 걸음. 걷기는 늘 걸음 끝에서 멈춘다(두 발이 땅에)
const REACH := 3.0       # 계산 자리에서 이보다 멀어지지 않는다
const DEEP := 0.30       # 이보다 깊은 물에는 들어가지 않는다
const LEAD := 1.2        # t105 첫 걸음(wade_start): 서 있던 발에서 왼발만 내딛어 걷기의 첫 틀로 들어간다
const RAMP := 0.44       # 첫 걸음 끝의 이 동안 몸이 땅 빠르기까지 빨라진다(wade_clip.py 와 같은 값)

static var _clip: Animation = null
static var _start: Animation = null
static var _looked := false

static func _load_clip() -> Animation:
	if not _looked:
		_looked = true
		var scene: Variant = GameData._asset(PATH)
		if scene is PackedScene:
			var node: Node = (scene as PackedScene).instantiate()
			for found: Node in node.find_children("*", "AnimationPlayer", true, false):
				if (found as AnimationPlayer).has_animation("wade"):
					_clip = (found as AnimationPlayer).get_animation("wade")
				if (found as AnimationPlayer).has_animation("wade_start"):
					_start = (found as AnimationPlayer).get_animation("wade_start")
			node.free()
	return _clip

## 서기와 걷기의 차례. s = {"walk": 남은 걷기 초, "wait": 남은 서기 초, "t": 동작 시각, "off": 밀린 자리}
## ahead 는 앞으로 나아갈 수 있는가. 돌려주는 값은 이번 틀에 나아간 거리(m)
static func step(s: Dictionary, ahead: bool, rng: RandomNumberGenerator, dt: float) -> float:
	if float(s["walk"]) > 0.0:
		var used := minf(dt, float(s["walk"]))
		s["walk"] = float(s["walk"]) - used
		var lead := float(s.get("lead", 0.0))
		var first := minf(used, lead)
		if first > 0.0:
			s["lead"] = lead - first
		s["t"] = fposmod(float(s["t"]) + used - first, CYCLE)
		return _lead_gone(LEAD - lead + first) - _lead_gone(LEAD - lead) + SPEED * (used - first)
	s["wait"] = float(s["wait"]) - dt
	if float(s["wait"]) <= 0.0:
		s["wait"] = rng.randf_range(6.0, 22.0)
		if ahead:
			s["walk"] = STEP * float(rng.randi_range(2, 5))
			if not bool(s.get("on", false)):  # 서 있던 자세에서 떼는 첫 걸음
				s["lead"] = LEAD
				s["walk"] = float(s["walk"]) + LEAD
	return 0.0

## 첫 걸음을 sec 초 했을 때 몸이 나아간 거리(m)
static func _lead_gone(sec: float) -> float:
	var over := maxf(0.0, minf(sec, LEAD) - (LEAD - RAMP))
	return SPEED * over * over / (2.0 * RAMP)

static func _depth(world: Object, at: Vector2) -> float:
	var found: Dictionary = world.call("wade_water_at", at, 720) if world.has_method("wade_water_at") else {}
	return float(found.get("depth", 0.0))

static func tick(view: Node3D, world: Object, dt: float) -> void:
	var player: AnimationPlayer = view.get("_player") as AnimationPlayer
	if player == null or _load_clip() == null:
		return
	var s: Dictionary = view.get_meta("wade", {})
	if s.is_empty():
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(view.get_instance_id())
		s = {"walk": 0.0, "wait": rng.randf_range(3.0, 10.0), "t": 0.0, "off": Vector2.ZERO, "rng": rng, "on": false}
		view.set_meta("wade", s)
	var here := Vector2(view.position.x, view.position.z)
	var off: Vector2 = s["off"]
	var spot := here + off
	var ground: float = float(world.call("height_at", spot))
	var depth := _depth(world, spot)
	var standing: bool = view.position.y - (ground + depth) < 0.3
	var want := str((view.get_meta("clip_want", ["idle", 0.0]) as Array)[0])
	if not standing or (bool(s["on"]) and want != "idle" and want != "walk"):
		_release(view, s, player)
		s["off"] = off.move_toward(Vector2.ZERO, 3.0 * dt)  # 날아오르며 계산 자리로 돌아간다
		view.position += Vector3((s["off"] as Vector2).x, 0.0, (s["off"] as Vector2).y)
		return
	var way := Vector2(-view.basis.z.x, -view.basis.z.z).normalized()
	var size: float = view.basis.z.length()
	var far := spot + way * 0.8 * size
	var ahead: bool = (off + way * 0.8).length() < REACH and _depth(world, far) <= DEEP and absf(float(world.call("height_at", far)) - ground) < 0.4
	var eating: bool = not bool(s["on"]) and player.current_animation != "idle" and player.current_animation != ""
	var moved := step(s, ahead and not eating and depth <= DEEP, s["rng"], dt) * size
	off += way * moved
	s["off"] = off
	if float(s["walk"]) > 0.0 or moved > 0.0:
		if not bool(s["on"]):
			var library: AnimationLibrary = player.get_animation_library("")
			if not library.has_animation("wade"):
				library.add_animation("wade", _load_clip())
			if _start != null and not library.has_animation("wade_start"):
				library.add_animation("wade_start", _start)
			s["on"] = true
			view.set_meta("clip_owner", "wade")
	if bool(s["on"]):
		var lead := float(s.get("lead", 0.0))
		var clip := "wade_start" if lead > 0.0 and player.has_animation("wade_start") else "wade"
		if player.assigned_animation != clip:
			player.play(clip)
			player.pause()
		player.seek(LEAD - lead if clip == "wade_start" else float(s["t"]), true)
	view.position.x = here.x + off.x
	view.position.z = here.y + off.y
	if depth <= DEEP:  # 여울에서는 물낯이 아니라 바닥을 딛는다
		view.position.y = float(world.call("height_at", here + off))

static func _release(view: Node3D, s: Dictionary, player: AnimationPlayer) -> void:
	if not bool(s["on"]):
		return
	s["on"] = false
	s["walk"] = 0.0
	s["t"] = 0.0
	s["lead"] = 0.0
	view.remove_meta("clip_owner")
	if player.assigned_animation in ["wade", "wade_start"]:
		player.play("idle")
