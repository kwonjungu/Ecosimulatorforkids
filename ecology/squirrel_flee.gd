# file: ecology/squirrel_flee.gd
extends RefCounted

const Grid := preload("res://core/grid.gd")

static func notice_distance(player_speed_mps: float, wind_toward_mps: float) -> float:
	var speed: float = player_speed_mps
	if not is_finite(speed) or speed < 0.0:
		speed = 0.0
	var wind: float = wind_toward_mps
	if not is_finite(wind) or wind < 0.0:
		wind = 0.0
	return clampf(2.0 + 0.55 * maxf(0.0, speed) + 0.70 * maxf(0.0, wind), 2.0, 12.0)

static func wind_toward_mps(player_pos: Vector2, animal_pos: Vector2, wind_dir: Vector2, wind_mps: float) -> float:
	if not player_pos.is_finite() or not animal_pos.is_finite() or not wind_dir.is_finite():
		return 0.0
	if not is_finite(wind_mps) or wind_mps <= 0.0:
		return 0.0
	if player_pos.distance_squared_to(animal_pos) <= 0.0:
		return 0.0
	if wind_dir.length_squared() <= 0.0:
		return 0.0
	var to_animal: Vector2 = (animal_pos - player_pos).normalized()
	var wind: Vector2 = wind_dir.normalized() * wind_mps
	return wind.dot(to_animal)

static func _is_finite_vector2(value: Variant) -> bool:
	if typeof(value) != TYPE_VECTOR2:
		return false
	var v: Vector2 = value
	return v.is_finite()

static func _is_finite_number(value: Variant) -> bool:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return false
	return is_finite(float(value))

static func try_flee(day: RefCounted, log: RefCounted, ctx: Dictionary) -> Dictionary:
	if day == null or log == null:
		return {"ok": false}
	if not day.has_method("step") or not day.has_method("_is_active") or not log.has_method("record"):
		return {"ok": false}
	if ctx.is_empty():
		return {"ok": false}
	var required: Array[String] = ["minute", "player_pos", "from_pos", "to_pos", "ground_y", "player_speed_mps", "wind_dir", "wind_mps"]
	for key: String in required:
		if not ctx.has(key):
			return {"ok": false}
	var minute_value: Variant = ctx["minute"]
	if typeof(minute_value) != TYPE_INT:
		return {"ok": false}
	var minute: int = int(minute_value)
	if minute < 0:
		return {"ok": false}
	if not _is_finite_vector2(ctx["player_pos"]):
		return {"ok": false}
	if not _is_finite_vector2(ctx["from_pos"]):
		return {"ok": false}
	if not _is_finite_vector2(ctx["to_pos"]):
		return {"ok": false}
	if not _is_finite_vector2(ctx["wind_dir"]):
		return {"ok": false}
	if not _is_finite_number(ctx["ground_y"]):
		return {"ok": false}
	if not _is_finite_number(ctx["player_speed_mps"]):
		return {"ok": false}
	if not _is_finite_number(ctx["wind_mps"]):
		return {"ok": false}
	var actor_id: int = -1
	if ctx.has("actor_id"):
		var actor_value: Variant = ctx["actor_id"]
		if typeof(actor_value) != TYPE_INT:
			return {"ok": false}
		actor_id = int(actor_value)
		if actor_id < -1:
			return {"ok": false}
	var player_pos: Vector2 = ctx["player_pos"]
	var from_pos: Vector2 = ctx["from_pos"]
	var to_pos: Vector2 = ctx["to_pos"]
	var ground_y: float = float(ctx["ground_y"])
	var player_speed: float = float(ctx["player_speed_mps"])
	var wind_dir: Vector2 = ctx["wind_dir"]
	var wind_speed: float = float(ctx["wind_mps"])
	var distance: float = player_pos.distance_to(to_pos)
	var push: float = wind_toward_mps(player_pos, to_pos, wind_dir, maxf(0.0, wind_speed))
	var notice: float = notice_distance(player_speed, push)
	if not bool(day.call("_is_active", minute)) or distance > notice:
		return {"ok": true, "flee": false, "distance_m": distance, "notice_m": notice, "wind_toward_mps": push}
	var cell: int = Grid.cell_id(Grid.world_to_cell(to_pos))
	if cell < 0:
		return {"ok": false}
	var traced: bool = false
	if from_pos.distance_squared_to(to_pos) > 0.0:
		var recorded: bool = bool(log.call("record", "move", "A06", cell, minute, Vector3(to_pos.x, ground_y, to_pos.y), to_pos - from_pos, Vector3.UP, actor_id))
		if not recorded:
			return {"ok": false}
		traced = true
	day.set("_state", "flee")
	day.set("_last_threat", minute)
	return {"ok": true, "flee": true, "state": "flee", "kind": "move", "species_id": "A06", "plant_id": "P03", "loss": 0.0, "distance_m": distance, "notice_m": notice, "wind_toward_mps": push, "traced": traced}
