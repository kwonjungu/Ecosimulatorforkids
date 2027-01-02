# file: render/tree_fall.gd
# 도끼로 벤 나무. 화면에 그려진 한 그루를 골라 쓰러뜨리고, 그 자리의 인스턴스만 크기 0으로 숨긴다(묶음은 다시 만들지 않는다).
# 설계: 생태는 16m 칸의 P01 양, 화면은 나무 한 그루. 나무가 선 칸의 P01에서 빼고, 3개를 다 받은 때에만 그 나무가 없어진다.
# 벤 기록은 host meta "felled" = [[x, y, z, 줄기 반지름, 받은 수, 종류 번호], ...]. 저장에도 이대로 들어간다.
extends RefCounted

const Grid := preload("res://core/grid.gd")
const Stumps := preload("res://render/stumps.gd")
const Solids := preload("res://world/solids.gd")
const Footprints := preload("res://world/footprints.gd")

const LOGS: int = 3
const REACH_M: float = 2.2  # 몸 가운데에서 줄기 가운데까지
const FRONT_DOT: float = 0.3  # 몸 앞 72도 안
const SPARE_M: float = 1.5  # 둘레를 훑어 둘 때의 여유
const SAME_M: float = 0.8  # 이 안의 나무는 벤 그 나무다(다시 그린 숲에서도)
const SPOT_CELL: float = 4.0
const KINDS: Array[String] = ["tree_conifer", "tree_broad", "wind_pine"]


## 나무를 그리는 것이 있는 장면인가(화면 없는 흉내 장면에는 없다)
static func drawn(host: Variant) -> bool:
	return host is Node and ((host as Node).has_meta("scatter_view") or (host as Node).has_meta("view_stage"))


## 손에 닿는 나무 가운데 벨 자리(aim)에 가장 가까운 그루. 없으면 {}.
## 안내 글이 프레임마다 물으므로 둘레를 넉넉히 한 번 훑어 두고, 1.5m 벗어나거나 0.5초가 지날 때만 다시 훑는다.
## 고르기는 그 목록에서 매번 하므로 안내는 늦지 않는다
static func find(host: Node, body: Vector2, aim: Vector2, front: Vector2, aimed: bool) -> Dictionary:
	var rev: int = int(host.get_meta("felled_rev", 0))
	var now: int = Time.get_ticks_msec()
	var kept: Array = host.get_meta("tree_near") if host.has_meta("tree_near") else []
	var fresh: bool = not kept.is_empty() and kept[2] == rev and now - int(kept[1]) < 500 and body.distance_to(kept[0]) <= SPARE_M
	if fresh:
		for tree: Dictionary in kept[3]:
			if not is_instance_valid(tree["node"]):
				fresh = false
				break
	if not fresh:
		kept = [body, now, rev, _near(host, body, REACH_M + SPARE_M, false)]
		host.set_meta("tree_near", kept)
	var best: Dictionary = {}
	var best_d: float = INF
	for tree: Dictionary in kept[3]:
		var at := Vector2(tree["pos"].x, tree["pos"].z)
		var off: float = at.distance_to(body)
		# 누를 때 고른 것은 방향을 다시 묻지 않는다
		if off > REACH_M or (not aimed and off > 0.01 and (at - body).normalized().dot(front) < FRONT_DOT):
			continue
		var d: float = at.distance_squared_to(aim)
		if aimed and d > SAME_M * SAME_M:  # 고른 그 그루만. 없으면 다른 나무(등 뒤)를 대신 베지 않는다
			continue
		if d < best_d:
			best_d = d
			best = tree
	return best


static func taken(host: Node, xz: Vector2) -> int:
	for row: Array in host.get_meta("felled", []):
		if Vector2(row[0], row[2]).distance_to(xz) < 0.5:
			return int(row[4])
	return 0


