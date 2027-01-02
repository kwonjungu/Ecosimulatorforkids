# file: world/homestead.gd
extends RefCounted

const Grid := preload("res://core/grid.gd")
const Pathfinder := preload("res://world/pathfinder.gd")

const KIND_INFO: Dictionary = {
	"woodpile": {"range": 120.0, "a": 1.2, "slo": 0.9, "shi": 1.1, "sink": 0.05, "tilt": 0.3, "shadow": true},
	"fence": {"range": 120.0, "a": 1.2, "slo": 1.0, "shi": 1.0, "sink": 0.08, "tilt": 0.4, "shadow": true},
	"hearth": {"range": 120.0, "a": 1.2, "slo": 0.95, "shi": 1.05, "sink": 0.08, "tilt": 0.2, "shadow": true},
	"clothesline": {"range": 120.0, "a": 1.2, "slo": 0.95, "shi": 1.05, "sink": 0.05, "tilt": 0.2, "shadow": true},
	"garden_border": {"range": 55.0, "a": 0.55, "slo": 0.95, "shi": 1.05, "sink": 0.05, "tilt": 0.5, "shadow": false},
	"plank_path": {"range": 55.0, "a": 0.55, "slo": 0.95, "shi": 1.05, "sink": 0.02, "tilt": 0.85, "shadow": false},
	"trail_grass": {"range": 55.0, "a": 0.55, "slo": 0.85, "shi": 1.15, "sink": 0.05, "tilt": 0.85, "shadow": false},
	"bucket_tools": {"range": 120.0, "a": 1.2, "slo": 0.95, "shi": 1.05, "sink": 0.03, "tilt": 0.2, "shadow": true},
}

const FIXED_KINDS: Array = ["woodpile", "fence", "hearth", "clothesline", "garden_border"]

const ASSET_NAMES: Dictionary = {"woodpile": "firewood_pile", "clothesline": "drying_rack", "garden_border": "beach_stones", "trail_grass": "clover_patch"}

const GameData := preload("res://core/game_data.gd")

const TrailRibbon := preload("res://render/trail_ribbon.gd")

const LandmarkProps := preload("res://world/landmark_props.gd")

func _is_dry(world: RefCounted, xz: Vector2) -> bool:
	var w: Dictionary = world.water_at(xz, 180, {"rain_mm_h": 25.0})
	var ground: float = float(world.height_at(xz))
	return is_finite(ground) and (String(w.get("kind", "")) == "DRY" or float(w["surface_y"]) <= ground)

func _dh(world: RefCounted, xz: Vector2) -> Vector2:
	var e: float = 0.5
	return Vector2(world.height_at(xz + Vector2(e, 0.0)) - world.height_at(xz - Vector2(e, 0.0)), world.height_at(xz + Vector2(0.0, e)) - world.height_at(xz - Vector2(0.0, e)))

func _slope_deg(world: RefCounted, xz: Vector2) -> float:
	var d: Vector2 = _dh(world, xz)
	return rad_to_deg(atan(sqrt(d.x * d.x + d.y * d.y)))

func _ground_ok(world: RefCounted, xz: Vector2) -> bool:
	return is_finite(world.height_at(xz)) and _is_dry(world, xz) and _slope_deg(world, xz) <= 28.0

func _xform(world: RefCounted, xz: Vector2, yaw: float, info: Dictionary, height: float, scale_v: float) -> Transform3D:
	var d: Vector2 = _dh(world, xz)
	var normal: Vector3 = Vector3(-d.x, 1.0, -d.y).normalized()
	var up: Vector3 = Vector3.UP.lerp(normal, float(info["tilt"])).normalized()
	var x_axis: Vector3 = Vector3.RIGHT - up * Vector3.RIGHT.dot(up)
	if x_axis.length() < 0.001:
		x_axis = Vector3.FORWARD - up * Vector3.FORWARD.dot(up)
	x_axis = x_axis.normalized()
	var z_axis: Vector3 = x_axis.cross(up).normalized()
	var basis: Basis = Basis(x_axis, up, z_axis)
	basis = Basis(up, yaw) * basis * Basis().scaled(Vector3.ONE * scale_v)
	return Transform3D(basis, Vector3(xz.x, world.height_at(xz) - float(info["sink"]) * height * scale_v, xz.y))

