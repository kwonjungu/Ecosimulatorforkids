# file: scenes/main_actions.gd
extends RefCounted

const Grid := preload("res://core/grid.gd")

func begin(host: Variant, kind: String, target: Vector3, payload: Dictionary = {}) -> Dictionary:
	if host == null:
		return {"ok": false}
	if not (host is Object):
		return {"ok": false}
	if not is_instance_valid(host):
		return {"ok": false}
	var h: Object = host
	if not h.has_meta("player_action"):
		return {"ok": false}
	var action: Variant = h.get_meta("player_action") if h.has_meta("player_action") else null
	if action == null:
		return {"ok": false}
	if not (action is Object):
		return {"ok": false}
	if not is_instance_valid(action):
		return {"ok": false}
	var aobj: Object = action
	if not aobj.has_method("start"):
		return {"ok": false}
	if kind == "pick_low" or kind == "pick_high" or kind == "inspect":
		var player_v: Variant = h.get("_player")
		if player_v is Node3D and is_instance_valid(player_v as Node3D):
			var player_node: Node3D = player_v as Node3D
			var visual_v: Variant = player_node.get_node_or_null("PlayerVisual")
			if visual_v is Node3D and is_instance_valid(visual_v as Node3D):
				var visual_node: Node3D = visual_v as Node3D
				var player_pos: Vector3 = player_node.global_position
				var flat_dist: float = Vector2(target.x, target.z).distance_to(Vector2(player_pos.x, player_pos.z))
				if is_finite(flat_dist) and flat_dist < 0.1:
					var front_v: Vector3 = -visual_node.global_transform.basis.z
					front_v.y = 0.0
					if is_finite(front_v.length()) and front_v.length() > 0.001:
						front_v = front_v.normalized()
						target = Vector3(player_pos.x + front_v.x * 0.55, target.y, player_pos.z + front_v.z * 0.55)
	var result: Variant = aobj.call("start", kind, target, payload)
	if not (result is Dictionary):
		return {"ok": false}
	var result_dict: Dictionary = result
	if not bool(result_dict.get("ok", false)):
		return {"ok": false}
	h.set_meta("action_view", {"active": true, "kind": kind, "phase": 0.0, "contact": false, "target": target, "payload": payload.duplicate(true), "cancelled": false})
	if h.has_meta("sound"):
		var sound_v: Variant = h.get_meta("sound")
		if sound_v is Object and is_instance_valid(sound_v) and (sound_v as Object).has_method("play_action"):
			(sound_v as Object).call("play_action", kind, "start", target)
	return {"ok": true, "kind": kind}

## E: 도끼로 벨 나무나 씨를 심을 빈 땅이 앞에 있으면 그 동작을 시작한다
func begin_tool(host: Variant) -> bool:
	var todo: Dictionary = tool_here(host)
	if todo.is_empty():
		return false
	return bool(begin(host, String(todo["kind"]), todo["target"], todo["payload"]).get("ok", false))

func tool_here(host: Variant) -> Dictionary:
	if host == null or host._sim == null or host._player == null or not host._sim.has_method("get_inventory"):
		return {}
	var inv: Variant = host._sim.get_inventory()
	if inv == null or not inv.has_method("count_item") or (int(inv.count_item("axe")) < 1 and int(inv.count_item("wheat_seed")) < 1):
		return {}
	var todo: Dictionary = doing(host)
	return todo if String(todo.get("kind", "")) in ["chop", "plant"] else {}

