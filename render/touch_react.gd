# file: render/touch_react.gd
extends Node3D

const _BODIES: Array[String] = ["body", "body_v1", "body_v2", "body_v3"]  # 덤불 모양별 노드(render/bush.gd)
const REACT_SECONDS := 0.8
const PRESS_METERS := 0.14
const FIND_RADIUS := 12.0
const HAND_RADIUS := 2.5
const CELL_REACH := 8.0  # 딴 칸(16m)의 덤불은 칸 한가운데 있다
const Grid := preload("res://core/grid.gd")
const _HIDE_ORIGIN := Vector3(0.0, -1000.0, 0.0)

var _parent: Node3D = null
var _target: Vector3 = Vector3.ZERO
var _hand: Vector3 = Vector3.ZERO
var _kind: String = ""
var _elapsed: float = 0.0
var _hidden: Array[Dictionary] = []
var _has_shake: bool = false
var _shake_mm: MultiMesh = null
var _shake_index: int = -1
var _shake_orig: Transform3D = Transform3D()

func react(parent: Node3D, target: Vector3, hand: Vector3, info: Dictionary) -> Dictionary:
	if parent == null or not is_instance_valid(parent) or not (parent is Node3D) or not parent.is_inside_tree() or not (is_finite(target.x) and is_finite(target.y) and is_finite(target.z) and is_finite(hand.x) and is_finite(hand.y) and is_finite(hand.z)): return _fail()
	var ok_val: Variant = info.get("ok", false)
	var amt_val: Variant = info.get("amount", 0)
	if typeof(ok_val) != TYPE_BOOL or not bool(ok_val) or typeof(amt_val) != TYPE_INT: return _fail()
	var amount: int = amt_val
	if amount < 1: return _fail()
	for child: Node in parent.get_children():
		if child.is_queued_for_deletion() or not child.is_in_group("touch_react") or not child.has_meta("target"): continue
		var old_val: Variant = child.get_meta("target")
		if old_val is Vector3:
			var old_target: Vector3 = old_val
			if old_target.distance_to(target) < 1.0: return _fail()
	var species_value: Variant = info.get("species_id", "")
	var item_value: Variant = info.get("item_id", "")
	var species_id: String = String(species_value) if species_value is String else ""
	var item_id: String = String(item_value) if item_value is String else ""
	var known: bool = info.has("species_id") or info.has("item_id")
	var spot: Variant = info.get("spot")
	var plan: Dictionary = _plan(parent, target, hand, amount, species_id, item_id, known, spot if spot is Vector2 else Vector2.INF)
	if not bool(plan.get("ok", false)): return _fail()
	target = plan.get("at", target)  # 다른 자리의 덤불이면 흔들림과 잎 조각도 거기서
	_parent = parent
	_target = target
	_hand = hand
	_kind = String(plan["kind"])
	_hidden = plan["hidden"]
	_has_shake = bool(plan["has_shake"])
	if _has_shake:
		_shake_mm = plan["shake_mm"]
		_shake_index = int(plan["shake_index"])
		_shake_orig = plan["orig"]
	parent.add_child(self)
	add_to_group("touch_react")
	set_meta("target", target)
	_apply_frame(0.0)
	var plucked: int = _hidden.size()
	return {"ok": true, "node": self, "plucked": plucked, "particles": _spawn_particles(target, plucked, _kind)}

func _process(delta: float) -> void:
	if is_queued_for_deletion(): return
	if is_finite(delta) and delta >= 0.0: _elapsed += delta
	var k: float = clampf(_elapsed / REACT_SECONDS, 0.0, 1.0)
	_apply_frame(k)
	if k >= 1.0: queue_free()

func _fail() -> Dictionary:
	queue_free()
	return {"ok": false}

func _nearest(picks: Array[Dictionary], limit: int) -> Array[Dictionary]:
	var chosen: Array[Dictionary] = []
	for step: int in range(mini(limit, picks.size())):
		var nearest: int = 0
		for i: int in range(1, picks.size()):
			if picks[i]["d"] < picks[nearest]["d"]: nearest = i
		chosen.append(picks[nearest])
		picks.remove_at(nearest)
	return chosen

