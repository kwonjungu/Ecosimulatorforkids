extends RefCounted
const Scatter := preload("res://world/scatter.gd")
const Patches := preload("res://world/scatter_patches.gd")
const MeshSwap := preload("res://render/mesh_swap.gd")
const NearSolids := preload("res://render/near_solids.gd")
const FootShade := preload("res://render/foot_shade.gd")
var _scatter: RefCounted = null
var _near: RefCounted = NearSolids.new()  # 바로 옆의 돌과 나무토막은 따로 자세히 그린다
var _called: bool = false
var _has_last: bool = false
var _last_cell: Vector2i = Vector2i(-9999, -9999)
var _last_seed: int = 0
var _last_keep_out: Array = []
var _cache: Dictionary = {}
var _groups: Dictionary = {}
var _pending: Array = []
var _unit_counts: Dictionary = {}
var _instances_total: int = 0
var _refresh_at: Vector2 = Vector2.INF

var _buckets: Dictionary = {}

## 게임에서는 true(main_scatter가 켠다): 첫 호출 뒤에는 새 청크의 place와 묶기를 작업 스레드에서 하고,
## 노드를 만들고 지우는 일은 한 프레임에 FRAME_MS까지만 한다. false면 한 번에 다 한다.
var threaded: bool = false
const FRAME_MS: float = 1.0
const HEADING_BIAS_M: float = 48.0
var _stamp: int = 0
var _valid_of: Dictionary = {}
var _valid_cache: Dictionary = {}
var _chunk_keys: Dictionary = {}
var _want: Dictionary = {}
var _todo: Array = []
var _sweep: Array = []
var _dead: Array = []
## 걸은 거리(2m 눈금) -> 그때 다시 볼 묶음. 먼 묶음은 그림자와 LOD 경계까지 남은 만큼 걷기 전에는 바뀔 수 없어 보지 않는다
var _due: Dictionary = {}
var _due_step: int = 0
var _walked: float = 0.0
var _walked_from: Vector2 = Vector2.INF
var _check: Array = []
var _task: int = -1
# 작업이 월드의 마지막 손잡이가 되면, 끝난 작업을 지우는 엔진이 자물쇠를 쥔 채 월드를 지우고 월드는 그 자물쇠를 기다려 영원히 멈춘다(끌 때 멈춤). 그래서 여기서도 쥔다
var _task_world: RefCounted = null
var _box: Dictionary = {}
var _heading: Vector2 = Vector2.ZERO
var _last_pos: Vector2 = Vector2.INF
## 어느 묶음을 보일지는 다시 짜기를 시작한 자리로 정한다(한 번에 짤 때와 같은 결과)
var _sweep_at: Vector2 = Vector2.ZERO

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task != -1:
		WorkerThreadPool.wait_for_task_completion(_task)

func _scatter_inst() -> RefCounted:
	if _scatter == null:
		_scatter = Scatter.new()
	return _scatter
static func _key_str(unit_kind: int, unit: Vector2i, kind: String, variant: int) -> String:
	return str(unit_kind) + "|" + str(unit.x) + "," + str(unit.y) + "|" + kind + "|" + str(variant)
func _unit_str(unit_kind: int, unit: Vector2i) -> String:
	return str(unit_kind) + "|" + str(unit.x) + "," + str(unit.y)
