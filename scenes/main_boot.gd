extends RefCounted
## 켤 때 숲과 흩뿌림을 여러 스레드에서 한꺼번에 짓는다. 놀이 장면이 아직 장면 나무에 붙기 전, 불러오는 화면의 뒤 스레드에서만 부른다.
## 자리와 모양은 평소에 짓는 것과 같다. 여기서 못 한 것은 첫 프레임의 _update_view가 평소대로 짓는다.

const GameData := preload("res://core/game_data.gd")
const Zone := preload("res://grove/zone.gd")
const ScatterBoot := preload("res://render/scatter_boot.gd")
const SEED: int = 7
const Wander := preload("res://ecology/wander.gd")

signal _go
var _zone_override: RefCounted = null

# 불러오는 화면(실행판의 boot.gd)이 뒤 스레드에서, 놀이 장면을 장면 나무에 붙이기 전에 부른다. 첫 프레임이 할 무거운 일까지 미리 해 둔다
func work(host: Node3D, step: Callable) -> Dictionary:
	Wander.off_main = true
	var made: Dictionary = _work(host, step)
	Wander.off_main = false
	return made

func _work(host: Node3D, step: Callable) -> Dictionary:
	host.set_meta("boot_built", true)
	var made: Dictionary = host.call("start_game")
	if not bool(made.get("ok", false)):
		return made
	step.call("plants", 0.0)
	plant(host, step)
	# 동물은 첫걸음에 먹이터를 한꺼번에 찾느라 0.15초 멈춘다. 여기서 1ms만 미리 걸려 둔다
	var sim: RefCounted = host.get("_sim") as RefCounted
	if sim != null and sim.has_method("step_animals"):
		sim.call("step_animals", 0.001)
	host.set_meta("fx_warm", preload("res://render/particles.gd").new().warm())  # 비, 물보라, 반딧불이가 처음 나타날 때 멈칫하지 않게
	step.call("plants", 1.0)
	host.ready.connect(Callable(host, "_update_sky"), CONNECT_ONE_SHOT)  # 하늘은 장면 나무 안에서만 맞출 수 있다
	return made

func plant(host: Node3D, step: Callable) -> void:
	var player: Node3D = host.get("_player") as Node3D
	var world: RefCounted = host.get("_world") as RefCounted
	if player == null or world == null:
		return
	var at: Vector2 = Vector2(player.position.x, player.position.z)
	host.set_meta("view_home", at)  # 숲 무대의 집. 떠났다 돌아와도 여기에 똑같이 다시 짓는다(m89)
	if not host.has_meta("view_assets"):
		host.set_meta("view_assets", {"grove": GameData.grove_assets(), "bush": GameData.bush_assets(), "animals": GameData.animal_scenes(), "scenery": host.get_meta("scenery_assets") if host.has_meta("scenery_assets") else GameData.scenery_assets()})
	var grove: Dictionary = (host.get_meta("view_assets") as Dictionary).get("grove", {})
	step.call("plants", 0.1)
	var zone: RefCounted = _zone_override if _zone_override != null else Zone.new()
	# 숲은 자기 부모의 부모(평소에는 main)에게서 바닥에 깔 에셋을 찾는다. 뒤에서 짓는 동안에는 이 임시 마디가 그 자리를 대신한다
	var yard: Node3D = Node3D.new()
	yard.set_meta("scenery_assets", (host.get_meta("view_assets") as Dictionary).get("scenery", {}))
	yard.set_meta("rooms", preload("res://world/footprints.gd").rooms(host))  # 임시 마디에는 시설이 없으므로 자리를 적어 준다
	var bed: Node3D = Node3D.new()
	yard.add_child(bed)
	var box: Dictionary = {}
	var task: int = -1
	if not grove.is_empty() and not host.has_meta("view_stage"):
		var minute: int = int(host.call("_current_minute"))
		var gate: Semaphore = Semaphore.new()
		var handoff: Dictionary = {}
		task = WorkerThreadPool.add_task(_grow.bind(zone, box, step, [bed, world, at, grove, SEED, minute, _go], gate, handoff))
		# 숲의 한가운데는 짓기 시작하자마자 정해진다. 흩뿌림은 그 자리를 비워야 하므로 그것만 기다린다
		gate.wait()
		if bool(handoff.get("has_center", false)):
			var stage: Node3D = Node3D.new()
			stage.name = "ViewStage"
			host.add_child(stage)
			host.set_meta("view_stage", stage)
			host.set_meta("view_zone", null)
			host.set_meta("view_animals", [])
			host.set_meta("view_center", handoff.get("center", Vector2.ZERO))
	if not host.has_meta("scatter_view"):
		host.set_meta("scatter_view", ScatterBoot.new(host, step))
		preload("res://scenes/main_scatter.gd").new().update(host, 0.0)
	step.call("plants", 0.7)
	if task != -1:
		WorkerThreadPool.wait_for_task_completion(task)
		_finish_grove(host, zone, box.get("made", null))
	yard.free()
	step.call("plants", 0.9)
	host.call("_update_view", 0.0)
	var solids: Variant = player.get("_solids")
	if solids != null:
		solids.prepare(host, at)

# build_tick은 6ms마다 신호를 기다린다. 이 스레드가 그 신호를 보내므로 이어지는 일도 이 스레드에서 돈다.
# 묶음을 그래픽 서버에 넘기는 동안에는 사이사이 쉬어("rest") 그리는 쪽이 밀린 일을 나눠 받게 한다. 한꺼번에 넘기면 화면이 0.15초 멈춘다
func _grow(zone: RefCounted, box: Dictionary, step: Callable, args: Array, gate: Semaphore = null, handoff: Dictionary = {}) -> void:
	_grow_all(zone, box, args)
	if gate != null:
		handoff["has_center"] = bool(zone.get("_has_center"))
		handoff["center"] = zone.get("_center")
		gate.post()
	var waits: int = 0
	while not box.has("done") and waits < 10000:
		if zone.get("_root") != null:
			step.call("rest", 0.0)
		_go.emit()
		waits += 1
		if box.has("done"):
			break
		if _go.get_connections().is_empty():
			box["made"] = {"ok": false, "code": "STALLED"}
			box["done"] = true
			break
	if not box.has("done"):
		for conn: Dictionary in _go.get_connections():
			var target: Callable = conn.get("callable", Callable())
			_go.disconnect(target)
		box["made"] = {"ok": false, "code": "STALLED"}
		box["done"] = true

func _grow_all(zone: RefCounted, box: Dictionary, args: Array) -> void:
	var built: Variant = await zone.callv("build_tick", args)
	if box.has("done"):
		return
	box["made"] = built
	box["done"] = true

func _finish_grove(host: Node3D, zone: RefCounted, made: Variant) -> void:
	if not host.has_meta("view_stage"):
		return
	var stage: Node3D = host.get_meta("view_stage") as Node3D
	var root: Node3D = (made as Dictionary).get("root", null) as Node3D if made is Dictionary and bool((made as Dictionary).get("ok", false)) else null
	if root != null:
		root.get_parent().remove_child(root)
		root.name = "GroveRoot"
		stage.add_child(root)
		host.set_meta("view_zone", zone)
		return
	# 숲을 짓지 못했으면 흔적을 지운다. 평소 길이 다시 해 본다
	stage.free()
	for key: String in ["view_stage", "view_zone", "view_animals", "view_center"]:
		if host.has_meta(key):
			host.remove_meta(key)