func _valid_variants(assets: Dictionary, kind: String) -> Array:
	var out: Array = []
	if not assets.has(kind) or typeof(assets[kind]) != TYPE_ARRAY:
		return out
	for i in range((assets[kind] as Array).size()):
		var entry: Dictionary = (assets[kind] as Array)[i]
		if typeof(entry) != TYPE_DICTIONARY or not entry.has("lods") or typeof(entry["lods"]) != TYPE_ARRAY or (entry["lods"] as Array).is_empty():
			continue
		if (entry["lods"] as Array)[0] is Mesh:
			out.append(i)
	return out

func _try_place(world: RefCounted, assets: Dictionary, kind: String, xz: Vector2, yaw: float, cabin_rect: Rect2, door_rect: Rect2, placed: Array, rng: RandomNumberGenerator, is_path: bool) -> Dictionary:
	var variants: Array = _valid_variants(assets, kind)
	if variants.is_empty() or not _ground_ok(world, xz):
		return {}
	var variant: int = int(variants[rng.randi_range(0, variants.size() - 1)])
	var entry: Dictionary = (assets[kind] as Array)[variant]
	var info: Dictionary = KIND_INFO[kind]
	var height: float = float(entry.get("height", 1.0))
	var radius: float = float(entry.get("radius", 0.5))
	var scale_v: float = rng.randf_range(float(info["slo"]), float(info["shi"]))
	var rad: float = radius * scale_v
	if is_path:
		if cabin_rect.has_point(xz):
			return {}
	else:
		if cabin_rect.grow(rad).has_point(xz) or door_rect.grow(rad).has_point(xz):
			return {}
		for p in placed:
			if xz.distance_to((p as Array)[0]) < rad + float((p as Array)[1]):
				return {}
		placed.append([xz, rad])
	return {"variant": variant, "xform": _xform(world, xz, yaw, info, height, scale_v), "custom": Color(rng.randf(), rng.randf(), rng.randf(), float(info["a"]))}

func _safe_grid(world: RefCounted, lm: Dictionary, n: int) -> Dictionary:
	var passable: PackedByteArray = PackedByteArray()
	passable.resize(n * n)
	var cost: PackedFloat32Array = PackedFloat32Array()
	cost.resize(n * n)
	var orig: PackedFloat32Array = lm.get("cost", PackedFloat32Array())
	for y in range(n):
		for x in range(n):
			var cid: int = y * n + x
			var p: Vector2 = Grid.cell_center(Vector2i(x, y))
			if _ground_ok(world, p):
				passable[cid] = 1
				cost[cid] = maxf(1.0, (float(orig[cid]) if cid < orig.size() else 1.0) + _slope_deg(world, p) * 0.15)
	return {"passable": passable, "cost": cost}

func _bfs(start: Vector2i, passable: PackedByteArray, n: int) -> Dictionary:
	var dist: Dictionary = {start: 0}
	var parent: Dictionary = {}
	var queue: Array = [start]
	var head: int = 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		if int(dist[c]) >= 24:
			continue
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nc: Vector2i = c + d
			if nc.x < 0 or nc.y < 0 or nc.x >= n or nc.y >= n or dist.has(nc):
				continue
			var cid: int = nc.y * n + nc.x
			if cid >= passable.size() or passable[cid] == 0:
				continue
			dist[nc] = int(dist[c]) + 1
			parent[nc] = c
			queue.append(nc)
	return {"dist": dist, "parent": parent}

func _bfs_path(start: Vector2i, goal: Vector2i, parent: Dictionary) -> Array:
	var path: Array = [goal]
	var c: Vector2i = goal
	while c != start and parent.has(c):
		c = parent[c]
		path.append(c)
	path.reverse()
	return path