func update(parent: Node3D, world: RefCounted, player_xz: Vector2, assets: Dictionary, seed_value: int, keep_out: Array, budget_ms: float = 3.0) -> Dictionary:
	var is_first: bool = not _called
	_called = true
	if parent == null or world == null or assets.is_empty() or not is_finite(player_xz.x) or not is_finite(player_xz.y):
		return {"ok": false}
	FootShade.grove(parent)
	if not _scatter_inst().has_method("place"):
		return {"ok": false}
	if budget_ms < 0.0:
		budget_ms = 0.0
	if threaded and not is_first and seed_value == _last_seed:
		return _update_threaded(parent, world, player_xz, assets, seed_value, keep_out, budget_ms)
	var cell: Vector2i = Vector2i(floori(player_xz.x / 16.0), floori(player_xz.y / 16.0))
	var need_recalc: bool = not _has_last or cell != _last_cell or seed_value != _last_seed or keep_out != _last_keep_out
	if need_recalc:
		_recalc(world, player_xz, assets, seed_value, keep_out)
	_has_last = true
	_last_cell = cell
	_last_seed = seed_value
	_last_keep_out = keep_out.duplicate()
	var had_pending: bool = not _pending.is_empty()
	_build_pending(parent, player_xz, assets, budget_ms, is_first)
	var finished: bool = had_pending and _pending.is_empty()
	if finished or _refresh_at.distance_to(player_xz) >= 2.0:
		_refresh_at = player_xz
		_refresh_built(player_xz, assets)
	_near.step(parent, player_xz, assets)
	if threaded and is_first:
		_adopt(player_xz)
	return {"ok": true, "chunks": _unit_counts.size(), "instances": _instances_total, "pending": _pending.size()}

func _recalc(world: RefCounted, player_xz: Vector2, assets: Dictionary, seed_value: int, keep_out: Array) -> void:
	var seed_changed: bool = _has_last and seed_value != _last_seed
	var keep_changed: bool = _has_last and keep_out != _last_keep_out
	if seed_changed:
		for key in _groups.keys():
			_free_group(_groups[key])
		_groups.clear()
		_pending.clear()
		_unit_counts.clear()
		_instances_total = 0
		_cache.clear()
	elif keep_changed:
		var bad: Array = []
		for r in _last_keep_out:
			if r is Rect2:
				bad.append(r)
		for r in keep_out:
			if r is Rect2:
				bad.append(r)
		if not bad.is_empty():
			_invalidate_for_rects(bad)
	var candidates: Array = _candidate_chunks(player_xz)
	var cand_set: Dictionary = {}
	for c in candidates:
		cand_set[c] = true
	var to_remove: Array = []
	for k in _cache.keys():
		if not cand_set.has(k):
			to_remove.append(k)
	for k in to_remove:
		_cache.erase(k)
	for c in candidates:
		if not _cache.has(c):
			var res: Variant = _scatter_inst().place(world, c, assets, seed_value, keep_out)
			_cache[c] = res if res is Dictionary else {}
	_rebuild_groups(player_xz, assets)
func _invalidate_for_rects(rects: Array) -> void:
	var bad_chunks: Dictionary = {}
	for cx in range(32):
		for cy in range(32):
			var cr: Rect2 = Rect2(Vector2(-1024.0 + 64.0 * float(cx), -1024.0 + 64.0 * float(cy)), Vector2(64.0, 64.0))
			for r in rects:
				if cr.intersects(r):
					bad_chunks[Vector2i(cx, cy)] = true
					break
	for k in bad_chunks.keys():
		_cache.erase(k)
	var to_free: Array = []
	for key in _groups.keys():
		var g: Dictionary = _groups[key]
		if not g.get("built", false):
			continue
		var unit: Vector2i = g["unit"]
		var chunk: Vector2i = unit
		if int(g["unit_kind"]) == 0:
			chunk = Vector2i(floori(float(unit.x) / 4.0) + 16, floori(float(unit.y) / 4.0) + 16)
		if bad_chunks.has(chunk):
			to_free.append(key)
	for key in to_free:
		_free_group(_groups[key])
		_groups.erase(key)
func _candidate_chunks(player_xz: Vector2) -> Array:
	var out: Array = []
	for cx in range(32):
		for cy in range(32):
			if Vector2(-992.0 + 64.0 * float(cx), -992.0 + 64.0 * float(cy)).distance_to(player_xz) <= 432.0:
				out.append(Vector2i(cx, cy))
	return out