func update(host: Variant, delta: float) -> Dictionary:
	if host == null:
		return _idle_view()
	if not (host is Object):
		return _idle_view()
	if not is_instance_valid(host):
		return _idle_view()
	var h: Object = host
	if not h.has_meta("player_action"):
		return _idle_view()
	var action: Variant = h.get_meta("player_action") if h.has_meta("player_action") else null
	if action == null:
		return _idle_view()
	if not (action is Object):
		return _idle_view()
	if not is_instance_valid(action):
		return _idle_view()
	var aobj: Object = action
	if not aobj.has_method("tick"):
		return _idle_view()
	for panel_key: String in ["notebook_panel", "settings_panel", "pause_menu"]:
		var panel_value: Variant = h.get_meta(panel_key, null) if h.has_meta(panel_key) else null
		if is_instance_valid(panel_value) and panel_value is Control and (panel_value as Control).visible:
			var previous: Variant = h.get_meta("action_view") if h.has_meta("action_view") else null
			if previous is Dictionary:
				return previous
			return _idle_view()
	var wants_move_val: bool = _wants_move(h)
	var dt: float = delta if is_finite(delta) and delta > 0.0 else 0.0
	var view_variant: Variant = aobj.call("tick", dt, wants_move_val)
	if not (view_variant is Dictionary):
		return _idle_view()
	var view: Dictionary = view_variant
	h.set_meta("action_view", view)
	if bool(view.get("contact", false)):
		var kind_str: String = str(view.get("kind", ""))
		var result: Variant = null
		if (kind_str == "pick_low" or kind_str == "pick_high") and h.has_method("gather_here"):
			result = h.call("gather_here")
		elif (kind_str == "chop" or kind_str == "plant") and String(tool_here(h).get("kind", "")) == kind_str:
			result = perform(h)
		elif kind_str == "inspect" and h.has_method("inspect_trail"):
			result = h.call("inspect_trail")
		elif kind_str == "craft" and h.has_method("craft_here"):
			var recipe_id: String = ""
			var payload_v: Variant = view.get("payload", {})
			if payload_v is Dictionary:
				recipe_id = str((payload_v as Dictionary).get("recipe_id", ""))
			result = h.call("craft_here", recipe_id)
		if result is Dictionary:
			var result_dict: Dictionary = result
			h.set_meta("action_result", result_dict)
			_touch_react(h, view, result_dict)
		if kind_str != "" and h.has_meta("sound"):
			var sound_v: Variant = h.get_meta("sound")
			if sound_v is Object and is_instance_valid(sound_v) and (sound_v as Object).has_method("play_action"):
				var target_v: Variant = view.get("target", Vector3.ZERO)
				var sound_pos: Vector3 = Vector3.ZERO
				if target_v is Vector3:
					sound_pos = target_v as Vector3
				(sound_v as Object).call("play_action", kind_str, "contact", sound_pos)
	return view

func _idle_view() -> Dictionary:
	return {"active": false, "kind": "", "phase": 0.0, "contact": false, "target": Vector3.ZERO, "payload": {}, "cancelled": false}

func _wants_move(host_obj: Object) -> bool:
	var drive_active: Variant = host_obj.get("_drive_active")
	if drive_active is bool and bool(drive_active):
		var drive_dir: Variant = host_obj.get("_drive_dir")
		if drive_dir is Vector2:
			var d: Vector2 = drive_dir
			return d.length() > 0.01
		return false
	if host_obj.has_method("_p"):
		if bool(host_obj.call("_p", KEY_W)):
			return true
		if bool(host_obj.call("_p", KEY_S)):
			return true
		if bool(host_obj.call("_p", KEY_A)):
			return true
		if bool(host_obj.call("_p", KEY_D)):
			return true
		if bool(host_obj.call("_p", KEY_UP)):
			return true
		if bool(host_obj.call("_p", KEY_DOWN)):
			return true
		if bool(host_obj.call("_p", KEY_LEFT)):
			return true
		if bool(host_obj.call("_p", KEY_RIGHT)):
			return true
	return false

func _amount(map: Dictionary, species: String, id: int) -> float:
	if not map.has(species):
		return 0.0
	var arr: Variant = map[species]
	if not arr is PackedFloat32Array:
		return 0.0
	if id < 0 or id >= arr.size():
		return 0.0
	return float(arr[id])

func _dry(world: Variant, sim: Variant, point: Vector2) -> bool:
	if world == null or sim == null:
		return false
	if not world.has_method("water_at") or not sim.has_method("get_total_minutes") or not sim.has_method("get_weather"):
		return false
	var result: Dictionary = world.water_at(point, int(sim.get_total_minutes()), sim.get_weather())
	if not result is Dictionary:
		return false
	return String(result.get("kind", "")) == "DRY"