## 이 그루에서 통나무 done개를 받았다. 세 개가 되면 쓰러진다
static func record(host: Node3D, tree: Dictionary, done: int) -> void:
	var at: Vector3 = tree["pos"]
	var rows: Array = host.get_meta("felled", [])
	var row: Array = []
	for old: Array in rows:
		if Vector2(old[0], old[2]).distance_to(Vector2(at.x, at.z)) < 0.5:
			row = old
	if row.is_empty():
		row = [at.x, at.y, at.z, _trunk_radius(tree), 0, KINDS.find(String(tree["kind"]))]
		rows.append(row)
	row[4] = int(row[4]) + done
	host.set_meta("felled", rows)
	host.remove_meta("tree_near")
	if int(row[4]) < LOGS:
		return
	_add_spot(host, Vector2(at.x, at.z))
	_hide(host, Vector2(at.x, at.z))
	var made: Dictionary = Stumps.add(host, at, Grid.cell_id(Grid.world_to_cell(Vector2(at.x, at.z))), Stumps.MAX_TREE_STUMPS)
	if bool(made.get("ok", false)):
		_size_stump(made["stump"], float(row[3]))
		Stumps.dress(host, made["stump"], String(tree["kind"]))
	_drop(host, tree)


static func pack(host: Node) -> Array:
	return (host.get_meta("felled", []) as Array).duplicate(true)


## 불러오기: 지금 숨긴 것을 되살리고 저장의 것을 숨긴다. 뒤에 새로 그려지는 묶음은 mask()가 숨긴다.
## 밑동(Stumps.restore) 뒤에 부른다
static func restore(host: Node, list: Variant) -> void:
	for child: Node in host.get_children():
		if child.has_meta("falling_tree"):
			child.free()
	for row: Array in host.get_meta("felled", []):
		if int(row[4]) >= LOGS:
			_show(host, Vector2(row[0], row[2]))
	var rows: Array = []
	if list is Array:
		for row: Variant in list:
			if row is Array and (row as Array).size() >= 5:
				var kind: int = clampi(int(row[5]), 0, KINDS.size() - 1) if (row as Array).size() > 5 else 0
				rows.append([float(row[0]), float(row[1]), float(row[2]), float(row[3]), int(row[4]), kind])
	host.set_meta("felled", rows)
	host.set_meta("felled_spots", {})
	host.remove_meta("tree_near")
	var stumps: Node = host.get_node_or_null("Stumps")
	for row: Array in rows:
		if int(row[4]) < LOGS:
			continue
		_add_spot(host, Vector2(row[0], row[2]))
		_hide(host, Vector2(row[0], row[2]))
		for stump: Node in stumps.get_children() if stumps != null else []:
			var at: Vector3 = (stump as Node3D).position
			if Vector2(at.x, at.z).distance_to(Vector2(row[0], row[2])) < 0.1:
				_size_stump(stump as Node3D, float(row[3]))
				Stumps.dress(host, stump as Node3D, KINDS[int(row[5])])
	_bump(host, [])


## 새로 만드는 묶음의 버퍼에서 벤 나무를 숨긴다. origin은 그 묶음 노드의 자리. 해당이 없으면 받은 것을 그대로 돌려준다
static func mask(host: Node, buffer: PackedFloat32Array, origin: Vector3, mm: MultiMesh) -> PackedFloat32Array:
	var spots: Dictionary = host.get_meta("felled_spots", {})
	if spots.is_empty():
		return buffer
	var out: PackedFloat32Array = buffer
	var saved: Dictionary = {}
	for k: int in range(0, buffer.size(), 16):
		if not _is_spot(spots, Vector2(origin.x + buffer[k + 3], origin.z + buffer[k + 11])):
			continue
		if saved.is_empty():
			out = buffer.duplicate()
		saved[k] = _basis_floats(buffer, k)
		_zero(out, k)
	if not saved.is_empty():
		mm.set_meta("felled_orig", saved)
	return out


static func _add_spot(host: Node, xz: Vector2) -> void:
	var spots: Dictionary = host.get_meta("felled_spots", {})
	var key := Vector2i((xz / SPOT_CELL).floor())
	if not spots.has(key):
		spots[key] = []
	(spots[key] as Array).append(xz)
	host.set_meta("felled_spots", spots)


