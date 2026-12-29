# file: scenes/motion_held.gd
extends RefCounted

var _rig: Node = null  # 한 번 찾은 리그. 매 프레임 장면을 뒤지지 않는다

func tick(host: Object, delta: float = 0.0) -> Dictionary:
	if host == null or not is_instance_valid(host):
		return {"ok": false}
	if not (host is Node):
		return {"ok": false}
	if not (is_instance_valid(_rig) and (host as Node).is_ancestor_of(_rig)):
		_rig = (host as Node).find_child("PlayerRig", true, false)
	var rig: Object = _rig
	if rig == null or not is_instance_valid(rig):
		return {"ok": false}
	var want_tool: String = ""
	if host.has_meta("action_view"):
		var view_v: Variant = host.get_meta("action_view")
		if view_v is Dictionary:
			var view: Dictionary = view_v as Dictionary
			if bool(view.get("active", false)) and str(view.get("kind", "")) == "chop":
				want_tool = "axe"
	if rig.has_method("set_tool"):
		rig.call("set_tool", want_tool)
	var played: String = ""
	var pickup_ok: bool = false
	if host.has_meta("action_result"):
		var result_v: Variant = host.get_meta("action_result")
		if result_v is Dictionary:
			host.remove_meta("action_result")
			var result: Dictionary = result_v as Dictionary
			if bool(result.get("ok", false)):
				var events_v: Variant = result.get("events", [])
				if events_v is Array and not (events_v as Array).is_empty():
					var first_v: Variant = (events_v as Array)[0]
					if first_v is Dictionary:
						var item_id: String = str((first_v as Dictionary).get("item_id", ""))
						if item_id == "wood":
							item_id = "branch"
						if item_id != "" and rig.has_method("play_pickup"):
							var played_v: Variant = rig.call("play_pickup", item_id)
							if played_v is Dictionary and bool((played_v as Dictionary).get("ok", false)):
								pickup_ok = true
								played = item_id
	return {"ok": true, "tool": want_tool, "item_id": played, "pickup_ok": pickup_ok}
