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
	var body: Variant = h.get("_player")
	if kind in ["pick_low", "pick_high", "inspect", "chop", "plant", "craft", "drink"] and body is Object and (body as Object).get("swimming") == true:
		var hud: Variant = h.get("_hud")
		if hud is Object and is_instance_valid(hud) and (hud as Object).has_method("show_action_result"):
			(hud as Object).call("show_action_result", {"ok": false, "code": "헤엄치면서는 할 수 없다", "amount": 0})
		return {"ok": false}
	if kind in ["pick_low", "pick_high", "chop", "plant"] and _indoors(host):
		return {"ok": false}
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
	if kind == "inspect":
		# 하던 동작이 있으면 다시 고르지도 걸어가지도 않는다. 이미 다가가는 중이면 처음 고른 것으로 간다
		if aobj.has_method("busy") and bool(aobj.call("busy")):
			# 다 읽고 일어나는 동안 누른 F는 버리지 않고 일어나자마자 잇는다. 읽기 전의 두 번 누르기는 한 번으로 친다
			if aobj.get("_kind") == "inspect" and aobj.get("_contact_done") == true:
				h.set_meta("inspect_next", 1.5)
			return {"ok": false}
		if h.has_meta("approach") and not bool(payload.get("arrived", false)):
			return {"ok": true, "kind": kind}
		payload = payload.duplicate(true)
		var mark: Variant = null
		if payload.has("pick"):  # 걸어온 뒤: 처음 고른 것이 아직 있는지와 거리만 본다
			mark = _still_there(h, payload["pick"])
			if not (mark is Vector3):
				var gone_hud: Variant = h.get("_hud")
				if gone_hud is Object and is_instance_valid(gone_hud):
					gone_hud.show_action_result({"ok": false, "code": "살피려던 자국이 사라졌다", "amount": 0})
				return {"ok": false}
		else:
			h.remove_meta("sign_found")
			mark = _trail_mark(h)
			if h.has_meta("kill_aim"):
				payload["pick"] = {"kill": h.get_meta("kill_aim")}
				h.remove_meta("kill_aim")
			elif mark is Vector3 and h.has_meta("sign_found"):
				payload["pick"] = {"sign": h.get_meta("sign_found")}
			h.remove_meta("sign_found")
			if not (mark is Vector3) and not payload.has("pick"):  # 흔적이 먼저, 없으면 앞의 식물
				var plant: Dictionary = preload("res://play/plant_guide.gd").pick(h)
				if not plant.is_empty():
					payload["pick"] = {"plant": plant["id"]}
		if mark is Vector3:
			target = mark
			var walker: Node3D = h.get("_player") as Node3D
			# 다가가다 막혔으면(arrived) 그 자리에서 살핀다
			if walker != null and not bool(payload.get("arrived", false)) and Vector2(target.x - walker.global_position.x, target.z - walker.global_position.z).length() > REACH_FAR:
				var was: Array = [h.get("_drive_active"), h.get("_drive_dir"), h.get("_drive_yaw"), h.get("_drive_sprint")]
				h.set_meta("approach", {"target": target, "payload": payload.duplicate(true), "left": 3.0, "was": was})
				return {"ok": true, "kind": kind}
	if kind == "pick_low" or kind == "pick_high":
		# 뛰다 누르면 손이 닿을 때까지 미끄러진다. 누른 자리의 칸을 기억해 그 칸에서 줍는다
		var picker: Variant = h.get("_player")
		if picker is Node3D and is_instance_valid(picker as Node3D):
			var at: Vector3 = (picker as Node3D).position
			payload = payload.duplicate(true)
			payload["cell_id"] = Grid.cell_id(Grid.world_to_cell(Vector2(at.x, at.z)))
			payload["fish_first"] = bool(h.get_meta("fish_first", false))  # 팔을 뻗는 동안 E 를 다시 눌러도 처음 고른 것을 한다
	var result: Variant = aobj.call("start", kind, target, payload)
	if not (result is Dictionary):
		return {"ok": false}
	var result_dict: Dictionary = result
	if not bool(result_dict.get("ok", false)):
		return {"ok": false}
	stop_approach(h)  # 자국으로 가던 길에 다른 동작을 하면 그 동작이 먼저다
	h.remove_meta("inspect_next")  # 이어 살피려고 잡아 둔 F 도 버린다
	h.set_meta("action_view", {"active": true, "kind": kind, "phase": 0.0, "contact": false, "target": target, "payload": payload.duplicate(true), "cancelled": false})
	if h.has_meta("sound"):
		var sound_v: Variant = h.get_meta("sound")
		if sound_v is Object and is_instance_valid(sound_v) and (sound_v as Object).has_method("play_action"):
			(sound_v as Object).call("play_action", kind, "start", target)
	return {"ok": true, "kind": kind}