func _plan(parent: Node3D, target: Vector3, hand: Vector3, amount: int, species_id: String, item_id: String, known: bool, spot: Vector2 = Vector2.INF) -> Dictionary:
	var bush_react: bool = species_id == "P03" or item_id == "berry"
	var grass_react: bool = species_id == "P04" or item_id == "fiber"
	if known and not bush_react and not grass_react:
		return {"ok": false}
	var body_mm: MultiMesh = null
	var body_i: int = -1
	var body_o: Vector3 = Vector3.ZERO
	var best: float = INF
	for body_name: String in _BODIES:
		var mm: MultiMesh = _named_mm(parent, body_name) if not known or bush_react else null
		if mm == null:
			continue
		var body_buf: PackedFloat32Array = _buffer(mm)
		for i: int in range(mm.instance_count):
			var o: Vector3 = _xf(mm, body_buf, i).origin
			var d: float = o.distance_to(target)
			var near: bool = d <= FIND_RADIUS and (not known or Vector2(o.x, o.z).distance_to(Vector2(hand.x, hand.z)) <= HAND_RADIUS)
			if spot.is_finite():
				d = Vector2(o.x, o.z).distance_to(spot)
				near = d <= CELL_REACH
			if near and d < best:
				best = d
				body_mm = mm
				body_i = i
				body_o = o
	if body_i >= 0:
		var picks: Array[Dictionary] = []
		var fruit_mm: MultiMesh = _named_mm(parent, "fruit")
		if fruit_mm != null:
			var fruit_buf: PackedFloat32Array = _buffer(fruit_mm)
			for j: int in range(fruit_mm.instance_count):
				var fo: Vector3 = _xf(fruit_mm, fruit_buf, j).origin
				if fo.distance_to(body_o) <= 2.0: picks.append({"mm": fruit_mm, "index": j, "origin": fo, "d": fo.distance_to(target)})
			picks = _nearest(picks, amount)
		return {"ok": true, "at": body_o if spot.is_finite() else target, "kind": "bush", "hidden": picks, "has_shake": true, "shake_mm": body_mm, "shake_index": body_i, "orig": _xf(body_mm, _buffer(body_mm), body_i)}
	if known and bush_react:
		return {"ok": false}
	var grass_picks: Array[Dictionary] = []
	for gm: MultiMesh in _grass_mms(parent):
		var grass_buf: PackedFloat32Array = _buffer(gm)
		for gi: int in range(gm.instance_count):
			var go: Vector3 = _xf(gm, grass_buf, gi).origin
			var gd: float = go.distance_to(target)
			var at_hand: bool = not known or Vector2(go.x, go.z).distance_to(Vector2(hand.x, hand.z)) <= HAND_RADIUS
			if spot.is_finite(): at_hand = Grid.world_to_cell(Vector2(go.x, go.z)) == Grid.world_to_cell(spot)
			if go != _HIDE_ORIGIN and at_hand: grass_picks.append({"mm": gm, "index": gi, "origin": go, "d": gd})
	var nearest: Array[Dictionary] = _nearest(grass_picks, 1)
	if nearest.is_empty() or nearest[0]["d"] > FIND_RADIUS: return {"ok": false}
	grass_picks.push_front(nearest[0])
	var hidden: Array[Dictionary] = _nearest(grass_picks, amount)
	var res: Dictionary = {"ok": true, "kind": "grass", "hidden": hidden, "has_shake": not grass_picks.is_empty()}
	if bool(res["has_shake"]):
		var sc: Dictionary = _nearest(grass_picks, 1)[0]
		res["shake_mm"] = sc["mm"]
		res["shake_index"] = int(sc["index"])
		res["orig"] = _xf(sc["mm"], _buffer(sc["mm"]), int(sc["index"]))
	return res

