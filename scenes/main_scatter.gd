# file: scenes/main_scatter.gd
extends RefCounted

const SCATTER_VIEW_SCRIPT = preload("res://render/scatter_view.gd")
const GameData = preload("res://core/game_data.gd")
const Grid = preload("res://core/grid.gd")
const Footprints = preload("res://world/footprints.gd")

func update(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Object):
		return {"ok": false}
	var player: Variant = host._player
	var world: Variant = host._world
	if player == null or world == null:
		return {"ok": false}
	var player_pos: Vector3 = player.position
	var pxz: Vector2 = Vector2(player_pos.x, player_pos.z)
	var assets: Dictionary = {}
	var have_assets: bool = false
	if host.has_meta("scatter_assets"):
		var stored: Variant = host.get_meta("scatter_assets")
		if stored is Dictionary:
			assets = stored
		have_assets = true
	if not have_assets:
		assets = _merge_assets(host)
		host.set_meta("scatter_assets", assets)
		var tread: RefCounted = preload("res://render/tread.gd").new()
		tread.bind(assets)
		host.set_meta("tread", tread)
	if assets.is_empty():
		return {"ok": false}
	var view: Variant = null
	var first_call: bool = true
	if host.has_meta("scatter_view"):
		var existing: Variant = host.get_meta("scatter_view")
		if existing is Object and is_instance_valid(existing) and existing.has_method("update"):
			view = existing
			first_call = false
	if view == null:
		var created: Variant = SCATTER_VIEW_SCRIPT.new()
		if not (created is Object) or not created.has_method("update"):
			return {"ok": false}
		view = created
		view.set("threaded", true)
		host.set_meta("scatter_view", view)
	var root: Node3D = null
	if host is Node:
		for child_var in host.get_children():
			var child: Node = child_var
			if child.name == "ScatterRoot":
				root = child as Node3D
				break
	if root == null:
		root = Node3D.new()
		root.name = "ScatterRoot"
		host.add_child(root)
	var keep_out: Array[Rect2] = _keep_out(host, world, pxz)
	if host is Node:
		preload("res://render/ridge_slab.gd").ensure(host, world)
		preload("res://render/mushrooms.gd").ensure(host, world)  # t80
		preload("res://render/dondae.gd").ensure(host, world)  # 곶의 돈대(t67)
		preload("res://render/altar.gd").ensure(host, world)  # 산 위 제단(t67, t106)
	var budget_ms: float = 25.0 if first_call else 3.0
	var result: Variant = view.update(root, world, pxz, assets, 7, keep_out, budget_ms)
	if host.has_method("_current_minute") and host.get("_sim") != null:
		# 부팅 때의 ScatterBoot 는 update 안에서 진짜 ScatterView 로 바뀐다. 바뀐 것을 다시 읽는다
		preload("res://render/float_follow.gd").run(host.get_meta("scatter_view"), world, host._current_minute(), host.get("_sim").get_weather())
	if result is Dictionary:
		return result
	return {"ok": false}

## 비울 곳. 까닭이 되는 값이 그대로면 앞에서 만든 것을 그대로 쓴다(매 프레임 백 개 넘는 네모를 다시 모으지 않는다)

func _keep_out(host: Variant, world: Variant, pxz: Vector2) -> Array[Rect2]:
	# 시작 자리 1.5m에는 아무것도 놓지 않는다(주인공 몸을 뚫는다)
	if not host.has_meta("start_xz") and host.get("_sim") != null:
		host.set_meta("start_xz", pxz)
	var homestead: Variant = host.get_meta("homestead_keep_out") if host.has_meta("homestead_keep_out") else null
	var trails: Variant = host.get_meta("landmark_trails_keep_out") if host.has_meta("landmark_trails_keep_out") else null
	var keep_out: Array[Rect2] = []
	_add_view_keep_out(host, keep_out)
	var marks: Variant = _world_data(world).get("landmarks", {})
	var seen: Array = [keep_out.duplicate(), host.get_meta("start_xz") if host.has_meta("start_xz") else null, homestead.size() if homestead is Array else -1, trails.size() if trails is Array else -1, (marks.get("landmarks", {}) as Dictionary).duplicate() if marks is Dictionary and marks.get("landmarks") is Dictionary else {}]
	var kept: Variant = host.get_meta("scatter_keep_out") if host.has_meta("scatter_keep_out") else null
	if kept is Array and kept[0] == seen and is_same(kept[2], homestead) and is_same(kept[3], trails):
		return kept[1]
	if host.has_meta("start_xz"):
		keep_out.append(Rect2((host.get_meta("start_xz") as Vector2) - Vector2(1.5, 1.5), Vector2(3.0, 3.0)))
	var settle: Dictionary = _settlement_center(world)
	if bool(settle.get("found", false)):
		var scenter: Vector2 = settle["center"]
		keep_out.append(Rect2(scenter - Vector2(8.0, 8.0), Vector2(16.0, 16.0)))
	if homestead is Array:
		for rect: Variant in homestead:
			if rect is Rect2:
				keep_out.append(rect)
	if trails is Array:
		for rect: Variant in trails:
			if rect is Rect2:
				keep_out.append(rect)
	_add_facility_keep_out(world, keep_out)
	if preload("res://render/altar.gd").here(world):  # 제단 둘레는 비운다
		keep_out.append(preload("res://render/altar.gd").keep_rect())
	if preload("res://render/dondae.gd").here(world):  # 돈대 자리에는 풀과 나무를 심지 않는다
		keep_out.append(preload("res://render/dondae.gd").keep_rect())
	if preload("res://render/ridge_slab.gd").here(world):  # 너럭바위 자리에는 풀과 나무를 심지 않는다
		keep_out.append(preload("res://render/ridge_slab.gd").keep_rect())
	if host is Node:  # 부두, 다리, 데크는 길게 뻗어 칸 둘레 네모를 벗어난다
		keep_out.append_array(Footprints.strips(Footprints.of(host as Node)))
	host.set_meta("scatter_keep_out", [seen, keep_out, homestead, trails])
	return keep_out

