# file: render/mushrooms.gd
# t80 한국 버섯 일곱 종. 후보 자리는 Rust(BionPlace.mushrooms)가 16 m 칸마다 늘 같게 정하고,
# 여기서는 땅 판정(바위, 자갈, 모래, 길, 물 위는 없음)과 죽은 나무 겉면 찾기, 그리기를 한다. 줍거나 먹지 못한다.
extends Node3D

const GameData := preload("res://core/game_data.gd")
const Footing := preload("res://render/step_ground.gd")
const Patches := preload("res://world/scatter_patches.gd")
const MODELS := "res://assets/mushrooms/mushrooms.glb"
const SULPHUR := 4
const CLOUD := 5
const SPLIT := 6
const IDS: Array[String] = ["coprinus", "puffball", "parasol", "suillus", "sulphur", "cloud", "split"]
const NAMES: Array[String] = ["먹물버섯", "말불버섯", "큰갓버섯", "젖비단그물버섯", "노란다발", "구름버섯", "치마버섯"]
const LOOK := "눈으로 관찰해요. 야생버섯은 따거나 먹지 않아요."  # t77 조사 글
const CELL := 16.0
const REACH_M := 40.0
const NEAR_M := 7.0
const SHOW_M := 35.0
const CHANGE_M := 24.0  # 비 온 다음 날로 바뀔 때, 이 안의 버섯은 보는 앞에서 바꾸지 않는다
const WOOD: Array[String] = ["log", "bracket_log", "mossy_stump"]
const TREES: Dictionary = {"tree_conifer": 1.0, "wind_pine": 1.0, "tree_broad": 0.0}
const BARE: Array[String] = ["rock", "sand", "gravel", "mud", "stone", "shell", "water"]
const OPEN_SHARE := 0.27  # 풀밭은 숲의 4분의 1쯤

var world: Object
var core: Object
var meshes: Dictionary = {}   # "cloud_0" -> [가까운, 먼]
var cells: Dictionary = {}    # Vector2i -> Array[{species, shape, xf}]
var _seen: Dictionary = {}    # Vector2i -> [그 조각의 배치, 시작 숲과 길의 수, 비 온 다음 날인가]. 그대로면 다시 뽑지 않는다(m87)
var _draw: Dictionary = {}
var _surface: Dictionary = {}
var _hit: Dictionary = {}  # 메시 -> TriangleMesh
var _wait := 0.0
var _at := Vector2.INF
var _rain_day := -9


static func ensure(host: Node, builder: Object) -> void:
	if host.has_meta("mushrooms") or not ClassDB.class_exists(&"BionPlace"):
		return
	var made: Object = ClassDB.instantiate(&"BionPlace")
	if not made.has_method("mushrooms"):
		return
	var node: Node3D = load_self().call("new")
	node.name = "Mushrooms"
	node.world = builder
	node.core = made
	node.meshes = read_models()
	host.set_meta("mushrooms", node)
	host.add_child(node)


static func load_self() -> Script:
	return preload("res://render/mushrooms.gd")


static func read_models() -> Dictionary:
	var out: Dictionary = {}
	var scene: Variant = GameData._asset(MODELS)
	if not (scene is PackedScene):
		return out
	var tree: Node = (scene as PackedScene).instantiate()
	for n: Node in tree.find_children("*", "MeshInstance3D", true, false):
		var key: String = String(n.name)
		var lod: int = 1 if key.ends_with("_lod1") else 0
		key = key.trim_suffix("_lod0").trim_suffix("_lod1")
		if not out.has(key):
			out[key] = [null, null]
		out[key][lod] = (n as MeshInstance3D).mesh
	tree.free()
	return out


## 땅 버섯이 날 수 있는 곳인가. rocks: (x, z, 반지름), paths: 선분 끝점 쌍, under_tree: 4 m 안에 나무
func ground_ok(xz: Vector2, rocks: PackedVector3Array, paths: PackedVector2Array, under_tree: bool) -> bool:
	var biome: String = String(world.biome_at(xz))
	if not (biome == "LOWLAND_FOREST" or biome == "MEADOW" or (biome == "RIDGE" and under_tree)):
		return false
	if BARE.has(Footing.at(world, xz)):
		return false
	if String((world.water_at(xz, 720, {}) as Dictionary).get("kind", "DRY")) != "DRY":
		return false
	var h: float = world.height_at(xz)
	if h < 2.6 or absf(world.height_at(xz + Vector2(1, 0)) - h) > 0.6 or absf(world.height_at(xz + Vector2(0, 1)) - h) > 0.6:
		return false
	for r: Vector3 in rocks:
		if Vector2(r.x, r.y).distance_to(xz) < r.z + 0.25:
			return false
	for i: int in range(0, paths.size() - 1, 2):
		if Geometry2D.get_closest_point_to_segment(xz, paths[i], paths[i + 1]).distance_to(xz) < 1.4:
			return false
	return true


