# file: data/catalog.gd
extends RefCounted

const HABITATS: Array[String] = ["BEACH", "ROCKY_SHORE", "ESTUARY", "MEADOW", "LOWLAND_FOREST", "RIDGE", "FRESHWATER"]
const PLANT_KINDS: Array[String] = ["tree", "shrub", "grass", "wetland", "flower", "moss", "seaweed"]
const LOCOMOTIONS: Array[String] = ["land", "water", "amphibious", "air"]
const ITEM_KINDS: Array[String] = ["material", "tool", "seed", "food", "crop", "fish", "insect", "facility", "sapling"]
const ITEM_SOURCES: Array[String] = ["gather", "craft", "chop", "fish", "catch", "farm"]

var _species: Dictionary = {}
var _items: Dictionary = {}
var _recipes: Dictionary = {}

func validate(data: Dictionary) -> Array[String]:
	var errors: Array[String] = []
	var sections: Dictionary = {}
	for key in ["plants", "animals", "items", "recipes"]:
		if not data.has(key):
			errors.append("missing key: " + key)
		elif typeof(data[key]) != TYPE_ARRAY:
			errors.append(key + " must be an Array")
		else:
			sections[key] = data[key]
	for key in sections.keys():
		for entry in sections[key]:
			if typeof(entry) != TYPE_DICTIONARY:
				errors.append(key + " entry must be a Dictionary")
	# Species basic checks.
	var seen_id: Dictionary = {}
	var seen_name: Dictionary = {}
	var seen_visual: Dictionary = {}
	var plant_ids: Dictionary = {}
	var animal_ids: Dictionary = {}
	var animal_by_id: Dictionary = {}
	if sections.has("plants"):
		for entry in sections["plants"]:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			_validate_species_common(entry, true, errors, seen_id, seen_name, seen_visual)
			if _is_string(entry.get("id", "")):
				plant_ids[entry["id"]] = true
			_validate_plant(entry, errors)
	if sections.has("animals"):
		for entry in sections["animals"]:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			_validate_species_common(entry, false, errors, seen_id, seen_name, seen_visual)
			if _is_string(entry.get("id", "")):
				animal_ids[entry["id"]] = true
				animal_by_id[entry["id"]] = entry
			_validate_animal(entry, errors)
	# Diet / predators checks.
	if sections.has("animals"):
		for entry in sections["animals"]:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			_validate_diet(entry, plant_ids, animal_ids, errors)
			_validate_predators(entry, animal_ids, errors)
		for entry in sections["animals"]:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			_validate_symmetry(entry, animal_by_id, errors)
		for entry in sections["animals"]:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			_validate_reachability(entry, animal_by_id, plant_ids, errors)
	# Items.
	var item_kinds: Dictionary = {}
	if sections.has("items"):
		for entry in sections["items"]:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			_validate_item(entry, plant_ids, animal_ids, errors, item_kinds)
	# Recipes.
	if sections.has("recipes"):
		_validate_recipes(sections["recipes"], item_kinds, errors)
	return errors

func load_data(data: Dictionary) -> Array[String]:
	var errors: Array[String] = validate(data)
	if not errors.is_empty():
		return errors
	var species: Dictionary = {}
	for entry in data["plants"]:
		species[entry["id"]] = entry.duplicate(true)
	for entry in data["animals"]:
		species[entry["id"]] = entry.duplicate(true)
	var items: Dictionary = {}
	for entry in data["items"]:
		items[entry["id"]] = entry.duplicate(true)
	var recipes: Dictionary = {}
	for entry in data["recipes"]:
		recipes[entry["id"]] = entry.duplicate(true)
	_species = species
	_items = items
	_recipes = recipes
	return []

func get_species(id: String) -> Dictionary:
	if not _species.has(id):
		return {}
	return _species[id].duplicate(true)

func get_item(id: String) -> Dictionary:
	if not _items.has(id):
		return {}
	return _items[id].duplicate(true)

func get_recipe(id: String) -> Dictionary:
	if not _recipes.has(id):
		return {}
	return _recipes[id].duplicate(true)

func _is_string(v: Variant) -> bool:
	return typeof(v) == TYPE_STRING