func _rebuild_groups(player_xz: Vector2, assets: Dictionary) -> void:
	for key in _buckets.keys():
		if not _cache.has(key):
			_buckets.erase(key)
	var new_groups: Dictionary = {}
	for chunk in _cache.keys():
		var bucket: Dictionary = _bucket_chunk(chunk, assets)
		for key in bucket.keys():
			var group: Dictionary = bucket[key]
			if not new_groups.has(key):
				var ng: Dictionary = group.duplicate()
				ng["items"] = (group["items"] as Array).duplicate()
				new_groups[key] = ng
			else:
				var gd: Dictionary = new_groups[key]
				if float(group["range_m"]) < float(gd["range_m"]):
					gd["range_m"] = float(group["range_m"])
				(gd["items"] as Array).append_array(group["items"] as Array)
				gd.erase("buffer")  # 미리 만든 자리 자료는 더하기 전의 것이다
	var keep: Dictionary = {}
	for key in new_groups.keys():
		var ng: Dictionary = new_groups[key]
		if (ng["center"] as Vector2).distance_to(player_xz) > float(ng["range_m"]) + 12.0:
			new_groups.erase(key)
			continue
		if _groups.has(key):
			var old: Dictionary = _groups[key]
			if old.get("built", false) and is_instance_valid(old.get("node", null)):
				ng["node"] = old["node"]
				ng["built"] = true
				ng["lod_index"] = int(old.get("lod_index", -1))
				if old.has("spots"):
					_near.swap(old, ng)
		keep[key] = true
	for key in _groups.keys():
		var old: Dictionary = _groups[key]
		if old.get("built", false) and not keep.has(key):
			_free_group(old)
	_groups = new_groups
	_pending.clear()
	for key in _groups.keys():
		if not _groups[key].get("built", false):
			_pending.append(key)
	var dist_of: Dictionary = {}
	for key in _groups.keys():
		dist_of[key] = (_groups[key]["center"] as Vector2).distance_to(player_xz)
	_pending.sort_custom(func(a: String, b: String) -> bool:
		var ga: Dictionary = _groups[a]
		var gb: Dictionary = _groups[b]
		var da: float = float(dist_of[a])
		var db: float = float(dist_of[b])
		if da != db:
			return da < db
		var ca: Vector2 = ga["center"]
		var cb: Vector2 = gb["center"]
		if ca.x != cb.x:
			return ca.x < cb.x
		if ca.y != cb.y:
			return ca.y < cb.y
		if String(ga["kind"]) != String(gb["kind"]):
			return String(ga["kind"]) < String(gb["kind"])
		return int(ga["variant"]) < int(gb["variant"])
	)

func _build_pending(parent: Node3D, player_xz: Vector2, assets: Dictionary, budget_ms: float, is_first: bool) -> void:
	if _pending.is_empty():
		return
	var start: int = Time.get_ticks_usec()
	if is_first:
		var unit_dist: Dictionary = {}
		for key in _pending:
			var g: Dictionary = _groups[key]
			var us: String = _unit_str(int(g["unit_kind"]), g["unit"])
			if not unit_dist.has(us):
				unit_dist[us] = (g["center"] as Vector2).distance_to(player_xz)
		var min_dist: float = 1.0e30
		for us in unit_dist.keys():
			if float(unit_dist[us]) < min_dist:
				min_dist = float(unit_dist[us])
		var nearest_units: Dictionary = {}
		for us in unit_dist.keys():
			if float(unit_dist[us]) == min_dist:
				nearest_units[us] = true
		var rest: Array = []
		for key in _pending.duplicate():
			var g: Dictionary = _groups[key]
			if nearest_units.has(_unit_str(int(g["unit_kind"]), g["unit"])):
				_build_group(parent, g, player_xz, assets)
			else:
				rest.append(key)
		_pending = rest
		if budget_ms > 0.0 and float(Time.get_ticks_usec() - start) / 1000.0 <= budget_ms:
			while not _pending.is_empty():
				if float(Time.get_ticks_usec() - start) / 1000.0 > budget_ms:
					break
				var key: String = _pending[0]
				_pending.remove_at(0)
				_build_group(parent, _groups[key], player_xz, assets)
		return
	if budget_ms <= 0.0:
		return
	while not _pending.is_empty():
		if float(Time.get_ticks_usec() - start) / 1000.0 > budget_ms:
			break
		var key: String = _pending[0]
		_pending.remove_at(0)
		_build_group(parent, _groups[key], player_xz, assets)
