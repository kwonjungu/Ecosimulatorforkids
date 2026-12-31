extends RefCounted

const Inventory := preload("res://player/inventory.gd")
const CODE_OK := "OK"
const CODE_INVALID_ACTION := "INVALID_ACTION"
const CODE_OUT_OF_RANGE := "OUT_OF_RANGE"
const CODE_MISSING_TOOL := "MISSING_TOOL"
const CODE_NOT_ENOUGH_RESOURCE := "NOT_ENOUGH_RESOURCE"
const CODE_MISSING_ITEM := "MISSING_ITEM"
const CODE_NO_SPACE := "NO_SPACE"
const CODE_INVALID_TARGET := "INVALID_TARGET"

static func default_tool_for(kind: String) -> String:
	if kind == "chop":
		return "axe"
	if kind == "fish":
		return "fishing_rod"
	if kind == "catch":
		return "bug_net"
	return ""

static func default_range_for(kind: String) -> float:
	if kind == "fish":
		return 12.0
	if kind == "catch":
		return 5.0
	if kind == "release":
		return 5.0
	return 4.0

static func _fail(code: String) -> Dictionary:
	return {"ok": false, "code": code, "amount": 0, "events": []}

static func _ok(amount: int, events: Array) -> Dictionary:
	return {"ok": true, "code": CODE_OK, "amount": amount, "events": events}

static func _is_number(v: Variant) -> bool:
	return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT

static func _as_int(v: Variant) -> int:
	# Integral numbers (including float 3.0 from JSON) become int; else -1.
	if typeof(v) == TYPE_INT:
		return v
	if typeof(v) == TYPE_FLOAT and is_finite(v) and float(v) == floorf(float(v)):
		return int(v)
	return -1

static func _as_float(v: Variant) -> float:
	if typeof(v) == TYPE_INT:
		return float(v)
	if typeof(v) == TYPE_FLOAT:
		return float(v)
	return NAN

static func _loose_int(v: Variant) -> int:
	var r: int = _as_int(v)
	return 0 if r < 0 else r

static func _clone_inv(inv: RefCounted) -> RefCounted:
	var clone: RefCounted = Inventory.new()
	clone.setup(inv.size, inv.limits)
	clone.restore(inv.get_state())
	return clone

static func try_action(action: Dictionary, inv: RefCounted, ecosystem: RefCounted, activation: RefCounted = null) -> Dictionary:
	if inv == null:
		return _fail(CODE_INVALID_ACTION)
	var kind_v: Variant = action.get("kind", "")
	if not (kind_v is String):
		return _fail(CODE_INVALID_ACTION)
	var kind: String = kind_v
	if kind not in ["gather", "chop", "fish", "catch", "release", "plant"]:
		return _fail(CODE_INVALID_ACTION)
	var item_v: Variant = action.get("item_id", "")
	if not (item_v is String) or item_v == "":
		return _fail(CODE_INVALID_ACTION)
	var item_id: String = item_v
	var amount: int = _as_int(action.get("amount", 1))
	if amount <= 0:
		return _fail(CODE_INVALID_ACTION)
	var distance: float = _as_float(action.get("distance", 0.0))
	if not is_finite(distance) or distance < 0.0:
		return _fail(CODE_INVALID_ACTION)
	var max_distance: float = default_range_for(kind)
	if action.has("max_distance"):
		max_distance = _as_float(action.get("max_distance"))
		if not is_finite(max_distance) or max_distance < 0.0:
			return _fail(CODE_INVALID_ACTION)
	var required_tool: String = default_tool_for(kind)
	if action.has("required_tool"):
		var rt_v: Variant = action.get("required_tool")
		if not (rt_v is String):
			return _fail(CODE_INVALID_ACTION)
		required_tool = rt_v
	var cell_id: int = _as_int(action.get("cell_id", -1))
	if cell_id < -1:
		return _fail(CODE_INVALID_ACTION)
	var species_v: Variant = action.get("species_id", "")
	if not (species_v is String):
		return _fail(CODE_INVALID_ACTION)
	var species_id: String = species_v
	var agent_id: int = _as_int(action.get("agent_id", 0))
	if agent_id < 0:
		return _fail(CODE_INVALID_ACTION)
	if distance > max_distance:
		return _fail(CODE_OUT_OF_RANGE)
	if required_tool != "" and inv.count_item(required_tool) < 1:
		return _fail(CODE_MISSING_TOOL)
	match kind:
		"gather", "chop":
			return _do_gather_chop(kind, item_id, amount, cell_id, action, inv)
		"fish":
			if agent_id <= 0:
				return _do_fish(item_id, amount, cell_id, species_id, action, inv, ecosystem)
			# 곁의 물고기는 개체로 깨어나 있다. 잡는 길은 반딧불이와 같다
			var caught: Dictionary = _do_catch(item_id, amount, cell_id, species_id, agent_id, inv, ecosystem, activation)
			if bool(caught.get("ok", false)):
				caught["events"][0]["type"] = "fish"
			return caught
		"catch":
			return _do_catch(item_id, amount, cell_id, species_id, agent_id, inv, ecosystem, activation)
		"release":
			return _do_release(item_id, amount, cell_id, species_id, inv, ecosystem)
		"plant":
			return _do_plant(item_id, amount, cell_id, species_id, inv)
	return _fail(CODE_INVALID_ACTION)

