# file: world/solids.gd
# 단단한 것(나무 줄기, 통나무, 바위, 울타리, 천막, 긴 의자, 모닥불, 기둥, 표지판)은 걸음을 막는다.
# 충돌체는 주인공 둘레의 것만 만들고 되쓴다. 모양은 그려진 메시에서 재며 세운 캡슐과 상자뿐이다.
extends RefCounted

const Footprints := preload("res://world/footprints.gd")

const LAYER: int = 16  # 시선 검사(층 1)는 이것을 보지 않는다
const VIEW_LAYER: int = 32  # 카메라 팔만 본다. 큰 바위와 굵은 줄기처럼 화면을 가리는 것
const REACH: float = 7.0
const POOL: int = 96
const CELL: float = 16.0  # 막는 것을 찾는 눈금
const BODY_R: float = 0.35
const BODY_H: float = 1.75
const LOW_M: float = 0.37  # 이보다 낮게 솟은 것은 넘어 다닌다
const BUILT_M: float = 0.9  # 사람이 만든 것은 낮아도 올라서지 못한다
const TRUNKS: Array[String] = ["tree_conifer", "tree_broad", "wind_pine", "dead_snag", "willow_old", "willow_young", "zelkova"]

const HARD: Array[String] = ["log", "fallen_tree", "driftwood_log", "bracket_log", "driftwood_root", "rock", "boulder", "cliff_rock",
	"sea_rock", "tide_pool_rock", "lichen_rock", "rock_slab", "standing_stone", "stump", "mossy_stump", "mussel_rock", "sea_stack", "summit_cairn"]
const BIG_M: float = 2.5  # 이보다 넓고 BIG_TALL_M 보다 높은 바위는 바둑판으로 나눠 잰다(띠 하나로 재면 보이는 모양이 2m까지 삐져나와 카메라가 속에 들었다)
const BIG_TALL_M: float = 2.0
const GRID_M: float = 1.4
const SMALL_UNIT: Array[String] = ["lichen_rock"]  # 보이는 거리 100m 이하라 16m 칸 묶음이다
const BUILT: Array[String] = ["fence", "woodpile", "firewood_pile", "hearth", "clothesline", "drying_rack"]

static var _shapes: Dictionary = {}  # 메시 -> [[가운데, 반 크기, 둥근가]] (메시 좌표)
const ROOT_M: float = 0.8  # 메시 좌표. 이 아래의 뿌리 벌어짐은 쓰러지는 나무에서 깎는다
static var _cuts: Dictionary = {}  # 나무 메시 -> 밑을 깎은 메시(render/tree_fall.gd)

# 막는 것 하나 = [가운데, 방향, 반 크기, 둥근가, 종류(0 자연, 1 사람이 만든 것, 2 시설 뼈대)]
var _span: Array = []
var _span_assets: Dictionary = {}
var _keys: Array = []
var _cache: Dictionary = {}  # 그리는 노드 -> {눈금 칸: 막는 것들}
var _todo: Array = []  # 아직 재지 않은 메시. 한 걸음에 하나씩 잰다
var _queued: bool = false
var _fixed: Array = []
var _fixed_key: Array = []
var _used: Array = []
var _body: StaticBody3D = null
var _view: StaticBody3D = null
var _seen: Array = []
var _at: Vector2 = Vector2.INF
var _wait: int = 0
var _felled_rev: int = 0

func follow(player: CharacterBody3D) -> void:
	var xz := Vector2(player.position.x, player.position.z)
	if not _todo.is_empty():
		var next: Array = _todo.pop_back()
		shape_of(next[0], next[1])
		if next[1]:
			cut_of(next[0])
	_wait -= 1
	if _wait > 0 and xz.distance_squared_to(_at) < 4.0:
		return
	var host: Node = player.get_parent()
	if host == null or not host.has_node("SettlementRoot"):
		_wait = 30
		return
	_wait = 30
	_at = xz
	_queue(host)
	var found: Array = gather(host, xz)
	_apply(host, found)
	player.collision_mask |= LAYER
	_push_out(player, host.get("_world") as Object, found)