func _build_group(parent: Node3D, g: Dictionary, player_xz: Vector2, assets: Dictionary) -> void:
	var variants: Array = assets[String(g["kind"])]
	var vdata: Dictionary = variants[int(g["variant"])]
	var lods: Array = vdata["lods"]
	var solid: bool = NearSolids.takes(g, lods.size())
	var dist: float = (g["center"] as Vector2).distance_to(player_xz)
	var lod: int = maxi(1, _lod_for(lods.size(), dist)) if solid else _lod_for(lods.size(), dist)  # 가장 자세한 것은 near_solids 몫
	var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
	parent.add_child(node)
	var center: Vector2 = g["center"]
	node.position = Vector3(center.x, 0.0, center.y)
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = false
	mm.use_custom_data = true
	mm.mesh = lods[lod]
	mm.instance_count = (g["items"] as Array).size()
	var buffer: PackedFloat32Array = g["buffer"] if g.has("buffer") else _buffer_of(g["items"], center, String(g["kind"]))
	var host: Node = parent.get_parent()
	if host != null and host.has_meta("felled_spots") and String(g["kind"]) in ["tree_conifer", "tree_broad", "wind_pine"]:
		buffer = preload("res://render/tree_fall.gd").mask(host, buffer, node.position, mm)  # 벤 나무는 다시 서지 않는다
	mm.set_buffer(buffer)
	mm.set_meta("trace_buffer", buffer)
	node.multimesh = mm
	if g["kind"] == "rock" or g["kind"] == "boulder":  # t115: 바위 셰이더가 밑동 0~12cm 를 땅빛으로 물들인다(묻는 깊이는 world/scatter_rules.gd 의 sink)
		node.set_instance_shader_parameter("ground_y", float(vdata.get("height", 0.0)) * (0.25 if g["kind"] == "rock" else 0.30))
	node.set_meta("trace_buffer", buffer)
	node.visibility_range_end = float(g["range_m"])
	node.visibility_range_end_margin = 8.0
	node.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	g["node"] = node
	g["built"] = true
	g["lod_index"] = lod
	if solid:
		_near.add(g, float(vdata.get("radius", 0.5)))
	var ukey: String = _unit_str(int(g["unit_kind"]), g["unit"])
	_unit_counts[ukey] = int(_unit_counts.get(ukey, 0)) + 1
	_instances_total += (g["items"] as Array).size()
	FootShade.sync(node, g["items"], String(g["kind"]), dist)
	if g.has("old"):
		_free_group(g["old"])
		g.erase("old")
	if threaded:
		_refresh_one(g, player_xz, assets)
		_plan_check(_key_str(int(g["unit_kind"]), g["unit"], String(g["kind"]), int(g["variant"])), g, player_xz)

static func _buffer_of(items: Array, center: Vector2, kind: String = "") -> PackedFloat32Array:
	var turf: bool = Patches.TURF.has(kind)
	var base: Vector3 = Vector3(center.x, 0.0, center.y)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(items.size() * 16)
	var idx: int = 0
	for item in items:
		var xform: Transform3D = item["xform"]
		var custom: Color = item["custom"]
		var rel: Vector3 = xform.origin - base
		var b: Basis = xform.basis
		if turf:
			b.y *= Patches.height_share(kind, Vector2(xform.origin.x, xform.origin.z))
		buffer[idx] = b.x.x
		buffer[idx + 1] = b.y.x
		buffer[idx + 2] = b.z.x
		buffer[idx + 3] = rel.x
		buffer[idx + 4] = b.x.y
		buffer[idx + 5] = b.y.y
		buffer[idx + 6] = b.z.y
		buffer[idx + 7] = rel.y
		buffer[idx + 8] = b.x.z
		buffer[idx + 9] = b.y.z
		buffer[idx + 10] = b.z.z
		buffer[idx + 11] = rel.z
		buffer[idx + 12] = custom.r
		buffer[idx + 13] = custom.g
		buffer[idx + 14] = custom.b
		buffer[idx + 15] = custom.a
		idx += 16
	return buffer

