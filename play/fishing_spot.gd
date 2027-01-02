# 낚싯대를 들고 고기 있는 민물을 바라보는가. 그러면 E는 물 마시기 대신 낚시다
extends RefCounted

const Grid := preload("res://core/grid.gd")

static func ready(main: Variant) -> bool:
	if main._player == null or main._sim == null or main._world == null or not main._sim.has_method("get_inventory") or not main._sim.has_method("get_ecosystem") or not main._player.has_method("compute_move_direction"):
		return false
	var inv: Variant = main._sim.get_inventory()
	if inv == null or int(inv.count_item("fishing_rod")) < 1:
		return false
	var at := Vector2(main._player.position.x, main._player.position.z)
	var yaw: float = main._drive_yaw if main._drive_active else main._yaw
	var dir: Vector3 = main._player.compute_move_direction(Vector2.DOWN, yaw)
	var ahead := Vector2(dir.x, dir.z).normalized() * 1.5 + at
	var minute: int = main._current_minute()
	var weather: Dictionary = main._sim.get_weather()
	if not str(main._wade(ahead, minute, weather).get("kind", "DRY")) in ["LAKE", "RIVER"]:
		return false
	return _fish_near(main, at, minute, weather)

## E(gather_here)가 주울 식물이 없는 자리에서 잡을 것: "fish", "net", ""
static func catch_kind(main: Variant) -> String:
	if main._player == null or main._sim == null or main._world == null or not main._sim.has_method("get_inventory"):
		return ""
	var inv: Variant = main._sim.get_inventory()
	if inv != null and int(inv.count_item("fishing_rod")) >= 1 and main._sim.has_method("get_ecosystem") and _fish_near(main, Vector2(main._player.position.x, main._player.position.z), main._current_minute(), main._sim.get_weather()):
		return "fish"
	return "net" if netting(main) else ""

static func _fish_near(main: Variant, at: Vector2, minute: int, weather: Dictionary) -> bool:
	if not swimming(main, at).is_empty():
		return true
	var eco: Variant = main._sim.get_ecosystem()
	if eco == null:
		return false
	var cell: Vector2i = Grid.world_to_cell(at)
	for dy: int in range(-1, 2):
		for dx: int in range(-1, 2):
			var near := Vector2i(cell.x + dx, cell.y + dy)
			var id: int = Grid.cell_id(near)
			var center: Vector2 = Grid.cell_center(near)
			if id >= 0 and center.distance_to(at) <= 12.0 and eco.get_cell_count(id, "A04") >= 1 and float(main._world.water_at(center, minute, weather).get("depth", 0.0)) >= 0.3:
				return true
	return false

## 12m 안에 깨어 있는 가장 가까운 민물고기 개체. 곁의 고기는 칸의 마릿수에서 빠져 여기에만 있다
static func swimming(main: Variant, at: Vector2) -> Dictionary:
	if not main._sim.has_method("get_activation"):
		return {}
	var activation: Variant = main._sim.get_activation()
	if activation == null:
		return {}
	var best: Dictionary = {}
	for entry: Dictionary in activation.get_active_agents():
		if str(entry.get("species_id", "")) != "A04":
			continue
		var id: int = int(entry.get("agent_id", 0))
		var pos: Vector2 = entry.get("position", Vector2.INF)
		var dist: float = pos.distance_to(at)
		var home: int = int(entry.get("home_cell_id", -1))
		if dist > 12.0 or (not best.is_empty() and dist >= float(best["distance"])) or home < 0:
			continue
		var center: Vector2 = Grid.cell_center(Grid.id_to_cell(home))
		if float(main._world.water_at(center, main._current_minute(), main._sim.get_weather()).get("depth", 0.0)) >= 0.3:
			best = {"agent_id": id, "cell_id": home, "distance": dist}
	return best

## 채집망을 들고 5m 안에 잡을 수 있는 반딧불이가 있는가. 선 칸에 주울 식물이 있으면 줍기가 먼저다
static func netting(main: Variant) -> bool:
	if main._player == null or main._sim == null or not main._sim.has_method("get_inventory") or not main._sim.has_method("get_activation"):
		return false
	var inv: Variant = main._sim.get_inventory()
	if inv == null or int(inv.count_item("bug_net")) < 1:
		return false
	var activation: Variant = main._sim.get_activation()
	if activation == null:
		return false
	var at := Vector2(main._player.position.x, main._player.position.z)
	var id: int = Grid.cell_id(Grid.world_to_cell(at))
	var biomass: Dictionary = main._sim.get_plant_biomass_map()
	for species: String in ["P04", "P03", "P01", "P07"]:
		var arr: PackedFloat32Array = biomass.get(species, PackedFloat32Array())
		if id >= 0 and id < arr.size() and arr[id] >= 1.0:
			return false
	for entry: Dictionary in activation.get_active_agents():
		var agent: int = int(entry.get("agent_id", 0))
		var pos: Variant = entry.get("position", null)
		if str(entry.get("species_id", "")) == "A02" and agent > 0 and pos is Vector2 and (pos as Vector2).distance_to(at) <= 5.0 and not activation.is_captured(agent):
			return true
	return false