## 불러오는 동안 메시를 모두 재 둔다. 켠 직후 걸음마다 하나씩 재면 걸음이 2ms씩 늦어진다
func prepare(host: Node, xz: Vector2) -> void:
	_queue(host)
	for row: Array in _todo:
		shape_of(row[0], row[1])
		if row[1]:  # 도끼질 순간에 만들면 GPU에서 되읽느라 0.05초 멈춘다
			cut_of(row[0])
	_todo.clear()
	var view: Dictionary = host.get_meta("view_assets", {})
	for kind: String in TRUNKS:  # 가까운 숲의 메시가 흩뿌림 것과 다른 객체일 때
		for variant: Dictionary in (view.get("grove", {}) as Dictionary).get(kind, []):
			cut_of(variant["lods"][0])
	if host.has_node("SettlementRoot"):
		gather(host, xz)

## 잘린 나무의 밑: 벌어진 뿌리를 줄기 굵기 안으로 모은다(안 그러면 뿌리가 함께 떠서 돈다). 모양마다 한 번만 만든다
static func cut_of(mesh: Mesh) -> Mesh:
	if mesh.has_meta("baked_cut"):  # t113: 묶음을 구울 때 만들어 둔다. 놀이 중에 그래픽카드에서 되읽지 않는다
		return mesh.get_meta("baked_cut")
	if not (mesh is ArrayMesh) or mesh.has_meta("solid_parts"):  # 왕버들은 베지 않는다
		return mesh
	if _cuts.has(mesh):
		return _cuts[mesh]
	var parts: Array = shape_of(mesh, true)
	var radius: float = float((parts[0][1] as Vector3).x) * 1.1 if not parts.is_empty() else 0.25
	var source := mesh as ArrayMesh
	var out := ArrayMesh.new()
	for s: int in source.get_surface_count():
		var arrays: Array = source.surface_get_arrays(s)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i: int in points.size():
			var v: Vector3 = points[i]
			var wide: float = Vector2(v.x, v.z).length()
			if v.y < ROOT_M and wide > radius:
				points[i] = Vector3(v.x * radius / wide, maxf(v.y, 0.0), v.z * radius / wide)
		arrays[Mesh.ARRAY_VERTEX] = points
		out.add_surface_from_arrays(source.surface_get_primitive_type(s), arrays, [], {}, source.surface_get_format(s))
		out.surface_set_material(s, source.surface_get_material(s))
	_cuts[mesh] = out
	return out

## 지금 둘레에서 걸음을 막는 것. 가까운 것부터 POOL개까지

func gather(host: Node, xz: Vector2) -> Array:
	if _cache.size() > 600:
		_cache.clear()
	if host.has_meta("felled_rev") and int(host.get_meta("felled_rev")) != _felled_rev:  # 벤 나무의 충돌을 버린다
		_felled_rev = int(host.get_meta("felled_rev"))
		for gone: int in host.get_meta("felled_stale", []):
			_cache.erase(gone)
	var rows: Array = []
	var world: Object = host.get("_world") as Object
	var places: Node = host.get_node("SettlementRoot")
	var house := places.get_node_or_null("LM_settlement") as Node3D
	var cabin: Array = [] if house == null else [{"t": house.transform, "r": Rect2(-3.2, -2.8, 6.4, 7.2)}]
	_from_view(host, xz, rows, world, cabin)
	_from_stage(host, xz, rows, world, cabin)
	_from_ridge(host, xz, rows, world, cabin)
	var home: Node = places.get_node_or_null("HomesteadRoot")
	if home != null:
		_take(_of_home(home), xz, rows, world, [])
	for solid: Array in _structures(places):
		_consider(solid, xz, rows, world, [])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var out: Array = []
	for i: int in mini(rows.size(), POOL):
		out.append(rows[i][1])
	return out

## 흩뿌림 묶음은 이천 개가 넘는다. 다 훑지 않고 둘레 칸의 이름으로 바로 찾는다
func _from_view(host: Node, xz: Vector2, rows: Array, world: Object, cabin: Array) -> void:
	var view: Variant = host.get_meta("scatter_view") if host.has_meta("scatter_view") else null
	var assets: Dictionary = host.get_meta("scatter_assets", {})
	if view == null or assets.is_empty():
		return
	var groups: Dictionary = view.get("_groups")
	for row: Array in _keys_near(view, assets, xz):
		var g: Variant = groups.get(row[0])
		if g == null:
			continue
		# 새 묶음을 짓는 동안에는 옛 묶음이 그대로 보인다
		var shown: Dictionary = g if g.get("built", false) else g.get("old", {})
		var node: Variant = shown.get("node", null)
		if not is_instance_valid(node):
			continue
		var made := node as MultiMeshInstance3D
		_take(_of_node(made, made, row[1], row[2]), xz, rows, world, cabin)