func _refresh_built(player_xz: Vector2, assets: Dictionary) -> void:
	for key in _groups.keys():
		var g: Dictionary = _groups[key]
		var node: Variant = g.get("node", null)
		# _refresh_one은 cast_shadow != 새 값일 때만 다시 넣는다
		if g.get("built", false) and is_instance_valid(node):
			_refresh_one(g, player_xz, assets)

func _refresh_one(g: Dictionary, player_xz: Vector2, assets: Dictionary) -> void:
	if not g.get("built", false) or not is_instance_valid(g.get("node", null)):
		return
	var variants: Variant = assets.get(String(g["kind"]), [])
	if not (variants is Array) or (variants as Array).is_empty():
		return
	var vdata: Variant = (variants as Array)[int(g["variant"])]
	if not (vdata is Dictionary):
		return
	var lods: Variant = (vdata as Dictionary).get("lods", [])
	if not (lods is Array) or (lods as Array).is_empty():
		return
	var solid: bool = g.has("spots")
	var dist: float = NearSolids.reach(g, player_xz) if solid else (g["center"] as Vector2).distance_to(player_xz)
	var lod: int = maxi(1, _lod_for((lods as Array).size(), dist)) if solid else _lod_for((lods as Array).size(), dist)
	var node: MultiMeshInstance3D = g["node"]
	FootShade.sync(node, g["items"], String(g["kind"]), dist)
	if lod != int(g.get("lod_index", -1)) and node.multimesh != null:
		MeshSwap.to(node.multimesh, (lods as Array)[lod])
		g["lod_index"] = lod
	var want_shadow: int = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if float(g["range_m"]) >= 200.0 and dist < 40.0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if node.cast_shadow != want_shadow:
		node.cast_shadow = want_shadow

func _lod_for(count: int, dist: float) -> int:
	if count <= 1:
		return 0
	if count == 2:
		return 0 if dist < 16.0 else 1
	if dist < 24.0:
		return 0
	if dist < 60.0:
		return 1
	return mini(2, count - 1)
func _free_group(g: Dictionary) -> void:
	_near.drop(g)
	if g.get("built", false) and is_instance_valid(g.get("node", null)):
		(g["node"] as Node).free()
		var ukey: String = _unit_str(int(g["unit_kind"]), g["unit"])
		var n: int = int(_unit_counts.get(ukey, 0)) - 1
		if n <= 0:
			_unit_counts.erase(ukey)
		else:
			_unit_counts[ukey] = n
		_instances_total -= (g["items"] as Array).size()
	g["built"] = false
	g["node"] = null

func _bucket_chunk(chunk: Vector2i, assets: Dictionary) -> Dictionary:
	if _buckets.has(chunk) and _cache.has(chunk):
		var stored: Variant = _buckets[chunk]
		if stored is Dictionary and (stored as Dictionary).has("data") and (stored as Dictionary).has("groups"):
			var stored_groups: Variant = (stored as Dictionary)["groups"]
			if stored_groups is Dictionary and is_same((stored as Dictionary)["data"], _cache[chunk]):
				return stored_groups
	var data: Variant = _cache.get(chunk, {})
	if not (data is Dictionary):
		data = {}
	_stamp += 1
	var groups: Dictionary = _group_data(data, _valid_table(assets), _stamp, threaded, chunk)
	_buckets[chunk] = {"data": data, "groups": groups}
	return groups

