# file: play/save_shape.gd
# 섬 모양(shape)이 다른 저장: 땅은 켤 때 한 번 만들므로, 다르면 WorldShape.wanted 를 정하고 장면을 다시 연 뒤 이어 불러온다.
extends RefCounted

const WorldShape := preload("res://world/world_shape.gd")
const SaveFile := preload("res://core/save_file.gd")
const SaveCodec := preload("res://persistence/save_codec.gd")
const MainSlots := preload("res://scenes/main_slots.gd")
const NEWEST := 2  # 새 놀이의 섬 모양
const NEW_GAME := "*new"  # 다시 연 뒤 불러오지 않고 바로 새 놀이

static var pending := ""  # 장면을 다시 연 뒤 이어 할 것: 저장 자리 또는 NEW_GAME

## 사람이 켠 놀이인가. 시험·측정(-s)과 화면 없는 실행은 wanted 를 스스로 정한다
static func _playing(host: Object = null) -> bool:
	if host != null and host.has_meta("shape_force"):
		return true
	return Engine.get_main_loop().get_script() == null and DisplayServer.get_name() != "headless"

## 저장의 섬 모양. 읽지 못하면 0(불러오기가 제 말로 알린다)
static func of_slot(slot: String) -> int:
	var read: Dictionary = SaveFile.read(slot)
	var state: Variant = read.get("state")
	if not (state is Dictionary) or not ((state as Dictionary).get("simulation") is PackedByteArray):
		return 0
	var decoded: Dictionary = SaveCodec.decode((state as Dictionary)["simulation"])
	return WorldShape.of(decoded["state"]) if bool(decoded.get("ok", false)) and decoded.get("state") is Dictionary else 0

static func of_world(host: Object) -> int:
	var world: Variant = host.get("_world")
	var ways: Variant = (world as Object).get("_waterways") if world is Object else null
	return int((ways as Dictionary).get("shape", 1)) if ways is Dictionary else 1

## 켤 때 지을 섬: 가장 새 저장의 모양(이어 하기가 다시 열지 않게). 저장이 없으면 새 섬
static func boot_shape() -> int:
	var best := ""
	var at := -1.0
	for slot: String in ["quick", "auto_a", "auto_b"]:
		var read: Dictionary = SaveFile.read(slot)
		if bool(read.get("ok", false)) and float((read["state"] as Dictionary).get("saved_at", 0.0)) > at:
			at = float((read["state"] as Dictionary).get("saved_at", 0.0))
			best = slot
	var shape: int = of_slot(best) if not best.is_empty() else 0
	return shape if shape > 0 else NEWEST

## main.start_game 이 땅을 만들기 전에 부른다
static func prepare(host: Object) -> void:
	if pending.is_empty() and _playing(host):
		WorldShape.wanted = boot_shape()

## main.load_game. 모양이 다른 저장이면 장면을 다시 연다
static func load_game(host: Node, slot: String) -> Dictionary:
	if host.has_meta("autosave"):
		host.get_meta("autosave").drop()  # 저장을 읽는 사이(수십 ms) 돌던 자동 저장이 불러오기 전 상태를 남기지 않게 먼저 멈춘다
	var shape: int = of_slot(slot)
	if shape == 0 or shape == of_world(host) or not host.is_inside_tree():
		var result: Dictionary = MainSlots.new().load_game(host, slot)
		if bool(result.get("ok", false)):
			_close_menu(host)
		return result
	_reopen(host, shape, slot)
	return {"ok": true, "code": "REOPEN", "slot": slot}

## 멈춤 메뉴에서 불러왔으면 메뉴를 닫는다. 그대로 두면 불러온 놀이가 메뉴 뒤에서 멈춰 있다
static func _close_menu(host: Node) -> void:
	var menu: Variant = host.get_meta("game_pause_menu") if host.has_meta("game_pause_menu") else null
	if menu is Control and is_instance_valid(menu) and bool((menu as Control).call("is_menu_open")):
		(menu as Control).call("close_menu")

## 시작 화면의 새 놀이. 지어져 있는 곳이 고른 곳과 다르면 고른 곳으로 다시 열고 true
static func new_game(host: Node) -> bool:
	var to: int = WorldShape.pick if WorldShape.open.has(WorldShape.pick) else NEWEST
	if of_world(host) == to or not _playing(host) or not host.is_inside_tree():
		return false
	_reopen(host, to, NEW_GAME)
	return true

static func _reopen(host: Node, shape: int, then: String) -> void:
	if not pending.is_empty():
		return
	pending = then
	WorldShape.wanted = shape
	if host.has_meta("autosave"):
		host.get_meta("autosave").drop()  # 돌던 자동 저장이 옛 섬을 남기지 않게
	var tree := Engine.get_main_loop() as SceneTree
	tree.paused = false
	if tree.current_scene != host and host.get_parent() == tree.root:
		tree.current_scene = host
	_swap.call_deferred()

static func _swap() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	# 놀이 판은 불러오는 화면을 거친다(boot.tscn 은 실행판에만 있다)
	var data: Object = preload("res://core/game_data.gd")  # call: 그 함수가 없는 대역(시험) 앞에서도 해석 오류가 안 나게
	var boot: Variant = data.call("_asset", "res://boot.tscn") if data.has_method("_asset") else null
	if boot is PackedScene:
		tree.change_scene_to_packed(boot as PackedScene)
	else:
		tree.change_scene_to_file("res://scenes/main.tscn")

## main._ready. 이어 할 것이 있으면 true(시작 화면을 띄우지 않는다)
static func resume(host: Node) -> bool:
	if pending.is_empty():
		return false
	var then := pending
	pending = ""
	host.set_meta("mouse_want", true)  # 시작 화면을 거치지 않으니 시점용 마우스를 여기서 잡게 한다
	if then != NEW_GAME:
		_finish(host, then)
	return true

## 불러오는 화면은 조각을 나눠 붙이는 동안 놀이를 멈춰 둔다. 다 붙은 뒤에 불러온다
static func _finish(host: Node, slot: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	await tree.process_frame
	while is_instance_valid(host) and (not host.is_inside_tree() or not host.can_process()):
		await tree.process_frame
	if not is_instance_valid(host):
		return
	var result: Dictionary = MainSlots.new().load_game(host, slot)
	if not bool(result.get("ok", false)) and host.has_method("_show_title"):
		host.call("_show_title")
		var layer: Variant = host.get_meta("title_layer") if host.has_meta("title_layer") else null
		if layer is Node and (layer as Node).has_node("TitleScreen"):
			(layer as Node).get_node("TitleScreen").show_error(String(result.get("code", "")))