func _pick_goal(world: RefCounted, dist: Dictionary, settlement: Vector2i, dock: Vector2i, n: int, forest: bool) -> Vector2i:
	var best: Vector2i = Vector2i(-1, -1)
	var best_d: int = 999
	var best_id: int = 999999
	for c in dist.keys():
		var cell: Vector2i = c
		if cell == settlement:
			continue
		var biome: String = world.biome_at(Grid.cell_center(cell))
		var ok: bool = (biome == "LOWLAND_FOREST") if forest else (biome == "BEACH" or biome == "ROCKY_SHORE" or cell == dock)
		if forest and ok and world.biome_at(Grid.cell_center(settlement)) == "LOWLAND_FOREST" and absi(cell.x - settlement.x) + absi(cell.y - settlement.y) < 2:
			ok = false
		if not ok:
			continue
		var d: int = int(dist[cell])
		var cid: int = cell.y * n + cell.x
		if d < best_d or (d == best_d and ((not forest and cell == dock and best != dock) or (cell != dock and cid < best_id))):
			best = cell
			best_d = d
			best_id = cid
	if best.x >= 0 or forest:
		return best
	var fb: Vector2i = Vector2i(-1, -1)
	var fb_d: int = 999
	for c in dist.keys():
		var cell: Vector2i = c
		if cell == settlement:
			continue
		var near: bool = false
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nc: Vector2i = cell + d
			if nc.x < 0 or nc.y < 0 or nc.x >= n or nc.y >= n:
				continue
			var b: String = "DOCK" if nc == dock else world.biome_at(Grid.cell_center(nc))
			if b == "DOCK" or b == "BEACH" or b == "ROCKY_SHORE" or b == "OCEAN":
				near = true
		if near and int(dist[cell]) < fb_d:
			fb = cell
			fb_d = int(dist[cell])
	return fb

func _sample_polyline(world: RefCounted, pts: Array, cabin_rect: Rect2) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	var last: Vector2 = Vector2(1e9, 1e9)
	for i in range(pts.size() - 1):
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[i + 1]
		var steps: int = maxi(1, int(floor(a.distance_to(b) / 1.8)))
		for s in range(steps + 1):
			var p: Vector2 = a.lerp(b, float(s) / float(steps))
			if cabin_rect.has_point(p) or not _ground_ok(world, p) or (last.x < 1e8 and not _ground_ok(world, (last + p) * 0.5)):
				continue
			if out.size() > 0 and p.distance_to(out[out.size() - 1]) < 0.5:
				continue
			out.append(p)
			last = p
	return out

func _make_path(world: RefCounted, settlement: Vector2i, goal: Vector2i, safe: Dictionary, n: int, cabin_xz: Vector2, cabin_rect: Rect2, bfs: Dictionary) -> PackedVector2Array:
	if goal.x < 0:
		return PackedVector2Array()
	var cells: Array = Pathfinder.find_path(settlement, goal, safe["passable"], safe["cost"], n)
	if cells.is_empty() or not (cells[0] is Vector2i):
		cells = _bfs_path(settlement, goal, bfs["parent"])
	var pts: Array = []
	var start: Vector2 = cabin_xz + Vector2(0.0, 7.5)
	if not _ground_ok(world, start):
		var found: bool = false
		for dy in range(13):
			for dx in range(-8, 9):
				var cand: Vector2 = cabin_xz + Vector2(float(dx), 7.5 + float(dy) * 1.5)
				if not cabin_rect.has_point(cand) and _ground_ok(world, cand):
					start = cand
					found = true
					break
			if found:
				break
	pts.append(start)
	var first: Vector2 = Grid.cell_center(cells[1]) if cells.size() > 1 else Grid.cell_center(goal)
	if first.y < cabin_xz.y + 3.5:
		var side: float = -8.0 if first.x < cabin_xz.x else 8.0
		pts.append(cabin_xz + Vector2(side, 7.5))
		pts.append(cabin_xz + Vector2(side, -7.5))
	for i in range(1, cells.size()):
		pts.append(Grid.cell_center(cells[i]))
	var sampled: PackedVector2Array = _sample_polyline(world, pts, cabin_rect)
	return sampled