## G: 낚시가 E를 가져간 물가에서는 G로 마신다
## 오두막 안에서는 줍기도 베기도 심기도 없다
static func _indoors(host: Variant) -> bool:
	if not (host is Node) or not is_instance_valid(host):
		return false
	var player: Variant = host.get("_player")
	if not (player is Node3D):
		return false
	var at: Vector3 = (player as Node3D).position
	return preload("res://world/footprints.gd").in_cabin(host as Node, Vector2(at.x, at.z))

func sip_beside_fishing(host: Variant) -> bool:
	var water: Dictionary = host._drink_target(true)
	if not (bool(water.get("fishing", false)) or bool(water.get("netting", false))):
		return false
	begin(host, "drink", water["target"], {})  # 다른 동작 중이라 못 마셔도 G가 밭 동작으로 새지 않게 한다
	return true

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

const REACH_FAR := 0.42  # 자국이 이보다 멀면 먼저 걸어가서 앉는다. 팔이 짧아(어깨에서 손끝 0.5m) 허리를 굽히지 않으려면 가까이 앉아야 한다
const REACH_NEAR := 0.3

## F 가 갈 곳. 눈앞에 사냥 자리와 청설모 자국이 둘 다 있으면 정면에 가까운 것. 사냥 자리를 고르면 meta "kill_aim"
func _trail_mark(h: Object) -> Variant:
	var mark: Variant = _case_mark(h)
	h.remove_meta("kill_aim")
	var player: Variant = h.get("_player")
	if player == null or not h.has_meta("notebook"):
		return mark
	var yaw: float = float(h.get("_drive_yaw")) if bool(h.get("_drive_active")) else float(h.get("_yaw"))
	var facing: Vector3 = player.compute_move_direction(Vector2.DOWN, yaw)
	var kill: Dictionary = preload("res://play/kill_sites.gd").pick(preload("res://play/kill_sites.gd").rows(h.get("_sim")), (player as Node3D).position, facing)
	if kill.is_empty():
		return mark
	if mark is Vector3:
		var to: Vector3 = (mark as Vector3) - (player as Node3D).position
		var flat := Vector2(to.x, to.z)  # 발밑 0.5m 안은 kill_sites.pick 처럼 정면으로 친다
		if (absf(flat.angle_to(Vector2(facing.x, facing.z))) if flat.length() > 0.5 else 0.0) < float(kill["angle"]):
			return mark
	h.set_meta("kill_aim", kill)
	return kill["position"]

## F 가 읽을 청설모 자국의 자리. 조사(main_tracking)와 같은 후보 고르기를 쓴다. 없으면 null
func _case_mark(h: Object) -> Variant:
	var sim: Variant = h.get("_sim")
	var player: Variant = h.get("_player")
	if sim == null or player == null or not h.has_meta("trail") or not sim.has_method("get_trace_log"):
		return null
	var trail: Variant = h.get_meta("trail")
	if not (trail is RefCounted):
		return null
	var found: Dictionary = {}
	if h.has_meta("case") and h.get_meta("case") is RefCounted:
		found = preload("res://scenes/main_tracking.gd").new().choose(h, h.get_meta("case").get_state(), trail)
	else:  # 사건 수첩이 없으면 눈앞의 청설모 자국 아무것이나
		var rows: Array = (sim.get_trace_log().events() as Array).filter(func(e: Variant) -> bool: return e is Dictionary and str(e.get("species_id", "")) == "A06" and e.get("position") is Vector3)
		var yaw: float = float(h.get("_drive_yaw")) if bool(h.get("_drive_active")) else float(h.get("_yaw"))
		var any: Dictionary = trail.pick(rows, rows.map(func(e: Dictionary) -> String: return str(e.get("actor", ""))), (player as Node3D).position, player.compute_move_direction(Vector2.DOWN, yaw)) if not rows.is_empty() else {}
		found = {"events": rows, "pick": any}
	var got: Dictionary = found.get("pick", {})
	if got.is_empty():
		return null
	if not (got.get("position") is Vector3):
		got = _placed(h, got, found["events"], trail)
	h.set_meta("sign_found", got)
	return got.get("position")