func _apply_frame(k: float) -> void:
	if _parent == null or not is_instance_valid(_parent): return
	var hide_list: Array[MultiMesh] = []
	var shake_list: Array[MultiMesh] = []
	if _kind == "bush":
		var fmm: MultiMesh = _named_mm(_parent, "fruit")
		if fmm != null: hide_list.append(fmm)
		for body_name: String in _BODIES:
			var bmm: MultiMesh = _named_mm(_parent, body_name)
			if bmm != null: shake_list.append(bmm)
	else:
		hide_list = _grass_mms(_parent)
		shake_list = hide_list
	var used: Dictionary = {}
	for h: int in range(_hidden.size()):
		var rec: Dictionary = _hidden[h]
		var slot: Dictionary = _resolve_slot(rec["mm"], int(rec["index"]), rec["origin"], true, hide_list, used)
		var hmm: MultiMesh = slot["mm"]
		if hmm != null:
			rec["mm"] = hmm
			rec["index"] = int(slot["index"])
			used[str(hmm.get_instance_id()) + ":" + str(rec["index"])] = true
			_put(hmm, int(rec["index"]), Transform3D(Basis(), _HIDE_ORIGIN))
	if not _has_shake: return
	var s_slot: Dictionary = _resolve_slot(_shake_mm, _shake_index, _shake_orig.origin, false, shake_list, used)
	var smm: MultiMesh = s_slot["mm"]
	if smm == null: return
	_shake_mm = smm
	_shake_index = int(s_slot["index"])
	if k >= 1.0 or k <= 0.0:
		_put(smm, _shake_index, _shake_orig)
		return
	var flat: Vector3 = Vector3(_hand.x - _target.x, 0.0, _hand.z - _target.z)
	var d: Vector3 = flat.normalized() if flat.length() >= 0.0001 else Vector3(0.0, 0.0, 1.0)
	var w: float = k / 0.2 if k <= 0.2 else exp(-3.0 * (k - 0.2) / 0.8) * cos(PI * 2.5 * (k - 0.2) / 0.8)
	_put(smm, _shake_index, Transform3D(_shake_orig.basis, _shake_orig.origin + d * (PRESS_METERS * w)))

func _resolve_slot(mm: MultiMesh, index: int, origin: Vector3, allow_hidden: bool, candidates: Array[MultiMesh], used: Dictionary) -> Dictionary:
	if mm != null and is_instance_valid(mm) and candidates.has(mm) and index >= 0 and index < mm.instance_count:
		if not used.has(str(mm.get_instance_id()) + ":" + str(index)):
			var cur: Vector3 = _xf(mm, _buffer(mm), index).origin
			if cur.distance_to(origin) <= 0.5 or (allow_hidden and cur.distance_to(_HIDE_ORIGIN) < 0.001): return {"mm": mm, "index": index}
	var best_mm: MultiMesh = null
	var best_index: int = -1
	var best_dist: float = INF
	for cand: MultiMesh in candidates:
		if cand == null or not is_instance_valid(cand): continue
		var buf: PackedFloat32Array = _buffer(cand)
		for i: int in range(cand.instance_count):
			if used.has(str(cand.get_instance_id()) + ":" + str(i)): continue
			var dist: float = _xf(cand, buf, i).origin.distance_to(origin)
			if dist <= 0.5 and dist < best_dist:
				best_dist = dist
				best_mm = cand
				best_index = i
	return {"mm": best_mm, "index": best_index}


# 화면 없는 실행은 set/get_instance_transform이 동작하지 않아 buffer로 읽고 쓴다.
# 먼저 한 번 get을 불러 엔진이 CPU 사본을 갖게 해야 buffer를 읽을 때마다 GPU에서 되읽지 않는다.
# 한 번 읽은 것은 묶음에 적어 두고 다시 되묻지 않는다(그리기 스레드를 기다리게 된다)
func _buffer(mm: MultiMesh) -> PackedFloat32Array:
	if mm.has_meta("cpu_buffer"):
		return mm.get_meta("cpu_buffer")
	var copy: PackedFloat32Array
	if mm.has_meta("trace_buffer") and not mm.has_meta("touched") and (mm.get_meta("trace_buffer") as PackedFloat32Array).size() == mm.instance_count * _stride(mm):
		copy = mm.get_meta("trace_buffer")
	else:
		mm.get_instance_transform(0)
		copy = mm.buffer
	mm.set_meta("cpu_buffer", copy)
	return copy