## 나눠 짤 때(with_buffer) chunk 를 주면 그 조각(64m) 밖으로 넘친 것도 놓은 조각의 묶음에 둔다. 묶음 하나는 조각 하나의 것이어야 한다: 걸을 때 _sweep_chunk 가
## 조각마다 묶음을 통째로 갈아 끼우므로, 이웃과 나눠 쓰면 넘친 한두 포기가 이웃의 묶음을 밀어낸다
static func _group_data(data: Dictionary, valid: Dictionary, stamp: int, with_buffer: bool, chunk: Vector2i = Vector2i(-1, -1)) -> Dictionary:
	var groups: Dictionary = {}
	var low := Vector2(-1024.0 + 64.0 * float(chunk.x), -1024.0 + 64.0 * float(chunk.y))
	for kind in (data as Dictionary).keys():
		var kind_s: String = String(kind)
		var ok_variants: PackedByteArray = valid.get(kind_s, PackedByteArray())
		if ok_variants.is_empty():
			continue
		var items: Variant = (data as Dictionary)[kind_s]
		if not (items is Array) or (items as Array).is_empty():
			continue
		for raw in items:
			if not (raw is Dictionary):
				continue
			var entry: Dictionary = raw
			if not entry.has("variant") or not entry.has("xform") or not entry.has("custom"):
				continue
			var variant: Variant = entry["variant"]
			if not (variant is int) or int(variant) < 0 or int(variant) >= ok_variants.size() or ok_variants[int(variant)] == 0:
				continue
			var xform: Variant = entry["xform"]
			var custom: Variant = entry["custom"]
			if not (xform is Transform3D) or not (custom is Color):
				continue
			var origin: Vector3 = (xform as Transform3D).origin
			if not is_finite(origin.x) or not is_finite(origin.y) or not is_finite(origin.z):
				continue
			var range_m: float = (custom as Color).a * 100.0
			if range_m <= 0.0 or not is_finite(range_m):
				continue
			if with_buffer and chunk.x >= 0:
				origin = Vector3(clampf(origin.x, low.x, low.x + 63.9), origin.y, clampf(origin.z, low.y, low.y + 63.9))
			var unit_kind: int = 0
			var unit: Vector2i = Vector2i(0, 0)
			var center: Vector2 = Vector2.ZERO
			if range_m <= 100.0:
				unit_kind = 0
				unit = Vector2i(floori(origin.x / 16.0), floori(origin.z / 16.0))
				center = Vector2(16.0 * float(unit.x) + 8.0, 16.0 * float(unit.y) + 8.0)
			else:
				unit_kind = 1
				unit = Vector2i(floori((origin.x + 1024.0) / 64.0), floori((origin.z + 1024.0) / 64.0))
				center = Vector2(-992.0 + 64.0 * float(unit.x), -992.0 + 64.0 * float(unit.y))
			var key: String = _key_str(unit_kind, unit, kind_s, int(variant))
			var g: Variant = groups.get(key, null)
			if g == null:
				var ng: Dictionary = {"unit_kind": unit_kind, "unit": unit, "center": center, "kind": kind_s, "variant": int(variant), "range_m": range_m, "items": [], "node": null, "built": false, "lod_index": -1, "stamp": stamp}
				groups[key] = ng
				g = ng
			var gd: Dictionary = g
			if range_m < float(gd["range_m"]):
				gd["range_m"] = range_m
			(gd["items"] as Array).append({"xform": xform, "custom": custom})
	if with_buffer:
		for key in groups:
			var made: Dictionary = groups[key]
			made["buffer"] = _buffer_of(made["items"], made["center"], String(made["kind"]))
	return groups

func _valid_table(assets: Dictionary) -> Dictionary:
	if is_same(_valid_of, assets):
		return _valid_cache
	var table: Dictionary = {}
	for kind in assets:
		var variants: Variant = assets[kind]
		if not (variants is Array) or (variants as Array).is_empty():
			continue
		var flags := PackedByteArray()
		flags.resize((variants as Array).size())
		for i in flags.size():
			var vdata: Variant = (variants as Array)[i]
			if not (vdata is Dictionary):
				continue
			var lods: Variant = (vdata as Dictionary).get("lods", null)
			if not (lods is Array) or (lods as Array).is_empty():
				continue
			var lods_ok: bool = true
			for m in lods:
				if not (m is Mesh) or (m as Mesh).get_surface_count() <= 0:
					lods_ok = false
					break
			flags[i] = 1 if lods_ok else 0
		table[String(kind)] = flags
	_valid_of = assets
	_valid_cache = table
	return table

# ── 나눠 하는 길(threaded) ─────────────────────────────

func _adopt(player_xz: Vector2) -> void:
	_last_pos = player_xz
	_walked_from = player_xz
	_sweep_at = player_xz
	_want.clear()
	_chunk_keys.clear()
	for chunk in _cache:
		_want[chunk] = true
		var keys: Dictionary = {}
		for key in (_buckets.get(chunk, {}) as Dictionary).get("groups", {}):
			if _groups.has(key):
				keys[key] = true
		_chunk_keys[chunk] = keys