## 둘레 칸의 묶음 이름 [이름, 메시, 종류]. 이름 글자를 만드는 일이 걸음 비용의 대부분이라 칸이 바뀔 때만 만든다
func _keys_near(view: Object, assets: Dictionary, xz: Vector2) -> Array:
	var reach := Vector2(REACH + 4.0, REACH + 4.0)
	var span: Array = [assets.size()]
	for size: float in [16.0, 64.0]:
		var shift := Vector2.ONE * (0.0 if size == 16.0 else 1024.0)
		span.append(Vector2i(((xz - reach + shift) / size).floor()))
		span.append(Vector2i(((xz + reach + shift) / size).floor()))
	if span == _span and is_same(assets, _span_assets):
		return _keys
	_span = span
	_span_assets = assets
	_keys = []
	for kind: String in TRUNKS + HARD:
		if not assets.has(kind):
			continue
		var unit_kind: int = 0 if kind in SMALL_UNIT else 1
		var low: Vector2i = span[1 + unit_kind * 2]
		var high: Vector2i = span[2 + unit_kind * 2]
		for x: int in range(low.x, high.x + 1):
			for y: int in range(low.y, high.y + 1):
				for variant: int in (assets[kind] as Array).size():
					_keys.append([view._key_str(unit_kind, Vector2i(x, y), kind, variant), assets[kind][variant]["lods"][0], kind])
	return _keys

## 가까운 숲 무대의 나무와 바닥 통나무
func _from_stage(host: Node, xz: Vector2, rows: Array, world: Object, cabin: Array) -> void:
	var stage: Variant = host.get_meta("view_stage") if host.has_meta("view_stage") else null
	if not is_instance_valid(stage):
		return
	var grove: Node = (stage as Node).get_node_or_null("GroveRoot")
	if grove == null:
		return
	var id: int = grove.get_instance_id()
	if not _cache.has(id):
		var made: Dictionary = {}
		var assets: Dictionary = grove.get_meta("solid_assets", {})
		for e: Dictionary in grove.get_meta("solid_entries", []):
			if e["kind"] in TRUNKS and not _felled(host, (e["xf"] as Transform3D).origin):
				_instance(made, e["xf"], assets[e["kind"]][int(e["variant"])]["lods"][0], e["kind"])
		for child: Node in grove.get_children():
			if child.has_meta("solid_xforms"):
				var kind: String = child.get_meta("solid_kind")
				for xf: Transform3D in child.get_meta("solid_xforms"):
					_instance(made, xf, (child as MultiMeshInstance3D).multimesh.mesh, kind)
		_cache[id] = made
	_take(_cache[id], xz, rows, world, cabin)

## 산 위 숲(render/ridge_forest.gd)의 줄기
func _from_ridge(host: Node, xz: Vector2, rows: Array, world: Object, cabin: Array) -> void:
	var ridge: Node = host.get_node_or_null("FarForest/RidgeForest")
	if ridge == null:
		return
	for tile: Node in ridge.get_children():
		if not tile.has_meta("mid") or (tile.get_meta("mid") as Vector2).distance_to(xz) > REACH + 14.0:
			continue
		var id: int = tile.get_instance_id()
		if not _cache.has(id):
			var made: Dictionary = {}
			for child: Node in tile.get_children():
				for xf: Transform3D in child.get_meta("solid_xforms"):
					_instance(made, xf, child.get_meta("lods")[0], child.get_meta("solid_kind"))
			_cache[id] = made
		_take(_cache[id], xz, rows, world, cabin)

## 숲 무대의 줄기 자리가 벤 자리인가
static func _felled(host: Node, at: Vector3) -> bool:
	var spots: Dictionary = host.get_meta("felled_spots", {})
	var key := Vector2i(floori(at.x / 4.0), floori(at.z / 4.0))
	for dx: int in range(-1, 2):
		for dz: int in range(-1, 2):
			for spot: Vector2 in spots.get(key + Vector2i(dx, dz), []):
				if spot.distance_to(Vector2(at.x, at.z)) < 0.8:
					return true
	return false

