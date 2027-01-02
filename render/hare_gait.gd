# t95: 멧토끼의 느린 뜀(walk)·깡충(hop)·달리기(run)·먹기(eat)를 새 동작(forge/rig/hare_clip.py)으로 바꿔 끼우고,
# 돌 때는 몸을 안쪽으로 기울인다. 동작의 땅 빠르기(0.45 / 1.5 / 3.5 m/s)에서는 딛는 발이 미끄러지지 않는다.
extends RefCounted

const GameData := preload("res://core/game_data.gd")
const PATH := "res://assets/models/A05_gait.glb"
const CLIPS := ["walk", "hop", "run", "eat"]
const LEAN_MAX := 0.35   # 라디안
const LEAN_EASE := 8.0   # 초당

static var _clips := {}
static var _looked := false

static func clips() -> Dictionary:
	if not _looked:
		_looked = true
		var scene: Variant = GameData._asset(PATH)
		if scene is PackedScene:
			var node: Node = (scene as PackedScene).instantiate()
			for found: Node in node.find_children("*", "AnimationPlayer", true, false):
				for clip_name: String in CLIPS:
					if (found as AnimationPlayer).has_animation(clip_name):
						var clip: Animation = (found as AnimationPlayer).get_animation(clip_name).duplicate()
						clip.loop_mode = Animation.LOOP_LINEAR
						_clips[clip_name] = clip
			node.free()
	return _clips

## 한 모습에 한 번만 끼운다. 동작 묶음은 rigged_view 가 모습마다 따로 만든 것이다
static func dress(view: Node) -> void:
	var player: AnimationPlayer = view.get("_player") as AnimationPlayer
	if player == null or player.has_meta("hare_gait") or not player.has_animation_library(""):
		return
	var made := clips()
	if made.is_empty():
		return
	var library: AnimationLibrary = player.get_animation_library("")
	for clip_name: String in made:
		if library.has_animation(clip_name):
			library.remove_animation(clip_name)
		library.add_animation(clip_name, made[clip_name])
	player.set_meta("hare_gait", true)

## 도는 빠르기(라디안/초, + 는 오른쪽)와 땅 빠르기로 기울 각. + 는 오른쪽으로 기운다
static func bank(turn_rate: float, speed: float) -> float:
	return clampf(atan(speed * turn_rate / 9.8), -LEAN_MAX, LEAN_MAX)

## 몸 방향을 정한 뒤에 부른다
static func lean(view: Node3D, heading: float, speed: float, dt: float) -> void:
	var was: Array = view.get_meta("hare_lean", [heading, 0.0])
	var roll: float = was[1]
	if dt > 0.0001:
		var turned := wrapf(heading - float(was[0]), -PI, PI)
		roll = lerpf(roll, bank(turned / dt, speed), minf(1.0, LEAN_EASE * dt))
	view.set_meta("hare_lean", [heading, roll])
	view.basis = view.basis * Basis(Vector3.FORWARD, roll)