const TREE_FAR: Array[float] = [0.0, 45.0, 130.0, 900.0]  # 느티나무 단계가 바뀌는 거리

## 마을 정자나무 자리(t90): 집에서 14~34 m, 줄기가 길에서 4 m·밭에서 6 m 넘게 떨어진 마른 평지. 못 찾으면 Vector2.INF
func _tree_spot(world: RefCounted, cabin_xz: Vector2, paths: Dictionary, keep_out: Array, seed_value: int) -> Vector2:
	var waters: Variant = world.get("_waterways")
	if not (waters is Dictionary) or not (waters as Dictionary).has("shape2") or (waters as Dictionary).has("region"):
		return Vector2.INF  # 섬 모양 1·3 은 그대로 둔다
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + 90
	var turn: float = rng.randf() * TAU
	for ring: int in 11:
		for k: int in 24:
			var at: Vector2 = cabin_xz + Vector2.from_angle(turn + k * TAU / 24.0) * (14.0 + 2.0 * ring)
			if not _ground_ok(world, at) or _slope_deg(world, at) > 12.0:
				continue
			var clear := true
			for rect: Rect2 in keep_out:
				if rect.grow(6.0 if rect.size.x > 4.0 else 2.5).has_point(at):
					clear = false
			for pts: PackedVector2Array in paths.values():
				for i: int in pts.size() - 1:
					if Geometry2D.get_closest_point_to_segment(at, pts[i], pts[i + 1]).distance_to(at) < 4.0:
						clear = false
			if clear:
				return at
	return Vector2.INF

## 단계마다 MultiMesh 하나. 줄기 막기(world/solids.gd)는 첫 노드만 읽는다
func _add_tree(root: Node3D, world: RefCounted, entry: Dictionary, at: Vector2) -> void:
	var lods: Array = entry["lods"]
	var basis := Basis(Vector3.UP, at.x * 0.37 + at.y)
	var pos := Vector3(at.x, world.height_at(at) - 0.2, at.y)
	for lod: int in mini(lods.size(), 3):
		var data := PackedFloat32Array()
		for row: int in 3:
			data.append_array([basis.x[row], basis.y[row], basis.z[row], 0.0])
		data.append_array([0.37, 0.61, 0.0, 9.99])
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = lods[lod]
		mm.instance_count = 1
		mm.buffer = data
		var node := MultiMeshInstance3D.new()
		node.name = "Zelkova%d" % lod
		node.multimesh = mm
		node.position = pos
		node.visibility_range_begin = TREE_FAR[lod]
		node.visibility_range_end = TREE_FAR[lod + 1]
		if lod == 0:
			mm.set_meta("trace_buffer", data)
			node.set_meta("solid_kind", "zelkova")
		root.add_child(node)