static func _is_spot(spots: Dictionary, xz: Vector2) -> bool:
	var key := Vector2i((xz / SPOT_CELL).floor())
	for dx: int in range(-1, 2):
		for dz: int in range(-1, 2):
			for at: Vector2 in spots.get(key + Vector2i(dx, dz), []):
				if at.distance_squared_to(xz) < SAME_M * SAME_M:
					return true
	return false


static func _basis_floats(buffer: PackedFloat32Array, k: int) -> PackedFloat32Array:
	return PackedFloat32Array([buffer[k], buffer[k + 1], buffer[k + 2], buffer[k + 4], buffer[k + 5], buffer[k + 6], buffer[k + 8], buffer[k + 9], buffer[k + 10]])


static func _zero(buffer: PackedFloat32Array, k: int) -> void:
	for j: int in [0, 1, 2, 4, 5, 6, 8, 9, 10]:
		buffer[k + j] = 0.0


static func _buffer(mm: MultiMesh) -> PackedFloat32Array:
	if mm.has_meta("near_masked"):  # 가까운 것을 숨겨 둔 묶음(render/near_solids.gd): 숨긴 것은 벤 것이 아니다
		return mm.get_meta("trace_buffer")
	if mm.has_meta("cpu_buffer"):
		return mm.get_meta("cpu_buffer")
	if mm.has_meta("trace_buffer") and not mm.has_meta("touched"):
		return mm.get_meta("trace_buffer")
	return mm.buffer


static func _write(host: Node, node: MultiMeshInstance3D, buffer: PackedFloat32Array) -> void:
	var mm: MultiMesh = node.multimesh
	mm.buffer = buffer
	mm.set_meta("trace_buffer", buffer)
	if mm.has_meta("cpu_buffer"):
		mm.set_meta("cpu_buffer", buffer)
	if node.has_meta("trace_buffer"):
		node.set_meta("trace_buffer", buffer)
	var view: Variant = host.get_meta("scatter_view") if host.has_meta("scatter_view") else null
	if view is Object and (view as Object).get("_near") != null and (view as Object).get("_near").has_method("redo"):
		(view as Object).get("_near").redo(node)
	var zone: Variant = host.get_meta("view_zone") if host.has_meta("view_zone") else null
	if zone is RefCounted:  # 멀리서 합쳐 그리는 덩어리도 다시 짜게 한다
		var merge: Variant = (zone as RefCounted).get("_merge")
		if merge is RefCounted:
			(merge as RefCounted).call("stale", node.get_instance_id())


static func _hide(host: Node, xz: Vector2) -> void:
	var stale: Array = []
	for tree: Dictionary in _near(host, xz, SAME_M, false):
		var node: MultiMeshInstance3D = tree["node"]
		var k: int = tree["k"]
		var buffer: PackedFloat32Array = _buffer(node.multimesh).duplicate()
		var saved: Dictionary = node.multimesh.get_meta("felled_orig", {})
		saved[k] = _basis_floats(buffer, k)
		node.multimesh.set_meta("felled_orig", saved)
		_zero(buffer, k)
		_write(host, node, buffer)
		stale.append(node.get_instance_id())
	# 부딪힘(world/solids.gd)이 옛 자리를 버리게 한다
	var grove: Node = _grove(host)
	if grove != null:
		stale.append(grove.get_instance_id())
	_bump(host, stale)


static func _show(host: Node, xz: Vector2) -> void:
	var stale: Array = []
	for tree: Dictionary in _near(host, xz, SAME_M, true):
		var node: MultiMeshInstance3D = tree["node"]
		var k: int = tree["k"]
		var saved: Dictionary = node.multimesh.get_meta("felled_orig", {})
		if not saved.has(k):
			continue
		var buffer: PackedFloat32Array = _buffer(node.multimesh).duplicate()
		var was: PackedFloat32Array = saved[k]
		var i: int = 0
		for j: int in [0, 1, 2, 4, 5, 6, 8, 9, 10]:
			buffer[k + j] = was[i]
			i += 1
		saved.erase(k)
		_write(host, node, buffer)
		stale.append(node.get_instance_id())
	var grove: Node = _grove(host)
	if grove != null:
		stale.append(grove.get_instance_id())
	_bump(host, stale)


