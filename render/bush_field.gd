# file: render/bush_field.gd
extends RefCounted

const Grid = preload("res://core/grid.gd")
const Bush = preload("res://render/bush.gd")

const _OWN_NAMES: Array[String] = ["body", "fruit", "stem", "torn"]
const _RADIUS_CELLS: int = 4
const _VIEW_DISTANCE: float = 60.0
const _FULL_MASS: float = 180.0
const _STEP_MASS: float = 30.0


func update(parent: Node3D, sim: RefCounted, world: RefCounted, player_xz: Vector2, assets: Dictionary, seed_value: int = 7) -> Dictionary:
	if parent == null or not is_instance_valid(parent):
		return {"ok": false}
	if sim == null or world == null or not is_instance_valid(sim) or not is_instance_valid(world):
		return {"ok": false}
	if not is_finite(player_xz.x) or not is_finite(player_xz.y):
		return {"ok": false}
	if not world.has_method("height_at"):
		return {"ok": false}
	if assets.is_empty():
		return {"ok": false}
	var meshes: Variant = assets.get("meshes", null)
	var materials: Variant = assets.get("materials", null)
	if not (meshes is Dictionary) or not (materials is Dictionary):
		return {"ok": false}
	var skip_cell: Vector2i = Grid.world_to_cell(player_xz)
	var plant_version: int = _plant_version_of(sim)
	if plant_version >= 0 and skip_cell.x >= 0 and skip_cell.y >= 0 and skip_cell.x < Grid.SIZE and skip_cell.y < Grid.SIZE:
		var cached_count: int = _skip_cached_count(parent, sim, world, skip_cell, player_xz, meshes as Dictionary, materials as Dictionary, plant_version, seed_value)
		if cached_count >= 0:
			return {"ok": true, "count": cached_count}
	var raw_map: Variant = sim.get_plant_biomass_map()
	if not (raw_map is Dictionary):
		return {"ok": false}
	var p03: Variant = (raw_map as Dictionary).get("P03", null)
	if not (p03 is PackedFloat32Array) or (p03 as PackedFloat32Array).is_empty():
		_store_skip_state(parent, sim, world, skip_cell, player_xz, meshes as Dictionary, materials as Dictionary, plant_version, seed_value, 0, false)
		return {"ok": true, "count": 0}
	var p03_arr: PackedFloat32Array = p03 as PackedFloat32Array
	var player_cell: Vector2i = Grid.world_to_cell(player_xz)
	if player_cell.x < 0 or player_cell.y < 0 or player_cell.x >= Grid.SIZE or player_cell.y >= Grid.SIZE:
		return {"ok": true, "count": 0}
	var bushes: Array = []
	for dy: int in range(-_RADIUS_CELLS, _RADIUS_CELLS + 1):
		for dx: int in range(-_RADIUS_CELLS, _RADIUS_CELLS + 1):
			var cell: Vector2i = Vector2i(player_cell.x + dx, player_cell.y + dy)
			var cell_id: int = Grid.cell_id(cell)
			if cell_id < 0 or cell_id >= p03_arr.size():
				continue
			var mass: float = float(p03_arr[cell_id])
			if not is_finite(mass) or mass <= 0.0:
				continue
			var center: Vector2 = Grid.cell_center(cell)
			var host: Node = parent.get_parent()
			if host != null and host.has_meta("start_xz") and center.distance_to(host.get_meta("start_xz") as Vector2) < 1.5:
				continue
			var offset: Vector2 = Vector2(center.x - player_xz.x, center.y - player_xz.y)
			if offset.length() > _VIEW_DISTANCE:
				continue
			var height: float = float(world.height_at(center))
			if not is_finite(height):
				continue
			var eaten: int = -1 if mass >= _FULL_MASS else clampi(floori(mass / _STEP_MASS), 0, 5)
			bushes.append({"position": Vector3(center.x, height, center.y), "mass": mass, "eaten": eaten})
	if bushes.is_empty():
		_cleanup(parent)
		parent.remove_meta("bush_key")
		_store_skip_state(parent, sim, world, skip_cell, player_xz, meshes as Dictionary, materials as Dictionary, plant_version, seed_value, 0, true)
		return {"ok": true, "count": 0}
	var seen: Array = [player_cell, seed_value]
	for bush: Dictionary in bushes:
		var position: Vector3 = bush.get("position", Vector3.ZERO)
		var eaten: int = int(bush.get("eaten", -1))
		var fruit_step: int = clampi(floori(float(bush.get("mass", 0.0)) / _STEP_MASS), 0, 6)
		seen.append([position, eaten, fruit_step])
	var key: int = hash(seen)
	if parent.has_meta("bush_key") and int(parent.get_meta("bush_key")) == key and parent.get_node_or_null("body") != null:
		_store_skip_state(parent, sim, world, skip_cell, player_xz, meshes as Dictionary, materials as Dictionary, plant_version, seed_value, bushes.size(), true)
		return {"ok": true, "count": bushes.size()}
	_cleanup(parent)
	var built: Dictionary = Bush.new().build(parent, bushes, meshes as Dictionary, materials as Dictionary, seed_value)
	if not (built.get("ok", false) == true):
		return {"ok": false}
	parent.set_meta("bush_key", key)
	_store_skip_state(parent, sim, world, skip_cell, player_xz, meshes as Dictionary, materials as Dictionary, plant_version, seed_value, bushes.size(), true)
	return {"ok": true, "count": bushes.size()}