## 고른 결과에는 자리가 없다. 같은 분, 같은 칸의 여러 줄 가운데 고르기가 정말 고른 줄(눈앞에서 가장 가까운 것)의 자리를 붙인다
static func _placed(h: Object, got: Dictionary, events: Array, trail: RefCounted) -> Dictionary:
	var out: Dictionary = got.duplicate()
	var player: Object = h.get("_player")
	var yaw: float = float(h.get("_drive_yaw")) if bool(h.get("_drive_active")) else float(h.get("_yaw"))
	var facing: Vector3 = player.compute_move_direction(Vector2.DOWN, yaw)
	var origin: Vector3 = (player as Node3D).position
	var best: float = INF
	for e: Dictionary in events:
		if not (e.get("position") is Vector3) or not same_sign(e, got):
			continue
		var away: float = (e["position"] as Vector3).distance_to(origin)
		if away < best and not (trail.pick([e], [str(e.get("actor", ""))], origin, facing) as Dictionary).is_empty():
			best = away
			out["position"] = e["position"]
	return out

## 처음 고른 것의 지금 자리. 사라졌거나 2.5m 밖이면 null
## 같은 분, 칸, 종의 자국이 둘일 때 고른 그 자리의 것
func _same_spot(a: Dictionary, b: Dictionary) -> bool:
	return not (a.get("position") is Vector3 and b.get("position") is Vector3) or (a["position"] as Vector3).distance_squared_to(b["position"]) <= 0.0025

func _still_there(h: Object, pick: Dictionary) -> Variant:
	var sim: Variant = h.get("_sim")
	var player: Variant = h.get("_player")
	if sim == null or not (player is Node3D):
		return null
	var Kills := preload("res://play/kill_sites.gd")
	var row: Dictionary = {}
	if pick.has("kill"):
		var id: String = Kills.key(pick["kill"])
		for e: Dictionary in Kills.rows(sim):
			if Kills.key(e) == id and _same_spot(e, pick["kill"]):
				row = e
	else:
		for e: Dictionary in sim.get_trace_log().events():
			if same_sign(e, pick.get("sign", {})):
				row = e
	if not (row.get("position") is Vector3):
		return null
	var at: Vector3 = row["position"]
	var from: Vector3 = (player as Node3D).position
	if pick.has("kill") and absf(at.y - from.y) > 1.5:  # play/kill_sites.gd pick 과 같은 높이 차
		return null
	# 자국은 play/trail.gd pick 처럼 3D 거리, 잡은 자리는 kill_sites.gd 처럼 수평 거리와 높이 차
	var far: float = Vector2(at.x - from.x, at.z - from.z).length() if pick.has("kill") else at.distance_to(from)
	return at if far <= Kills.MAX_DIST else null

static func same_sign(e: Dictionary, sign: Dictionary) -> bool:
	# 꺾어 달아난 짐승은 같은 분, 같은 칸에 여러 줄을 남긴다. 둘 다 자리를 알면 자리로 가른다
	if e.get("position") is Vector3 and sign.get("position") is Vector3 and (e["position"] as Vector3).distance_squared_to(sign["position"]) > 0.0025:
		return false
	return str(e.get("actor", "")) == str(sign.get("actor", "")) and int(e.get("minute", -1)) == int(sign.get("minute", -1)) and int(e.get("cell", -1)) == int(sign.get("cell", -1)) and str(e.get("kind", "")) == str(sign.get("kind", ""))

