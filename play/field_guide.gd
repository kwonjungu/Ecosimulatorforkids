# file: play/field_guide.gd
extends RefCounted

func pages(entries: Dictionary, data: Dictionary, minute: int, sketches: Dictionary) -> Array:
	var result: Array = []
	if entries.is_empty():
		return result
	var animals_var: Variant = data.get("animals")
	if typeof(animals_var) != TYPE_ARRAY:
		return result
	var animals_by_id: Dictionary = {}
	var animal_rows: Array = animals_var
	for animal_row in animal_rows:
		if typeof(animal_row) != TYPE_DICTIONARY:
			continue
		var animal_id: Variant = animal_row.get("id")
		if typeof(animal_id) != TYPE_STRING:
			continue
		animals_by_id[animal_id] = animal_row
	var plants_by_id: Dictionary = {}
	var plants_var: Variant = data.get("plants")
	if typeof(plants_var) == TYPE_ARRAY:
		var plant_rows: Array = plants_var
		for plant_row in plant_rows:
			if typeof(plant_row) != TYPE_DICTIONARY:
				continue
			var plant_id: Variant = plant_row.get("id")
			if typeof(plant_id) != TYPE_STRING:
				continue
			plants_by_id[plant_id] = plant_row
	var hour: float = float(posmod(minute, 1440)) / 60.0
	var ids: Array = entries.keys()
	ids.reverse()
	var times: Dictionary = {}
	for key in ids:
		var record: Variant = entries[key]
		times[key] = int(record.get("last_minute", 0)) if record is Dictionary else 0
	var ordered: Array = []
	for key in ids:
		var index: int = 0
		while index < ordered.size() and times[ordered[index]] >= times[key]:
			index += 1
		ordered.insert(index, key)
	for id in ordered:
		if not animals_by_id.has(id):
			continue
		var animal: Dictionary = animals_by_id[id]
		var entry: Variant = entries[id]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var species_name: String = id
		var name_value: Variant = animal.get("name")
		if typeof(name_value) == TYPE_STRING and name_value != "":
			species_name = name_value
		var count: int = _count_value(entry.get("count"))
		var hours_value: Variant = animal.get("active_hours")
		var status_text: String = "지금 활동 중" if _is_active_at(hours_value, hour) else "지금 쉬는 중"
		var head_text: String = "%s(%s) %d회" % [species_name, id, count]
		var activity_text: String = _activity_phrase(hours_value)
		var diet_text: String = _ids_phrase("먹이 ", "먹이 없음", animal.get("diet"), animals_by_id, plants_by_id)
		var predator_text: String = _ids_phrase("천적 ", "천적 없음", animal.get("predators"), animals_by_id, plants_by_id)
		var sentence: String = head_text + " · " + status_text + " · " + activity_text + " · " + diet_text + " · " + predator_text
		var unknown: Array = [] if sketches.has(id) and sketches.get(id) != null else ["스케치"]
		var page: Dictionary = {"page": 5 + result.size(), "sketch": id, "sentence": sentence, "unknown": unknown}
		result.append(page)
	return result

func _count_value(value: Variant) -> int:
	var number: int = 0
	if typeof(value) == TYPE_INT:
		number = value
	elif typeof(value) == TYPE_FLOAT and is_finite(value) and floor(value) == value:
		number = int(value)
	if number < 0:
		number = 0
	return number

func _is_number(value: Variant) -> bool:
	var kind: int = typeof(value)
	if kind == TYPE_INT:
		return true
	if kind == TYPE_FLOAT:
		return is_finite(value)
	return false

func _index_name(index: Dictionary, id: String) -> String:
	var row: Variant = index.get(id)
	if typeof(row) != TYPE_DICTIONARY:
		return ""
	var row_name: Variant = row.get("name")
	if typeof(row_name) == TYPE_STRING and row_name != "":
		return row_name
	return ""

func _name_of(id: String, animals_by_id: Dictionary, plants_by_id: Dictionary) -> String:
	var found: String = _index_name(plants_by_id, id)
	if found != "":
		return found
	found = _index_name(animals_by_id, id)
	if found != "":
		return found
	if id == "DETRITUS":
		return "유기물"
	return id

func _activity_phrase(hours: Variant) -> String:
	if typeof(hours) != TYPE_ARRAY:
		return "활동 없음"
	var text: String = ""
	var first: bool = true
	for span in hours:
		if typeof(span) != TYPE_ARRAY or span.size() < 2:
			continue
		var start_value: Variant = span[0]
		var end_value: Variant = span[1]
		if not (_is_number(start_value) and _is_number(end_value)):
			continue
		if first:
			first = false
		else:
			text += ","
		text += "%02d~%02d시" % [int(start_value), int(end_value)]
	if first:
		return "활동 없음"
	return "활동 " + text

func _is_active_at(hours: Variant, hour: float) -> bool:
	if typeof(hours) != TYPE_ARRAY:
		return false
	for span in hours:
		if typeof(span) != TYPE_ARRAY or span.size() < 2:
			continue
		var start_value: Variant = span[0]
		var end_value: Variant = span[1]
		if not (_is_number(start_value) and _is_number(end_value)):
			continue
		if start_value <= hour and hour < end_value:
			return true
	return false

func _ids_phrase(prefix: String, empty_text: String, ids: Variant, animals_by_id: Dictionary, plants_by_id: Dictionary) -> String:
	if typeof(ids) != TYPE_ARRAY:
		return empty_text
	var text: String = ""
	var lead: bool = true
	for item in ids:
		if typeof(item) != TYPE_STRING:
			continue
		if lead:
			lead = false
		else:
			text += ", "
		text += "%s(%s)" % [_name_of(item, animals_by_id, plants_by_id), item]
	if lead:
		return empty_text
	return prefix + text
