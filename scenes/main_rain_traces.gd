# file: scenes/main_rain_traces.gd
extends RefCounted

const Grid := preload("res://core/grid.gd")
const META_LAST_MINUTE: String = "rain_trace_minute"
const META_FALLBACK_LOG: String = "log"


func record(host: Variant) -> Dictionary:
	if host == null or not (host is Object):
		return {"ok": false}
	var host_obj: Object = host as Object
	if not is_instance_valid(host_obj):
		return {"ok": false}
	var sim_v: Variant = host_obj.get("_sim")
	var player_v: Variant = host_obj.get("_player")
	var world_v: Variant = host_obj.get("_world")
	if not (sim_v is Object) or not (player_v is Object) or not (world_v is Object):
		return {"ok": false}
	var sim_obj: Object = sim_v as Object
	var player_obj: Object = player_v as Object
	var world_obj: Object = world_v as Object
	if not is_instance_valid(sim_obj) or not is_instance_valid(player_obj) or not is_instance_valid(world_obj):
		return {"ok": false}
	if not sim_obj.has_method("get_weather") or not sim_obj.has_method("get_total_minutes"):
		return {"ok": false}
	if not world_obj.has_method("height_at"):
		return {"ok": false}
	var ppos_v: Variant = player_obj.get("position")
	if not (ppos_v is Vector3):
		return {"ok": false}
	var ppos: Vector3 = ppos_v as Vector3
	if not ppos.is_finite():
		return {"ok": false}
	var log_obj: Object = _resolve_trace_log(host_obj, sim_obj)
	if log_obj == null:
		return {"ok": false}
	var minute_v: Variant = sim_obj.call("get_total_minutes")
	var minute_type: int = typeof(minute_v)
	if minute_type != TYPE_INT and minute_type != TYPE_FLOAT:
		return {"ok": false}
	if minute_type == TYPE_FLOAT and not is_finite(float(minute_v)):
		return {"ok": false}
	var minute: int = int(minute_v)
	if minute < 0:
		return {"ok": false}
	var weather_v: Variant = sim_obj.call("get_weather")
	if not _is_raining(weather_v):
		return {"ok": true, "recorded": 0, "minute": minute}
	var last_minute: int = _read_last_minute(host_obj)
	if minute == last_minute:
		return {"ok": true, "recorded": 0, "minute": minute}
	var recorded: int = _record_around_player(log_obj, world_obj, ppos, minute)
	host_obj.set_meta(META_LAST_MINUTE, minute)
	return {"ok": true, "recorded": recorded, "minute": minute}


func _resolve_trace_log(host_obj: Object, sim_obj: Object) -> Object:
	if sim_obj.has_method("get_trace_log"):
		var sim_log: Variant = sim_obj.call("get_trace_log")
		if _is_usable_log(sim_log):
			return sim_log as Object
	if host_obj.has_meta(META_FALLBACK_LOG):
		var meta_log: Variant = host_obj.get_meta(META_FALLBACK_LOG)
		if _is_usable_log(meta_log):
			return meta_log as Object
	return null


func _is_usable_log(value: Variant) -> bool:
	if value == null or not (value is Object):
		return false
	if not is_instance_valid(value):
		return false
	return (value as Object).has_method("record")


func _is_raining(weather_v: Variant) -> bool:
	if not (weather_v is Dictionary):
		return false
	var weather: Dictionary = weather_v as Dictionary
	if str(weather.get("kind", "")) != "RAIN":
		return false
	var rain_v: Variant = weather.get("rain_mm_h", 0.0)
	var rain_type: int = typeof(rain_v)
	if rain_type != TYPE_FLOAT and rain_type != TYPE_INT:
		return false
	var rain_mm_h: float = float(rain_v)
	return is_finite(rain_mm_h) and rain_mm_h > 0.0


func _read_last_minute(host_obj: Object) -> int:
	if not host_obj.has_meta(META_LAST_MINUTE):
		return -1
	var last_v: Variant = host_obj.get_meta(META_LAST_MINUTE)
	var last_type: int = typeof(last_v)
	if last_type == TYPE_INT:
		return int(last_v)
	if last_type == TYPE_FLOAT and is_finite(float(last_v)):
		return int(last_v)
	return -1


func _record_around_player(log_obj: Object, world_obj: Object, ppos: Vector3, minute: int) -> int:
	var base: Vector2i = Grid.world_to_cell(Vector2(ppos.x, ppos.z))
	if Grid.cell_id(base) < 0:
		return 0
	var rained: Dictionary = _rained_cells(log_obj, minute)
	var recorded: int = 0
	for dy: int in range(-1, 2):
		for dx: int in range(-1, 2):
			var cell: Vector2i = Vector2i(base.x + dx, base.y + dy)
			var cid: int = Grid.cell_id(cell)
			if cid < 0 or rained.has(cid):
				continue
			var center: Vector2 = Grid.cell_center(cell)
			if not center.is_finite():
				continue
			var y_v: Variant = world_obj.call("height_at", center)
			var y_type: int = typeof(y_v)
			if y_type != TYPE_FLOAT and y_type != TYPE_INT:
				continue
			var y: float = float(y_v)
			if not is_finite(y):
				continue
			var pos: Vector3 = Vector3(center.x, y, center.y)
			var ok_v: Variant = log_obj.call("record", "rain", "", cid, minute, pos)
			if typeof(ok_v) == TYPE_BOOL and bool(ok_v):
				recorded += 1
	return recorded

## 60분 안에 비를 이미 적은 칸. 매분 같은 칸을 적으면 512행 한도를 넘고 씻김이 겹쳐 쌓인다
func _rained_cells(log_obj: Object, minute: int) -> Dictionary:
	if log_obj.has_method("rained_cells"):
		return log_obj.call("rained_cells", minute)  # 512줄의 목록을 만들지 않는다
	var out: Dictionary = {}
	if not log_obj.has_method("events"):
		return out
	for row: Variant in log_obj.call("events"):
		if row is Dictionary and str(row.get("kind", "")) == "rain":
			var age: int = minute - int(row.get("minute", -1))
			if age >= 0 and age < 60:
				out[int(row.get("cell", -1))] = true
	return out
