extends RefCounted

const Grid := preload("res://core/grid.gd")

const FACILITIES: Array[String] = ["camp", "dock", "lookout", "farmland", "wetland_view"]
const KINDS: Dictionary = {
	"camp": ["firewood_pile", "drying_rack"],
	"dock": ["bucket_tools", "driftwood_small"],
	"lookout": ["standing_stone", "scree"],
	"farmland": ["fence"],
	"wetland_view": ["marsh_plant"],
}
const INFO: Dictionary = {
	"firewood_pile": {"range": 120.0, "lo": 0.9, "hi": 1.1, "sink": 0.05, "tilt": 0.3, "shadow": true},
	"drying_rack": {"range": 120.0, "lo": 0.95, "hi": 1.05, "sink": 0.05, "tilt": 0.2, "shadow": true},
	"bucket_tools": {"range": 55.0, "lo": 0.9, "hi": 1.1, "sink": 0.05, "tilt": 0.3, "shadow": false},
	"driftwood_small": {"range": 160.0, "lo": 0.8, "hi": 1.25, "sink": 0.25, "tilt": 0.75, "shadow": true},
	"standing_stone": {"range": 420.0, "lo": 0.9, "hi": 1.1, "sink": 0.15, "tilt": 0.1, "shadow": true},
	"scree": {"range": 160.0, "lo": 0.75, "hi": 1.35, "sink": 0.30, "tilt": 0.25, "shadow": true},
	"fence": {"range": 120.0, "lo": 0.95, "hi": 1.05, "sink": 0.08, "tilt": 0.4, "shadow": true},
	"marsh_plant": {"range": 55.0, "lo": 0.8, "hi": 1.2, "sink": 0.15, "tilt": 0.65, "shadow": false},
}
const RINGS: Array = [[4.0, 0.0], [6.5, 22.5]]

func _valid_variants(assets: Dictionary, kind: String) -> Array:
	var out: Array = []
	if not assets.has(kind):
		return out
	var arr_v: Variant = assets[kind]
	if not (arr_v is Array):
		return out
	var arr: Array = arr_v as Array
	for i: int in range(arr.size()):
		var entry_v: Variant = arr[i]
		if not (entry_v is Dictionary):
			continue
		var entry: Dictionary = entry_v as Dictionary
		var lods_v: Variant = entry.get("lods", null)
		if not (lods_v is Array) or (lods_v as Array).is_empty():
			continue
		if (lods_v as Array)[0] is Mesh:
			out.append(i)
	return out