func doing(host: Variant) -> Dictionary:
	if host == null:
		return {"ok": false}
	var sim: Variant = host._sim
	var player: Variant = host._player
	if sim == null or player == null:
		return {"ok": false}
	var yaw: float = float(host._drive_yaw) if bool(host._drive_active) else float(host._yaw)
	var p: Vector3 = player.global_position
	var pxz: Vector2 = Vector2(p.x, p.z)
	var forward: Vector3 = player.compute_move_direction(Vector2.DOWN, yaw)
	var f: Vector2 = Vector2(forward.x, forward.z)
	if f.length() > 0.0:
		f = f.normalized()
	var target_xz: Vector2 = pxz + f * 1.5
	var target_cell: Vector2i = Grid.world_to_cell(target_xz)
	var target_id: int = Grid.cell_id(target_cell)
	var stand_cell: Vector2i = Grid.world_to_cell(pxz)
	var stand_id: int = Grid.cell_id(stand_cell)
	var biomass: Dictionary = sim.get_plant_biomass_map()
	var inv: Variant = sim.get_inventory()
	var axe_count: int = 0
	var seed_count: int = 0
	if inv != null and inv.has_method("count_item"):
		axe_count = int(inv.count_item("axe"))
		seed_count = int(inv.count_item("wheat_seed"))
	if _amount(biomass, "P01", target_id) >= 3.0 and axe_count >= 1:
		var target_y: float = p.y
		if host._world != null and host._world.has_method("height_at"):
			target_y = float(host._world.height_at(target_xz))
		return {"ok": true, "kind": "chop", "name": "베기", "count": 3, "target": Vector3(target_xz.x, target_y, target_xz.y), "payload": {"cell_id": target_id, "species_id": "P01", "item_id": "log", "amount": 1, "distance": 1.5}}
	var empty_soil: bool = _dry(host._world, sim, target_xz)
	if empty_soil:
		for species: String in ["P01", "P02", "P03", "P04", "P05", "P06", "P07", "P08"]:
			if _amount(biomass, species, target_id) >= 1.0:
				empty_soil = false
				break
	if empty_soil and seed_count >= 1:
		var target_y2: float = p.y
		if host._world != null and host._world.has_method("height_at"):
			target_y2 = float(host._world.height_at(target_xz))
		return {"ok": true, "kind": "plant", "name": "심기", "count": 1, "target": Vector3(target_xz.x, target_y2, target_xz.y), "payload": {"cell_id": target_id, "species_id": "P04", "item_id": "wheat_seed", "amount": 1, "distance": 1.5}}
	var best_species: String = ""
	var best_item: String = ""
	var best_value: float = 0.0
	for pair: Array in [["P04", "fiber"], ["P03", "berry"]]:
		var value: float = _amount(biomass, String(pair[0]), stand_id)
		if value >= 1.0 and value > best_value:
			best_value = value
			best_species = String(pair[0])
			best_item = String(pair[1])
	return {"ok": true, "kind": "gather", "name": "줍기", "count": 1, "target": p, "payload": {"cell_id": stand_id, "species_id": best_species, "item_id": best_item, "amount": 1, "distance": 0.0}}