func _add_view_keep_out(host: Variant, keep_out: Array[Rect2]) -> void:
	if not host.has_meta("view_stage") or not host.has_meta("view_center"):
		return
	var land: Variant = host.get("_world")  # 다른 동네에는 숲 무대가 없다: 비우지 않는다(U5)
	var ways: Variant = (land as Object).get("_waterways") if land is Object else null
	if ways is Dictionary and (ways as Dictionary).has("region"):
		return
	var stage: Variant = host.get_meta("view_stage")
	if not is_instance_valid(stage) or not (stage is Node3D):
		return
	var center: Variant = host.get_meta("view_center")
	if center is Vector2:
		keep_out.append(Rect2((center as Vector2) - Vector2(48.0, 48.0), Vector2(96.0, 96.0)))

func _add_facility_keep_out(world: Variant, keep_out: Array[Rect2]) -> void:
	var root_marks: Variant = _world_data(world).get("landmarks", {})
	if not (root_marks is Dictionary):
		return
	var marks: Variant = (root_marks as Dictionary).get("landmarks", {})
	if not (marks is Dictionary):
		return
	for key: String in ["camp", "lookout", "farmland", "dock", "wetland_view"]:
		var cell: Variant = (marks as Dictionary).get(key, null)
		if not (cell is Vector2i):
			continue
		var center: Vector2 = Grid.cell_center(cell)
		if center.is_finite():
			keep_out.append(Rect2(center - Vector2(4.0, 4.0), Vector2(8.0, 8.0)))

func _merge_assets(host: Object = null) -> Dictionary:
	var merged: Dictionary = {}
	var grove: Dictionary = _assets_for("grove_assets")
	for kind_var in grove.keys():
		var kind: String = kind_var
		var value: Variant = grove[kind]
		if not (value is Array) or merged.has(kind):
			continue
		var filtered: Array = []
		for variant_var in value:
			var variant: Variant = variant_var
			if variant is Dictionary:
				filtered.append(variant)
		if not filtered.is_empty():
			merged[kind] = filtered
	var scenery: Dictionary = _assets_for("scenery_assets", host)
	for kind_var in scenery.keys():
		var kind: String = kind_var
		var value: Variant = scenery[kind]
		if not (value is Array) or merged.has(kind):
			continue
		var filtered: Array = []
		for variant_var in value:
			var variant: Variant = variant_var
			if variant is Dictionary:
				filtered.append(variant)
		if not filtered.is_empty():
			merged[kind] = filtered
	return merged

func _assets_for(method_name: String, host: Object = null) -> Dictionary:
	if host != null and host.has_meta(method_name):
		var stored: Variant = host.get_meta(method_name)
		if stored is Dictionary:
			return stored
	var gd: Variant = GameData
	if not (gd is Object):
		return {}
	var found: bool = false
	for entry_var in gd.get_script_method_list():
		var entry: Dictionary = entry_var
		if String(entry.get("name", "")) == method_name:
			found = true
			break
	if not found:
		return {}
	var result: Variant = gd.call(method_name)
	if result is Dictionary:
		return result
	return {}

func _world_data(world: Variant) -> Dictionary:
	if not (world is Object) or not world.has_method("get_world_data"):
		return {}
	var result: Variant = world.get_world_data()
	if result is Dictionary:
		return result
	return {}

func _nearest_forest_center(world: Variant, pxz: Vector2) -> Dictionary:
	var data: Dictionary = _world_data(world)
	var biomes: Variant = data.get("biomes", {})
	if not (biomes is Dictionary):
		return {"found": false}
	var biome_ids: Variant = biomes.get("biome_ids", PackedByteArray())
	if not (biome_ids is PackedByteArray):
		return {"found": false}
	var ids: PackedByteArray = biome_ids
	var best_dist: float = -1.0
	var best_center: Vector2 = Vector2.ZERO
	var found: bool = false
	for id in range(ids.size()):
		if ids[id] != 4:
			continue
		var cell: Vector2i = Grid.id_to_cell(id)
		var center: Vector2 = Grid.cell_center(cell)
		var dist: float = center.distance_squared_to(pxz)
		if not found or dist < best_dist:
			found = true
			best_dist = dist
			best_center = center
	if not found:
		return {"found": false}
	return {"found": true, "center": best_center}

func _settlement_center(world: Variant) -> Dictionary:
	var data: Dictionary = _world_data(world)
	var landmarks_root: Variant = data.get("landmarks", {})
	if not (landmarks_root is Dictionary):
		return {"found": false}
	var landmarks: Variant = landmarks_root.get("landmarks", {})
	if not (landmarks is Dictionary):
		return {"found": false}
	var cell_var: Variant = landmarks.get("settlement", null)
	if not (cell_var is Vector2i):
		return {"found": false}
	var cell: Vector2i = cell_var
	if cell.x < 0 or cell.y < 0:
		return {"found": false}
	var center: Vector2 = Grid.cell_center(cell)
	return {"found": true, "center": center}