func build(parent: Node3D, world: RefCounted, assets: Dictionary) -> Dictionary:
	if parent == null or not is_instance_valid(parent):
		return {"ok": false}
	if world == null:
		return {"ok": false}
	if not world.has_method("height_at") or not world.has_method("water_at") or not world.has_method("get_world_data"):
		return {"ok": false}
	if assets.is_empty():
		return {"ok": false}
	var wd_v: Variant = world.get_world_data()
	var wd: Dictionary = wd_v if wd_v is Dictionary else {}
	var lm_v: Variant = wd.get("landmarks", {})
	var lm: Dictionary = lm_v if lm_v is Dictionary else {}
	var marks_v: Variant = lm.get("landmarks", {})
	var marks: Dictionary = marks_v if marks_v is Dictionary else {}
	var centers: Array[Vector2] = []
	var center_by: Dictionary = {}
	var ways: Dictionary = wd.get("waterways", {}) if wd.get("waterways", {}) is Dictionary else {}
	for facility: String in FACILITIES:
		if ways.has("region") and facility != "farmland":  # 우포: 장작, 건조대, 선돌, 자갈 무더기가 없다. 논의 울타리만
			continue
		var found: bool = false
		var center: Vector2 = Vector2.ZERO
		var lm_name: String = "LM_" + facility
		for ch_v: Node in parent.get_children():
			if ch_v is Node3D and String(ch_v.name) == lm_name:
				var n3: Node3D = ch_v as Node3D
				center = Vector2(n3.position.x, n3.position.z)
				found = true
				break
		if not found and marks.has(facility) and marks[facility] is Vector2i:
			var gc: Vector2 = Grid.cell_center(marks[facility] as Vector2i)
			if is_finite(gc.x) and is_finite(gc.y):
				center = gc
				found = true
		if not found:
			continue
		center_by[facility] = center
		centers.append(center)
	if centers.is_empty():
		return {"ok": false}
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 7
	var props: Dictionary = {}
	var placed: Array[Vector2] = []
	for facility: String in FACILITIES:
		if not center_by.has(facility):
			continue
		var center2: Vector2 = center_by[facility] as Vector2
		var candidates: Array = []
		for ring_v: Variant in RINGS:
			var ring: Array = ring_v as Array
			for i: int in range(8):
				var ang: float = deg_to_rad(float(ring[1]) + float(i) * 45.0)
				var off: Vector2 = Vector2(cos(ang), sin(ang)) * float(ring[0])
				candidates.append({"xz": center2 + off, "ang": atan2(off.y, off.x)})
		var f_props: Dictionary = {}
		for kind_v: Variant in (KINDS[facility] as Array):
			var kind: String = String(kind_v)
			var items: Array = []
			f_props[kind] = items
			var variants: Array = _valid_variants(assets, kind)
			if variants.is_empty():
				continue
			var info: Dictionary = INFO[kind]
			for cand_v: Variant in candidates:
				if items.size() >= 3:
					break
				var cand: Dictionary = cand_v as Dictionary
				var xz: Vector2 = cand["xz"] as Vector2
				var close: bool = false
				for c_v: Vector2 in centers:
					if xz.distance_to(c_v) < 1.5:
						close = true
						break
				if close:
					continue
				for px: Vector2 in placed:
					if xz.distance_to(px) < 1.2:
						close = true
						break
				if close:
					continue
				var wv: Variant = world.water_at(xz, 180, {"rain_mm_h": 25.0})
				if not (wv is Dictionary):
					continue
				var wd2: Dictionary = wv as Dictionary
				var e: float = 0.5
				var h0: float = float(world.height_at(xz))
				if String(wd2.get("kind", "")) != "DRY" and float(wd2["surface_y"]) > h0:
					continue
				var hxp: float = float(world.height_at(xz + Vector2(e, 0.0)))
				var hxm: float = float(world.height_at(xz - Vector2(e, 0.0)))
				var hzp: float = float(world.height_at(xz + Vector2(0.0, e)))
				var hzm: float = float(world.height_at(xz - Vector2(0.0, e)))
				if not is_finite(h0) or not is_finite(hxp) or not is_finite(hxm) or not is_finite(hzp) or not is_finite(hzm):
					continue
				var dhx: float = hxp - hxm
				var dhz: float = hzp - hzm
				var slope_deg: float = rad_to_deg(atan(sqrt(dhx * dhx + dhz * dhz)))
				if slope_deg > 28.0:
					continue
				var variant: int = int(variants[rng.randi_range(0, variants.size() - 1)])
				var entry: Dictionary = (assets[kind] as Array)[variant] as Dictionary
				var height: float = float(entry.get("height", 1.0))
				var scale_v: float = rng.randf_range(float(info["lo"]), float(info["hi"]))
				var yaw: float = 0.0
				if kind == "fence":
					yaw = -(float(cand["ang"]) + PI * 0.5)
				else:
					yaw = rng.randf_range(0.0, TAU)
				var normal: Vector3 = Vector3(-dhx, 1.0, -dhz).normalized()
				var up: Vector3 = Vector3.UP.lerp(normal, float(info["tilt"])).normalized()
				var x_axis: Vector3 = Vector3.RIGHT - up * Vector3.RIGHT.dot(up)
				if x_axis.length() < 0.001:
					x_axis = Vector3.FORWARD - up * Vector3.FORWARD.dot(up)
				x_axis = x_axis.normalized()
				var z_axis: Vector3 = x_axis.cross(up).normalized()
				var basis: Basis = Basis(up, yaw) * Basis(x_axis, up, z_axis) * Basis().scaled(Vector3.ONE * scale_v)
				var origin: Vector3 = Vector3(xz.x, h0 - float(info["sink"]) * height * scale_v, xz.y)
				var custom: Color = Color(rng.randf(), rng.randf(), rng.randf(), float(info["range"]) / 100.0)
				items.append({"variant": variant, "xform": Transform3D(basis, origin), "custom": custom})
				placed.append(xz)
		props[facility] = f_props
	for ch_v2: Node in parent.get_children():
		if String(ch_v2.name) == "LandmarkPropsRoot":
			parent.remove_child(ch_v2)
			ch_v2.free()
	var root: Node3D = Node3D.new()
	root.name = "LandmarkPropsRoot"
	parent.add_child(root)
	var groups: Dictionary = {}
	for facility2: String in FACILITIES:
		if not props.has(facility2):
			continue
		var fp: Dictionary = props[facility2] as Dictionary
		for kind_v2: Variant in (KINDS[facility2] as Array):
			var kind2: String = String(kind_v2)
			var arr2: Array = fp[kind2] as Array
			for item_v: Variant in arr2:
				var item: Dictionary = item_v as Dictionary
				var key: String = kind2 + "#" + str(int(item["variant"]))
				if not groups.has(key):
					groups[key] = {"kind": kind2, "variant": int(item["variant"]), "items": []}
				(groups[key]["items"] as Array).append(item)
	var total: int = 0
	for key_v: Variant in groups.keys():
		var g: Dictionary = groups[key_v] as Dictionary
		var gkind: String = String(g["kind"])
		var gvar: int = int(g["variant"])
		var list: Array = g["items"] as Array
		if list.is_empty():
			continue
		var entry2: Dictionary = (assets[gkind] as Array)[gvar] as Dictionary
		var mesh_v: Variant = (entry2["lods"] as Array)[0]
		if not (mesh_v is Mesh):
			continue
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = false
		mm.use_custom_data = true
		mm.mesh = mesh_v as Mesh
		mm.instance_count = list.size()
		var buf: PackedFloat32Array = PackedFloat32Array()
		buf.resize(list.size() * 16)
		for i: int in range(list.size()):
			var it: Dictionary = list[i] as Dictionary
			var xf: Transform3D = it["xform"] as Transform3D
			var col: Color = it["custom"] as Color
			var k: int = i * 16
			for row: int in range(3):
				buf[k + row * 4 + 0] = xf.basis.x[row]
				buf[k + row * 4 + 1] = xf.basis.y[row]
				buf[k + row * 4 + 2] = xf.basis.z[row]
				buf[k + row * 4 + 3] = xf.origin[row]
			buf[k + 12] = col.r
			buf[k + 13] = col.g
			buf[k + 14] = col.b
			buf[k + 15] = col.a
		mm.buffer = buf
		mm.set_meta("trace_buffer", buf)
		var ginfo: Dictionary = INFO[gkind]
		var range_m: float = float(ginfo["range"])
		var mmi: MultiMeshInstance3D = MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.set_meta("solid_kind", gkind)
		mmi.visibility_range_end = range_m
		mmi.visibility_range_end_margin = range_m * 0.1
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(ginfo["shadow"]) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mmi)
		total += mm.instance_count
	return {"ok": true, "root": root, "instances": total, "props": props}