func plan(world: RefCounted, assets: Dictionary, seed_value: int = 7) -> Dictionary:
	if world == null or assets.is_empty():
		return {"ok": false}
	for m in ["height_at", "biome_at", "water_at", "get_world_data"]:
		if not world.has_method(m):
			return {"ok": false}
	var lm: Dictionary = (world.get_world_data() as Dictionary).get("landmarks", {})
	var marks: Dictionary = lm.get("landmarks", {})
	if not marks.has("settlement"):
		return {"ok": false}
	assets = _with_aliases(assets)
	var settlement: Vector2i = marks["settlement"]
	var cabin_xz: Vector2 = Grid.cell_center(settlement)
	var cabin_rect: Rect2 = Rect2(cabin_xz + Vector2(-3.2, -2.7), Vector2(6.4, 5.9))
	var door_rect: Rect2 = Rect2(cabin_xz + Vector2(-1.8, 2.0), Vector2(3.6, 4.5))
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	var props: Dictionary = {}
	for kind in FIXED_KINDS:
		props[kind] = []
	props["plank_path"] = []
	var placed: Array = []
	var fixed_list: Array = []
	for off in [Vector2(-4.8, -1.1), Vector2(-4.8, 1.3)]:
		fixed_list.append(["woodpile", cabin_xz + off, PI * 0.5])
	fixed_list.append(["hearth", cabin_xz + Vector2(4.6, 3.6), 0.0])
	fixed_list.append(["clothesline", cabin_xz + Vector2(5.2, -1.6), 0.0])
	fixed_list.append(["bucket_tools", cabin_xz + Vector2(2.9, 4.4), 0.0])
	for x in [-6.0, -3.6, -1.2, 1.2, 3.6, 6.0]:
		fixed_list.append(["fence", cabin_xz + Vector2(x, -5.6), 0.0])
	for z in [-4.4, -2.0, 0.4, 2.8, 5.2]:
		fixed_list.append(["fence", cabin_xz + Vector2(-7.2, z), PI * 0.5])
		fixed_list.append(["fence", cabin_xz + Vector2(7.2, z), PI * 0.5])
	for x in [-6.0, -3.6, 3.6, 6.0]:
		fixed_list.append(["fence", cabin_xz + Vector2(x, 6.4), 0.0])
	for item in fixed_list:
		var e: Dictionary = _try_place(world, assets, item[0], item[1], item[2], cabin_rect, door_rect, placed, rng, item[0] == "fence")
		if not e.is_empty():
			if not props.has(item[0]):
				props[item[0]] = []
			props[item[0]].append(e)
	var farm_present: bool = marks.has("farmland")
	var garden_center: Vector2 = Grid.cell_center(marks["farmland"]) if farm_present else cabin_xz + Vector2(-4.6, 4.2)
	var garden_offs: Array = []
	if farm_present:
		for x in [-2.0, 0.0, 2.0]:
			garden_offs.append(Vector2(x, -2.5))
			garden_offs.append(Vector2(x, 2.5))
		for z in [-1.1, 1.1]:
			garden_offs.append(Vector2(-3.1, z))
			garden_offs.append(Vector2(3.1, z))
	else:
		for x in [-0.9, 0.9]:
			garden_offs.append(Vector2(x, -1.1))
			garden_offs.append(Vector2(x, 1.1))
		garden_offs.append(Vector2(-1.6, 0.0))
		garden_offs.append(Vector2(1.6, 0.0))
	for off in garden_offs:
		var e2: Dictionary = _try_place(world, assets, "garden_border", garden_center + off, 0.0, cabin_rect, door_rect, placed, rng, false)
		if not e2.is_empty():
			props["garden_border"].append(e2)
	for z in [3.6, 4.8, 6.0, 7.2]:
		var e3: Dictionary = _try_place(world, assets, "plank_path", cabin_xz + Vector2(0.0, z), 0.0, cabin_rect, door_rect, placed, rng, true)
		if not e3.is_empty():
			props["plank_path"].append(e3)
	var n: int = int(lm.get("size", 128))
	var safe: Dictionary = _safe_grid(world, lm, n)
	var bfs: Dictionary = _bfs(settlement, safe["passable"], n)
	var dock: Vector2i = marks.get("dock", Vector2i(-1, -1))
	var field_goal: Vector2i = Vector2i(-1, -1)
	if farm_present:
		field_goal = marks["farmland"]
	var paths: Dictionary = {
		"coast": _make_path(world, settlement, _pick_goal(world, bfs["dist"], settlement, dock, n, false), safe, n, cabin_xz, cabin_rect, bfs),
		"forest": _make_path(world, settlement, _pick_goal(world, bfs["dist"], settlement, dock, n, true), safe, n, cabin_xz, cabin_rect, bfs),
		"field": _make_path(world, settlement, field_goal, safe, n, cabin_xz, cabin_rect, bfs),
	}
	paths.merge(_landmark_paths(world, settlement, marks, safe, n, cabin_xz, cabin_rect, bfs))
	for key: Variant in paths:  # 곧은 길을 굽힌다. world/landmark_trails.gd 의 풀도 같은 셈이라 띠와 어긋나지 않는다
		paths[key] = preload("res://world/trail_bend.gd").meander(world, paths[key], cabin_rect, cabin_xz + Vector2(8.0, -7.5))
	var trails: Dictionary = {}
	if not _valid_variants(assets, "trail_grass").is_empty():
		var arr: Array = []
		for key in ["coast", "forest", "field", "camp", "lookout", "wetland"]:
			var pts: PackedVector2Array = paths[key]
			var step: int = 4 if key in ["camp", "lookout", "wetland"] else 1
			for i in range(0, pts.size(), step):
				var yaw: float = (pts[i + 1] - pts[i]).angle() if i + 1 < pts.size() else 0.0
				var side: float = rng.randf_range(-0.35, 0.35)
				var lateral: Vector2 = Vector2(-sin(yaw), cos(yaw)) * (side + (0.4 if side >= 0.0 else -0.4))  # 풀은 가운데가 아니라 가장자리에
				var e4: Dictionary = _try_place(world, assets, "trail_grass", pts[i] + lateral, yaw, cabin_rect, door_rect, placed, rng, true)
				if not e4.is_empty():
					arr.append(e4)
		if not arr.is_empty():
			trails["trail_grass"] = arr
	var keep_out: Array = [Rect2(cabin_xz - Vector2(8.0, 7.0), Vector2(16.0, 15.0))]
	if farm_present:
		keep_out.append(Rect2(garden_center - Vector2(4.0, 3.5), Vector2(8.0, 7.0)))
	for key in ["coast", "forest", "field", "camp", "lookout", "wetland"]:
		for pt in paths[key]:
			keep_out.append(Rect2(pt - Vector2(1.8, 1.8), Vector2(3.6, 3.6)))
	var tree_at := Vector2.INF
	if not _valid_variants(assets, "zelkova").is_empty():
		tree_at = _tree_spot(world, cabin_xz, paths, keep_out, seed_value)
		if tree_at.is_finite():
			keep_out.append(Rect2(tree_at - Vector2(6.0, 6.0), Vector2(12.0, 12.0)))
	return {"ok": true, "center": cabin_xz, "props": props, "trails": trails, "paths": paths, "keep_out": keep_out, "tree": tree_at}