## _lod_for의 경계(16, 24, 60m)와 그림자 경계(40m) 가운데 가장 가까운 것까지 걸어야 이 묶음이 바뀐다
func _plan_check(key: String, g: Dictionary, player_xz: Vector2) -> void:
	var dist: float = NearSolids.reach(g, player_xz) if g.has("spots") else (g["center"] as Vector2).distance_to(player_xz)
	var room: float = minf(minf(absf(dist - 16.0), absf(dist - 24.0)), minf(absf(dist - 40.0), absf(dist - 60.0)))
	var step: int = maxi(floori((_walked + room) / 2.0), _due_step + 1)
	g["due"] = step
	if not _due.has(step):
		_due[step] = []
	(_due[step] as Array).append(key)

## 가까운 것과 가는 쪽이 작은 값
func _urgency(point: Vector2, player_xz: Vector2) -> float:
	var to: Vector2 = point - player_xz
	return to.length() - HEADING_BIAS_M * to.normalized().dot(_heading)

func _sorted_chunks(chunks: Array, player_xz: Vector2) -> Array:
	var rows: Array = []
	for c: Vector2i in chunks:
		rows.append([_urgency(Vector2(-992.0 + 64.0 * float(c.x), -992.0 + 64.0 * float(c.y)), player_xz), c.x, c.y])
	rows.sort()
	var out: Array = []
	for r: Array in rows:
		out.append(Vector2i(r[1], r[2]))
	return out

func _update_threaded(parent: Node3D, world: RefCounted, player_xz: Vector2, assets: Dictionary, seed_value: int, keep_out: Array, budget_ms: float) -> Dictionary:
	var start: int = Time.get_ticks_usec()
	var limit: int = int(minf(budget_ms, FRAME_MS) * 1000.0)
	if player_xz.distance_squared_to(_last_pos) > 0.04:
		_heading = (player_xz - _last_pos).normalized()
		_last_pos = player_xz
	var cell: Vector2i = Vector2i(floori(player_xz.x / 16.0), floori(player_xz.y / 16.0))
	var keep_changed: bool = keep_out != _last_keep_out
	if keep_changed or cell != _last_cell:
		var stale: Array = []
		if keep_changed:
			var rects: Array = _last_keep_out + keep_out
			for chunk: Vector2i in _cache:
				var area := Rect2(-1024.0 + 64.0 * float(chunk.x), -1024.0 + 64.0 * float(chunk.y), 64.0, 64.0)
				for r in rects:
					if r is Rect2 and area.intersects(r):
						stale.append(chunk)
						break
			_last_keep_out = keep_out.duplicate()
			# 지금 돌고 있는 작업은 옛 keep_out이라 버리고 다시 한다
			if _task != -1:
				_box["old"] = true
		_last_cell = cell
		_sweep_at = player_xz
		_want.clear()
		for c in _candidate_chunks(player_xz):
			_want[c] = true
		var todo: Dictionary = {}
		for c in _todo + stale:
			todo[c] = true
		for c in _want:
			if not _cache.has(c):
				todo[c] = true
		for c in todo.keys():
			if not _want.has(c):
				todo.erase(c)
		_todo = _sorted_chunks(todo.keys(), player_xz)
		var seen: Dictionary = _chunk_keys.duplicate()
		seen.merge(_cache)
		_sweep = _sorted_chunks(seen.keys(), player_xz)
	_poll(world, assets, seed_value)
	_walked += player_xz.distance_to(_walked_from)
	_walked_from = player_xz
	if floori(_walked / 2.0) > _due_step:
		_due_step = floori(_walked / 2.0)
		for step: int in _due.keys():
			if step <= _due_step:
				for key: String in _due[step]:
					_check.append([key, step])
				_due.erase(step)
	var worked: bool = false
	while not worked or Time.get_ticks_usec() - start < limit:
		if not _dead.is_empty():
			var gone: Dictionary = _dead.pop_back()
			if gone.has("old"):
				_free_group(gone["old"])
			_free_group(gone)
		# 칸 훑기는 1ms 넘게도 걸려 예산 끝에서 시작하지 않는다(일이 처음이면 늘 한다)
		elif not _sweep.is_empty() and (not worked or Time.get_ticks_usec() - start < limit / 2):
			_sweep_chunk(_sweep.pop_front(), _sweep_at)
		elif not _pending.is_empty() and budget_ms > 0.0:
			var key: String = _pending.pop_front()
			var g: Variant = _groups.get(key, null)
			if g != null and not g.get("built", false):
				_build_group(parent, g, player_xz, assets)
		elif not _check.is_empty():
			var item: Array = _check.pop_back()
			var old: Variant = _groups.get(item[0], null)
			if old != null and old.get("built", false) and int(old.get("due", -1)) == int(item[1]):
				_refresh_one(old, player_xz, assets)
				_plan_check(item[0], old, player_xz)
		else:
			break
		worked = true
	_near.step(parent, player_xz, assets)
	var waiting: int = _todo.size() + _sweep.size() + (1 if _task != -1 else 0)
	return {"ok": true, "chunks": _unit_counts.size(), "instances": _instances_total, "pending": _pending.size() + waiting}