func _of_home(home: Node) -> Dictionary:
	var id: int = home.get_instance_id()
	if _cache.has(id):
		return _cache[id]
	var out: Dictionary = {}
	for holder: Node in [home, home.get_node_or_null("LandmarkPropsRoot")]:
		for child: Node in holder.get_children() if holder != null else []:
			var made := child as MultiMeshInstance3D
			if made == null or not made.has_meta("solid_kind") or made.multimesh == null:
				continue
			var kind: String = made.get_meta("solid_kind")
			if kind in BUILT or kind in HARD or kind in TRUNKS:
				_add(out, made, made.multimesh, made.multimesh.mesh, kind)
	_cache[id] = out
	return out

## source: 그린 값(trace_buffer)을 지닌 노드나 MultiMesh
func _of_node(node: Node3D, source: Object, mesh: Mesh, kind: String) -> Dictionary:
	var id: int = node.get_instance_id()
	if _cache.has(id):
		return _cache[id]
	var out: Dictionary = {}
	_add(out, node, source, mesh, kind)
	_cache[id] = out
	return out

static func _add(out: Dictionary, node: Node3D, source: Object, mesh: Mesh, kind: String) -> void:
	var buffer: PackedFloat32Array = source.get_meta("trace_buffer", PackedFloat32Array())
	for k: int in range(0, buffer.size(), 16):
		var basis := Basis(Vector3(buffer[k], buffer[k + 4], buffer[k + 8]), Vector3(buffer[k + 1], buffer[k + 5], buffer[k + 9]), Vector3(buffer[k + 2], buffer[k + 6], buffer[k + 10]))
		_instance(out, Transform3D(basis, node.position + Vector3(buffer[k + 3], buffer[k + 7], buffer[k + 11])), mesh, kind)

## 처음 만나는 메시를 재느라 걸음이 끊기지 않게 미리 줄을 세운다
func _queue(host: Node) -> void:
	var assets: Dictionary = host.get_meta("scatter_assets", {})
	if _queued or assets.is_empty():
		return
	_queued = true
	for kind: String in TRUNKS + HARD:
		for variant: Dictionary in assets.get(kind, []):
			_todo.append([variant["lods"][0], kind in TRUNKS])

static func _instance(out: Dictionary, xf: Transform3D, mesh: Mesh, kind: String) -> void:
	if xf.basis.y.length_squared() < 0.0001:  # 벤 나무(render/tree_fall.gd)
		return
	var size: Vector3 = xf.basis.get_scale().abs()
	var turn: Basis = xf.basis.orthonormalized()
	for part: Array in shape_of(mesh, kind in TRUNKS):
		var round: bool = part[2]
		var at: Vector3 = xf * (part[0] as Vector3)
		var cell := Vector2i(floori(at.x / CELL), floori(at.z / CELL))
		if not out.has(cell):
			out[cell] = []
		out[cell].append([at, Basis.IDENTITY if round else turn, (part[1] as Vector3) * size, round, 1 if kind in BUILT else 0])

func _take(cells: Dictionary, xz: Vector2, rows: Array, world: Object, cabin: Array) -> void:
	for x: int in range(floori((xz.x - REACH - 2.0) / CELL), floori((xz.x + REACH + 2.0) / CELL) + 1):
		for y: int in range(floori((xz.y - REACH - 2.0) / CELL), floori((xz.y + REACH + 2.0) / CELL) + 1):
			for solid: Array in cells.get(Vector2i(x, y), []):
				_consider(solid, xz, rows, world, cabin)

func _consider(solid: Array, xz: Vector2, rows: Array, world: Object, cabin: Array) -> void:
	var at: Vector3 = solid[0]
	var half: Vector3 = solid[2]
	var dx: float = at.x - xz.x
	var dz: float = at.z - xz.y
	var far: float = REACH + maxf(half.x, half.z)
	var d2: float = dx * dx + dz * dz
	if d2 > far * far:
		return
	if not cabin.is_empty() and Footprints.inside(cabin, Vector2(at.x, at.z), 0.0):
		return
	var row: Array = solid
	if solid[4] != 2 and world != null:
		var ground: float = world.call("height_at", Vector2(at.x, at.z))
		var top: float = at.y + half.y
		if solid[4] == 0 and top - ground <= LOW_M:
			return
		if solid[4] == 1 and top - ground < BUILT_M:
			var up: float = ground + BUILT_M - top
			row = [at + Vector3(0.0, up * 0.5, 0.0), solid[1], half + Vector3(0.0, up * 0.5, 0.0), solid[3], solid[4]]
	rows.append([sqrt(d2) - maxf(half.x, half.z), row])