## 조사(main_tracking)가 읽을 것: F 를 누를 때 고른 자국(meta "sign_aim")이 있으면 시선과 상관없이 그것. 없어졌으면 빈 값
static func aimed(host: Variant, events: Array, picked: Variant) -> Dictionary:
	if not host.has_meta("sign_aim"):
		return picked if picked is Dictionary else {}
	var sign: Dictionary = host.get_meta("sign_aim")
	var from: Vector3 = host._player.position
	for e: Dictionary in events:
		var at: Vector3 = e.get("position", Vector3.INF)
		if same_sign(e, sign) and at.distance_to(from) <= preload("res://play/trail.gd").MAX_DIST:
			return sign
	return {}

## 자국으로 걸어가던 것을 그만둔다
static func stop_approach(h: Object) -> void:
	if h.has_meta("approach"):
		var was: Array = (h.get_meta("approach") as Dictionary).get("was", [false, Vector2.ZERO, 0.0])
		h.remove_meta("approach")
		h.set("_drive_active", was[0] == true)  # 걷기 전에 잡아 둔 주행 방향은 그대로
		if was[0] == true:
			h.set("_drive_dir", was[1])
			h.set("_drive_yaw", was[2])
			h.set("_drive_sprint", was[3] == true)

## 자국 앞까지 걸어간 뒤 살피기를 시작한다. 이동 키를 누르면 그만둔다
func _approach(h: Object, delta: float) -> void:
	var plan: Dictionary = h.get_meta("approach")
	var player: Node3D = h.get("_player") as Node3D
	var target: Vector3 = plan["target"]
	if player.get("swimming") == true:  # 헤엄이 시작되면 그만둔다. 안내는 begin 이 낸다
		stop_approach(h)
		begin(h, "inspect", target)
		return
	var pressed: bool = h.has_method("_p") and [KEY_W, KEY_A, KEY_S, KEY_D, KEY_UP, KEY_LEFT, KEY_DOWN, KEY_RIGHT].any(func(key: int) -> bool: return bool(h.call("_p", key)))
	pressed = pressed or (h.has_method("get_settings") and preload("res://scenes/main_keys.gd").stick(h) != Vector2.ZERO)  # 왼쪽 막대
	plan["left"] = float(plan["left"]) - delta
	var to := Vector2(target.x - player.global_position.x, target.z - player.global_position.z)
	# 걷다가 F 를 누르면 키가 아직 눌려 있다. play/player_action.gd 처럼 0.15초 넘게 누르고 있어야 그만둔다
	plan["hold"] = float(plan.get("hold", 0.0)) + delta if pressed else 0.0
	var leaving: bool = float(plan["hold"]) > 0.15
	if leaving or float(plan["left"]) <= 0.0 or to.length() <= REACH_NEAR:
		stop_approach(h)
		if not leaving and to.length() <= 2.5:  # 막혀 다 못 가도 살필 수 있는 거리(2.5m)면 그 자리에서
			var payload: Dictionary = (plan["payload"] as Dictionary).duplicate(true)
			payload["arrived"] = true
			begin(h, "inspect", target, payload)
		return
	var yaw: float = float(h.get("_drive_yaw")) if bool(h.get("_drive_active")) else float(h.get("_yaw"))
	var want := Vector3(to.x, 0.0, to.y).normalized()
	var dir := Vector2(want.dot(player.compute_move_direction(Vector2.RIGHT, yaw)), want.dot(player.compute_move_direction(Vector2.DOWN, yaw)))
	# 다 가서 멈출 때 미끄러지지 않게 가까우면 천천히
	h.call("set_drive", dir * clampf((to.length() - REACH_NEAR) * 2.0, 0.35, 1.0), false, yaw)