## 한 칸의 버섯. ctx: wood(여섯 칸씩), trees(x, z, 소나무면 1), rocks(x, z, 반지름), paths
func clumps(cell: Vector2i, ctx: Dictionary, after_rain: bool) -> Array:
	settle(ctx)
	var list: PackedFloat32Array = core.call("mushrooms", cell, ctx["wood"], ctx["trees"], after_rain)
	var out: Array = []
	var done: Dictionary = {}
	for i: int in range(0, list.size(), 9):
		var group: int = int(list[i])
		if done.has(group):
			continue
		var species: int = int(list[i + 1])
		var pos := Vector3(list[i + 3], list[i + 4], list[i + 5])
		if is_nan(pos.y):
			var xz := Vector2(pos.x, pos.z)
			var under := false
			var near := false
			for t: Vector3 in ctx["trees"]:
				var d: float = Vector2(t.x, t.y).distance_to(xz)
				under = under or d < 4.0
				near = near or d < 0.5
			var forest: bool = under or String(world.biome_at(xz)) == "LOWLAND_FOREST"
			if near or (not forest and list[i + 8] > OPEN_SHARE) or not ground_ok(xz, ctx["rocks"], ctx["paths"], under):
				continue
			pos.y = float(world.height_at(xz)) - 0.006
		done[group] = true
		var s: float = list[i + 7]
		var shape: int = int(list[i + 2])
		var turn := Basis(Vector3.UP, list[i + 6])
		if species == SULPHUR:  # 줄기·그루터기 밑이 흙과 만나는 자리에 한 다발
			var out_of: Vector2 = _outward(ctx["wood"], pos)
			pos = _foot(ctx, pos, out_of)
			turn = Basis(Vector3.UP, atan2(out_of.x, out_of.y))
			shape = 0  # 일곱 송이 다발
			s *= 1.2
		out.append({"species": species, "shape": shape, "xf": Transform3D(turn.scaled(Vector3.ONE * s), pos)})
		if species == CLOUD or species == SPLIT:  # 선반이 옆으로 겹쳐 한 줄
			if species == SPLIT:  # 손톱만 해서 크게 난 것만 보인다
				out[-1]["xf"] = Transform3D(turn.scaled(Vector3.ONE * s * 1.35), pos)
			for k: int in [-1, 1]:
				var at: Vector3 = pos + turn.x * (0.085 * s * float(k)) + Vector3(0, 0.018 * float(k), 0)
				out.append({"species": species, "shape": 1 - shape, "xf": Transform3D(turn.scaled(Vector3.ONE * s * 0.82), at)})
	return out


## 나무와 죽은 나무 겉면을 자리 차례로 세운다. Rust 는 '몇 번째'로 고르므로, 땅이 불려 온 차례대로 두면 걷는 동안 버섯이 다른 통나무로 옮겨 간다(m87)
static func settle(ctx: Dictionary) -> void:
	var trees: PackedVector3Array = ctx["trees"]
	trees.sort()
	ctx["trees"] = trees
	var wood: PackedFloat32Array = ctx["wood"]
	var solid: Array = ctx["solid"]
	var rows: Array = []
	for i: int in range(0, wood.size(), 6):
		rows.append([Vector3(wood[i], wood[i + 1], wood[i + 2]), Vector3(wood[i + 3], wood[i + 4], wood[i + 5]), solid[i / 6] if i / 6 < solid.size() else []])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] if a[0] != b[0] else a[1] < b[1])
	var flat := PackedFloat32Array()
	var held: Array = []
	for row: Array in rows:
		flat.append_array([row[0].x, row[0].y, row[0].z, row[1].x, row[1].y, row[1].z])
		held.append(row[2])
	ctx["wood"] = flat
	ctx["solid"] = held


## wood 에서 그 점의 바깥쪽(수평)
static func _outward(wood: PackedFloat32Array, pos: Vector3) -> Vector2:
	for i: int in range(0, wood.size(), 6):
		if Vector3(wood[i], wood[i + 1], wood[i + 2]).distance_squared_to(pos) < 0.000001:
			return Vector2(wood[i + 3], wood[i + 4]).normalized()
	return Vector2.ZERO