func _poll(world: RefCounted, assets: Dictionary, seed_value: int) -> void:
	if _task != -1:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		var chunk: Vector2i = _box["chunk"]
		if _box.has("old"):
			if _want.has(chunk):
				_todo.push_front(chunk)
		elif _want.has(chunk):
			_cache[chunk] = _box["data"]
			_buckets[chunk] = {"data": _box["data"], "groups": _box["groups"]}
			_sweep.push_front(chunk)
	while not _todo.is_empty():
		var next: Vector2i = _todo.pop_front()
		if not _want.has(next):
			continue
		_stamp += 1
		_box = {"chunk": next}
		var work: Callable = _work.bind(_box, _scatter_inst(), world, next, assets, seed_value, _last_keep_out.duplicate(), _valid_table(assets), _stamp)
		_task_world = world
		_task = WorkerThreadPool.add_task(work)
		return

## 작업 스레드: 노드와 이 객체의 상태는 건드리지 않고 box에만 쓴다
static func _work(box: Dictionary, scatter: RefCounted, world: RefCounted, chunk: Vector2i, assets: Dictionary, seed_value: int, keep_out: Array, valid: Dictionary, stamp: int) -> void:
	var placed: Variant = scatter.place(world, chunk, assets, seed_value, keep_out)
	var data: Dictionary = placed if placed is Dictionary else {}
	box["data"] = data
	box["groups"] = _group_data(data, valid, stamp, true, chunk)

## 청크 하나의 묶음을 지금 거리와 자료에 맞춘다. 노드를 만들고 지우는 일은 줄에 넣기만 한다
func _sweep_chunk(chunk: Vector2i, player_xz: Vector2) -> void:
	var wanted: bool = _want.has(chunk)
	var bucket: Dictionary = (_buckets.get(chunk, {}) as Dictionary).get("groups", {}) if wanted else {}
	var before: Dictionary = _chunk_keys.get(chunk, {})
	var now: Dictionary = {}
	for key in bucket:
		var g: Dictionary = bucket[key]
		if (g["center"] as Vector2).distance_to(player_xz) > float(g["range_m"]) + 12.0:
			continue
		now[key] = true
		var cur: Variant = _groups.get(key, null)
		if cur != null and cur.get("stamp", -1) == g["stamp"]:
			continue
		var made: Dictionary = g.duplicate()
		if cur != null:
			if cur.get("built", false):
				made["old"] = cur
			elif cur.has("old"):
				made["old"] = cur["old"]
		_groups[key] = made
		_pending.append(key)
	for key in before:
		if not now.has(key) and _groups.has(key):
			_dead.append(_groups[key])
			_groups.erase(key)
	if now.is_empty():
		_chunk_keys.erase(chunk)
	else:
		_chunk_keys[chunk] = now
	if not wanted:
		_cache.erase(chunk)
		_buckets.erase(chunk)
