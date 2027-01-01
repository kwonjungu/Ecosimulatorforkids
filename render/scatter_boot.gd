extends RefCounted
## 켤 때 한 번만 쓰는 흩뿌림 창구. main_scatter가 부르는 update()를 대신 받아, 진짜 scatter_view가 쓸 청크 자료를
## 여러 스레드에서 한꺼번에 만들어 넣어 준 뒤 자리를 넘기고 사라진다. 결과는 하나씩 만든 것과 같다.

const View := preload("res://render/scatter_view.gd")
const Scatter := preload("res://world/scatter.gd")

const GameData := preload("res://core/game_data.gd")
const WORKERS: int = 4  # 더 늘려도 빨라지지 않고 불러오는 화면만 끊긴다(잰 값)

const BATCH_MS: float = 6.0

var _host: Object = null
var _step: Callable

func _init(host: Object, step: Callable) -> void:
	_host = host
	_step = step

func update(parent: Node3D, world: RefCounted, player_xz: Vector2, assets: Dictionary, seed_value: int, keep_out: Array, _budget_ms: float = 3.0) -> Dictionary:
	var view: RefCounted = View.new()
	view.set("threaded", true)
	_host.set_meta("scatter_view", view)
	if world != null and not assets.is_empty() and player_xz.is_finite():
		_fill(view, world, player_xz, assets, seed_value, keep_out)
	var made: Dictionary = view.call("update", parent, world, player_xz, assets, seed_value, keep_out, 0.0)
	# 나머지는 조금씩 짓고 사이사이 쉰다. 한꺼번에 넘기면 그리는 쪽이 밀린 일을 받느라 화면이 멈춘다
	while bool(made.get("ok", false)) and not (view.get("_pending") as Array).is_empty():
		view.call("_build_pending", parent, player_xz, assets, BATCH_MS, false)
		_step.call("rest", 0.0)
	view.call("_refresh_built", player_xz, assets)
	made["pending"] = (view.get("_pending") as Array).size()
	return made

func _fill(view: RefCounted, world: RefCounted, player_xz: Vector2, assets: Dictionary, seed_value: int, keep_out: Array) -> void:
	for need: String in ["_candidate_chunks", "_valid_table", "_group_data"]:
		if not view.has_method(need):
			return
	var chunks: Array = view.call("_candidate_chunks", player_xz)
	if chunks.is_empty():
		return
	if _take_baked(view, world, chunks, assets, seed_value, keep_out):
		return
	var valid: Dictionary = view.call("_valid_table", assets)
	var made: Array = []
	for n: int in range(chunks.size()):
		made.append({})
	var one: Callable = func(n: int) -> void:
		var placed: Dictionary = Scatter.new().place(world, chunks[n], assets, seed_value, keep_out)
		var box: Dictionary = made[n]
		box["data"] = placed
		box["groups"] = view.call("_group_data", placed, valid, n + 1, true, chunks[n])
	# 첫 청크는 혼자 만든다. 구운 자료를 읽는 도구가 처음 한 번 채우는 값을 여럿이 함께 건드리지 않게 하려는 것이다
	one.call(0)
	if chunks.size() > 1:
		var group: int = WorkerThreadPool.add_group_task(func(n: int) -> void: one.call(n + 1), chunks.size() - 1, WORKERS)
		WorkerThreadPool.wait_for_group_task_completion(group)
	var cache: Dictionary = view.get("_cache")
	var buckets: Dictionary = view.get("_buckets")
	for n: int in range(chunks.size()):
		cache[chunks[n]] = made[n]["data"]
		buckets[chunks[n]] = {"data": made[n]["data"], "groups": made[n]["groups"]}
	view.set("_stamp", chunks.size())

# 시작 자리의 묶음까지 구워 둔 것(실행판의 assets/boot/)이 지금 자리, 비울 곳, 코드와 모두 맞으면 그대로 쓴다
func _take_baked(view: RefCounted, world: RefCounted, chunks: Array, assets: Dictionary, seed_value: int, keep_out: Array) -> bool:
	var reader: Variant = GameData._asset("res://grove/boot_reader.gd")
	if reader == null or not (reader as Object).has_method("plants"):
		return false
	var found: Variant = (reader as Object).call("plants", world, chunks, assets, seed_value, keep_out)
	if not (found is Dictionary):
		return false
	var cache: Dictionary = view.get("_cache")
	var buckets: Dictionary = view.get("_buckets")
	for chunk: Vector2i in found:
		var data: Dictionary = {}
		cache[chunk] = data
		buckets[chunk] = {"data": data, "groups": found[chunk]}
	view.set("_stamp", chunks.size())
	return true