func _cleanup(parent: Node3D) -> void:
	for node_name: String in _OWN_NAMES:
		var node: Node = parent.get_node_or_null(node_name)
		if node != null and is_instance_valid(node):
			node.free()


func _plant_version_of(sim: RefCounted) -> int:
	if sim.has_method("get_plant_version"):
		var method_version: int = _version_value_of(sim.call("get_plant_version"))
		if method_version != -1:
			return method_version
	# get_property_list는 매 프레임 부르기에 비싸다. 없는 이름의 get은 null이다
	for property_name: String in ["plant_version", "_plant_version"]:
		var property_version: int = _version_value_of(sim.get(property_name))
		if property_version != -1:
			return property_version
	if sim.has_method("get_state_view"):
		var view: Variant = sim.call("get_state_view")
		if view is Dictionary:
			var view_version: int = _version_value_of((view as Dictionary).get("plant_version", null))
			if view_version != -1:
				return view_version
	return -1


func _version_value_of(value: Variant) -> int:
	if typeof(value) == TYPE_INT:
		return int(value)
	if typeof(value) == TYPE_FLOAT and is_finite(float(value)) and float(value) == floorf(float(value)):
		return int(value)
	return -1


func _skip_cached_count(parent: Node3D, sim: RefCounted, world: RefCounted, player_cell: Vector2i, player_xz: Vector2, meshes: Dictionary, materials: Dictionary, version: int, seed_value: int) -> int:
	if not parent.has_meta("bush_skip_state"):
		return -1
	var state: Variant = parent.get_meta("bush_skip_state")
	if not (state is Dictionary):
		return -1
	var cached: Dictionary = state as Dictionary
	if int(cached.get("version", -1)) != version:
		return -1
	if cached.get("cell", Vector2i(-999, -999)) != player_cell:
		return -1
	if int(cached.get("seed", -999999)) != seed_value:
		return -1
	if int(cached.get("sim_id", 0)) != sim.get_instance_id():
		return -1
	if cached.get("asset_ids", []) != _asset_ids(meshes, materials):
		return -1
	var centers: Array = _view_centers(player_cell, player_xz)
	if cached.get("centers", []) != centers:
		return -1
	var count: int = int(cached.get("count", -1))
	if count < 0:
		return -1
	if count > 0 and parent.get_node_or_null("body") == null:
		return -1
	if count == 0 and bool(cached.get("clean", false)):
		for node_name: String in _OWN_NAMES:
			if parent.get_node_or_null(node_name) != null:
				return -1
	if cached.get("xz") == player_xz and int(cached.get("world_id", 0)) == world.get_instance_id():
		return count
	var heights: Array = _height_values(world, centers)
	var cached_heights: Array = cached.get("heights", [])
	if cached_heights.size() != heights.size():
		return -1
	for i: int in range(heights.size()):
		var now_height: float = float(heights[i])
		var cached_height: float = float(cached_heights[i])
		if is_finite(now_height) and is_finite(cached_height):
			if now_height != cached_height:
				return -1
		elif is_finite(now_height) != is_finite(cached_height):
			return -1
	return count


func _store_skip_state(parent: Node3D, sim: RefCounted, world: RefCounted, player_cell: Vector2i, player_xz: Vector2, meshes: Dictionary, materials: Dictionary, version: int, seed_value: int, count: int, clean: bool) -> void:
	if version < 0:
		return
	if player_cell.x < 0 or player_cell.y < 0 or player_cell.x >= Grid.SIZE or player_cell.y >= Grid.SIZE:
		return
	var centers: Array = _view_centers(player_cell, player_xz)
	var state: Dictionary = {
		"version": version,
		"cell": player_cell,
		"seed": seed_value,
		"sim_id": sim.get_instance_id(),
		"asset_ids": _asset_ids(meshes, materials),
		"centers": centers,
		"xz": player_xz,
		"world_id": world.get_instance_id(),
		"heights": _height_values(world, centers),
		"count": count,
		"clean": clean,
	}
	parent.set_meta("bush_skip_state", state)


func _view_centers(player_cell: Vector2i, player_xz: Vector2) -> Array:
	var centers: Array = []
	for dy: int in range(-_RADIUS_CELLS, _RADIUS_CELLS + 1):
		for dx: int in range(-_RADIUS_CELLS, _RADIUS_CELLS + 1):
			var cell: Vector2i = Vector2i(player_cell.x + dx, player_cell.y + dy)
			var cell_id: int = Grid.cell_id(cell)
			if cell_id < 0:
				continue
			var center: Vector2 = Grid.cell_center(cell)
			var offset: Vector2 = Vector2(center.x - player_xz.x, center.y - player_xz.y)
			if offset.length() > _VIEW_DISTANCE:
				continue
			centers.append(center)
	return centers


func _height_values(world: RefCounted, centers: Array) -> Array:
	var heights: Array = []
	for center_v: Variant in centers:
		var center: Vector2 = center_v
		heights.append(float(world.height_at(center)))
	return heights


func _asset_ids(meshes: Dictionary, materials: Dictionary) -> Array:
	var ids: Array = []
	for key: String in _OWN_NAMES:
		var mesh: Variant = meshes.get(key, null)
		if mesh is Object:
			ids.append((mesh as Object).get_instance_id())
		else:
			ids.append(hash(mesh))
	for key: String in _OWN_NAMES:
		var material: Variant = materials.get(key, null)
		if material is Object:
			ids.append((material as Object).get_instance_id())
		else:
			ids.append(hash(material))
	return ids
