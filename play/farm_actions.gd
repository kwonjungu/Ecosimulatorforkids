# file: play/farm_actions.gd
extends RefCounted

const Grid = preload("res://core/grid.gd")

const PLOT_ID: String = "farm_1"
const SEED_ITEM_ID: String = "berry"
const SPECIES_ID: String = "P04"
const YIELD_ITEM_ID: String = "berry"
const YIELD_AMOUNT: int = 3
const FARM_RANGE_M: float = 4.0


func _farm_center(world: Variant) -> Vector2:
	if world == null or not (world is Object) or not (world as Object).has_method("get_world_data"):
		return Vector2.INF
	var data_v: Variant = (world as Object).call("get_world_data")
	if not (data_v is Dictionary):
		return Vector2.INF
	var landmarks_all: Variant = (data_v as Dictionary).get("landmarks", null)
	if not (landmarks_all is Dictionary):
		return Vector2.INF
	var lm: Variant = (landmarks_all as Dictionary).get("landmarks", null)
	if not (lm is Dictionary):
		return Vector2.INF
	var cell_v: Variant = (lm as Dictionary).get("farmland", null)
	if not (cell_v is Vector2i):
		return Vector2.INF
	return Grid.cell_center(cell_v as Vector2i)


func act(host: Variant) -> Dictionary:
	if host == null or not (host is Object) or not is_instance_valid(host as Object):
		return {"ok": false}
	var sim: Variant = host._sim
	var player: Variant = host._player
	var world: Variant = host._world
	if sim == null or player == null or world == null:
		return {"ok": false}
	if not (sim is Object) or not (player is Object):
		return {"ok": false}
	var farm_center: Vector2 = _farm_center(world)
	if not farm_center.is_finite():
		return {"ok": false}
	var player_pos: Vector3 = player.position
	var player_xz: Vector2 = Vector2(player_pos.x, player_pos.z)
	if player_xz.distance_to(farm_center) > FARM_RANGE_M:
		return {"ok": false}
	if not (sim as Object).has_method("get_farm_plots"):
		return {"ok": false}
	var plots_v: Variant = sim.get_farm_plots()
	if not (plots_v is Dictionary):
		return {"ok": false}
	var plots: Dictionary = plots_v as Dictionary
	if plots.is_empty():
		if not (sim as Object).has_method("create_farm_plot"):
			return {"ok": false}
		var created_v: Variant = sim.create_farm_plot(PLOT_ID)
		if not (created_v is Dictionary) or not bool((created_v as Dictionary).get("ok", false)):
			return {"ok": false}
		_farm_note(host, "밭을 일구었다")
		return {"ok": true, "code": "CREATED", "plot_id": PLOT_ID, "stage": "EMPTY"}
	var plot_ids: Array[String] = []
	for key_v: Variant in plots.keys():
		plot_ids.append(str(key_v))
	plot_ids.sort()
	var plot_id: String = plot_ids[0]
	var plot_v: Variant = plots.get(plot_id, null)
	if not (plot_v is Dictionary):
		return {"ok": false}
	var stage: String = str((plot_v as Dictionary).get("stage", ""))
	if stage == "EMPTY":
		if not (sim as Object).has_method("get_inventory") or not (sim as Object).has_method("plant_crop"):
			return {"ok": false}
		var inv: Variant = sim.get_inventory()
		if inv == null or not (inv is Object) or not (inv as Object).has_method("count_item"):
			return {"ok": false}
		if int(inv.count_item(SEED_ITEM_ID)) < 1:
			_farm_note(host, "심을 야생열매가 없다")
			return {"ok": false}
		var planted_v: Variant = sim.plant_crop(plot_id, SEED_ITEM_ID, SPECIES_ID)
		if not (planted_v is Dictionary) or not bool((planted_v as Dictionary).get("ok", false)):
			return {"ok": false}
		_farm_note(host, "야생열매를 심었다")
		return {"ok": true, "code": "PLANTED", "plot_id": plot_id, "stage": "GROWING"}
	if stage == "READY":
		if not (sim as Object).has_method("harvest_crop"):
			return {"ok": false}
		var harvested_v: Variant = sim.harvest_crop(plot_id, YIELD_ITEM_ID, YIELD_AMOUNT)
		if not (harvested_v is Dictionary) or not bool((harvested_v as Dictionary).get("ok", false)):
			if harvested_v is Dictionary and harvested_v.get("code") == "NO_SPACE":
				_farm_note(host, "가방이 가득 찼다")
			return {"ok": false}
		_farm_note(host, "야생열매 %d개를 거두었다" % int(harvested_v["amount"]))
		return {"ok": true, "code": "HARVESTED", "plot_id": plot_id, "stage": "EMPTY"}
	if stage == "GROWING":
		_farm_note(host, "아직 자라는 중이다")
	return {"ok": false}

func _farm_note(host: Variant, message: String) -> void:
	var hud: Variant = host.get("_hud")
	if is_instance_valid(hud) and hud.has_method("show_action_result"):
		hud.show_action_result({"ok": message in ["밭을 일구었다", "야생열매를 심었다"] or message.ends_with("거두었다"), "code": message, "amount": 0})
