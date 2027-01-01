extends RefCounted
# 그리는 물에서 가장 가까운 바다와 민물까지의 거리. 16m 물 칸이 아니라 지금 보이는 물(새 강 포함)을 잰다.

const RINGS: Array = [0.0, 2.0, 5.0, 9.0, 14.0, 20.0, 27.0, 34.0, 40.0]
const DIRS := 12
const FAR := 120.0

static var _key: Array = []
static var _out: Dictionary = {}


## {"sea_m":, "fresh_m":, "still": 가장 가까운 민물이 호수나 석호(잔잔한 물)인가}
static func near(world: Object, xz: Vector2, minute: int, weather: Dictionary = {}) -> Dictionary:
	if not world.has_method("height_at"):
		return {}
	var key: Array = [world.get_instance_id(), Vector2i((xz / 2.0).floor()), minute / 30]
	if key == _key:
		return _out
	_key = key
	var sea: float = FAR
	var fresh: float = FAR
	var still: bool = false
	for reach: float in RINGS:
		for i: int in (1 if reach == 0.0 else DIRS):
			var at: Vector2 = xz + Vector2.from_angle(TAU * i / DIRS + reach) * reach
			var water: Dictionary = world.water_at(at, minute, weather)
			if float(water.get("depth", 0.0)) <= 0.02 or float(water.get("surface_y", 0.0)) - float(world.height_at(at)) <= 0.0:
				continue
			var kind: String = String(water.get("kind", ""))
			if kind == "OCEAN":
				sea = minf(sea, reach)
			elif reach < fresh:
				fresh = reach
				still = kind == "LAKE" or kind == "WETLAND"
		if sea < FAR and fresh < FAR:
			break
	_out = {"sea_m": sea, "fresh_m": fresh, "still": still}
	return _out