## 줄기·그루터기 밑이 흙과 만나는 자리: 흙 높이에서 바깥으로부터 줄기 쪽으로 쏘아 껍질에 닿는 곳의 바로 앞
func _foot(ctx: Dictionary, pos: Vector3, out_of: Vector2) -> Vector3:
	var wood: PackedFloat32Array = ctx["wood"]
	var solid: Array = []
	for i: int in range(0, wood.size(), 6):
		if Vector3(wood[i], wood[i + 1], wood[i + 2]).distance_squared_to(pos) < 0.000001:
			solid = ctx["solid"][i / 6]
			break
	var away := Vector3(out_of.x, 0.0, out_of.y)
	var xz: Vector2 = Vector2(pos.x, pos.z) + out_of * 0.02
	if not solid.is_empty():
		var xf: Transform3D = solid[1]
		var back: Transform3D = xf.affine_inverse()
		var from := Vector3(pos.x, 0.0, pos.z)
		for again: int in 2:
			from.y = float(world.height_at(xz)) + 0.025
			var hit: Dictionary = (solid[0] as TriangleMesh).intersect_segment(back * (from + away), back * (from - away * 0.5))
			if hit.is_empty():
				break
			var at: Vector3 = xf * (hit["position"] as Vector3)
			xz = Vector2(at.x, at.z) + out_of * 0.025
	return Vector3(xz.x, float(world.height_at(xz)) - 0.004, xz.y)


## 죽은 나무 옆면의 점: [자리, 법선]. 부러진 끝과 윗면은 뺀다(선반이 눕거나 뜬다)
func surface(mesh: Mesh, stump: bool) -> Array:
	var key: int = mesh.get_instance_id()
	if _surface.has(key):
		return _surface[key]
	var all: Array = []
	var box: AABB = mesh.get_aabb()
	var long: int = 0 if box.size.x >= box.size.z else 2  # 통나무의 긴 축
	for s: int in mesh.get_surface_count():
		var arrays: Array = mesh.surface_get_arrays(s)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: Variant = arrays[Mesh.ARRAY_NORMAL]
		if not (normals is PackedVector3Array) or (normals as PackedVector3Array).size() != points.size():
			continue
		for i: int in range(0, points.size(), maxi(1, points.size() / 400)):
			var n: Vector3 = normals[i]
			var high: float = (points[i].y - box.position.y) / maxf(box.size.y, 0.01)
			var along: float = (points[i][long] - box.position[long]) / maxf(box.size[long], 0.01)
			var side: bool = absf(n.y) < 0.45
			var fits: bool = high > 0.2 and high < 0.6 if stump else absf(n[long]) < 0.5 and along > 0.15 and along < 0.85 and high > 0.3 and high < 0.8
			if side and fits:
				all.append([points[i], n])
	all = _trunk_only(mesh, all, -1 if stump else 2 - long)
	var picked: Array = []
	for i: int in mini(12, all.size()):
		picked.append(all[(i * 7919) % all.size()])
	_surface[key] = picked
	return picked


## 옆으로 뻗은 가지 토막과 뿌리는 뺀다: 줄기 겉면의 보통 반지름보다 훨씬 밖인 점. across: 통나무를 가로지르는 축, 그루터기는 -1
static func _trunk_only(mesh: Mesh, found: Array, across: int) -> Array:
	if found.size() < 2:
		return found
	var every: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var xs: Array = []
	var zs: Array = []
	for v: Vector3 in every:
		xs.append(v.x)
		zs.append(v.z)
	xs.sort()
	zs.sort()
	var mid := Vector3(xs[xs.size() / 2], 0.0, zs[zs.size() / 2])
	var wide := func(p: Vector3) -> float:
		return Vector2(p.x - mid.x, p.z - mid.z).length() if across < 0 else absf(p[across] - mid[across])
	var radii: Array = found.map(func(one: Array) -> float: return wide.call(one[0]))
	radii.sort()
	var usual: float = radii[radii.size() / 2]
	return found.filter(func(one: Array) -> bool: return wide.call(one[0]) <= usual * 1.25)


