# file: play/save_state.gd
extends RefCounted


func _validate_incident_state(state: Dictionary) -> bool:
	if not state.has("actor") or not state.has("name"):
		return false
	if not state.has("count") or not state.has("last"):
		return false
	if not state.has("solved") or not state.has("seen"):
		return false
	if typeof(state["actor"]) != TYPE_STRING:
		return false
	if typeof(state["name"]) != TYPE_STRING:
		return false
	if typeof(state["count"]) != TYPE_INT:
		return false
	if typeof(state["last"]) != TYPE_INT:
		return false
	if typeof(state["solved"]) != TYPE_BOOL:
		return false
	if typeof(state["seen"]) != TYPE_ARRAY:
		return false
	var seen: Array = state["seen"]
	for element in seen:
		if typeof(element) != TYPE_STRING:
			return false
		var text: String = element
		if text.is_empty():
			return false
	return true


func _incident_state_matches(state: Dictionary, expected: Dictionary) -> bool:
	if not _validate_incident_state(state):
		return false
	if state["actor"] != expected["actor"]:
		return false
	if state["name"] != expected["name"]:
		return false
	if state["count"] != expected["count"]:
		return false
	if state["last"] != expected["last"]:
		return false
	if state["solved"] != expected["solved"]:
		return false
	var seen_state: Array = state["seen"]
	var seen_expected: Array = expected["seen"]
	if seen_state.size() != seen_expected.size():
		return false
	for i in range(seen_state.size()):
		if seen_state[i] != seen_expected[i]:
			return false
	return true


func _restore_incident_state(incident: RefCounted, state: Dictionary) -> bool:
	var restore_result: Variant = incident.restore(state.duplicate(true))
	if typeof(restore_result) != TYPE_BOOL:
		return false
	var restored: bool = restore_result
	return restored


func _make_probe(incident: RefCounted) -> RefCounted:
	var script: Variant = incident.get_script()
	if script == null:
		return null
	if typeof(script) != TYPE_OBJECT:
		return null
	var probe: Variant = script.new()
	if typeof(probe) != TYPE_OBJECT:
		return null
	var probe_object: RefCounted = probe
	return probe_object


func _probe_incident_restore(incident: RefCounted, state: Dictionary) -> bool:
	var probe: RefCounted = _make_probe(incident)
	if probe == null:
		return false
	if not _restore_incident_state(probe, state):
		return false
	var current_state: Variant = probe.get_state()
	if typeof(current_state) != TYPE_DICTIONARY:
		return false
	var current_dict: Dictionary = current_state
	return _incident_state_matches(current_dict, state)


func pack(sim: RefCounted, incident: RefCounted, position: Vector3, yaw: float, pitch: float, later: PackedByteArray = PackedByteArray()) -> Dictionary:  # later: 시뮬레이션 글을 나중에 채울 때의 빈자리
	if sim == null or incident == null:
		return {"ok": false}
	if not position.is_finite() or not is_finite(yaw) or not is_finite(pitch):
		return {"ok": false}
	var bytes: PackedByteArray = sim.encode_save() if later.is_empty() else later
	if bytes.is_empty():
		return {"ok": false}
	var incident_state_value: Variant = incident.get_state()
	if typeof(incident_state_value) != TYPE_DICTIONARY:
		return {"ok": false}
	var incident_state: Dictionary = incident_state_value
	return {
		"ok": true,
		"version": 1,
		"simulation": bytes,
		"incident": incident_state.duplicate(true),
		"position": position,
		"yaw": yaw,
		"pitch": pitch,
	}


func unpack(data: Variant, sim: RefCounted, incident: RefCounted) -> Dictionary:
	if sim == null or incident == null:
		return {"ok": false}
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false}
	var save: Dictionary = data
	for key in ["ok", "version", "simulation", "incident", "position", "yaw", "pitch"]:
		if not save.has(key):
			return {"ok": false}
	if typeof(save["ok"]) != TYPE_BOOL:
		return {"ok": false}
	var save_ok: bool = save["ok"]
	if not save_ok:
		return {"ok": false}
	if typeof(save["version"]) != TYPE_INT:
		return {"ok": false}
	var version_value: int = save["version"]
	if version_value != 1:
		return {"ok": false}
	if typeof(save["simulation"]) != TYPE_PACKED_BYTE_ARRAY:
		return {"ok": false}
	var bytes: PackedByteArray = save["simulation"]
	if bytes.is_empty():
		return {"ok": false}
	if typeof(save["incident"]) != TYPE_DICTIONARY:
		return {"ok": false}
	var incident_state: Dictionary = save["incident"]
	if not _validate_incident_state(incident_state):
		return {"ok": false}
	if typeof(save["position"]) != TYPE_VECTOR3:
		return {"ok": false}
	var position_value: Vector3 = save["position"]
	if not position_value.is_finite():
		return {"ok": false}
	if typeof(save["yaw"]) != TYPE_FLOAT or not is_finite(save["yaw"]):
		return {"ok": false}
	if typeof(save["pitch"]) != TYPE_FLOAT or not is_finite(save["pitch"]):
		return {"ok": false}
	var yaw_value: float = save["yaw"]
	var pitch_value: float = save["pitch"]
	if not _probe_incident_restore(incident, incident_state):
		return {"ok": false}
	var restore_result: Variant = sim.restore_save(bytes)
	if typeof(restore_result) != TYPE_DICTIONARY:
		return {"ok": false}
	var restore_dict: Dictionary = restore_result
	if not restore_dict.has("ok") or typeof(restore_dict["ok"]) != TYPE_BOOL:
		return {"ok": false}
	var sim_ok: bool = restore_dict["ok"]
	if not sim_ok:
		return {"ok": false}
	if not _restore_incident_state(incident, incident_state):
		return {"ok": false}
	return {
		"ok": true,
		"position": position_value,
		"yaw": yaw_value,
		"pitch": pitch_value,
	}