## 그려진 메시에서 막는 모양을 잰다. 나무는 줄기 굵기의 캡슐 하나, 나머지는 긴 쪽을 1.2m쯤씩 자른 상자들
static func shape_of(mesh: Mesh, trunk: bool) -> Array:
	var key: Array = [mesh, trunk]
	if _shapes.has(key):
		return _shapes[key]
	if trunk and mesh.has_meta("solid_parts"):  # 여러 갈래로 눕는 줄기(왕버들)는 만들 때 적어 둔 모양을 쓴다
		_shapes[key] = mesh.get_meta("solid_parts")
		return _shapes[key]
	var baked := "baked_shape_trunk" if trunk else "baked_shape_boxes"  # show/boot_bake.gd 가 이 함수로 재 둔 값(t113)
	if mesh.has_meta(baked):
		_shapes[key] = mesh.get_meta(baked)
		return _shapes[key]
	var points := PackedVector3Array()
	for s: int in mesh.get_surface_count():
		var mat: Material = mesh.surface_get_material(s)
		if trunk and mat is ShaderMaterial and (mat as ShaderMaterial).shader != null and (mat as ShaderMaterial).shader.resource_path.ends_with("foliage.gdshader"):
			continue
		var arrays: Array = mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		if trunk:
			for i: int in range(0, verts.size(), maxi(1, verts.size() / 3000)):
				if verts[i].y > 0.2 and verts[i].y < 1.2:
					points.append(verts[i])
			continue
		var index: Variant = arrays[Mesh.ARRAY_INDEX]
		var count: int = (index as PackedInt32Array).size() if index is PackedInt32Array else 0
		var total: int = (count if count > 0 else verts.size()) / 3
		var big: bool = maxf(mesh.get_aabb().size.x, mesh.get_aabb().size.z) > BIG_M and mesh.get_aabb().end.y > BIG_TALL_M  # 칸마다 점이 빠지지 않게 더 촘촘히
		for f: int in range(0, total, maxi(1, total / (1500 if big else 250))):
			var a: Vector3 = verts[index[f * 3]] if count > 0 else verts[f * 3]
			var b: Vector3 = verts[index[f * 3 + 1]] if count > 0 else verts[f * 3 + 1]
			var c: Vector3 = verts[index[f * 3 + 2]] if count > 0 else verts[f * 3 + 2]
			# 긴 삼각형은 변을 따라 점을 더 찍는다. 통나무 가운데가 비지 않게
			for edge: Array in [[a, b], [b, c], [c, a]]:
				var from: Vector3 = edge[0]
				var steps: int = clampi(ceili(from.distance_to(edge[1]) / 0.5), 1, 12)
				for i: int in steps:
					points.append(from.lerp(edge[1], float(i) / steps))
	var out: Array = _trunk(points) if trunk else _rounded(_boxes(points), points)
	_shapes[key] = out
	return out

static func _trunk(points: PackedVector3Array) -> Array:
	var radii: Array = []
	for p: Vector3 in points:
		radii.append(Vector2(p.x, p.z).length())
	if radii.is_empty():
		return []
	radii.sort()
	var r: float = clampf(radii[radii.size() * 3 / 5], 0.08, 0.45)
	return [[Vector3(0.0, 1.6, 0.0), Vector3(r, 2.2, r), true]]

