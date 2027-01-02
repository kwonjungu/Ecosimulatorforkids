# file: grove/zone.gd
extends RefCounted

const Grid = preload("res://core/grid.gd")
const Field = preload("res://grove/field.gd")
const Trees = preload("res://grove/trees.gd")
const Grass = preload("res://grove/grass.gd")
const Floor = preload("res://grove/floor.gd")
const Merge = preload("res://grove/merge.gd")

const _TREE_KINDS: Array[String] = ["tree_conifer", "tree_broad"]
const _GRASS_KINDS: Array[String] = ["grass_short", "grass_mid", "grass_tall", "grass_dry"]
const _EXPECTED_COUNTS: Dictionary = {
	"tree_conifer": 5,
	"tree_broad": 5,
	"grass_short": 4,
	"grass_mid": 4,
	"grass_tall": 4,
	"grass_dry": 5,
}

var _root: Node3D = null
var _center: Vector2 = Vector2.ZERO
var _has_center: bool = false
var _lod_entries: Array = []
const MeshSwap := preload("res://render/mesh_swap.gd")
var _merge: RefCounted = Merge.new()


var used_native: bool = false  # 나무와 풀 놓기를 Rust(BionPlace)가 했는가
var _keep: Array = []  # 시설 자리. 안에는 풀과 바닥 소품을 놓지 않는다

func _rooms_of(parent: Node) -> Array:
	var holder: Node = parent.get_parent() if parent != null else null
	if holder == null:
		return []
	return holder.get_meta("rooms") if holder.has_meta("rooms") else preload("res://world/footprints.gd").rooms(holder)

func _in_room(xz: Vector2) -> bool:
	return not _keep.is_empty() and preload("res://world/footprints.gd").inside(_keep, xz, 0.2)