## 부딪힘이 버릴 노드를 쌓아 둔다(불러올 때는 여러 그루가 한꺼번에 바뀐다)
static func _bump(host: Node, gone: Array) -> void:
	var stale: Array = host.get_meta("felled_stale", [])
	stale.append_array(gone)
	host.set_meta("felled_stale", stale.slice(maxi(0, stale.size() - 200)))
	host.set_meta("felled_rev", int(host.get_meta("felled_rev", 0)) + 1)


static func _grove(host: Node) -> Node:
	var stage: Variant = host.get_meta("view_stage") if host.has_meta("view_stage") else null
	return (stage as Node).get_node_or_null("GroveRoot") if is_instance_valid(stage) else null


## 둘레의 그려진 나무들. hidden은 크기 0으로 숨긴 것도 센다
static func _near(host: Node, xz: Vector2, reach: float, hidden: bool) -> Array:
	var out: Array = []
	var grove: Node = _grove(host)
	if grove != null:
		var assets: Dictionary = grove.get_meta("solid_assets", {})
		for child: Node in grove.get_children():
			var node := child as MultiMeshInstance3D
			if node == null or node.multimesh == null:
				continue
			var mm: MultiMesh = node.multimesh
			if not mm.has_meta("tree_of"):
				mm.set_meta("tree_of", _tree_of(mm, assets))
			var of: Array = mm.get_meta("tree_of")
			# 8m 칸 묶음이라 첫 그루에서 12m 넘게 떨어지지 않는다
			if of.is_empty() or (of[2] as Vector2).distance_to(xz) > 12.0 + reach:
				continue
			_scan(out, node, of[0], assets[of[0]][of[1]], xz, reach, hidden)
	var view: Variant = host.get_meta("scatter_view") if host.has_meta("scatter_view") else null
	var scatter: Dictionary = host.get_meta("scatter_assets", {})
	var groups: Variant = view.get("_groups") if view is Object else null
	if not (groups is Dictionary) or scatter.is_empty():
		return out
	for kind: String in KINDS:
		for unit_kind: int in [0, 1]:
			var size: float = 16.0 if unit_kind == 0 else 64.0
			var shift := Vector2.ZERO if unit_kind == 0 else Vector2(1024.0, 1024.0)
			var low := Vector2i(((xz - Vector2(reach, reach) + shift) / size).floor())
			var high := Vector2i(((xz + Vector2(reach, reach) + shift) / size).floor())
			for x: int in range(low.x, high.x + 1):
				for y: int in range(low.y, high.y + 1):
					for variant: int in (scatter.get(kind, []) as Array).size():
						var g: Variant = (groups as Dictionary).get(view._key_str(unit_kind, Vector2i(x, y), kind, variant))
						if g == null:
							continue
						var shown: Dictionary = g if g.get("built", false) else g.get("old", {})
						var made: Variant = shown.get("node", null)
						if is_instance_valid(made) and made is MultiMeshInstance3D:
							_scan(out, made, kind, scatter[kind][variant], xz, reach, hidden)
	return out


## 숲 묶음이 나무면 [종류, 모양 번호, 첫 그루 자리], 아니면 []
static func _tree_of(mm: MultiMesh, assets: Dictionary) -> Array:
	var buffer: PackedFloat32Array = _buffer(mm)
	if buffer.size() < 16:
		return []
	for kind: String in KINDS:
		var variants: Array = assets.get(kind, [])
		for v: int in variants.size():
			if (variants[v]["lods"] as Array).has(mm.mesh):
				return [kind, v, Vector2(buffer[3], buffer[11])]
	return []