static func _boxes(points: PackedVector3Array) -> Array:
	if points.is_empty():
		return []
	var low := Vector3(INF, INF, INF)
	var high := Vector3(-INF, -INF, -INF)
	for p: Vector3 in points:
		low = low.min(p)
		high = high.max(p)
	if maxf(high.x - low.x, high.z - low.z) > BIG_M and high.y > BIG_TALL_M:
		return _grid(points, low, high)
	var long: int = 0 if high.x - low.x >= high.z - low.z else 2
	var cross: int = 2 - long
	var n: int = clampi(ceili((high[long] - low[long]) / 1.2), 1, 6)
	var width: float = (high[long] - low[long]) / n
	var bins: Array = []
	for i: int in n:
		bins.append([])
	for p: Vector3 in points:
		bins[clampi(int((p[long] - low[long]) / maxf(width, 0.001)), 0, n - 1)].append(p)
	var out: Array = []
	for bin: Array in bins:
		if bin.size() < 6:
			continue
		var ys: Array = bin.map(func(p: Vector3) -> float: return p.y)
		ys.sort()
		# 밑동의 잔돌에 점이 몰려 있어도 높이 솟은 몸통을 놓치지 않는다
		var top: float = maxf(ys[ys.size() * 95 / 100], ys[ys.size() - 1] * 0.85)
		if top <= 0.15:
			continue
		var along: Array = []
		var across: Array = []
		for p: Vector3 in bin:
			if p.y > top * 0.25:
				along.append(p[long])
				across.append(p[cross])
		if across.size() < 4:
			continue
		along.sort()
		across.sort()
		var a0: float = along[0]
		var a1: float = along[along.size() - 1]
		var c0: float = across[across.size() * 6 / 100]
		var c1: float = across[across.size() * 94 / 100]
		var center := Vector3(0.0, (top - 0.4) * 0.5, 0.0)
		var half := Vector3(0.0, (top + 0.4) * 0.5, 0.0)
		center[long] = (a0 + a1) * 0.5
		center[cross] = (c0 + c1) * 0.5
		half[long] = maxf(0.05, (a1 - a0) * 0.5)
		half[cross] = maxf(0.05, (c1 - c0) * 0.5 * 0.92)
		out.append([center, half, false])
	return out

## 밑동이나 둥근 돌처럼 위에서 본 꼴이 둥글면 상자 대신 선 캡슐로 막는다. 상자의 빈 구석과 반듯한 면에는 옆을 스쳐도 걸려 섰다(01-01)
static func _rounded(boxes: Array, points: PackedVector3Array) -> Array:
	if boxes.size() != 1:
		return boxes
	var at: Vector3 = boxes[0][0]
	var half: Vector3 = boxes[0][1]
	var floor_y: float = (at.y + half.y) * 0.25
	var wide: Array[float] = []
	for k: int in 4:  # 네 방향의 반 너비
		var way := Vector2.from_angle(PI * k / 4.0)
		var reach: Array = []
		for p: Vector3 in points:
			if p.y > floor_y:
				reach.append(way.dot(Vector2(p.x - at.x, p.z - at.z)))
		if reach.size() < 12:
			return boxes
		reach.sort()
		wide.append((float(reach[reach.size() * 94 / 100]) - float(reach[reach.size() * 6 / 100])) * 0.5)
	var straight: float = (wide[0] + wide[2]) * 0.5
	var slant: float = (wide[1] + wide[3]) * 0.5
	var r: float = (straight + slant) * 0.5
	if minf(wide[0], wide[2]) < 0.72 * maxf(wide[0], wide[2]) or slant > straight * 1.18 or r > half.y or r < 0.05:
		return boxes
	return [[at, Vector3(r, half.y, r), true]]

## 큰 바위: 위에서 본 칸마다 그 칸의 가장 높은 점까지 세운 상자 하나
static func _grid(points: PackedVector3Array, low: Vector3, high: Vector3) -> Array:
	var nx: int = clampi(ceili((high.x - low.x) / GRID_M), 1, 5)
	var nz: int = clampi(ceili((high.z - low.z) / GRID_M), 1, 5)
	var cells: Dictionary = {}  # 칸 -> [낮은 구석, 높은 구석]
	for p: Vector3 in points:
		var key := Vector2i(clampi(int((p.x - low.x) / (high.x - low.x) * nx), 0, nx - 1), clampi(int((p.z - low.z) / (high.z - low.z) * nz), 0, nz - 1))
		if not cells.has(key):
			cells[key] = [p, p]
		else:
			cells[key] = [(cells[key][0] as Vector3).min(p), (cells[key][1] as Vector3).max(p)]
	var out: Array = []
	for key: Vector2i in cells:
		var a: Vector3 = cells[key][0]
		var b: Vector3 = cells[key][1]
		if b.y <= 0.15:
			continue
		var center := Vector3((a.x + b.x) * 0.5, (b.y - 0.4) * 0.5, (a.z + b.z) * 0.5)
		out.append([center, Vector3(maxf(0.05, (b.x - a.x) * 0.5), (b.y + 0.4) * 0.5, maxf(0.05, (b.z - a.z) * 0.5)), false])
	return out