func _is_number(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	if typeof(v) == TYPE_FLOAT:
		return is_finite(float(v))
	return false


func _valid_mesh(m: Variant) -> bool:
	if not (m is Mesh):
		return false
	var mesh: Mesh = m
	if mesh.get_surface_count() < 1:
		return false
	for i: int in range(mesh.get_surface_count()):
		if mesh.surface_get_material(i) == null:
			return false
	return true


func _validate_assets(assets: Dictionary) -> bool:
	if assets.is_empty():
		return false
	for kind: String in _EXPECTED_COUNTS.keys():
		if not assets.has(kind):
			return false
		var variants: Variant = assets[kind]
		if not (variants is Array):
			return false
		var arr: Array = variants
		if arr.is_empty() or arr.size() != int(_EXPECTED_COUNTS[kind]):
			return false
		var want_lods: int = 3 if kind in _TREE_KINDS else 2
		for v: Variant in arr:
			if not (v is Dictionary):
				return false
			var d: Dictionary = v
			if not d.has("height") or not d.has("radius") or not d.has("lods"):
				return false
			if not _is_number(d["height"]) or not _is_number(d["radius"]):
				return false
			if not (d["lods"] is Array):
				return false
			var lods: Array = d["lods"]
			if lods.is_empty() or lods.size() != want_lods:
				return false
			for lod: Variant in lods:
				if not _valid_mesh(lod):
					return false
	return true


func _make_xform(xf: Transform3D, pos: Vector2, world: RefCounted) -> Transform3D:
	return Transform3D(xf.basis, Vector3(pos.x, world.height_at(pos), pos.y))


func _compare_entries(a: Dictionary, b: Dictionary) -> bool:
	var ka: String = String(a["kind"])
	var kb: String = String(b["kind"])
	if ka != kb:
		return ka < kb
	if int(a["variant"]) != int(b["variant"]):
		return int(a["variant"]) < int(b["variant"])
	var ca: Vector2i = a["c"]
	var cb: Vector2i = b["c"]
	if ca.x != cb.x:
		return ca.x < cb.x
	return ca.y < cb.y


## 다른 동네(우포…)에는 강화도 숲 무대를 세우지 않는다: 둑에 전나무가 서고 둘레 96 m 가 비었다(U5)
static func _region(world: RefCounted) -> bool:
	var ways: Variant = world.get("_waterways") if world != null else null
	return ways is Dictionary and (ways as Dictionary).has("region")

func _biome_at(ids: PackedByteArray, pos: Vector2) -> int:
	var cell: int = Grid.cell_id(Grid.world_to_cell(pos))
	return int(ids[cell]) if cell >= 0 and cell < ids.size() else -1

# Rust 판(native/animals/src/place.rs). 같은 씨앗이면 trees.gd, grass.gd 와 같은 결과다. 못 하면 {}
func _native_place(assets: Dictionary, seed_value: int) -> Dictionary:
	if not ClassDB.class_exists(&"BionPlace"):
		return {}
	var core: Object = ClassDB.instantiate(&"BionPlace")
	return core.call("run", seed_value, 68.0, Rect2(-48, -48, 96, 96), assets)

# 작업 스레드에서 짓고 tick 마다 다 됐는지 본다. tick 이 없으면 바로 짓는다
func _native_place_tick(assets: Dictionary, seed_value: int, tick: Signal) -> Dictionary:
	if tick.is_null() or not ClassDB.class_exists(&"BionPlace"):
		return _native_place(assets, seed_value)
	var core: Object = ClassDB.instantiate(&"BionPlace")
	if not bool(core.call("start", seed_value, 68.0, Rect2(-48, -48, 96, 96), assets)):
		return {}
	var trunks: Array = []
	var grass: Dictionary = {}
	while true:
		var part: Dictionary = core.call("poll")
		if part.has("failed"):
			return {}
		if part.has("done"):
			break
		if part.has("trunks"):
			trunks = part["trunks"]
		elif part.has("kind"):
			if not grass.has(part["kind"]):
				grass[part["kind"]] = []
			(grass[part["kind"]] as Array).append_array(part["items"])
		await tick
	return {"trunks": trunks, "grass": grass}

func build(parent: Node3D, world: RefCounted, spawn: Vector2, assets: Dictionary, seed_value: int = 7, minute: int = 720) -> Dictionary:
	if _region(world):
		return {"ok": false, "code": "NO_FOREST"}
	clear()
	_keep = _rooms_of(parent)
	if not _validate_assets(assets):
		return {"ok": false, "code": "NO_ASSETS"}

	var has_water3: bool = false
	for m: Variant in world.get_method_list():
		if not (m is Dictionary):
			continue
		var md: Dictionary = m
		if String(md.get("name", "")) != "water_at":
			continue
		var args: Variant = md.get("args", [])
		if args is Array and (args as Array).size() >= 3:
			has_water3 = true
		break

	var data: Dictionary = world.get_world_data()
	var biomes: Variant = data.get("biomes", null)
	if not (biomes is Dictionary):
		return {"ok": false, "code": "NO_FOREST"}
	var biome_ids: Variant = (biomes as Dictionary).get("biome_ids", null)
	if not (biome_ids is PackedByteArray):
		return {"ok": false, "code": "NO_FOREST"}
	var ids: PackedByteArray = biome_ids
	var best_center: Vector2 = Vector2.ZERO
	var best_dist: float = INF
	var best_id: int = -1
	for id: int in range(ids.size()):
		if ids[id] != 4:
			continue
		var c: Vector2 = Grid.cell_center(Grid.id_to_cell(id))
		var d: float = c.distance_to(spawn)
		if best_id < 0 or d < best_dist or (d == best_dist and id < best_id):
			best_dist = d
			best_center = c
			best_id = id
	if best_id < 0:
		return {"ok": false, "code": "NO_FOREST"}
	_center = best_center
	_has_center = true

	var field: RefCounted = Field.new(seed_value)
	var placed: Dictionary = _native_place(assets, seed_value)
	var trunks: Array = placed.get("trunks", [])
	var grass_result: Dictionary = placed.get("grass", {})
	used_native = placed.has("trunks")
	if not used_native:  # DLL 이 없으면 GDScript 로 짓는다
		var trees: RefCounted = Trees.new()
		trunks = trees.run(field, assets, seed_value, 68.0)
		grass_result = Grass.new().run(field, trees, trunks, seed_value, Rect2(-48, -48, 96, 96))

	var entries: Array = []
	var tree_count: int = 0
	var tree_rows: Array = []
	var floor_rows: Array = []
	var floor_rng := RandomNumberGenerator.new()
	floor_rng.seed = seed_value * 31 + 5
	for t: Variant in trunks:
		if not (t is Dictionary):
			continue
		var td: Dictionary = t
		if not td.has("xform") or not td.has("kind") or not td.has("variant") or not td.has("custom"):
			continue
		var xf: Transform3D = td["xform"]
		var x: float = xf.origin.x
		var z: float = xf.origin.z
		if absf(x) > 48.0 or absf(z) > 48.0:
			continue
		if field.path_dist(x, z) < 0.55:
			continue
		var pos: Vector2 = _center + Vector2(x, z)
		if _biome_at(ids, pos) != 4: # 큰 나무는 숲 칸에만. 중심 둘레의 모래밭·능선에는 세우지 않는다
			continue
		var w: Dictionary = world.water_at(pos, minute, {}) if has_water3 else world.water_at(pos, minute)
		if String(w.get("kind", "")) != "DRY":
			continue
		if has_water3:
			var wf: Dictionary = world.water_at(pos, 180, {"rain_mm_h": 25.0})
			if String(wf.get("kind", "")) != "DRY":
				continue
		var new_xf: Transform3D = _make_xform(xf, pos, world)
		floor_rows.append_array(_with_bark(Floor.around_tree(pos, float(td.get("trunk", 0.25)), String(td["kind"]) == "tree_conifer", floor_rng, bool(td.get("old", false))), assets, td))
		var offset: Vector2 = pos - _center
		var c: Vector2i = Vector2i(floori(offset.x / 8.0), floori(offset.y / 8.0))
		entries.append({"kind": String(td["kind"]), "variant": int(td["variant"]), "c": c, "xf": new_xf, "custom": td["custom"]})
		tree_count += 1
		tree_rows.append(entries.back())

	var grass_count: int = 0
	for kind: String in _GRASS_KINDS:
		if not grass_result.has(kind):
			continue
		var list: Variant = grass_result[kind]
		if not (list is Array):
			continue
		for item: Variant in list:
			if not (item is Array) or item.size() < 3:
				continue
			var xf2: Transform3D = item[1]
			var x2: float = xf2.origin.x
			var z2: float = xf2.origin.z
			if absf(x2) > 48.0 or absf(z2) > 48.0:
				continue
			if field.path_dist(x2, z2) < 0.55:
				continue
			var pos2: Vector2 = _center + Vector2(x2, z2)
			if not _biome_at(ids, pos2) in [3, 4]: # 풀은 숲과 풀밭까지
				continue
			if _in_room(pos2):
				continue
			var w2: Dictionary = world.water_at(pos2, minute, {}) if has_water3 else world.water_at(pos2, minute)
			if String(w2.get("kind", "")) != "DRY":
				continue
			if has_water3:
				var wf2: Dictionary = world.water_at(pos2, 180, {"rain_mm_h": 25.0})
				if String(wf2.get("kind", "")) != "DRY":
					continue
			var new_xf2: Transform3D = _make_xform(xf2, pos2, world)
			var offset2: Vector2 = pos2 - _center
			var c2: Vector2i = Vector2i(floori(offset2.x / 8.0), floori(offset2.y / 8.0))
			entries.append({"kind": kind, "variant": int(item[0]), "c": c2, "xf": new_xf2, "custom": item[2]})
			grass_count += 1

	entries.sort_custom(_compare_entries)

	var root: Node3D = Node3D.new()
	parent.add_child(root)
	root.set_meta("solid_entries", tree_rows)  # 줄기를 막는 데 쓴다(world/solids.gd)
	root.set_meta("solid_assets", assets)
	_root = root
	_lod_entries.clear()

	var i: int = 0
	while i < entries.size():
		var j: int = i
		var kind: String = String(entries[i]["kind"])
		var variant: int = int(entries[i]["variant"])
		var c: Vector2i = entries[i]["c"]
		while j < entries.size() and String(entries[j]["kind"]) == kind and int(entries[j]["variant"]) == variant and entries[j]["c"] == c:
			j += 1
		var count: int = j - i
		var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
		root.add_child(mmi)
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = false
		mm.use_custom_data = true
		var lods: Array = assets[kind][variant]["lods"]
		mm.mesh = lods[0]
		mm.instance_count = count
		var buffer: PackedFloat32Array = PackedFloat32Array()
		buffer.resize(count * 16)
		for k: int in range(count):
			var e: Dictionary = entries[i + k]
			var xf: Transform3D = e["xf"]
			var col: Color = e["custom"]
			var b: int = k * 16
			buffer[b + 0] = xf.basis.x.x
			buffer[b + 1] = xf.basis.y.x
			buffer[b + 2] = xf.basis.z.x
			buffer[b + 3] = xf.origin.x
			buffer[b + 4] = xf.basis.x.y
			buffer[b + 5] = xf.basis.y.y
			buffer[b + 6] = xf.basis.z.y
			buffer[b + 7] = xf.origin.y
			buffer[b + 8] = xf.basis.x.z
			buffer[b + 9] = xf.basis.y.z
			buffer[b + 10] = xf.basis.z.z
			buffer[b + 11] = xf.origin.z
			buffer[b + 12] = col.r
			buffer[b + 13] = col.g
			buffer[b + 14] = col.b
			buffer[b + 15] = col.a
		var host: Node = parent.get_parent()
		if kind in _TREE_KINDS and host != null and host.has_meta("felled_spots"):
			buffer = preload("res://render/tree_fall.gd").mask(host, buffer, Vector3.ZERO, mm)  # 벤 나무는 다시 서지 않는다
		mm.buffer = buffer
		mmi.multimesh = mm
		mm.set_meta("trace_buffer", buffer)
		var cell_entry: Dictionary = {}
		var found: bool = false
		for existing: Variant in _lod_entries:
			if not (existing is Dictionary):
				continue
			var ed: Dictionary = existing
			if ed.get("c", Vector2i(-9999, -9999)) == c:
				cell_entry = ed
				found = true
				break
		if not found:
			cell_entry = {"c": c, "center": _center + Vector2(c) * 8.0 + Vector2(4.0, 4.0), "tree_lod": 0, "tree_vis": true, "grass_lod": 0, "grass_vis": true, "trees": [], "grass": []}
			_lod_entries.append(cell_entry)
		var child: Dictionary = {"node": mmi, "mm": mm, "lods": lods}
		if kind in _TREE_KINDS:
			(cell_entry["trees"] as Array).append(child)
		else:
			(cell_entry["grass"] as Array).append(child)
		i = j

	var floor_count: int = _add_floor(parent, root, world, field, floor_rows, floor_rng, spawn, minute)
	update_lod(spawn)
	return {"ok": true, "center": _center, "root": root, "trees": tree_count, "grass": grass_count, "floor": floor_count}

# t117: 활엽수 밑동의 뿌리는 그 나무의 줄기(0번 면) 재질을 쓴다. 소나무는 그대로
static func _with_bark(rows: Array, assets: Dictionary, td: Dictionary) -> Array:
	if String(td["kind"]) == "tree_broad" and assets.has("tree_broad"):
		var list: Array = assets["tree_broad"]
		var bark: Material = ((list[int(td["variant"]) % list.size()]["lods"] as Array)[0] as Mesh).surface_get_material(0)
		for row: Dictionary in rows:
			if row["kind"] == "root_flare":
				row["bark"] = bark
	return rows

# 통나무 무리를 24m마다 하나꼴로 더해 바닥 무리를 만든다. 에셋은 main이 갖고 있는 scenery_assets를 쓴다
func _add_floor(parent: Node3D, root: Node3D, world: RefCounted, field: RefCounted, rows: Array, rng: RandomNumberGenerator, spawn: Vector2, minute: int) -> int:
	var main: Node = parent.get_parent()
	if main == null or not main.has_meta("scenery_assets"):
		return 0
	for gx: int in 4:
		for gz: int in 4:
			var at := Vector2(-48.0 + 24.0 * gx + rng.randf_range(4.0, 20.0), -48.0 + 24.0 * gz + rng.randf_range(4.0, 20.0))
			if field.forest(at.x, at.y) > 0.6 and field.path_dist(at.x, at.y) > 2.0:
				rows.append_array(Floor.around_log(_center + at, rng))
	# 숲 칸을 8m마다 살펴 셋 중 둘에 무리를 두고 나머지는 빈틈으로 남긴다
	for gx: int in 12:
		for gz: int in 12:
			var spot := Vector2(-48.0 + 8.0 * gx + rng.randf_range(1.0, 7.0), -48.0 + 8.0 * gz + rng.randf_range(1.0, 7.0))
			if rng.randf() < 0.67 and field.path_dist(spot.x, spot.y) > 2.0 and String(world.biome_at(_center + spot)) == "LOWLAND_FOREST":
				rows.append_array(Floor.gap(_center + spot, rng))
	# 굵은 쓰러진 줄기: 32m 칸마다 하나. 길에서 5m 넘게 떨어진 숲에만, 그 둘레의 고사리와 떨기는 걷어 낸다
	var falls: Array = []
	for gx: int in 3:
		for gz: int in 3:
			for attempt: int in 4:
				var at := Vector2(-48.0 + 32.0 * gx + rng.randf_range(4.0, 28.0), -48.0 + 32.0 * gz + rng.randf_range(4.0, 28.0))
				if field.path_dist(at.x, at.y) > 5.0 and String(world.biome_at(_center + at)) == "LOWLAND_FOREST":
					falls.append(_center + at)
					break
	rows = rows.filter(func(row: Dictionary) -> bool: return not (String(row["kind"]) in ["fern", "forest_patch", "shrub", "sapling_conifer", "sapling_broad"] and falls.any(func(f: Vector2) -> bool: return f.distance_to(row["xz"]) < 2.6)))
	for f: Vector2 in falls:
		rows.append_array(Floor.deadfall(f, rng))
	rows = rows.filter(func(row: Dictionary) -> bool: return not _in_room(row["xz"]))
	return Floor.build(root, world, rows, main.get_meta("scenery_assets"), spawn, minute)

func update_lod(player: Vector2) -> void:
	if _root == null or not _has_center:
		return
	for e: Variant in _lod_entries:
		if not (e is Dictionary):
			continue
		var entry: Dictionary = e
		var center: Vector2 = entry["center"]
		var dist_sq: float = center.distance_squared_to(player)
		var tree_lod: int = 0 if dist_sq < 400.0 else (1 if dist_sq < 2304.0 else 2)
		var tree_vis: bool = dist_sq < 9025.0
		var grass_lod: int = 0 if dist_sq < 64.0 else 1
		var grass_vis: bool = dist_sq < 3025.0
		var tree_lod_changed: bool = int(entry["tree_lod"]) != tree_lod
		var tree_vis_changed: bool = bool(entry["tree_vis"]) != tree_vis
		if tree_lod_changed or tree_vis_changed or int(entry["grass_lod"]) != grass_lod or bool(entry["grass_vis"]) != grass_vis:
			_merge.touch(entry["c"])
		if tree_lod_changed or tree_vis_changed:
			for child: Variant in (entry["trees"] as Array):
				if not (child is Dictionary):
					continue
				var cd: Dictionary = child
				var node: Variant = cd.get("node", null)
				var mm: Variant = cd.get("mm", null)
				if not is_instance_valid(node) or not is_instance_valid(mm):
					continue
				if tree_vis_changed:
					(node as Node3D).visible = tree_vis
				if tree_lod_changed:
					var lods: Array = cd["lods"]
					if tree_lod >= 0 and tree_lod < lods.size():
						MeshSwap.to(mm, lods[tree_lod])
			entry["tree_lod"] = tree_lod
			entry["tree_vis"] = tree_vis
		var grass_lod_changed: bool = int(entry["grass_lod"]) != grass_lod
		var grass_vis_changed: bool = bool(entry["grass_vis"]) != grass_vis
		if grass_lod_changed or grass_vis_changed:
			for child: Variant in (entry["grass"] as Array):
				if not (child is Dictionary):
					continue
				var cd: Dictionary = child
				var node: Variant = cd.get("node", null)
				var mm: Variant = cd.get("mm", null)
				if not is_instance_valid(node) or not is_instance_valid(mm):
					continue
				if grass_vis_changed:
					(node as Node3D).visible = grass_vis
				if grass_lod_changed:
					var lods: Array = cd["lods"]
					if grass_lod >= 0 and grass_lod < lods.size():
						MeshSwap.to(mm, lods[grass_lod])
			entry["grass_lod"] = grass_lod
			entry["grass_vis"] = grass_vis
	_merge.flush(_root, _lod_entries)

func clear() -> void:
	if _root != null and is_instance_valid(_root):
		_root.free()
	_root = null
	_center = Vector2.ZERO
	_has_center = false
	_lod_entries.clear()
	_merge = Merge.new()

func build_tick(parent: Node3D, world: RefCounted, spawn: Vector2, assets: Dictionary, seed_value: int = 7, minute: int = 720, tick: Signal = Signal()) -> Dictionary:
	if _region(world):
		return {"ok": false, "code": "NO_FOREST"}
	clear()
	_keep = _rooms_of(parent)
	var mark: int = Time.get_ticks_usec()
	if not _validate_assets(assets):
		return {"ok": false, "code": "NO_ASSETS"}

	var has_water3: bool = false
	for m: Variant in world.get_method_list():
		if not (m is Dictionary):
			continue
		var md: Dictionary = m
		if String(md.get("name", "")) != "water_at":
			continue
		var args: Variant = md.get("args", [])
		if args is Array and (args as Array).size() >= 3:
			has_water3 = true
		break

	var data: Dictionary = world.get_world_data()
	var biomes: Variant = data.get("biomes", null)
	if not (biomes is Dictionary):
		return {"ok": false, "code": "NO_FOREST"}
	var biome_ids: Variant = (biomes as Dictionary).get("biome_ids", null)
	if not (biome_ids is PackedByteArray):
		return {"ok": false, "code": "NO_FOREST"}
	var ids: PackedByteArray = biome_ids
	var best_center: Vector2 = Vector2.ZERO
	var best_dist: float = INF
	var best_id: int = -1
	for id: int in range(ids.size()):
		if ids[id] != 4:
			continue
		var c: Vector2 = Grid.cell_center(Grid.id_to_cell(id))
		var d: float = c.distance_to(spawn)
		if best_id < 0 or d < best_dist or (d == best_dist and id < best_id):
			best_dist = d
			best_center = c
			best_id = id
	if best_id < 0:
		return {"ok": false, "code": "NO_FOREST"}
	_center = best_center
	_has_center = true

	var field: RefCounted = Field.new(seed_value)
	var placed: Dictionary = await _native_place_tick(assets, seed_value, tick)
	var trunks: Array = placed.get("trunks", [])
	var grass_result: Dictionary = placed.get("grass", {})
	used_native = placed.has("trunks")
	if used_native:
		var reader: Object = preload("res://core/game_data.gd").bake_reader()
		var baked: Variant = reader.call("grass_field", seed_value, Rect2(-48, -48, 96, 96), trunks) if reader != null else null
		if baked is Dictionary:
			grass_result = baked
	else:
		var trees: RefCounted = Trees.new()
		trunks = trees.run(field, assets, seed_value, 68.0)
		grass_result = await Grass.new().run_tick(field, trees, trunks, seed_value, Rect2(-48, -48, 96, 96), tick)
	mark = Time.get_ticks_usec()

	var entries: Array = []
	var tree_count: int = 0
	var tree_rows: Array = []
	var floor_rows: Array = []
	var floor_rng := RandomNumberGenerator.new()
	floor_rng.seed = seed_value * 31 + 5
	for t: Variant in trunks:
		if not tick.is_null() and Time.get_ticks_usec() - mark > 6000:
			await tick
			mark = Time.get_ticks_usec()
		if not (t is Dictionary):
			continue
		var td: Dictionary = t
		if not td.has("xform") or not td.has("kind") or not td.has("variant") or not td.has("custom"):
			continue
		var xf: Transform3D = td["xform"]
		var x: float = xf.origin.x
		var z: float = xf.origin.z
		if absf(x) > 48.0 or absf(z) > 48.0:
			continue
		if field.path_dist(x, z) < 0.55:
			continue
		var pos: Vector2 = _center + Vector2(x, z)
		if _biome_at(ids, pos) != 4: # 큰 나무는 숲 칸에만. 중심 둘레의 모래밭·능선에는 세우지 않는다
			continue
		var w: Dictionary = world.water_at(pos, minute, {}) if has_water3 else world.water_at(pos, minute)
		if String(w.get("kind", "")) != "DRY":
			continue
		if has_water3:
			var wf: Dictionary = world.water_at(pos, 180, {"rain_mm_h": 25.0})
			if String(wf.get("kind", "")) != "DRY":
				continue
		var new_xf: Transform3D = _make_xform(xf, pos, world)
		floor_rows.append_array(_with_bark(Floor.around_tree(pos, float(td.get("trunk", 0.25)), String(td["kind"]) == "tree_conifer", floor_rng, bool(td.get("old", false))), assets, td))
		var offset: Vector2 = pos - _center
		var c: Vector2i = Vector2i(floori(offset.x / 8.0), floori(offset.y / 8.0))
		entries.append({"kind": String(td["kind"]), "variant": int(td["variant"]), "c": c, "xf": new_xf, "custom": td["custom"]})
		tree_count += 1
		tree_rows.append(entries.back())

	var grass_count: int = 0
	for kind: String in _GRASS_KINDS:
		if not grass_result.has(kind):
			continue
		var list: Variant = grass_result[kind]
		if not (list is Array):
			continue
		for item: Variant in list:
			if not tick.is_null() and Time.get_ticks_usec() - mark > 6000:
				await tick
				mark = Time.get_ticks_usec()
			if not (item is Array) or item.size() < 3:
				continue
			var xf2: Transform3D = item[1]
			var x2: float = xf2.origin.x
			var z2: float = xf2.origin.z
			if absf(x2) > 48.0 or absf(z2) > 48.0:
				continue
			if field.path_dist(x2, z2) < 0.55:
				continue
			var pos2: Vector2 = _center + Vector2(x2, z2)
			if not _biome_at(ids, pos2) in [3, 4]: # 풀은 숲과 풀밭까지
				continue
			if _in_room(pos2):
				continue
			var w2: Dictionary = world.water_at(pos2, minute, {}) if has_water3 else world.water_at(pos2, minute)
			if String(w2.get("kind", "")) != "DRY":
				continue
			if has_water3:
				var wf2: Dictionary = world.water_at(pos2, 180, {"rain_mm_h": 25.0})
				if String(wf2.get("kind", "")) != "DRY":
					continue
			var new_xf2: Transform3D = _make_xform(xf2, pos2, world)
			var offset2: Vector2 = pos2 - _center
			var c2: Vector2i = Vector2i(floori(offset2.x / 8.0), floori(offset2.y / 8.0))
			entries.append({"kind": kind, "variant": int(item[0]), "c": c2, "xf": new_xf2, "custom": item[2]})
			grass_count += 1

	var groups: Dictionary = {}
	var heads: Array = []
	for e: Variant in entries:
		if not tick.is_null() and Time.get_ticks_usec() - mark > 6000:
			await tick
			mark = Time.get_ticks_usec()
		if not (e is Dictionary):
			continue
		var ed: Dictionary = e
		var key: Array = [String(ed["kind"]), int(ed["variant"]), ed["c"]]
		if not groups.has(key):
			groups[key] = []
			heads.append(ed)
		(groups[key] as Array).append(ed)
	heads.sort_custom(_compare_entries)
	entries = []
	for h: Variant in heads:
		if not tick.is_null() and Time.get_ticks_usec() - mark > 6000:
			await tick
			mark = Time.get_ticks_usec()
		if not (h is Dictionary):
			continue
		var hd: Dictionary = h
		var key2: Array = [String(hd["kind"]), int(hd["variant"]), hd["c"]]
		entries.append_array(groups[key2])

	var root: Node3D = Node3D.new()
	parent.add_child(root)
	root.set_meta("solid_entries", tree_rows)
	root.set_meta("solid_assets", assets)
	root.visible = tick.is_null()
	_root = root
	_lod_entries.clear()

	var i: int = 0
	while i < entries.size():
		if not tick.is_null() and Time.get_ticks_usec() - mark > 6000:
			await tick
			mark = Time.get_ticks_usec()
		var j: int = i
		var kind: String = String(entries[i]["kind"])
		var variant: int = int(entries[i]["variant"])
		var c: Vector2i = entries[i]["c"]
		while j < entries.size() and String(entries[j]["kind"]) == kind and int(entries[j]["variant"]) == variant and entries[j]["c"] == c:
			j += 1
		var count: int = j - i
		var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
		root.add_child(mmi)
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = false
		mm.use_custom_data = true
		var lods: Array = assets[kind][variant]["lods"]
		mm.mesh = lods[0]
		mm.instance_count = count
		var buffer: PackedFloat32Array = PackedFloat32Array()
		buffer.resize(count * 16)
		for k: int in range(count):
			var e: Dictionary = entries[i + k]
			var xf: Transform3D = e["xf"]
			var col: Color = e["custom"]
			var b: int = k * 16
			buffer[b + 0] = xf.basis.x.x
			buffer[b + 1] = xf.basis.y.x
			buffer[b + 2] = xf.basis.z.x
			buffer[b + 3] = xf.origin.x
			buffer[b + 4] = xf.basis.x.y
			buffer[b + 5] = xf.basis.y.y
			buffer[b + 6] = xf.basis.z.y
			buffer[b + 7] = xf.origin.y
			buffer[b + 8] = xf.basis.x.z
			buffer[b + 9] = xf.basis.y.z
			buffer[b + 10] = xf.basis.z.z
			buffer[b + 11] = xf.origin.z
			buffer[b + 12] = col.r
			buffer[b + 13] = col.g
			buffer[b + 14] = col.b
			buffer[b + 15] = col.a
		var host: Node = parent.get_parent()
		if kind in _TREE_KINDS and host != null and host.has_meta("felled_spots"):
			buffer = preload("res://render/tree_fall.gd").mask(host, buffer, Vector3.ZERO, mm)  # 벤 나무는 다시 서지 않는다
		mm.buffer = buffer
		mmi.multimesh = mm
		mm.set_meta("trace_buffer", buffer)
		var cell_entry: Dictionary = {}
		var found: bool = false
		for existing: Variant in _lod_entries:
			if not (existing is Dictionary):
				continue
			var ed: Dictionary = existing
			if ed.get("c", Vector2i(-9999, -9999)) == c:
				cell_entry = ed
				found = true
				break
		if not found:
			cell_entry = {"c": c, "center": _center + Vector2(c) * 8.0 + Vector2(4.0, 4.0), "tree_lod": 0, "tree_vis": true, "grass_lod": 0, "grass_vis": true, "trees": [], "grass": []}
			_lod_entries.append(cell_entry)
		var child: Dictionary = {"node": mmi, "mm": mm, "lods": lods}
		if kind in _TREE_KINDS:
			(cell_entry["trees"] as Array).append(child)
		else:
			(cell_entry["grass"] as Array).append(child)
		i = j

	root.visible = true
	var floor_count: int = _add_floor(parent, root, world, field, floor_rows, floor_rng, spawn, minute)
	update_lod(spawn)
	return {"ok": true, "center": _center, "root": root, "trees": tree_count, "grass": grass_count, "floor": floor_count}