func build(parent: Node3D, world: RefCounted, assets: Dictionary, seed_value: int = 7) -> Dictionary:
	if parent == null or not is_instance_valid(parent):
		return {"ok": false}
	var p: Dictionary = plan(world, assets, seed_value)
	if not bool(p.get("ok", false)):
		return {"ok": false}
	var given: Dictionary = assets
	assets = _with_aliases(assets)
	for child in parent.get_children().duplicate():
		if child.name == "HomesteadRoot":
			parent.remove_child(child)
			child.free()
	var root: Node3D = Node3D.new()
	root.name = "HomesteadRoot"
	parent.add_child(root)
	var groups: Dictionary = {}
	for source in [p["props"], p["trails"]]:
		for kind in source.keys():
			for item in (source[kind] as Array):
				var at: Vector3 = (item["xform"] as Transform3D).origin
				var cell := Vector2i(floori(at.x / 32.0), floori(at.z / 32.0))
				var key: String = kind + "_" + str(int(item["variant"])) + "_" + str(cell.x) + "_" + str(cell.y)
				if not groups.has(key):
					groups[key] = {"kind": kind, "variant": int(item["variant"]), "cell": cell, "items": []}
				groups[key]["items"].append(item)
	var total: int = 0
	for key in groups.keys():
		var g: Dictionary = groups[key]
		var kind: String = g["kind"]
		var items: Array = g["items"]
		if items.is_empty():
			continue
		var mesh: Mesh = ((assets[kind] as Array)[int(g["variant"])] as Dictionary)["lods"][0]
		if not (mesh is Mesh):
			continue
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = false
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = items.size()
		var center: Vector3 = Vector3((float((g["cell"] as Vector2i).x) + 0.5) * 32.0, 0.0, (float((g["cell"] as Vector2i).y) + 0.5) * 32.0)
		var data := PackedFloat32Array()
		for i in range(items.size()):
			var xf: Transform3D = items[i]["xform"]
			var rel: Vector3 = xf.origin - center
			for row in range(3):
				data.append_array([xf.basis.x[row], xf.basis.y[row], xf.basis.z[row], rel[row]])
			var c: Color = items[i]["custom"]
			data.append_array([c.r, c.g, c.b, c.a])
		mm.buffer = data
		mm.set_meta("trace_buffer", data)
		var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.position = center
		mmi.set_meta("solid_kind", kind)
		var range_m: float = float(KIND_INFO[kind]["range"])
		mmi.visibility_range_end = range_m
		mmi.visibility_range_end_margin = range_m * 0.1
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(KIND_INFO[kind]["shadow"]) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mmi)
		total += mm.instance_count
	var tree_at: Vector2 = p.get("tree", Vector2.INF)
	if tree_at.is_finite():
		_add_tree(root, world, (assets["zelkova"] as Array)[0], tree_at)
	var textures: Dictionary = {}
	var soil_v: Variant = given.get("ground_soil_albedo", null)
	if soil_v is Texture2D:
		textures["ground_soil_albedo"] = soil_v
	else:
		var gt: Dictionary = GameData.ground_textures()
		var gt_soil: Variant = gt.get("ground_soil_albedo", null)
		if gt_soil is Texture2D:
			textures["ground_soil_albedo"] = gt_soil
	TrailRibbon.new().build(root, world, p["paths"], textures, seed_value)
	if p.get("center", null) is Vector2:
		preload("res://world/camp_ground.gd").build(root, world, p["center"], textures)
		var drip: Node3D = preload("res://render/eave_drip.gd").new()
		drip.name = "EaveDrip"
		drip.position = Vector3(p["center"].x, float(world.height_at(p["center"])), p["center"].y)
		root.add_child(drip)
		var tracks: Node3D = preload("res://render/night_tracks.gd").new()
		tracks.name = "NightTracks"
		tracks.position = drip.position
		root.add_child(tracks)
	var landmark_kinds: Array[String] = ["firewood_pile", "drying_rack", "bucket_tools", "driftwood_small", "standing_stone", "scree", "marsh_plant"]
	var has_landmark_assets: bool = false
	for kind_s: String in landmark_kinds:
		var av: Variant = given.get(kind_s, null)
		if av is Array and not (av as Array).is_empty():
			has_landmark_assets = true
	if has_landmark_assets:
		LandmarkProps.new().build(root, world, given)
	return {"ok": true, "root": root, "instances": total, "props": p["props"], "trails": p["trails"], "paths": p["paths"], "keep_out": p["keep_out"]}

func _with_aliases(assets: Dictionary) -> Dictionary:
	var result: Dictionary = assets.duplicate()
	for kind in ASSET_NAMES.keys():
		if not result.has(kind) and assets.has(ASSET_NAMES[kind]):
			result[kind] = assets[ASSET_NAMES[kind]]
	return result

func _landmark_paths(world: RefCounted, settlement: Vector2i, marks: Dictionary, safe: Dictionary, n: int, cabin_xz: Vector2, cabin_rect: Rect2, bfs: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for pair: Array in [["camp", "camp"], ["lookout", "lookout"], ["wetland", "wetland_view"]]:
		var goal: Vector2i = marks.get(pair[1], Vector2i(-1, -1))
		out[pair[0]] = _make_path(world, settlement, goal, safe, n, cabin_xz, cabin_rect, bfs)
	return out