func _stride(mm: MultiMesh) -> int:
	return 12 + (4 if mm.use_colors else 0) + (4 if mm.use_custom_data else 0)

func _xf(mm: MultiMesh, buf: PackedFloat32Array, i: int) -> Transform3D:
	var j: int = i * _stride(mm)
	if j + 12 > buf.size(): return Transform3D()
	return Transform3D(Vector3(buf[j], buf[j + 4], buf[j + 8]), Vector3(buf[j + 1], buf[j + 5], buf[j + 9]), Vector3(buf[j + 2], buf[j + 6], buf[j + 10]), Vector3(buf[j + 3], buf[j + 7], buf[j + 11]))

func _put(mm: MultiMesh, i: int, xf: Transform3D) -> void:
	var buf: PackedFloat32Array = _buffer(mm)
	var j: int = i * _stride(mm)
	if j + 12 > buf.size(): return
	for row: int in 3:
		buf[j + row * 4] = xf.basis.x[row]
		buf[j + row * 4 + 1] = xf.basis.y[row]
		buf[j + row * 4 + 2] = xf.basis.z[row]
		buf[j + row * 4 + 3] = xf.origin[row]
	mm.buffer = buf; mm.set_meta("cpu_buffer", buf); mm.set_meta("touched", true)  # grove/merge.gd: 이 묶음은 처음 버퍼와 다르다

func _named_mm(parent: Node3D, node_name: String) -> MultiMesh:
	var node: MultiMeshInstance3D = parent.get_node_or_null(node_name) as MultiMeshInstance3D
	if node == null or node.multimesh == null or node.multimesh.instance_count <= 0: return null
	return node.multimesh

func _grass_mms(parent: Node3D) -> Array[MultiMesh]:
	var out: Array[MultiMesh] = []
	var root_node: Node = parent.get_node_or_null("GroveRoot")
	if root_node == null: return out
	var pending: Array[Node] = [root_node]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		for child: Node in node.get_children():
			if child is MultiMeshInstance3D:
				var mm: MultiMesh = (child as MultiMeshInstance3D).multimesh
				if mm != null and mm.instance_count > 0: out.append(mm)
			pending.append(child)
	return out

func _spawn_particles(target: Vector3, plucked: int, kind: String) -> int:
	var count: int = clampi(8 + 6 * plucked, 8, 32)
	var node: GPUParticles3D = GPUParticles3D.new()
	node.amount = count; node.one_shot = true
	node.lifetime = 0.7; node.explosiveness = 1.0
	node.position = target + Vector3(0.0, 0.45, 0.0)
	var parts: Array = leaf_parts(kind)
	node.process_material = parts[0]
	node.draw_pass_1 = parts[1]
	node.emitting = true
	add_child(node)
	return count

static var _leaf: Dictionary = {}

## 흩날리는 잎의 움직임과 모양. 덤불과 그 밖, 두 가지를 한 번씩만 만들어 나눠 쓴다
static func leaf_parts(kind: String) -> Array:
	var key: String = "bush" if kind == "bush" else ""
	if _leaf.has(key):
		return _leaf[key]
	var pm: ParticleProcessMaterial = ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.35
	pm.direction = Vector3.UP
	pm.spread = 60.0
	pm.initial_velocity_min = 1.0; pm.initial_velocity_max = 2.5
	pm.gravity = Vector3(0.0, -3.0, 0.0)
	pm.color = Color(0.30, 0.42, 0.16) if kind == "bush" else Color(0.78, 0.72, 0.58)
	var img: Image = Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for i: int in range(1024):
		var dx: float = (float(i & 31) + 0.5 - 16.0) / 16.0
		var dy: float = (float(i >> 5) + 0.5 - 16.0) / 16.0
		var a: float = clampf(1.0 - sqrt(dx * dx + dy * dy), 0.0, 1.0)
		img.set_pixel(i & 31, i >> 5, Color(1.0, 1.0, 1.0, a * a))
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var mesh: QuadMesh = QuadMesh.new()
	mesh.size = Vector2(0.12, 0.12); mesh.material = mat
	_leaf[key] = [pm, mesh]
	return _leaf[key]