func update(host: Variant, delta: float) -> Dictionary:
	if host == null:
		return _idle_view()
	if host is Object and is_instance_valid(host) and (host as Object).has_meta("approach"):
		preload("res://scenes/main_keys.gd").hold_jump(host)
		if not preload("res://scenes/main_panels.gd").window_open(host):  # 창을 보는 동안은 남은 시간과 계획을 그대로
			_approach(host, delta)
		return _started_view(host)  # 다가가 살피기를 시작한 프레임에 되살린 주행 방향으로 더 걷지 않는다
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
	# 창이 열려 있으면 동작을 그 자리에서 멈춘다. 만들기는 만들기 창에서 시작하므로 메뉴, 설정, 공책에서만 멈춘다
	var previous: Variant = h.get_meta("action_view") if h.has_meta("action_view") else null
	var paused: bool = preload("res://scenes/main_panels.gd").window_open(h)
	var window_open_now: bool = paused
	if paused and previous is Dictionary and String(previous.get("kind", "")) == "craft":
		paused = false
		if bool(h.get_meta("settings_open", false)) or bool(h.get_meta("map_open", false)):
			paused = true
		for panel_key: String in ["notebook_panel", "settings_panel", "pause_menu", "game_pause_menu"]:
			var panel_value: Variant = h.get_meta(panel_key) if h.has_meta(panel_key) else null
			if is_instance_valid(panel_value) and panel_value is Control and (panel_value as Control).visible and (not (panel_value as Control).has_method("is_menu_open") or bool(panel_value.call("is_menu_open"))):
				paused = true
		var hud_value: Variant = h.get("_hud")
		if hud_value is Node and is_instance_valid(hud_value):
			for hud_panel_name: String in ["InventoryPanel", "JournalPanel"]:
				var hud_panel: Control = (hud_value as Node).get_node_or_null(hud_panel_name) as Control
				if hud_panel != null and hud_panel.visible:
					paused = true
	if paused:
		if previous is Dictionary and bool((previous as Dictionary).get("contact", false)):  # 닿은 순간은 한 번뿐이다. 멈춘 동안 되풀이해 알리지 않는다
			previous = (previous as Dictionary).duplicate()
			previous["contact"] = false
			h.set_meta("action_view", previous)
		return previous if previous is Dictionary else _idle_view()
	var wants_move_val: bool = false
	if not window_open_now:
		wants_move_val = _wants_move(h)
	var dt: float = delta if is_finite(delta) and delta > 0.0 else 0.0
	var view_variant: Variant = aobj.call("tick", dt, wants_move_val)
	if not (view_variant is Dictionary):
		return _idle_view()
	var view: Dictionary = view_variant
	h.set_meta("action_view", view)
	if bool(view.get("contact", false)):
		var kind_str: String = str(view.get("kind", ""))
		var result: Variant = null
		var missed: bool = false  # 베거나 심으려던 것이 손이 닿기 전에 없어졌다
		if (kind_str == "pick_low" or kind_str == "pick_high") and h.has_method("gather_here"):
			var picked_v: Variant = view.get("payload", {})
			if picked_v is Dictionary and int((picked_v as Dictionary).get("cell_id", -1)) >= 0:
				h.set_meta("gather_cell", int((picked_v as Dictionary)["cell_id"]))
			if picked_v is Dictionary and (picked_v as Dictionary).has("fish_first"):
				h.set_meta("fish_first", bool((picked_v as Dictionary)["fish_first"]))
			result = h.call("gather_here")
			h.remove_meta("gather_cell")
		elif kind_str == "chop" or kind_str == "plant":
			# 동작 중에 고개를 돌려도 누를 때 고른 칸에 한다
			var aim: Variant = view.get("target", null)
			if aim is Vector3 and aim != Vector3.ZERO:
				h.set_meta("tool_aim", Vector2((aim as Vector3).x, (aim as Vector3).z))
			if String(tool_here(h).get("kind", "")) == kind_str:
				result = perform(h)
			else:
				missed = true
			h.remove_meta("tool_aim")
		elif kind_str == "inspect" and _picked(view).has("kill"):
			var Kills := preload("res://play/kill_sites.gd")
			var id: String = Kills.key(_picked(view)["kill"])
			result = {"ok": false, "code": "살피려던 자국이 사라졌다", "amount": 0}
			if _still_there(h, _picked(view)) is Vector3:
				for row: Dictionary in Kills.rows(h.get("_sim")):
					if Kills.key(row) == id and _same_spot(row, _picked(view)["kill"]):
						result = Kills.read(h, row)
						break  # 같은 열쇠의 줄이 둘이어도 F 한 번에 한 단계
				h.set_meta("player_inspect", true)
			var hud: Variant = h.get("_hud")
			if hud != null:
				hud.show_action_result(result)
		elif kind_str == "inspect" and _picked(view).has("plant"):
			result = preload("res://play/plant_guide.gd").read(h, str(_picked(view)["plant"]))
			h.set_meta("player_inspect", true)
		elif kind_str == "inspect" and h.has_method("inspect_trail"):
			if _picked(view).has("sign") and not (_still_there(h, _picked(view)) is Vector3):
				# 꿇어앉는 사이에 고른 자국이 없어졌다. 다른 자국의 안내를 내지 않는다
				result = {"ok": false, "code": "살피려던 자국이 사라졌다", "amount": 0}
				var gone_hud: Variant = h.get("_hud")
				if gone_hud != null:
					gone_hud.show_action_result(result)
			else:
				if _picked(view).has("sign"):
					h.set_meta("sign_aim", _picked(view)["sign"])
				result = h.call("inspect_trail")
				h.remove_meta("sign_aim")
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
		# 줍기·베기·심기·만들기가 실패하면 소리를 내지 않는다. 마시기는 그대로
		var failed: bool = missed or (kind_str != "drink" and result is Dictionary and (result as Dictionary).get("ok") == false)
		if kind_str != "" and not failed and h.has_meta("sound"):
			var sound_v: Variant = h.get_meta("sound")
			if sound_v is Object and is_instance_valid(sound_v) and (sound_v as Object).has_method("play_action"):
				var target_v: Variant = view.get("target", Vector3.ZERO)
				var sound_pos: Vector3 = Vector3.ZERO
				if target_v is Vector3:
					sound_pos = target_v as Vector3
				(sound_v as Object).call("play_action", kind_str, "contact", sound_pos)
	if h.has_meta("inspect_next"):
		var left: float = float(h.get_meta("inspect_next")) - dt
		h.set_meta("inspect_next", left)
		var walker: Variant = h.get("_player")
		if wants_move_val or left <= 0.0 or not (walker is Node3D):
			h.remove_meta("inspect_next")
		elif not bool(aobj.call("busy")):
			h.remove_meta("inspect_next")
			begin(h, "inspect", (walker as Node3D).position)
			view = _started_view(h) if bool(aobj.call("busy")) else view
	return view