static func _do_gather_chop(kind: String, item_id: String, amount: int, cell_id: int, action: Dictionary, inv: RefCounted) -> Dictionary:
	var res_key_v: Variant = action.get("resource_key", item_id)
	if not (res_key_v is String):
		return _fail(CODE_INVALID_ACTION)
	var res_key: String = res_key_v
	if action.has("resources"):
		var res_v: Variant = action.get("resources")
		if not (res_v is Dictionary):
			return _fail(CODE_INVALID_ACTION)
		if _loose_int(res_v.get(res_key, 0)) < amount:
			return _fail(CODE_NOT_ENOUGH_RESOURCE)
	else:
		if _loose_int(action.get("available", amount)) < amount:
			return _fail(CODE_NOT_ENOUGH_RESOURCE)
	var clone: RefCounted = _clone_inv(inv)
	if clone.add_item(item_id, amount) != amount:
		return _fail(CODE_NO_SPACE)
	if action.has("resources"):
		var res_dict: Dictionary = action.get("resources")
		res_dict[res_key] = _loose_int(res_dict.get(res_key, 0)) - amount
	inv.add_item(item_id, amount)
	return _ok(amount, [{"type": kind, "item_id": item_id, "amount": amount, "cell_id": cell_id}])

static func _do_fish(item_id: String, amount: int, cell_id: int, species_id: String, _action: Dictionary, inv: RefCounted, ecosystem: RefCounted) -> Dictionary:
	if ecosystem == null or species_id == "":
		return _fail(CODE_INVALID_TARGET)
	if ecosystem.get_cell_count(cell_id, species_id) < amount:
		return _fail(CODE_NOT_ENOUGH_RESOURCE)
	var clone: RefCounted = _clone_inv(inv)
	if clone.add_item(item_id, amount) != amount:
		return _fail(CODE_NO_SPACE)
	ecosystem.consume(cell_id, species_id, amount)
	inv.add_item(item_id, amount)
	return _ok(amount, [{"type": "fish", "species_id": species_id, "item_id": item_id, "amount": amount, "cell_id": cell_id}])

static func _do_catch(item_id: String, amount: int, cell_id: int, species_id: String, agent_id: int, inv: RefCounted, ecosystem: RefCounted, activation: RefCounted) -> Dictionary:
	if agent_id > 0 and activation != null:
		if amount != 1:
			return _fail(CODE_INVALID_TARGET)
		if activation.is_captured(agent_id):
			return _fail(CODE_INVALID_TARGET)
		var found: bool = false
		for agent_v: Variant in activation.get_active_agents():
			if agent_v is Dictionary and int(agent_v.get("agent_id", 0)) == agent_id:
				found = true
				break
		if not found:
			return _fail(CODE_INVALID_TARGET)
		var clone: RefCounted = _clone_inv(inv)
		if clone.add_item(item_id, amount) != amount:
			return _fail(CODE_NO_SPACE)
		var res: Dictionary = activation.capture_agent(agent_id)
		if not bool(res.get("ok", false)):
			return _fail(CODE_INVALID_TARGET)
		inv.add_item(item_id, amount)
		return _ok(amount, [{"type": "catch", "species_id": species_id, "item_id": item_id, "amount": amount, "cell_id": cell_id, "agent_id": agent_id}])
	if ecosystem == null or species_id == "":
		return _fail(CODE_INVALID_TARGET)
	if ecosystem.get_cell_count(cell_id, species_id) < amount:
		return _fail(CODE_NOT_ENOUGH_RESOURCE)
	var clone2: RefCounted = _clone_inv(inv)
	if clone2.add_item(item_id, amount) != amount:
		return _fail(CODE_NO_SPACE)
	ecosystem.consume(cell_id, species_id, amount)
	inv.add_item(item_id, amount)
	return _ok(amount, [{"type": "catch", "species_id": species_id, "item_id": item_id, "amount": amount, "cell_id": cell_id, "agent_id": agent_id}])

static func _do_release(item_id: String, amount: int, cell_id: int, species_id: String, inv: RefCounted, ecosystem: RefCounted) -> Dictionary:
	if ecosystem == null or species_id == "" or not ecosystem.get_all_totals().has(species_id):
		return _fail(CODE_INVALID_TARGET)
	if inv.count_item(item_id) < amount:
		return _fail(CODE_MISSING_ITEM)
	var snapshot: Array = inv.get_state()
	inv.remove_item(item_id, amount)
	var added: int = ecosystem.add_animals(cell_id, species_id, amount, "release")
	if added != amount:
		inv.restore(snapshot)
		return _fail(CODE_INVALID_TARGET)
	return _ok(amount, [{"type": "release", "species_id": species_id, "item_id": item_id, "amount": amount, "cell_id": cell_id}])

static func _do_plant(item_id: String, amount: int, cell_id: int, species_id: String, inv: RefCounted) -> Dictionary:
	if inv.count_item(item_id) < amount:
		return _fail(CODE_MISSING_ITEM)
	if inv.remove_item(item_id, amount) != amount:
		return _fail(CODE_MISSING_ITEM)
	return _ok(amount, [{"type": "plant", "species_id": species_id, "item_id": item_id, "amount": amount, "cell_id": cell_id}])
