# file: ecology/agents.gd
extends RefCounted

const STATE_REST := "REST"
const STATE_WANDER := "WANDER"
const STATE_GRAZE := "GRAZE"
const STATE_CHASE := "CHASE"
const STATE_FLEE := "FLEE"
const STATE_RETURN := "RETURN"
const EAT_RANGE_M := 2.0
const THREAT_RANGE_M := 24.0
const HOME_RANGE_M := 80.0
const SENSE_RANGE_M := 40.0
const HUNGER_THRESHOLD := 0.4
const REST_STAMINA_LOW := 0.2


static func _num(value: Variant, fallback: float) -> float:
	if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
		var f: float = float(value)
		if is_finite(f):
			return f
	return fallback


static func _vec(value: Variant, fallback: Vector2) -> Vector2:
	if typeof(value) == TYPE_VECTOR2:
		return value
	return fallback


static func _bool(value: Variant, fallback: bool) -> bool:
	if typeof(value) == TYPE_BOOL:
		return value
	return fallback


static func _str(value: Variant, fallback: String) -> String:
	if typeof(value) == TYPE_STRING:
		return value
	return fallback


static func _range_value(value: Variant, fallback: float) -> float:
	var f: float = _num(value, fallback)
	return maxf(0.0, f)


static func decide(agent: Dictionary, food_sources: Array, threats: Array, grid: Dictionary) -> Dictionary:
	var pos: Vector2 = _vec(agent.get("position", Vector2.ZERO), Vector2.ZERO)
	var home: Vector2 = _vec(agent.get("home", pos), pos)
	var speed: float = _num(agent.get("speed_mps", 3.0), 3.0)
	if not is_finite(speed) or speed < 0.0:
		speed = 0.0
	var hunger: float = clampf(_num(agent.get("hunger", 0.0), 0.0), 0.0, 1.0)
	var stamina: float = clampf(_num(agent.get("stamina", 1.0), 1.0), 0.0, 1.0)
	var is_predator: bool = _bool(agent.get("is_predator", false), false)
	var is_active: bool = _bool(agent.get("is_active_hour", true), true)
	var eat_range: float = _range_value(agent.get("eat_range_m", EAT_RANGE_M), EAT_RANGE_M)
	var threat_range: float = _range_value(agent.get("threat_range_m", THREAT_RANGE_M), THREAT_RANGE_M)
	var sense_range: float = _range_value(agent.get("sense_range_m", SENSE_RANGE_M), SENSE_RANGE_M)
	var home_range: float = _range_value(agent.get("home_range_m", HOME_RANGE_M), HOME_RANGE_M)
	var wander_target: Vector2 = _vec(agent.get("wander_target", pos), pos)

	var best_threat_pos: Vector2 = Vector2.ZERO
	var best_threat_id: Variant = null
	var best_threat_dist: float = -1.0
	for entry: Variant in threats:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var threat: Dictionary = entry
		var tpos: Vector2 = _vec(threat.get("position", Vector2.ZERO), Vector2.ZERO)
		var d: float = pos.distance_to(tpos)
		if d > threat_range:
			continue
		if best_threat_dist < 0.0 or d < best_threat_dist or (d == best_threat_dist and (tpos.x < best_threat_pos.x or (tpos.x == best_threat_pos.x and tpos.y < best_threat_pos.y))):
			best_threat_dist = d
			best_threat_pos = tpos
			best_threat_id = threat.get("id", null)
	if best_threat_dist >= 0.0:
		var dir: Vector2 = Vector2(1.0, 0.0)
		if best_threat_dist > 0.0:
			dir = (pos - best_threat_pos) / best_threat_dist
		dir = dir.rotated(sin(pos.x * 0.35 + pos.y * 0.23 + best_threat_pos.x * 0.11) * 0.45)
		var target: Vector2 = pos + dir * threat_range
		return {
			"action": STATE_FLEE,
			"target": target,
			"target_id": best_threat_id,
			"can_eat": false,
			"distance_to_target": pos.distance_to(target),
		}

	if not is_active or stamina <= REST_STAMINA_LOW:
		return {
			"action": STATE_REST,
			"target": pos,
			"target_id": null,
			"can_eat": false,
			"distance_to_target": 0.0,
		}

	if hunger >= HUNGER_THRESHOLD:
		var best_food_pos: Vector2 = Vector2.ZERO
		var best_food_id: Variant = null
		var best_food_dist: float = -1.0
		var best_food_kind: String = ""
		for entry: Variant in food_sources:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			var food: Dictionary = entry
			var amount: float = _num(food.get("amount", 1.0), 1.0)
			if amount <= 0.0:
				continue
			var fpos: Vector2 = _vec(food.get("position", Vector2.ZERO), Vector2.ZERO)
			var d: float = pos.distance_to(fpos)
			if d > sense_range:
				continue
			if best_food_dist < 0.0 or d < best_food_dist or (d == best_food_dist and (fpos.x < best_food_pos.x or (fpos.x == best_food_pos.x and fpos.y < best_food_pos.y))):
				best_food_dist = d
				best_food_pos = fpos
				best_food_id = food.get("id", null)
				best_food_kind = _str(food.get("kind", ""), "")
		if best_food_dist >= 0.0:
			var action: String = STATE_CHASE if (is_predator or best_food_kind == "prey") else STATE_GRAZE
			return {
				"action": action,
				"target": best_food_pos,
				"target_id": best_food_id,
				"can_eat": best_food_dist <= eat_range,
				"distance_to_target": best_food_dist,
			}

	if pos.distance_to(home) > home_range:
		return {
			"action": STATE_RETURN,
			"target": home,
			"target_id": null,
			"can_eat": false,
			"distance_to_target": pos.distance_to(home),
		}

	return {
		"action": STATE_WANDER,
		"target": wander_target,
		"target_id": null,
		"can_eat": false,
		"distance_to_target": pos.distance_to(wander_target),
	}