func perform(host: Variant) -> Dictionary:
	var decision: Dictionary = doing(host)
	if not bool(decision.get("ok", false)):
		return {"ok": false}
	var kind: String = String(decision.get("kind", ""))
	if kind != "chop" and kind != "plant" and kind != "gather":
		return {"ok": false}
	var name: String = String(decision.get("name", ""))
	var count: int = int(decision.get("count", 0))
	var payload: Dictionary = decision.get("payload", {})
	var sim: Variant = host._sim
	var results: Array = []
	var done: int = 0
	var amount: int = 0
	var code: String = "OK"
	var ok: bool = false
	var used_direct_gather: bool = false
	if kind == "chop":
		for i: int in range(count):
			var action: Dictionary = {"kind": "chop", "item_id": String(payload.get("item_id", "")), "species_id": String(payload.get("species_id", "")), "cell_id": int(payload.get("cell_id", 0)), "amount": int(payload.get("amount", 0)), "distance": float(payload.get("distance", 0.0))}
			var result: Dictionary = sim.try_action(action)
			results.append(result)
			if bool(result.get("ok", false)):
				done += 1
				amount += int(result.get("amount", 0))
			else:
				code = String(result.get("code", ""))
				break
		ok = done > 0  # 도중에 실패해도 받은 통나무는 성공이다. code와 done < count로 부분 성공을 안다
		if done == count:
			code = "OK"
	elif kind == "plant":
		var action: Dictionary = {"kind": "plant", "item_id": String(payload.get("item_id", "")), "species_id": String(payload.get("species_id", "")), "cell_id": int(payload.get("cell_id", 0)), "amount": int(payload.get("amount", 0)), "distance": float(payload.get("distance", 0.0))}
		var result: Dictionary = sim.try_action(action)
		results.append(result)
		if bool(result.get("ok", false)):
			done = 1
			amount = int(result.get("amount", 0))
			code = "OK"
		else:
			done = 0
			amount = 0
			code = String(result.get("code", ""))
		ok = done == count and count >= 1 and results.size() >= count
	else:
		if host.has_method("gather_here"):
			var raw: Variant = host.gather_here()
			var gathered: Dictionary = {"ok": false, "code": "NOTHING_HERE", "amount": 0}
			if raw is Dictionary:
				gathered = raw
			results.append(gathered)
			if bool(gathered.get("ok", false)):
				done = 1
				amount = int(gathered.get("amount", 0))
				code = "OK"
				ok = true
			else:
				done = 0
				amount = 0
				code = String(gathered.get("code", ""))
				ok = false
		elif String(payload.get("species_id", "")) == "":
			var gathered_empty: Dictionary = {"ok": false, "code": "NOTHING_HERE", "amount": 0}
			results.append(gathered_empty)
			done = 0
			amount = 0
			code = "NOTHING_HERE"
			ok = false
		else:
			used_direct_gather = true
			var action: Dictionary = {"kind": "gather", "item_id": String(payload.get("item_id", "")), "species_id": String(payload.get("species_id", "")), "cell_id": int(payload.get("cell_id", 0)), "amount": 1, "distance": 0.0}
			var gathered: Dictionary = sim.try_action(action)
			results.append(gathered)
			if bool(gathered.get("ok", false)):
				done = 1
				amount = int(gathered.get("amount", 0))
				code = "OK"
				ok = true
			else:
				done = 0
				amount = 0
				code = String(gathered.get("code", ""))
				ok = false
	if kind == "chop" or kind == "plant" or used_direct_gather:
		var hud: Variant = host._hud
		if hud != null and hud.has_method("show_action_result"):
			var hud_code: String = "OK" if kind == "chop" and ok else code
			hud.show_action_result({"ok": ok, "code": hud_code, "item_id": String(payload.get("item_id", "")), "amount": amount})
	if kind == "chop" and ok and host is Node3D:
		preload("res://render/stumps.gd").add(host as Node3D, decision.get("target", Vector3.ZERO), int(payload.get("cell_id", 0)))
	return {"ok": ok, "kind": kind, "name": name, "count": count, "done": done, "code": code, "amount": amount, "results": results}

func _touch_react(host: Object, view: Dictionary, result: Dictionary) -> void:
	if host == null or not is_instance_valid(host):
		return
	if not host.has_meta("view_stage"):
		return
	var stage_value: Variant = host.get_meta("view_stage")
	if not (stage_value is Node3D) or not is_instance_valid(stage_value as Node3D):
		return
	var stage: Node3D = stage_value as Node3D
	if not stage.is_inside_tree():
		return
	var target_value: Variant = view.get("target", Vector3.ZERO)
	if not (target_value is Vector3):
		return
	var player_value: Variant = host.get("_player")
	if not (player_value is Node3D) or not is_instance_valid(player_value as Node3D):
		return
	var target: Vector3 = target_value as Vector3
	var hand: Vector3 = (player_value as Node3D).global_position
	var info: Dictionary = {"ok": bool(result.get("ok", false)), "amount": int(result.get("amount", 0))}
	preload("res://render/touch_react.gd").new().react(stage, target, hand, info)