## 자리가 바뀌지 않는 시설의 뼈대
func _structures(places: Node) -> Array:
	var signs: Node = places.get_node_or_null("Signposts")
	var key: Array = [places.get_instance_id(), places.get_child_count(), signs.get_child_count() if signs != null else 0]
	if key == _fixed_key:
		return _fixed
	_fixed_key = key
	_fixed = []
	for child: Node in places.get_children():
		var node := child as Node3D
		if node == null or not node.has_meta("structure_type"):
			continue
		match String(node.get_meta("structure_type")):
			"camp":
				_box(node.transform, Vector3(0.0, 0.7, 0.0), Vector3(1.3, 0.8, 1.32))
				for x: float in [-1.5, 1.5]:
					_box(node.transform, Vector3(x, 0.15, 2.65), Vector3(0.22, 0.33, 1.07))
				_post(node.transform, Vector3(0.0, 1.0, 2.6), 0.78, 2.4)  # 모닥불은 위에 설 수 없다
			"upo_boats":
				for boat: Node in node.get_children():
					_box(node.transform * (boat as Node3D).transform, Vector3(0.0, 0.17, 0.0), Vector3(0.5, 0.17, 2.1))
			"nest_tree":
				_post(node.transform, Vector3(0.0, 1.5, 0.0), 0.24, 1.8)  # 둥지 나무 줄기
			"upo_blind":
				_box(node.transform, Vector3(0.0, 1.0, 0.0), Vector3(1.55, 1.0, 0.08))
				for x: float in [-1.5, 1.5]:
					_box(node.transform, Vector3(x, 0.95, -0.4), Vector3(0.06, 0.95, 0.38))
			"lookout":
				for x: float in [-1.5, 1.5]:
					for z: float in [-1.5, 1.5]:
						_box(node.transform, Vector3(x, 0.6, z), Vector3(0.3, 2.4, 0.3))
				# 마루와 난간. 사다리 쪽 난간은 가운데가 트였다
				_box(node.transform, Vector3(0.0, 3.3, 0.0), Vector3(1.7, 0.1, 1.7))
				for side: float in [-1.5, 1.5]:
					_box(node.transform, Vector3(side, 3.87, 0.0), Vector3(0.05, 0.47, 1.55))
				_box(node.transform, Vector3(0.0, 3.87, -1.5), Vector3(1.55, 0.47, 0.05))
				for side: float in [-0.99, 0.99]:
					_box(node.transform, Vector3(side, 3.87, 1.5), Vector3(0.56, 0.47, 0.05))
				_box(node.transform, Vector3(0.0, 3.66, -1.3), Vector3(1.0, 0.26, 0.2))
			"farmland":
				_post(node.transform, Vector3(2.3, 0.8, 1.65), 0.1, 1.0)
			"wetland_deck":
				var floor_shape := node.get_node_or_null("DeckCollision") as Node
				if floor_shape != null and floor_shape.get_child_count() > 0:
					var y: float = (floor_shape.get_child(0) as Node3D).position.y + 0.1
					_box(node.transform, Vector3(-0.75, y + 0.45, 2.1), Vector3(0.18, 0.47, 0.7))
	for child: Node in signs.get_children() if signs != null else []:
		_post((child as Node3D).transform, Vector3(0.0, 0.6, 0.0), 0.09, 0.9)
	return _fixed

func _box(base: Transform3D, at: Vector3, half: Vector3) -> void:
	_fixed.append([base * at, base.basis, half, false, 2])

func _post(base: Transform3D, at: Vector3, radius: float, half_height: float) -> void:
	_fixed.append([base * at, Basis.IDENTITY, Vector3(radius, half_height, radius), true, 2])

func _apply(host: Node, found: Array) -> void:
	if not is_instance_valid(_body) or _body.get_parent() != host:
		_body = _make(host, "SolidBody", LAYER)
		_view = _make(host, "SolidView", VIEW_LAYER)
		_used.clear()
		_seen.clear()
	_fill(_body, _used, found)
	_fill(_view, _seen, found.filter(hides))

