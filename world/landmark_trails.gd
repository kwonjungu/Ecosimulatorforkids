# file: world/landmark_trails.gd
extends RefCounted

const Grid := preload("res://core/grid.gd")
const Homestead := preload("res://world/homestead.gd")

const ROOT_NAME := "LandmarkTrailsRoot"
const TRAIL_KEYS: Array[String] = ["camp", "lookout", "wetland_view"]
const CLOVER_ALPHA := 0.55
const CLOVER_RANGE_M := 55.0
const CLOVER_SINK := 0.10
const CLOVER_TILT := 0.75
const CLOVER_SCALE_MIN := 0.85
const CLOVER_SCALE_MAX := 1.15

func _is_dry(world: RefCounted, xz: Vector2) -> bool:
	var w: Dictionary = world.water_at(xz, 180, {"rain_mm_h": 25.0})
	return String(w.get("kind", "")) == "DRY" and float(w.get("depth", 0.0)) <= 0.0

func _dh(world: RefCounted, xz: Vector2) -> Vector2:
	var e: float = 0.5
	return Vector2(world.height_at(xz + Vector2(e, 0.0)) - world.height_at(xz - Vector2(e, 0.0)), world.height_at(xz + Vector2(0.0, e)) - world.height_at(xz - Vector2(0.0, e)))

func _slope_deg(world: RefCounted, xz: Vector2) -> float:
	var d: Vector2 = _dh(world, xz)
	return rad_to_deg(atan(sqrt(d.x * d.x + d.y * d.y)))

func _ground_ok(world: RefCounted, xz: Vector2) -> bool:
	return is_finite(world.height_at(xz)) and _is_dry(world, xz) and _slope_deg(world, xz) <= 28.0

func _xform(world: RefCounted, xz: Vector2, yaw: float, height: float, scale_v: float) -> Transform3D:
	var d: Vector2 = _dh(world, xz)
	var normal: Vector3 = Vector3(-d.x, 1.0, -d.y).normalized()
	var up: Vector3 = Vector3.UP.lerp(normal, CLOVER_TILT).normalized()
	var x_axis: Vector3 = Vector3.RIGHT - up * Vector3.RIGHT.dot(up)
	if x_axis.length() < 0.001:
		x_axis = Vector3.FORWARD - up * Vector3.FORWARD.dot(up)
	x_axis = x_axis.normalized()
	var z_axis: Vector3 = x_axis.cross(up).normalized()
	var basis: Basis = Basis(x_axis, up, z_axis)
	basis = Basis(up, yaw) * basis * Basis().scaled(Vector3.ONE * scale_v)
	return Transform3D(basis, Vector3(xz.x, world.height_at(xz) - CLOVER_SINK * height * scale_v, xz.y))

func _valid_variants(assets: Dictionary, kind: String) -> Array:
	var out: Array = []
	if not assets.has(kind) or typeof(assets[kind]) != TYPE_ARRAY:
		return out
	for i in range((assets[kind] as Array).size()):
		var raw: Variant = (assets[kind] as Array)[i]
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = raw as Dictionary
		if not entry.has("lods") or typeof(entry["lods"]) != TYPE_ARRAY or (entry["lods"] as Array).is_empty():
			continue
		if (entry["lods"] as Array)[0] is Mesh:
			out.append(i)
	return out

func _meander(world: RefCounted, pts: PackedVector2Array, cabin_rect: Rect2, pin: Vector2 = Vector2.INF) -> PackedVector2Array:
	return preload("res://world/trail_bend.gd").meander(world, pts, cabin_rect, pin)