static func _scan(out: Array, node: MultiMeshInstance3D, kind: String, variant: Dictionary, xz: Vector2, reach: float, hidden: bool) -> void:
	var mm: MultiMesh = node.multimesh
	if mm == null:
		return
	var buffer: PackedFloat32Array = _buffer(mm)
	var base: Vector3 = node.position
	# 묶음마다 한 번만 4m 칸으로 나눠 둔다. 숨겨도 자리는 그대로라 다시 나눌 일이 없다
	if not mm.has_meta("tree_index"):
		var made: Dictionary = {}
		for k: int in range(0, buffer.size(), 16):
			var cell := Vector2i(floori((base.x + buffer[k + 3]) / SPOT_CELL), floori((base.z + buffer[k + 11]) / SPOT_CELL))
			if not made.has(cell):
				made[cell] = []
			(made[cell] as Array).append(k)
		mm.set_meta("tree_index", made)
	var index: Dictionary = mm.get_meta("tree_index")
	var low := Vector2i(((xz - Vector2(reach, reach)) / SPOT_CELL).floor())
	var high := Vector2i(((xz + Vector2(reach, reach)) / SPOT_CELL).floor())
	for x: int in range(low.x, high.x + 1):
		for y: int in range(low.y, high.y + 1):
			for k: int in index.get(Vector2i(x, y), []):
				var pos: Vector3 = base + Vector3(buffer[k + 3], buffer[k + 7], buffer[k + 11])
				if Vector2(pos.x, pos.z).distance_to(xz) > reach:
					continue
				var basis := Basis(Vector3(buffer[k], buffer[k + 4], buffer[k + 8]), Vector3(buffer[k + 1], buffer[k + 5], buffer[k + 9]), Vector3(buffer[k + 2], buffer[k + 6], buffer[k + 10]))
				if not hidden and basis.y.length_squared() < 0.0001:
					continue
				out.append({"node": node, "k": k, "pos": pos, "basis": basis, "kind": kind, "variant": variant, "custom": Color(buffer[k + 12], buffer[k + 13], buffer[k + 14], buffer[k + 15])})


static func _trunk_radius(tree: Dictionary) -> float:
	var parts: Array = Solids.shape_of(tree["variant"]["lods"][0], true)
	var r: float = float((parts[0][1] as Vector3).x) if not parts.is_empty() else 0.22
	return clampf(r * (tree["basis"] as Basis).x.length(), 0.14, 0.45)


static func _size_stump(stump: Node3D, radius: float) -> void:
	var s: float = clampf(radius * 1.15 / 0.24, 0.7, 2.0)
	stump.scale = Vector3(s, 1.0, s)


static func _drop(host: Node3D, tree: Dictionary) -> void:
	var at: Vector3 = tree["pos"]
	var basis: Basis = tree["basis"]
	var scale: float = basis.y.length()
	var tall: float = maxf(float(tree["variant"].get("height", 8.0)) * scale, 2.0)
	var crown: float = maxf(float(tree["variant"].get("radius", 2.0)) * scale * 0.82, 0.5)
	var player: Variant = host.get("_player")
	var from: Vector3 = (player as Node3D).position if player is Node3D else at + Vector3.BACK
	var dir: Vector2 = _way(host, Vector2(at.x, at.z), Vector2(from.x, from.z), tall, crown)
	var rooms: Array = Footprints.of(host)
	var thick: Array = _thick_near(host, Vector2(at.x, at.z), tall)
	var stop: float = _first_hit(Vector2(at.x, at.z), Vector2(from.x, from.z), dir, tall, crown, rooms, thick)
	for child: Node in host.get_children():  # 기대 남은 나무의 받침을 지금 베는 것일 수 있다
		if child is Falling and (child as Falling).leaning and (child as Falling).position.distance_to(at) < 20.0:
			(child as Falling).release()
	var falling := Falling.new()
	falling.set_meta("falling_tree", true)
	falling.position = at + Vector3(0.0, Stumps.HEIGHT * 0.85, 0.0)
	falling.axis = Vector3.UP.cross(Vector3(dir.x, 0.0, dir.y)).normalized()
	falling.end = _rest_angle(host.get("_world"), at, dir, tall, crown)
	falling.rest = falling.end
	if stop < tall:  # 막혔다: 줄기 끝이 걸리는 각에서 비스듬히 멈춘다
		falling.end = minf(falling.end, maxf(asin(stop / tall), 0.25))
		falling.turn = _slip(Vector2(at.x, at.z), Vector2(from.x, from.z), dir, tall, crown, rooms, thick, stop)
		if falling.turn != 0.0:
			falling.rest = _rest_angle(host.get("_world"), at, dir.rotated(falling.turn), tall, crown)
		falling.leaning = falling.turn == 0.0
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = Solids.cut_of(tree["variant"]["lods"][0])  # 밑의 뿌리를 깎은 것
	mm.instance_count = 1
	mm.set_instance_transform(0, Transform3D(basis, Vector3.ZERO))
	mm.set_instance_custom_data(0, tree["custom"])
	var body := MultiMeshInstance3D.new()
	body.multimesh = mm
	falling.add_child(body)
	host.add_child(falling)
	var sound: Variant = host.get_meta("sound") if host.has_meta("sound") else null
	if sound is Object and (sound as Object).has_method("play_action"):
		sound.play_action("fell", "start", falling.position)
		falling.thud_at = at + Vector3(dir.x, 0.0, dir.y) * tall * 0.45
		falling.sound = sound