## 한 나무·바위·통나무를 그 칸의 자료에 넣는다
func take(ctx: Dictionary, kind: String, xf: Transform3D, info: Dictionary) -> void:
	var at := Vector2(xf.origin.x, xf.origin.z)
	if TREES.has(kind):
		ctx["trees"].append(Vector3(at.x, at.y, TREES[kind]))
	elif WOOD.has(kind):
		var stump: bool = kind == "mossy_stump"
		var lods: Array = info.get("lods", [])
		if lods.is_empty():
			return
		var near: Mesh = lods[0]
		var key: int = near.get_instance_id()
		if not _hit.has(key):
			_hit[key] = near.generate_triangle_mesh()
		for p: Array in surface(lods[lods.size() - 1], stump):
			var out: Vector3 = p[1]  # 먼 모양에서 뽑은 점은 가까운 모양(이끼로 더 두껍다)의 속일 수 있다: 겉면에 다시 붙인다
			var spot: Vector3 = p[0]
			var hit: Dictionary = (_hit[key] as TriangleMesh).intersect_segment(spot + out * 0.15, spot - out * 0.05)
			if not hit.is_empty():
				spot = hit["position"]
			var pos: Vector3 = xf * (spot - out * 0.006)  # 껍질에 살짝 묻는다
			var n: Vector3 = (xf.basis * (p[1] as Vector3)).normalized()
			if pos.y > float(world.height_at(Vector2(pos.x, pos.z))) + 0.05:
				ctx["wood"].append_array([pos.x, pos.y, pos.z, n.x, n.z, 1.0 if stump else 0.0])
				ctx["solid"].append([_hit[key], xf])
		ctx["rocks"].append(Vector3(at.x, at.y, 0.3))
	elif Patches.STONE.has(kind) or kind in ["clump", "lichen_rock", "standing_stone"]:
		ctx["rocks"].append(Vector3(at.x, at.y, float(info.get("radius", 0.5)) * xf.basis.get_scale().x))


static func empty_ctx(paths: PackedVector2Array) -> Dictionary:
	return {"wood": PackedFloat32Array(), "solid": [], "trees": PackedVector3Array(), "rocks": PackedVector3Array(), "paths": paths}


func _paths(main: Node) -> PackedVector2Array:
	var ends := PackedVector2Array()
	for key: String in ["homestead_paths", "landmark_trails_paths"]:
		var found: Variant = main.get_meta(key) if main.has_meta(key) else null
		if found is Dictionary:
			for road: Variant in (found as Dictionary).values():
				if road is PackedVector2Array:
					for i: int in (road as PackedVector2Array).size() - 1:
						ends.append(road[i])
						ends.append(road[i + 1])
	return ends


func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0 or meshes.is_empty():
		return
	_wait = 1.0
	var main: Node = get_parent()
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null or not main.has_meta("scatter_view") or not main.has_meta("scatter_assets"):
		return
	var held: Variant = (main.get_meta("scatter_view") as Object).get("_buckets")
	if not (held is Dictionary):
		return
	var buckets: Dictionary = held
	var after_rain := false
	var sim: Variant = main.get("_sim")
	if sim != null:
		var day: int = int(sim.get_total_minutes()) / 1440
		if float(sim.get_weather().get("rain_mm_h", 0.0)) > 0.5:
			_rain_day = day
		after_rain = day - _rain_day == 1
	var eye := Vector2(camera.global_position.x, camera.global_position.z)
	var paths := _paths(main)
	var fixed := Vector2i(_grove_mark(main), paths.size())
	var missing: Dictionary = {}
	var reach: int = int(REACH_M / CELL) + 1
	var middle := Vector2i((eye / CELL).floor())
	for x: int in range(-reach, reach + 1):
		for z: int in range(-reach, reach + 1):
			var key := middle + Vector2i(x, z)
			var far: float = ((Vector2(key) + Vector2(0.5, 0.5)) * CELL).distance_to(eye)
			if far >= REACH_M:
				continue
			# 그 조각의 배치가 다 정해진 뒤에 뽑는다. 보이는 묶음만 보고 뽑으면 통나무가 하나 늦게 불려 올 때 버섯이 그리로 옮겨 갔다
			var box: Variant = buckets.get(chunk_of(key))
			var made: Variant = (box as Dictionary).get("groups") if box is Dictionary else null
			if not (made is Dictionary):
				continue
			var was: Variant = _seen.get(key)
			if was != null and is_same(was[0], made) and was[1] == fixed and (was[2] == after_rain or far < CHANGE_M):
				continue
			_seen[key] = [made, fixed, after_rain]
			missing[key] = empty_ctx(paths)
	var changed := not missing.is_empty()
	if changed:
		_gather(main, buckets, missing)
		for key: Vector2i in missing:
			cells[key] = clumps(key, missing[key], after_rain)
	for key: Vector2i in cells.keys():
		if ((Vector2(key) + Vector2(0.5, 0.5)) * CELL).distance_to(eye) > REACH_M + 24.0:
			cells.erase(key)
			_seen.erase(key)
			changed = true
	if changed or eye.distance_to(_at) > 1.5:
		_at = eye
		show_clumps(eye)