static func _is_blocked(p: Vector2, grid: Dictionary) -> bool:
	var passable: Variant = grid.get("passable", PackedByteArray())
	if typeof(passable) != TYPE_PACKED_BYTE_ARRAY:
		return false
	var arr: PackedByteArray = passable
	if arr.is_empty():
		return false
	var width: int = int(_num(grid.get("width", 128.0), 128.0))
	if width <= 0:
		return true
	var cell_size: float = _num(grid.get("cell_size", 16.0), 16.0)
	if cell_size <= 0.0:
		return true
	var origin: Vector2 = _vec(grid.get("origin", Vector2(-1024.0, -1024.0)), Vector2(-1024.0, -1024.0))
	var cx: int = floori((p.x - origin.x) / cell_size)
	var cy: int = floori((p.y - origin.y) / cell_size)
	if cx < 0 or cy < 0 or cx >= width:
		return true
	var idx: int = cy * width + cx
	if idx < 0 or idx >= arr.size():
		return true
	return arr[idx] == 0


static func advance(agent: Dictionary, decision: Dictionary, dt: float, grid: Dictionary) -> Dictionary:
	var pos: Vector2 = _vec(agent.get("position", Vector2.ZERO), Vector2.ZERO)
	var hunger: float = clampf(_num(agent.get("hunger", 0.0), 0.0), 0.0, 1.0)
	var stamina: float = clampf(_num(agent.get("stamina", 1.0), 1.0), 0.0, 1.0)
	var speed: float = _num(agent.get("speed_mps", 3.0), 3.0)
	if not is_finite(speed) or speed < 0.0:
		speed = 0.0
	var eat_range: float = _range_value(agent.get("eat_range_m", EAT_RANGE_M), EAT_RANGE_M)
	var action: String = _str(decision.get("action", STATE_WANDER), STATE_WANDER)
	var target: Vector2 = _vec(decision.get("target", pos), pos)

	var result: Dictionary = agent.duplicate()
	result["action"] = action
	result["moved_distance"] = 0.0
	result["ate"] = false

	if not is_finite(dt) or dt <= 0.0:
		return result

	if action == STATE_REST:
		stamina = clampf(stamina + 0.15 * dt, 0.0, 1.0)
		result["position"] = pos
		result["hunger"] = hunger
		result["stamina"] = stamina
		return result

	var at_food: bool = (action == STATE_GRAZE or action == STATE_CHASE) and pos.distance_to(target) <= eat_range
	var max_dist: float = maxf(0.0, speed) * dt
	var new_pos: Vector2 = pos
	var moved: float = 0.0
	var to_target: Vector2 = target - pos
	var dist_to_target: float = to_target.length()
	if not at_food and max_dist > 0.0 and dist_to_target > 0.0:
		var step: float = minf(max_dist, dist_to_target)
		var dir: Vector2 = to_target / dist_to_target
		var cand: Vector2 = pos + dir * step
		var mid: Vector2 = pos + dir * (step * 0.5)
		if not _is_blocked(cand, grid) and not _is_blocked(mid, grid):
			new_pos = cand
		else:
			var slide_x: Vector2 = Vector2(cand.x, pos.y)
			var slide_y: Vector2 = Vector2(pos.x, cand.y)
			if not _is_blocked(slide_x, grid):
				new_pos = slide_x
			elif not _is_blocked(slide_y, grid):
				new_pos = slide_y
			else:
				new_pos = pos
		moved = pos.distance_to(new_pos)
		if moved > max_dist:
			moved = max_dist
			new_pos = pos + dir * max_dist

	var ate: bool = false
	if (action == STATE_GRAZE or action == STATE_CHASE) and new_pos.distance_to(target) <= eat_range:
		ate = true
		hunger = maxf(0.0, hunger - 0.35)

	if action == STATE_FLEE:
		stamina = clampf(stamina - 0.08 * dt, 0.0, 1.0)
	else:
		stamina = clampf(stamina - 0.02 * dt, 0.0, 1.0)

	result["position"] = new_pos
	result["hunger"] = hunger
	result["stamina"] = stamina
	result["moved_distance"] = moved
	result["ate"] = ate
	return result