func build(parent: Node3D, world: RefCounted, assets: Dictionary = {}, textures: Dictionary = {}, ribbon: RefCounted = null, seed_value: int = 7) -> Dictionary:
	if parent == null or not is_instance_valid(parent):
		return {"ok": false}
	if world == null or not is_instance_valid(world):
		return {"ok": false}
	for m in ["height_at", "water_at", "get_world_data"]:
		if not world.has_method(m):
			return {"ok": false}
	if assets.is_empty():
		return {"ok": false}
	var soil: Variant = textures.get("ground_soil_albedo", null)
	if not (soil is Texture2D):
		return {"ok": false}
	var data_v: Variant = world.get_world_data()
	if not (data_v is Dictionary):
		return {"ok": false}
	var lm_v: Variant = (data_v as Dictionary).get("landmarks", {})
	if not (lm_v is Dictionary):
		return {"ok": false}
	var lm: Dictionary = lm_v as Dictionary
	var marks_v: Variant = lm.get("landmarks", {})
	if not (marks_v is Dictionary):
		return {"ok": false}
	var marks: Dictionary = marks_v as Dictionary
	if not marks.has("settlement") or not (marks["settlement"] is Vector2i):
		return {"ok": false}
	var valid_keys: Array[String] = []
	for key in TRAIL_KEYS:
		if marks.has(key) and marks[key] is Vector2i:
			valid_keys.append(key)
	if valid_keys.is_empty():
		return {"ok": false}
	var n: int = int(lm.get("size", 128))
	var passable_v: Variant = lm.get("passable", null)
	var cost_v: Variant = lm.get("cost", null)
	if not (passable_v is PackedByteArray) or not (cost_v is PackedFloat32Array):
		return {"ok": false}
	var passable: PackedByteArray = passable_v as PackedByteArray
	var cost: PackedFloat32Array = cost_v as PackedFloat32Array
	if n <= 0 or passable.size() < n * n or cost.size() < n * n:
		return {"ok": false}
	var settlement: Vector2i = marks["settlement"] as Vector2i
	var cabin_xz: Vector2 = Grid.cell_center(settlement)
	if not cabin_xz.is_finite():
		return {"ok": false}
	var cabin_rect: Rect2 = Rect2(cabin_xz + Vector2(-3.2, -2.7), Vector2(6.4, 5.9))
	var hm: Variant = Homestead.new()
	var safe: Dictionary = {"passable": passable, "cost": cost}
	var bfs_v: Variant = hm.call("_bfs", settlement, passable, n)
	var bfs: Dictionary = bfs_v as Dictionary if bfs_v is Dictionary else {}
	var paths: Dictionary = {}
	for key in TRAIL_KEYS:
		if valid_keys.has(key):
			var path_v: Variant = hm.call("_make_path", world, settlement, marks[key], safe, n, cabin_xz, cabin_rect, bfs)
			paths[key] = _meander(world, path_v as PackedVector2Array, cabin_rect, cabin_xz + Vector2(8.0, -7.5)) if path_v is PackedVector2Array else PackedVector2Array()
		else:
			paths[key] = PackedVector2Array()
	var variants: Array = _valid_variants(assets, "clover_patch")
	var groups: Dictionary = {}
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	var rooms: Array = preload("res://world/footprints.gd").rooms(parent.get_parent())
	if not variants.is_empty():
		for key in TRAIL_KEYS:
			var pts: PackedVector2Array = paths[key] as PackedVector2Array
			for i in range(pts.size()):
				var yaw: float = (pts[i + 1] - pts[i]).angle() if i + 1 < pts.size() else 0.0
				var lateral: Vector2 = Vector2(-sin(yaw), cos(yaw)) * (rng.randf_range(0.4, 0.75) * (1.0 if rng.randf() < 0.5 else -1.0))  # 풀은 가운데가 아니라 가장자리에
				var xz: Vector2 = pts[i] + lateral
				if cabin_rect.has_point(xz) or preload("res://world/footprints.gd").inside(rooms, xz, 0.3) or not _ground_ok(world, xz):
					continue
				var variant: int = int(variants[rng.randi_range(0, variants.size() - 1)])
				var entry: Dictionary = (assets["clover_patch"] as Array)[variant] as Dictionary
				var height: float = float(entry.get("height", 1.0))
				var scale_v: float = rng.randf_range(CLOVER_SCALE_MIN, CLOVER_SCALE_MAX)
				var custom: Color = Color(rng.randf(), rng.randf(), rng.randf(), CLOVER_ALPHA)
				if not groups.has(variant):
					groups[variant] = []
				(groups[variant] as Array).append({"xform": _xform(world, xz, yaw, height, scale_v), "custom": custom})
	for child in parent.get_children().duplicate():
		if child.name == ROOT_NAME:
			parent.remove_child(child)
			child.free()
	var root: Node3D = Node3D.new()
	root.name = ROOT_NAME
	parent.add_child(root)
	var total: int = 0
	for variant_v in groups.keys():
		var variant_id: int = int(variant_v)
		var items: Array = groups[variant_id] as Array
		if items.is_empty():
			continue
		var entry2: Dictionary = (assets["clover_patch"] as Array)[variant_id] as Dictionary
		var mesh: Mesh = ((entry2["lods"] as Array)[0]) as Mesh
		if mesh == null:
			continue
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = false
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = items.size()
		var buffer: PackedFloat32Array = PackedFloat32Array()
		buffer.resize(items.size() * 16)
		for i in range(items.size()):
			var xf: Transform3D = items[i]["xform"]
			var col: Color = items[i]["custom"]
			var j: int = i * 16
			buffer[j] = xf.basis.x.x
			buffer[j + 1] = xf.basis.y.x
			buffer[j + 2] = xf.basis.z.x
			buffer[j + 3] = xf.origin.x
			buffer[j + 4] = xf.basis.x.y
			buffer[j + 5] = xf.basis.y.y
			buffer[j + 6] = xf.basis.z.y
			buffer[j + 7] = xf.origin.y
			buffer[j + 8] = xf.basis.x.z
			buffer[j + 9] = xf.basis.y.z
			buffer[j + 10] = xf.basis.z.z
			buffer[j + 11] = xf.origin.z
			buffer[j + 12] = col.r
			buffer[j + 13] = col.g
			buffer[j + 14] = col.b
			buffer[j + 15] = col.a
		mm.buffer = buffer
		mm.set_meta("trace_buffer", buffer)
		var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
		mmi.name = "clover_patch_" + str(variant_id)
		mmi.multimesh = mm
		mmi.visibility_range_end = CLOVER_RANGE_M
		mmi.visibility_range_end_margin = CLOVER_RANGE_M * 0.1
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mmi)
		total += mm.instance_count
	if ribbon != null and is_instance_valid(ribbon) and ribbon.has_method("build"):
		ribbon.call("build", root, world, paths, textures, seed_value)
	var keep_out: Array = []
	for key in TRAIL_KEYS:
		for pt in (paths[key] as PackedVector2Array):
			keep_out.append(Rect2(pt - Vector2(1.8, 1.8), Vector2(3.6, 3.6)))
	return {"ok": true, "root": root, "instances": total, "paths": paths, "keep_out": keep_out}