func _is_int_value(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	if typeof(v) == TYPE_FLOAT:
		return is_finite(v) and v == floorf(v)
	return false

func _is_number_value(v: Variant) -> bool:
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		return is_finite(float(v))
	return false

func _to_int(v: Variant) -> int:
	return int(v)

func _is_visual_key(v: Variant) -> bool:
	if not _is_string(v) or v.is_empty():
		return false
	if v[0] < "a" or v[0] > "z":
		return false
	for i in range(1, v.length()):
		var c: String = v[i]
		if not ((c >= "a" and c <= "z") or (c >= "0" and c <= "9") or c == "_"):
			return false
	return true

func _valid_active_hours(v: Variant) -> bool:
	if typeof(v) != TYPE_ARRAY or v.is_empty():
		return false
	for interval in v:
		if typeof(interval) != TYPE_ARRAY or interval.size() != 2:
			return false
		if not _is_int_value(interval[0]) or not _is_int_value(interval[1]):
			return false
		var start: int = _to_int(interval[0])
		var end: int = _to_int(interval[1])
		if start < 0 or start >= end or end > 24:
			return false
	return true

func _valid_habitats(v: Variant) -> bool:
	if typeof(v) != TYPE_ARRAY or v.is_empty():
		return false
	var seen: Dictionary = {}
	for h in v:
		if not _is_string(h) or not HABITATS.has(h) or seen.has(h):
			return false
		seen[h] = true
	return true

func _validate_species_common(entry: Dictionary, is_plant: bool, errors: Array[String], seen_id: Dictionary, seen_name: Dictionary, seen_visual: Dictionary) -> void:
	var label: String = "plant" if is_plant else "animal"
	if not entry.has("id") or not _is_string(entry["id"]) or entry["id"].is_empty():
		errors.append(label + " id must be a non-empty String")
	elif seen_id.has(entry["id"]):
		errors.append("duplicate id: " + entry["id"])
	else:
		seen_id[entry["id"]] = true
	if not entry.has("name") or not _is_string(entry["name"]) or entry["name"].is_empty():
		errors.append(label + " name must be a non-empty String")
	elif seen_name.has(entry["name"]):
		errors.append("duplicate name: " + entry["name"])
	else:
		seen_name[entry["name"]] = true
	if not entry.has("visual_key") or not _is_visual_key(entry.get("visual_key", "")):
		errors.append(label + " visual_key is invalid")
	elif seen_visual.has(entry["visual_key"]):
		errors.append("duplicate visual_key: " + entry["visual_key"])
	else:
		seen_visual[entry["visual_key"]] = true
	if not entry.has("habitats") or not _valid_habitats(entry.get("habitats", [])):
		errors.append(label + " habitats are invalid")
	if not entry.has("capacity") or not _is_int_value(entry.get("capacity", 0)) or _to_int(entry.get("capacity", 0)) <= 0:
		errors.append(label + " capacity must be a positive integer")
	if not entry.has("active_hours") or not _valid_active_hours(entry.get("active_hours", [])):
		errors.append(label + " active_hours are invalid")

func _validate_plant(entry: Dictionary, errors: Array[String]) -> void:
	if not entry.has("kind") or not _is_string(entry.get("kind", "")) or not PLANT_KINDS.has(entry.get("kind", "")):
		errors.append("plant kind is invalid")
	if not entry.has("daily_growth_rate") or not _is_number_value(entry.get("daily_growth_rate", 0.0)) or float(entry.get("daily_growth_rate", 0.0)) <= 0.0 or float(entry.get("daily_growth_rate", 0.0)) > 1.0:
		errors.append("plant daily_growth_rate must be in (0, 1]")
	if not entry.has("daily_mortality") or not _is_number_value(entry.get("daily_mortality", -1.0)) or float(entry.get("daily_mortality", -1.0)) < 0.0 or float(entry.get("daily_mortality", -1.0)) >= 1.0:
		errors.append("plant daily_mortality must be in [0, 1)")
	if not entry.has("water_need") or not _is_number_value(entry.get("water_need", -1.0)) or float(entry.get("water_need", -1.0)) < 0.0 or float(entry.get("water_need", -1.0)) > 1.0:
		errors.append("plant water_need must be in [0, 1]")
	if not entry.has("height_range_m"):
		errors.append("plant height_range_m is required")
		return
	var hr: Variant = entry["height_range_m"]
	if typeof(hr) != TYPE_ARRAY or hr.size() != 2 or not _is_number_value(hr[0]) or not _is_number_value(hr[1]):
		errors.append("plant height_range_m must be [lo, hi] numbers")
		return
	var lo: float = float(hr[0])
	var hi: float = float(hr[1])
	if lo <= 0.0 or lo > hi:
		errors.append("plant height_range_m must satisfy 0 < lo <= hi")
		return
	if entry.get("kind", "") == "tree":
		if lo < 4.0 or hi > 14.0:
			errors.append("tree height_range_m must be within 4.0~14.0")
	elif lo < 0.05 or hi > 2.5:
		errors.append("non-tree height_range_m must be within 0.05~2.5")

func _validate_animal(entry: Dictionary, errors: Array[String]) -> void:
	if not entry.has("locomotion") or not _is_string(entry.get("locomotion", "")) or not LOCOMOTIONS.has(entry.get("locomotion", "")):
		errors.append("animal locomotion is invalid")
	if not entry.has("initial_population") or not _is_int_value(entry.get("initial_population", 0)) or _to_int(entry.get("initial_population", 0)) <= 0:
		errors.append("animal initial_population must be a positive integer")
	elif entry.has("capacity") and _is_int_value(entry.get("capacity", 0)) and _to_int(entry.get("capacity", 0)) < _to_int(entry["initial_population"]):
		errors.append("animal capacity must be >= initial_population")
	if not entry.has("daily_birth_rate") or not _is_number_value(entry.get("daily_birth_rate", 0.0)) or float(entry.get("daily_birth_rate", 0.0)) <= 0.0 or float(entry.get("daily_birth_rate", 0.0)) > 1.0:
		errors.append("animal daily_birth_rate must be in (0, 1]")
	if not entry.has("daily_mortality") or not _is_number_value(entry.get("daily_mortality", -1.0)) or float(entry.get("daily_mortality", -1.0)) < 0.0 or float(entry.get("daily_mortality", -1.0)) >= 1.0:
		errors.append("animal daily_mortality must be in [0, 1)")
	if not entry.has("food_per_day") or not _is_number_value(entry.get("food_per_day", 0.0)) or float(entry.get("food_per_day", 0.0)) <= 0.0:
		errors.append("animal food_per_day must be > 0")
	if not entry.has("speed_mps") or not _is_number_value(entry.get("speed_mps", 0.0)) or float(entry.get("speed_mps", 0.0)) <= 0.0:
		errors.append("animal speed_mps must be > 0")

func _validate_diet(entry: Dictionary, plant_ids: Dictionary, animal_ids: Dictionary, errors: Array[String]) -> void:
	if not entry.has("diet"):
		errors.append("animal diet is required")
		return
	var diet: Variant = entry["diet"]
	if typeof(diet) != TYPE_ARRAY or diet.is_empty():
		errors.append("animal diet must be a non-empty Array")
		return
	var seen: Dictionary = {}
	for d in diet:
		if not _is_string(d) or seen.has(d) or d == entry.get("id", ""):
			errors.append("animal diet entry is invalid: " + str(d))
		elif d != "DETRITUS" and not plant_ids.has(d) and not animal_ids.has(d):
			errors.append("animal diet references unknown id: " + d)
		else:
			seen[d] = true

func _validate_predators(entry: Dictionary, animal_ids: Dictionary, errors: Array[String]) -> void:
	if not entry.has("predators"):
		errors.append("animal predators is required")
		return
	var preds: Variant = entry["predators"]
	if typeof(preds) != TYPE_ARRAY:
		errors.append("animal predators must be an Array")
		return
	var seen: Dictionary = {}
	for p in preds:
		if not _is_string(p) or seen.has(p) or p == entry.get("id", "") or not animal_ids.has(p):
			errors.append("animal predators entry is invalid: " + str(p))
		else:
			seen[p] = true

func _validate_symmetry(entry: Dictionary, animal_by_id: Dictionary, errors: Array[String]) -> void:
	if not _is_string(entry.get("id", "")):
		return
	var my_id: String = entry["id"]
	if typeof(entry.get("predators", [])) == TYPE_ARRAY:
		for p in entry["predators"]:
			if _is_string(p) and animal_by_id.has(p) and typeof(animal_by_id[p].get("diet", [])) == TYPE_ARRAY and not animal_by_id[p]["diet"].has(my_id):
				errors.append("diet/predators mismatch: " + my_id + " lists " + p + " as predator but " + p + " does not eat " + my_id)
	if typeof(entry.get("diet", [])) == TYPE_ARRAY:
		for d in entry["diet"]:
			if _is_string(d) and animal_by_id.has(d) and typeof(animal_by_id[d].get("predators", [])) == TYPE_ARRAY and not animal_by_id[d]["predators"].has(my_id):
				errors.append("diet/predators mismatch: " + my_id + " eats " + d + " but " + d + " does not list " + my_id + " as predator")

func _validate_reachability(entry: Dictionary, animal_by_id: Dictionary, plant_ids: Dictionary, errors: Array[String]) -> void:
	if not _is_string(entry.get("id", "")) or typeof(entry.get("diet", [])) != TYPE_ARRAY:
		return
	var stack: Array = []
	stack.append_array(entry["diet"])
	var visited: Dictionary = {}
	var reached: bool = false
	while not stack.is_empty():
		var cur: Variant = stack.pop_back()
		if not _is_string(cur):
			continue
		if cur == "DETRITUS" or plant_ids.has(cur):
			reached = true
			break
		if animal_by_id.has(cur) and not visited.has(cur):
			visited[cur] = true
			if typeof(animal_by_id[cur].get("diet", [])) == TYPE_ARRAY:
				stack.append_array(animal_by_id[cur]["diet"])
	if not reached:
		errors.append("animal diet does not reach a plant or DETRITUS: " + entry["id"])

func _validate_item(entry: Dictionary, plant_ids: Dictionary, animal_ids: Dictionary, errors: Array[String], item_kinds: Dictionary) -> void:
	if not entry.has("id") or not _is_string(entry.get("id", "")) or entry.get("id", "").is_empty():
		errors.append("item id must be a non-empty String")
	elif item_kinds.has(entry["id"]):
		errors.append("duplicate item id: " + entry["id"])
	if not entry.has("name") or not _is_string(entry.get("name", "")) or entry.get("name", "").is_empty():
		errors.append("item name must be a non-empty String")
	if not entry.has("stack_limit") or not _is_int_value(entry.get("stack_limit", 0)) or _to_int(entry.get("stack_limit", 0)) < 1:
		errors.append("item stack_limit must be an integer >= 1")
	if not entry.has("kind") or not _is_string(entry.get("kind", "")) or not ITEM_KINDS.has(entry.get("kind", "")):
		errors.append("item kind is invalid")
	if not entry.has("source") or not _is_string(entry.get("source", "")) or not ITEM_SOURCES.has(entry.get("source", "")):
		errors.append("item source is invalid")
	if not entry.has("species_ref") or not _is_string(entry.get("species_ref", "")):
		errors.append("item species_ref must be a String")
	elif not entry["species_ref"].is_empty() and not plant_ids.has(entry["species_ref"]) and not animal_ids.has(entry["species_ref"]):
		errors.append("item species_ref references unknown species: " + entry["species_ref"])
	if _is_string(entry.get("id", "")):
		item_kinds[entry["id"]] = entry.get("kind", "")

func _validate_recipes(recipes: Array, item_kinds: Dictionary, errors: Array[String]) -> void:
	var seen_id: Dictionary = {}
	var seen_name: Dictionary = {}
	var adjacency: Dictionary = {}
	for entry in recipes:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		if not entry.has("id") or not _is_string(entry.get("id", "")) or entry.get("id", "").is_empty():
			errors.append("recipe id must be a non-empty String")
		elif seen_id.has(entry["id"]):
			errors.append("duplicate recipe id: " + entry["id"])
		else:
			seen_id[entry["id"]] = true
		if not entry.has("name") or not _is_string(entry.get("name", "")) or entry.get("name", "").is_empty():
			errors.append("recipe name must be a non-empty String")
		elif seen_name.has(entry["name"]):
			errors.append("duplicate recipe name: " + entry["name"])
		else:
			seen_name[entry["name"]] = true
		for field in ["inputs", "outputs"]:
			if not entry.has(field) or typeof(entry.get(field, {})) != TYPE_DICTIONARY or entry[field].is_empty():
				errors.append("recipe " + field + " must be a non-empty Dictionary")
				continue
			for k in entry[field].keys():
				if not _is_string(k) or not item_kinds.has(k) or not _is_int_value(entry[field][k]) or _to_int(entry[field][k]) < 1:
					errors.append("recipe " + field + " entry is invalid: " + str(k))
		if not entry.has("required_tools") or typeof(entry.get("required_tools", [])) != TYPE_ARRAY:
			errors.append("recipe required_tools must be an Array")
		else:
			var seen_tools: Dictionary = {}
			for t in entry["required_tools"]:
				if not _is_string(t) or seen_tools.has(t) or not item_kinds.has(t) or item_kinds.get(t, "") != "tool":
					errors.append("recipe required_tools entry is invalid: " + str(t))
				else:
					seen_tools[t] = true
		if typeof(entry.get("inputs", {})) == TYPE_DICTIONARY and typeof(entry.get("outputs", {})) == TYPE_DICTIONARY:
			for input_id in entry["inputs"].keys():
				if not _is_string(input_id) or not item_kinds.has(input_id):
					continue
				if not adjacency.has(input_id):
					adjacency[input_id] = []
				for output_id in entry["outputs"].keys():
					if _is_string(output_id) and item_kinds.has(output_id) and not adjacency[input_id].has(output_id):
						adjacency[input_id].append(output_id)
	var state: Dictionary = {}
	for node in adjacency.keys():
		if _has_cycle(node, adjacency, state):
			errors.append("recipe graph has a cycle")
			break

func _has_cycle(node: String, adjacency: Dictionary, state: Dictionary) -> bool:
	if state.get(node, 0) == 1:
		return true
	if state.get(node, 0) == 2:
		return false
	state[node] = 1
	if adjacency.has(node):
		for next_node in adjacency[node]:
			if _has_cycle(next_node, adjacency, state):
				return true
	state[node] = 2
	return false
