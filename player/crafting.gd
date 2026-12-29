extends RefCounted

const Inventory := preload("res://player/inventory.gd")
const CODE_OK := "OK"
const CODE_INVALID_RECIPE := "INVALID_RECIPE"
const CODE_INVALID_INVENTORY := "INVALID_INVENTORY"
const CODE_MISSING_TOOL := "MISSING_TOOL"
const CODE_MISSING_INPUT := "MISSING_INPUT"
const CODE_NO_SPACE := "NO_SPACE"


static func _amount_to_int(value: Variant) -> int:
	if typeof(value) == TYPE_INT:
		return value if value >= 1 else -1
	if typeof(value) == TYPE_FLOAT:
		if is_finite(value) and value >= 1.0 and value == floor(value):
			return int(value)
	return -1


static func _normalize_amounts(amounts: Variant) -> Dictionary:
	if typeof(amounts) != TYPE_DICTIONARY:
		return {}
	var source: Dictionary = amounts
	if source.is_empty():
		return {}
	var result: Dictionary = {}
	for key: Variant in source.keys():
		if typeof(key) != TYPE_STRING:
			return {}
		var amount: int = _amount_to_int(source[key])
		if amount < 1:
			return {}
		result[key] = amount
	return result


static func _check_recipe(recipe: Dictionary) -> Dictionary:
	if not recipe.has("inputs") or not recipe.has("outputs"):
		return {}
	var inputs: Dictionary = _normalize_amounts(recipe["inputs"])
	var outputs: Dictionary = _normalize_amounts(recipe["outputs"])
	if inputs.is_empty() or outputs.is_empty():
		return {}
	var tools: Array = []
	if recipe.has("required_tools"):
		var raw_tools: Variant = recipe["required_tools"]
		if typeof(raw_tools) != TYPE_ARRAY:
			return {}
		var seen: Dictionary = {}
		for tool: Variant in raw_tools:
			if typeof(tool) != TYPE_STRING or tool == "" or seen.has(tool):
				return {}
			seen[tool] = true
			tools.append(tool)
	return {"inputs": inputs, "outputs": outputs, "required_tools": tools}


static func _attempt(recipe: Dictionary, inv: RefCounted) -> Dictionary:
	var parsed: Dictionary = _check_recipe(recipe)
	if parsed.is_empty():
		return {"ok": false, "code": CODE_INVALID_RECIPE, "missing": {}, "tmp": null}
	var inv_obj: Inventory = inv as Inventory
	if inv_obj == null:
		return {"ok": false, "code": CODE_INVALID_INVENTORY, "missing": {}, "tmp": null}

	var inputs: Dictionary = parsed.get("inputs", {})
	var outputs: Dictionary = parsed.get("outputs", {})
	var tools: Array = parsed.get("required_tools", [])

	var missing_tools: Dictionary = {}
	for tool: String in tools:
		if inv_obj.count_item(tool) < 1:
			missing_tools[tool] = 1
	if not missing_tools.is_empty():
		return {"ok": false, "code": CODE_MISSING_TOOL, "missing": missing_tools, "tmp": null}

	var missing_inputs: Dictionary = {}
	for id: String in inputs.keys():
		var shortage: int = int(inputs[id]) - inv_obj.count_item(id)
		if shortage > 0:
			missing_inputs[id] = shortage
	if not missing_inputs.is_empty():
		return {"ok": false, "code": CODE_MISSING_INPUT, "missing": missing_inputs, "tmp": null}

	var tmp: Inventory = Inventory.new()
	tmp.setup(inv_obj.size, inv_obj.limits)
	if not tmp.restore(inv_obj.get_state()):
		return {"ok": false, "code": CODE_INVALID_INVENTORY, "missing": {}, "tmp": null}

	var input_keys: Array = inputs.keys()
	input_keys.sort()
	for id: String in input_keys:
		if tmp.remove_item(id, int(inputs[id])) != int(inputs[id]):
			return {"ok": false, "code": CODE_MISSING_INPUT, "missing": {id: int(inputs[id])}, "tmp": null}

	var output_keys: Array = outputs.keys()
	output_keys.sort()
	for id: String in output_keys:
		if tmp.add_item(id, int(outputs[id])) != int(outputs[id]):
			return {"ok": false, "code": CODE_NO_SPACE, "missing": {}, "tmp": null}

	return {"ok": true, "code": CODE_OK, "missing": {}, "tmp": tmp, "inputs": inputs, "outputs": outputs}


static func can_craft(recipe: Dictionary, inv: RefCounted) -> Dictionary:
	var result: Dictionary = _attempt(recipe, inv)
	return {"ok": bool(result.get("ok", false)), "code": String(result.get("code", CODE_INVALID_RECIPE)), "missing": result.get("missing", {})}


static func craft(recipe: Dictionary, inv: RefCounted) -> Dictionary:
	var result: Dictionary = _attempt(recipe, inv)
	var inv_obj: Inventory = inv as Inventory
	if not bool(result.get("ok", false)):
		var state: Array = []
		if inv_obj != null:
			state = inv_obj.get_state()
		return {
			"ok": false,
			"code": String(result.get("code", CODE_INVALID_RECIPE)),
			"state": state,
			"inputs_used": {},
			"outputs_added": {},
		}
	var tmp: Inventory = result.get("tmp", null) as Inventory
	inv_obj.restore(tmp.get_state())
	return {
		"ok": true,
		"code": CODE_OK,
		"state": inv_obj.get_state(),
		"inputs_used": (result.get("inputs", {}) as Dictionary).duplicate(),
		"outputs_added": (result.get("outputs", {}) as Dictionary).duplicate(),
	}