## 누를 때 고른 것
func _picked(view: Dictionary) -> Dictionary:
	var payload: Variant = view.get("payload", {})
	var pick: Variant = (payload as Dictionary).get("pick", {}) if payload is Dictionary else {}
	return pick if pick is Dictionary else {}

## 방금 동작이 시작됐으면 그 모습, 아니면 쉬는 모습
func _started_view(host: Variant) -> Dictionary:
	var action: Variant = host.get_meta("player_action") if host.has_meta("player_action") else null
	if action is Object and (action as Object).call("busy") and host.has_meta("action_view"):
		return host.get_meta("action_view")
	return _idle_view()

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
	return host_obj.has_method("get_settings") and preload("res://scenes/main_keys.gd").stick(host_obj) != Vector2.ZERO  # 왼쪽 막대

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
	if _indoors(host):
		return {"ok": false}
	var yaw: float = float(host._drive_yaw) if bool(host._drive_active) else float(host._yaw)
	var p: Vector3 = player.global_position
	var pxz: Vector2 = Vector2(p.x, p.z)
	var forward: Vector3 = player.compute_move_direction(Vector2.DOWN, yaw)
	var f: Vector2 = Vector2(forward.x, forward.z)
	if f.length() > 0.0:
		f = f.normalized()
	var target_xz: Vector2 = pxz + f * 1.5
	if host.has_meta("tool_aim"):
		target_xz = host.get_meta("tool_aim")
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
	if axe_count >= 1:
		var chop: Dictionary = _chop_here(host, biomass, pxz, target_xz, f, p.y)
		if not chop.is_empty():
			return chop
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
	for pair: Array in [["P04", "fiber"], ["P03", "berry"], ["P01", "wood"], ["P07", "stone"]]:
		var value: float = _amount(biomass, String(pair[0]), stand_id)
		if value >= 1.0 and value > best_value:
			best_value = value
			best_species = String(pair[0])
			best_item = String(pair[1])
	return {"ok": true, "kind": "gather", "name": "줍기", "count": 1, "target": p, "payload": {"cell_id": stand_id, "species_id": best_species, "item_id": best_item, "amount": 1, "distance": 0.0}}