static func _make(host: Node, label: String, layer: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = layer
	body.collision_mask = 0
	host.add_child(body)
	return body

## 카메라가 속에 들면 화면이 가려지는 크기인가. 가는 줄기, 기둥, 낮은 돌, 모닥불은 그냥 지나친다
static func hides(solid: Array) -> bool:
	var half: Vector3 = solid[2]
	if half.y < 0.55:
		return false
	if solid[3]:
		return solid[4] != 2 and half.x >= 0.18
	return minf(half.x, half.z) >= 0.3  # 전망대 기둥(반폭 0.3)도: 통과하면 화면 절반이 가렸다

static func _fill(body: StaticBody3D, used: Array, found: Array) -> void:
	while body.get_child_count() < found.size():
		var shape := CollisionShape3D.new()
		shape.disabled = true
		shape.set_meta("box", BoxShape3D.new())
		shape.set_meta("capsule", CapsuleShape3D.new())
		body.add_child(shape)
	used.resize(body.get_child_count())
	for i: int in used.size():
		var slot := body.get_child(i) as CollisionShape3D
		var want: Variant = found[i] if i < found.size() else null
		if typeof(used[i]) == typeof(want) and used[i] == want:
			continue
		used[i] = want
		if want == null:
			slot.disabled = true
			continue
		var half: Vector3 = want[2]
		if want[3]:
			var capsule: CapsuleShape3D = slot.get_meta("capsule")
			capsule.radius = half.x
			capsule.height = maxf(half.y * 2.0, half.x * 2.0 + 0.01)
			slot.shape = capsule
		else:
			var box: BoxShape3D = slot.get_meta("box")
			box.size = half * 2.0
			slot.shape = box
		slot.transform = Transform3D(want[1], want[0])
		slot.disabled = false

## 저장을 불러왔거나 새로 생긴 것이 몸을 덮었으면 밖으로 옮긴다
func _push_out(player: CharacterBody3D, world: Object, found: Array) -> void:
	var feet: float = player.position.y
	var start := Vector2(player.position.x, player.position.z)
	if _free(start, feet, found):
		return
	var at: Vector2 = start
	for i: int in 6:
		at = _pushed(at, feet, found)
		if _free(at, feet, found):
			break
	if not _free(at, feet, found):
		for step: int in range(1, 25):
			var k: int = 0
			while k < 16 and not _free(start + Vector2.from_angle(TAU * k / 16.0) * 0.25 * step, feet, found):
				k += 1
			if k < 16:
				at = start + Vector2.from_angle(TAU * k / 16.0) * 0.25 * step
				break
	var ground: float = float(world.call("height_at", at)) + 0.02 if world != null else feet
	player.position = Vector3(at.x, maxf(feet, ground), at.y)
	player.velocity = Vector3.ZERO

# 하나씩 본다. 겹친 상자끼리 밀었다 되밀면 모아서는 제자리로 보인다
func _free(at: Vector2, feet: float, found: Array) -> bool:
	for solid: Array in found:
		if not _pushed(at, feet, [solid]).is_equal_approx(at):
			return false
	return true

## 몸이 0.1m 넘게 파고든 것마다 바깥으로 민 자리
func _pushed(at: Vector2, feet: float, found: Array) -> Vector2:
	for solid: Array in found:
		var c: Vector3 = solid[0]
		var half: Vector3 = solid[2]
		if feet + 0.1 >= c.y + half.y or feet + BODY_H <= c.y - half.y:
			continue
		var d := at - Vector2(c.x, c.z)
		if solid[3]:
			var keep: float = half.x + BODY_R
			if d.length() < keep - 0.1:
				at = Vector2(c.x, c.z) + (d.normalized() if d.length() > 0.001 else Vector2.RIGHT) * (keep + 0.02)
			continue
		var basis: Basis = solid[1]
		var ax := Vector2(basis.x.x, basis.x.z).normalized()
		var az := Vector2(basis.z.x, basis.z.z).normalized()
		var local := Vector2(d.dot(ax), d.dot(az))
		var near := local.clamp(Vector2(-half.x, -half.z), Vector2(half.x, half.z))
		var gap: float = local.distance_to(near)
		if gap >= BODY_R - 0.1:
			continue
		if gap > 0.001:
			local = near + (local - near).normalized() * (BODY_R + 0.02)
		elif half.x - absf(local.x) < half.z - absf(local.y):
			local.x = (half.x + BODY_R + 0.02) * (1.0 if local.x >= 0.0 else -1.0)
		else:
			local.y = (half.z + BODY_R + 0.02) * (1.0 if local.y >= 0.0 else -1.0)
		at = Vector2(c.x, c.z) + ax * local.x + az * local.y
	return at