## 16 m 칸이 든 64 m 조각
static func chunk_of(cell: Vector2i) -> Vector2i:
	return Vector2i(floori(float(cell.x + 64) / 4.0), floori(float(cell.y + 64) / 4.0))


## 시작 숲에 놓인 통나무·줄기 수. 숲이 지어지는 동안에만 바뀐다
func _grove_mark(main: Node) -> int:
	var stage: Variant = main.get_meta("view_stage") if main.has_meta("view_stage") else null
	var grove: Node = (stage as Node).get_node_or_null("GroveRoot") if is_instance_valid(stage) else null
	if grove == null:
		return 0
	var n: int = (grove.get_meta("solid_entries", []) as Array).size()
	for child: Node in grove.get_children():
		if child is MultiMeshInstance3D and child.has_meta("solid_xforms"):
			n += child.get_meta("solid_xforms").size()
	return n


func _gather(main: Node, buckets: Dictionary, wanted: Dictionary) -> void:
	var assets: Dictionary = main.get_meta("scatter_assets")
	var chunks: Dictionary = {}
	for key: Vector2i in wanted:
		chunks[chunk_of(key)] = true
	for chunk: Vector2i in chunks:
		var low: Vector2 = Vector2(chunk) * 64.0 - Vector2(1024.0, 1024.0)
		for g: Dictionary in (buckets[chunk]["groups"] as Dictionary).values():
			var kind: String = String(g.get("kind", ""))
			if not (TREES.has(kind) or WOOD.has(kind) or Patches.STONE.has(kind) or kind in ["clump", "lichen_rock", "standing_stone"]) or not assets.has(kind):
				continue
			var info: Dictionary = assets[kind][g["variant"]]
			for item: Dictionary in g["items"]:
				var xf: Transform3D = item["xform"]
				var at: Vector2 = Vector2(xf.origin.x, xf.origin.z).clamp(low, low + Vector2(63.9, 63.9))  # 조각 밖으로 살짝 넘친 것도 놓은 조각의 것이다
				var key := Vector2i((at / CELL).floor())
				if wanted.has(key):
					take(wanted[key], kind, xf, info)
	# 숲 무대의 줄기와 통나무
	var stage: Variant = main.get_meta("view_stage") if main.has_meta("view_stage") else null
	var grove: Node = (stage as Node).get_node_or_null("GroveRoot") if is_instance_valid(stage) else null
	if grove == null:
		return
	var solid: Dictionary = grove.get_meta("solid_assets", {})
	for e: Dictionary in grove.get_meta("solid_entries", []):
		var xf: Transform3D = e["xf"]
		var key := Vector2i((Vector2(xf.origin.x, xf.origin.z) / CELL).floor())
		if wanted.has(key):
			take(wanted[key], String(e["kind"]), xf, solid[e["kind"]][int(e["variant"])])
	for child: Node in grove.get_children():
		if child is MultiMeshInstance3D and child.has_meta("solid_xforms"):
			for xf: Transform3D in child.get_meta("solid_xforms"):
				var key := Vector2i((Vector2(xf.origin.x, xf.origin.z) / CELL).floor())
				if wanted.has(key):
					take(wanted[key], String(child.get_meta("solid_kind")), xf, {"lods": [(child as MultiMeshInstance3D).multimesh.mesh]})


func show_clumps(eye: Vector2) -> void:
	var lists: Dictionary = {}
	for list: Array in cells.values():
		for one: Dictionary in list:
			var xf: Transform3D = one["xf"]
			var far: float = Vector2(xf.origin.x, xf.origin.z).distance_to(eye)
			if far > SHOW_M:
				continue
			var key: String = "%s_%d|%d" % [IDS[one["species"]], one["shape"], 0 if far < NEAR_M else 1]
			if not lists.has(key):
				lists[key] = []
			(lists[key] as Array).append(xf)
	for key: String in _draw:
		if not lists.has(key):
			(_draw[key] as MultiMeshInstance3D).visible = false
	for key: String in lists:
		var mesh: Mesh = meshes.get(key.get_slice("|", 0), [null, null])[int(key.get_slice("|", 1))]
		if mesh == null:
			continue
		var node: MultiMeshInstance3D = _draw.get(key)
		if node == null:
			node = MultiMeshInstance3D.new()
			node.name = key.replace("|", "_")
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.multimesh = MultiMesh.new()
			node.multimesh.transform_format = MultiMesh.TRANSFORM_3D
			node.multimesh.mesh = mesh
			_draw[key] = node
			add_child(node)
		var list: Array = lists[key]
		node.multimesh.instance_count = list.size()
		for i: int in list.size():
			node.multimesh.set_instance_transform(i, list[i])
		node.visible = true
