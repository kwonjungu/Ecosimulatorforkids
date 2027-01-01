# file: core/sim_signals.gd
extends RefCounted

const DEFAULT_RAIN_MM_H: float = 5.0
const TIDE_EPSILON: float = 0.0001


static func inventory_delta(kind: String, amount: int) -> int:
	if kind == "plant" or kind == "release":
		return -amount
	return amount


static func normalize_rain_mm_h(rain_mm_h: float) -> float:
	if not is_finite(rain_mm_h) or rain_mm_h <= 0.0:
		return DEFAULT_RAIN_MM_H
	return rain_mm_h


static func should_emit_tide(prev_tide: float, current_tide: float) -> bool:
	return absf(current_tide - prev_tide) > TIDE_EPSILON


## 시간을 되돌리면 밤송꼬리의 상태, 허기, 먹이 캐시에 남은 미래 시각을 지금으로 당긴다
static func rewind_agents(squirrel: Dictionary, minute: int) -> void:
	for name: String in ["agents", "appetites"]:
		var table: Variant = squirrel.get(name, null)
		if not table is Dictionary:
			continue
		for entry: Variant in (table as Dictionary).values():
			if not entry is Dictionary:
				continue
			if name == "agents" and int(entry.get("minute", -1)) > minute:  # 앞날의 자리에서 이어지는 가짜 발자국을 막는다
				entry.erase("day")
				entry.erase("pos")
				entry["elapsed"] = 0.0
			for key: String in ["minute", "state_since", "last_threat"]:
				if (entry as Dictionary).has(key) and int(entry[key]) > minute:
					entry[key] = maxi(0, minute - 1) if name == "agents" else minute
					if name == "agents": (entry as Dictionary).erase("day")
	var food: Variant = squirrel.get("food_minute", null)
	if food is Dictionary:
		for id: Variant in (food as Dictionary).keys():
			food[id] = mini(int(food[id]), minute)
	if squirrel.has("turn_minute"):
		squirrel["turn_minute"] = mini(int(squirrel["turn_minute"]), minute)

static func rewind_trace_log(squirrel: Dictionary, minute: int) -> bool:
	if minute < 0 or not squirrel.has("log"):
		return false
	var log_v: Variant = squirrel["log"]
	if not (log_v is RefCounted):
		return false
	var log_obj: RefCounted = log_v as RefCounted
	if not log_obj.has_method("get_state") or not log_obj.has_method("restore"):
		return false
	var state_v: Variant = log_obj.call("get_state")
	if not (state_v is Dictionary):
		return false
	var state: Dictionary = state_v as Dictionary
	if not state.has("now") or not state.has("rows"):
		return false
	var now_v: Variant = state["now"]
	if (typeof(now_v) != TYPE_INT and typeof(now_v) != TYPE_FLOAT) or not is_finite(float(now_v)):
		return false
	if int(now_v) <= minute:
		return false
	var rows_v: Variant = state["rows"]
	if not (rows_v is Array):
		return false
	var kept: Array = []
	for row_v: Variant in rows_v as Array:
		if not (row_v is Dictionary):
			continue
		var row: Dictionary = row_v as Dictionary
		if not row.has("minute"):
			continue
		var rm_v: Variant = row["minute"]
		if (typeof(rm_v) != TYPE_INT and typeof(rm_v) != TYPE_FLOAT) or not is_finite(float(rm_v)):
			continue
		var rm: int = int(rm_v)
		if rm >= 0 and rm <= minute:
			kept.append(row)
	return bool(log_obj.call("restore", {"now": minute, "rows": kept, "rained": state.get("rained", [])}))  # 밀려난 비도 남긴다. 앞날의 것은 restore 가 뺀다