## 벨 수 있으면 베기 결정, 아니면 {}. 그려진 나무가 손 닿는 곳에 있어야 하고 그 나무가 선 칸의 P01에서 뺀다
func _chop_here(host: Variant, biomass: Dictionary, pxz: Vector2, aim: Vector2, front: Vector2, stand_y: float) -> Dictionary:
	var Fall := preload("res://render/tree_fall.gd")
	var tree: Dictionary = {}
	var at: Vector2 = aim
	var need: int = 3
	if Fall.drawn(host):
		tree = Fall.find(host, pxz, aim, front, host.has_meta("tool_aim"))
		if tree.is_empty():
			return {}
		at = Vector2(tree["pos"].x, tree["pos"].z)
		need = 3 - Fall.taken(host, at)
	var cell_id: int = Grid.cell_id(Grid.world_to_cell(at))
	if need < 1 or _amount(biomass, "P01", cell_id) < float(need):
		return {}
	var y: float = stand_y
	if not tree.is_empty():
		y = tree["pos"].y
	elif host._world != null and host._world.has_method("height_at"):
		y = float(host._world.height_at(at))
	return {"ok": true, "kind": "chop", "name": "베기", "count": need, "tree": tree, "target": Vector3(at.x, y, at.y), "payload": {"cell_id": cell_id, "species_id": "P01", "item_id": "log", "amount": 1, "distance": 1.5}}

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
		var tree: Dictionary = decision.get("tree", {})
		if not tree.is_empty():
			preload("res://render/tree_fall.gd").record(host as Node3D, tree, done)  # 다 벤 때에만 쓰러지고 밑동이 남는다
		elif done == count:
			preload("res://render/stumps.gd").add(host as Node3D, decision.get("target", Vector3.ZERO), int(payload.get("cell_id", 0)))
	return {"ok": ok, "kind": kind, "name": name, "count": count, "done": done, "code": code, "amount": amount, "results": results}

func _touch_react(host: Object, view: Dictionary, result: Dictionary) -> void:
	if host == null or not is_instance_valid(host):
		return
	var events_value: Variant = result.get("events", [])
	if not (events_value is Array):
		return
	var events: Array = events_value as Array
	if events.is_empty():
		return
	var first_value: Variant = events[0]
	if not (first_value is Dictionary):
		return
	var first: Dictionary = first_value as Dictionary
	var type_value: Variant = first.get("type", "")
	if not (type_value is String) or (type_value as String) != "gather":
		return
	var stage_value: Variant = host.get_meta("view_stage") if host.has_meta("view_stage") else null
	if not is_instance_valid(stage_value) and host is Node:
		stage_value = (host as Node).get_node_or_null("BushRoot")  # 숲 무대가 없는 먼 들판
	if not is_instance_valid(stage_value) or not (stage_value is Node3D):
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
	if first.has("species_id"):
		var species_value: Variant = first.get("species_id", "")
		info["species_id"] = String(species_value) if species_value is String else ""
	if first.has("item_id"):
		var item_value: Variant = first.get("item_id", "")
		info["item_id"] = String(item_value) if item_value is String else ""
	var cell_id: Variant = first.get("cell_id", -1)
	if cell_id is int and int(cell_id) >= 0:  # 실제로 딴 칸의 덤불과 풀
		info["spot"] = Grid.cell_center(Grid.id_to_cell(int(cell_id)))
	preload("res://render/touch_react.gd").new().react(stage, target, hand, info)
