# file: scenes/main_autosave.gd
# 자동 저장. 놀이 2분마다와 창을 닫을 때 auto_a, auto_b 에 번갈아 쓴다. quick(F5)은 건드리지 않는다.
# 주 스레드는 이 순간의 값을 뜨기만 하고(1ms 안쪽), 풀기·압축·검사·쓰기는 작업 스레드가 한다.
extends Node

const SaveFile := preload("res://core/save_file.gd")
const SaveCodec := preload("res://persistence/save_codec.gd")
const Eco := preload("res://ecology/eco_base.gd")
const MainSlots := preload("res://scenes/main_slots.gd")
const SaveShape := preload("res://play/save_shape.gd")
const SLOTS := ["auto_a", "auto_b"]
const EVERY := 120.0
const RETRY := 20.0  # 쓰기에 실패한 뒤 다시 해 보기까지

var host: Node
var played := 0.0
var _since := 0.0
var _task := -1
var _job := {}
var last_result := {}


# scenes/main_extras.gd 가 매 프레임 부른다. 시험·측정(-s)과 화면 없는 실행에서는 켜지 않는다
static func update(main: Node, delta: float) -> void:
	var node: Variant = main.get_meta("autosave") if main.has_meta("autosave") else null
	if node == null:
		if not main.has_meta("autosave_force") and (Engine.get_main_loop().get_script() != null or DisplayServer.get_name() == "headless"):
			return
		node = new()
		node.name = "AutoSave"
		node.host = main
		main.add_child(node)
		main.set_meta("autosave", node)
	node.tick(delta)


func tick(delta: float) -> void:
	played += delta
	_since += delta
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		finish()
	if _since < EVERY or not safe():
		return
	var job := gather()
	if job.is_empty():
		_since = EVERY - RETRY
		return
	_since = 0.0
	_job = job
	_task = WorkerThreadPool.add_task(write_job.bind(job), false, "autosave")


# 손동작 중이거나 뛰어 떨어지는 중이면 다음 프레임으로 미룬다. 헤엄과 펼친 안내창은 그대로 저장된다
func safe() -> bool:
	if not SaveShape.pending.is_empty():  # 다른 섬의 저장을 여는 중이다. 옛 섬을 가장 새 저장으로 남기지 않는다
		return false
	if host.has_meta("title_layer") or host.get("_sim") == null or host.get("_player") == null:
		return false
	var view: Variant = host.get_meta("action_view") if host.has_meta("action_view") else null
	if view is Dictionary and bool((view as Dictionary).get("active", false)):
		return false
	var player: Variant = host.get("_player")
	return bool(player.get("swimming")) or player.is_on_floor() or not player.is_physics_processing()


# 한 프레임 안에서 뜬다: 뒤에 세상이 흘러도 이 순간 그대로다. 생태계는 packed 배열째(풀기는 작업 스레드),
# get_save_dict 의 나머지와 collect 의 값은 부를 때마다 새로 만들거나 깊이 베낀 것이라 다시 베끼지 않는다
func gather() -> Dictionary:
	if not is_instance_valid(host) or host.get("_sim") == null or host.get("_player") == null:
		return {}
	var sim: Variant = host.get("_sim")
	var state: Dictionary = sim.get_save_dict(sim.get_ecosystem().snapshot_take())
	var pack: Dictionary = MainSlots.new().save_game(host, "auto", PackedByteArray([0])).get("pack", {})
	if pack.is_empty():
		return {}
	return {"sim": state, "pack": pack, "result": {"ok": false, "code": "NOT_RUN"}, "drop": false}


# 작업 스레드. 넘겨받은 사본만 만진다
static func write_job(job: Dictionary) -> void:
	var state: Dictionary = job["sim"]
	state["ecosystem"] = Eco.snapshot_finish(state["ecosystem"])
	var bytes: PackedByteArray = SaveCodec.encode(state)
	if bytes.is_empty():
		job["result"] = {"ok": false, "code": "PACK_FAILED"}
		return
	var pack: Dictionary = job["pack"]
	pack["simulation"] = bytes
	if job["drop"]:  # 쓰는 사이 불러왔다: 불러오기 전 상태는 남기지 않는다
		job["result"] = {"ok": false, "code": "DROPPED"}
		return
	var slot: String = older_slot()
	if job["drop"]:  # 옛 파일을 읽는 사이 불러왔다
		job["result"] = {"ok": false, "code": "DROPPED"}
		return
	job["result"] = SaveFile.write(slot, pack).merged({"slot": slot})


func finish() -> void:
	if _task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	last_result = _job.get("result", {})
	_job = {}
	if not bool(last_result.get("ok", false)) and last_result.get("code") != "DROPPED":
		push_warning("자동 저장 실패: " + str(last_result.get("code", "")))
		_since = EVERY - RETRY


# 불러오기 직전에 부른다. 돌던 저장은 버리고, 손이 비는 첫 프레임에 지금 상태를 다시 뜬다(불러오기가 실패해도 저장을 잃지 않는다)
func drop() -> void:
	if _task >= 0:
		_job["drop"] = true
		finish()  # 불러오기가 읽는 파일을 작업 스레드가 함께 만지지 않게 끝나기를 기다린다
		_since = EVERY


# 끝낼 때(창 닫기, 메뉴의 끝내기) 그 자리에서 한 번 쓰고 돌아온다. 새로 연 판을 5초도 안 놀았으면 옛 자동 저장을 덮지 않는다
func save_on_exit() -> void:
	finish()
	if played >= 5.0 and is_instance_valid(host) and not host.has_meta("title_layer") and SaveShape.pending.is_empty():
		var job := gather()
		if not job.is_empty():
			write_job(job)
			last_result = job["result"]


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		save_on_exit()
	elif what == NOTIFICATION_EXIT_TREE:
		finish()


# 저장한 때(초). 못 읽으면 -1, 때를 적기 전의 옛 저장은 0
static func saved_at(slot: String) -> float:
	var read: Dictionary = SaveFile.read(slot)
	if not bool(read.get("ok", false)):
		return -1.0
	return float((read["state"] as Dictionary).get("saved_at", 0.0))


static func older_slot() -> String:
	return SLOTS[0] if saved_at(SLOTS[0]) <= saved_at(SLOTS[1]) else SLOTS[1]


# quick 보다 새 자동 저장 자리. 없으면 ""
static func newer_slot() -> String:
	var best := ""
	var at := maxf(saved_at("quick"), 0.0)
	for slot: String in SLOTS:
		var t := saved_at(slot)
		if t > at:
			at = t
			best = slot
	return best