## 쓰러질 쪽: 도끼질한 쪽의 반대편(좌우 60도)에서 굵은 나무, 시설, 사람을 치지 않는 첫 방향.
## 다 막혔으면 가장 멀리 가서 걸리는 쪽
static func _way(host: Node, tree: Vector2, person: Vector2, tall: float, crown: float) -> Vector2:
	var away: Vector2 = (tree - person).normalized() if tree.distance_to(person) > 0.01 else Vector2(0.0, 1.0)
	var rooms: Array = Footprints.of(host)
	var thick: Array = _thick_near(host, tree, tall)
	var best: Vector2 = away
	var best_reach: float = -1.0
	for turn: float in [0.0, 15.0, -15.0, 30.0, -30.0, 45.0, -45.0, 60.0, -60.0]:
		var dir: Vector2 = away.rotated(deg_to_rad(turn))
		var reach: float = _first_hit(tree, person, dir, tall, crown, rooms, thick)
		if reach > best_reach:
			best_reach = reach
			best = dir
		if reach == INF:
			break
	return best


## 걸린 줄기에서 미끄러져 마저 누울 수 있는 돌림(라디안). 걸린 나무의 반대쪽으로만 돌려 뚫고 지나가지 않는다. 0이면 갈 데가 없다
static func _slip(tree: Vector2, person: Vector2, dir: Vector2, tall: float, crown: float, rooms: Array, thick: Array, stop: float) -> float:
	var side: float = 0.0
	for row: Array in thick:
		var off: Vector2 = (row[0] as Vector2) - tree
		if is_equal_approx(off.dot(dir), stop):
			side = 1.0 if off.cross(dir) >= 0.0 else -1.0
	if side == 0.0:  # 집이나 사람에 걸렸다
		return 0.0
	for step_no: int in range(1, 15):
		var turn: float = side * deg_to_rad(7.5 * step_no)
		var reach: float = _first_hit(tree, person, dir.rotated(turn), tall, crown, rooms, thick)
		if reach == INF:
			return turn
		if reach < stop - 0.01:  # 돌아가는 길에 더 가까운 것이 있다
			break
	return 0.0


## 둘레의 서 있는 굵은 나무 [[자리, 줄기 반지름]]. 어린나무(4m 아래)는 쓰러지는 나무를 막지 못한다
static func _thick_near(host: Node, tree: Vector2, reach: float) -> Array:
	var out: Array = []
	for other: Dictionary in _near(host, tree, reach, false):
		var at := Vector2(other["pos"].x, other["pos"].z)
		if at.distance_to(tree) < SAME_M:
			continue
		if float(other["variant"].get("height", 8.0)) * (other["basis"] as Basis).y.length() >= 4.0:
			out.append([at, _trunk_radius(other)])
	return out


## dir로 누울 때 처음 닿는 데까지의 거리. 끝까지 비었으면 INF
static func _first_hit(tree: Vector2, person: Vector2, dir: Vector2, tall: float, crown: float, rooms: Array, thick: Array) -> float:
	var hit: float = INF
	for row: Array in thick:
		var off: Vector2 = (row[0] as Vector2) - tree
		var along: float = off.dot(dir)
		if along <= 0.0 or along > tall:
			continue
		var wide: float = float(row[1]) + 0.3 + (crown * 0.3 if along > tall * 0.35 else 0.0)
		if absf(off.cross(dir)) < wide:
			hit = minf(hit, along)
	var s: float = 0.8
	while s <= tall and s < hit:
		var p: Vector2 = tree + dir * s
		var wide: float = 0.35 + (crown * 0.6 if s > tall * 0.35 else 0.0)
		if Footprints.inside(rooms, p, wide) or person.distance_to(p) < wide + 0.4:
			return s
		s += 0.5
	return hit


## 곧게 선 데서 눕는 각(라디안). 비탈이면 먼저 닿는 곳에서 멈춘다
static func _rest_angle(world: Variant, at: Vector3, dir: Vector2, tall: float, crown: float) -> float:
	var lift: float = -INF
	for share: float in [0.3, 0.55, 0.8, 0.95]:
		var d: float = tall * share
		var ground: float = at.y
		if world is Object and (world as Object).has_method("height_at"):
			ground = float((world as Object).call("height_at", Vector2(at.x, at.z) + dir * d))
		var thick: float = crown * 0.45 if share > 0.4 else 0.2
		lift = maxf(lift, atan2(ground + thick - at.y - Stumps.HEIGHT, d))
	return clampf(PI * 0.5 - lift, 0.5, 2.0)


class Falling extends Node3D:
	const FALL := 1.8  # 눕는 데 걸리는 때
	const BOUNCE := 0.5
	const REST := 1.6
	const SINK := 0.9
	const SLIP := 3.5  # 걸린 데서 미끄러져 마저 눕는 데 걸리는 때
	var axis := Vector3.RIGHT
	var end := 1.4
	var rest := 1.4  # 다 누운 각. end보다 크면 걸렸다가 마저 눕는다
	var turn := 0.0  # 미끄러지며 도는 각
	var leaning := false  # 갈 데가 없어 기대 남는다
	var time := 0.0
	var sound: Variant = null  # 땅에 닿을 때 한 번
	var thud_at := Vector3.ZERO

	## 눕는 각. 처음엔 천천히 갈수록 빠르게, 닿으면 짧게 두 번 튕긴다
	func angle(t: float) -> float:
		if t < FALL:
			var u: float = t / FALL
			return end * (0.05 * u + 0.95 * u * u * u)
		var b: float = (t - FALL) / BOUNCE
		if b >= 1.0:
			return end
		if b < 0.65:
			return end - 0.085 * sin(PI * b / 0.65)
		return end - 0.025 * sin(PI * (b - 0.65) / 0.35)

	func _process(delta: float) -> void:
		step(delta)

	## 기대 남은 것을 다시 눕힌다(그 자리에서 곧게)
	func release() -> void:
		leaning = false
		set_process(true)

	func step(delta: float) -> void:
		time += delta
		basis = Basis(axis, angle(time))
		if time >= FALL and is_instance_valid(sound):
			sound.play_action("fell", "contact", thud_at)
			sound = null
		var late: float = time - FALL - BOUNCE - REST
		if late <= 0.0:
			return
		if leaning:
			time = FALL + BOUNCE + REST
			set_process(false)
			return
		if rest > end + 0.05:  # 먼저 옆으로 벗어나며 점점 빨리 눕는다
			var u: float = minf(late / SLIP, 1.0)
			basis = Basis(axis.rotated(Vector3.UP, -turn * u * (2.0 - u)), lerpf(end, rest, u * u))
			late -= SLIP + REST
		if late > 0.0:
			position.y -= delta * 1.6  # 땅으로 가라앉으며 사라진다
		if late >= SINK:
			queue_free()
