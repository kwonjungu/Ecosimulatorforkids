# file: render/sward_mesh.gd
extends RefCounted

const _KINDS: Array = [
	{"name": "sward_meadow", "variants": 5, "radius": 1.15, "sources": [["grass_short", 0.55], ["grass_mid", 0.30], ["herb", 0.15]]},
	{"name": "sward_tall", "variants": 4, "radius": 1.15, "sources": [["grass_tall", 0.65], ["grass_mid", 0.35]]},
	{"name": "sward_dry", "variants": 4, "radius": 1.15, "sources": [["grass_dry", 0.70], ["grass_mid", 0.30]]},
	{"name": "sward_low", "variants": 4, "radius": 1.15, "sources": [["grass_short", 0.80], ["moss", 0.20]]},
	{"name": "forest_patch", "variants": 5, "radius": 1.20, "sources": [["fern", 0.45], ["grass_short", 0.25], ["herb", 0.20], ["moss", 0.10]]},
	{"name": "reed_bed", "variants": 4, "radius": 0.95, "sources": [["reed", 0.55], ["cattail", 0.30], ["grass_tall", 0.15]]},
]

func build(assets: Dictionary) -> Dictionary:
	if assets.is_empty():
		return {"ok": false}
	var usable: Dictionary = _usable(assets)
	var out: Dictionary = {}
	for kind_idx in _KINDS.size():
		var kind: Dictionary = _KINDS[kind_idx]
		var sources: Array = kind["sources"]
		var ok: bool = true
		for src in sources:
			var src_name: String = src[0]
			if not usable.has(src_name) or (usable[src_name] as Array).is_empty():
				ok = false
				break
		if not ok:
			continue
		var variants: Array = []
		for v_idx in int(kind["variants"]):
			var made: Dictionary = _make_variant(kind, sources, usable, kind_idx, v_idx)
			if not made.is_empty():
				variants.append(made)
		if not variants.is_empty():
			out[String(kind["name"])] = variants
	if out.is_empty():
		return {"ok": false}
	return out

func _usable(assets: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	var names: Array = ["grass_short", "grass_mid", "grass_tall", "grass_dry", "herb", "fern", "moss", "reed", "cattail"]
	for n in names:
		if not assets.has(n):
			continue
		var arr: Variant = assets[n]
		if not (arr is Array):
			continue
		var list: Array = []
		for entry in arr:
			if not (entry is Dictionary):
				continue
			if not entry.has("lods"):
				continue
			var lods: Variant = entry["lods"]
			if not (lods is Array) or (lods as Array).is_empty():
				continue
			var mesh: Variant = (lods as Array)[0]
			if not (mesh is Mesh):
				continue
			if (mesh as Mesh).get_surface_count() < 1:
				continue
			if (mesh as Mesh).surface_get_material(0) == null:
				continue
			list.append({"mesh": mesh})
		if not list.is_empty():
			result[String(n)] = list
	return result

func _tri_count(mesh: Mesh) -> int:
	var total: int = 0
	for s in mesh.get_surface_count():
		var data: Array = mesh.surface_get_arrays(s)
		if data.size() < 2:
			continue
		var idx: Variant = data[1]
		if idx is PackedInt32Array or idx is PackedInt64Array:
			total += (idx as Array).size() / 3
		else:
			var verts: Variant = data[0]
			if verts is PackedVector3Array:
				total += (verts as PackedVector3Array).size() / 3
	return total

func _alloc(ratios: Array, total: int) -> Array:
	var counts: Array = []
	var sum: int = 0
	for r in ratios:
		var c: int = int(round(float(r) * float(total)))
		counts.append(c)
		sum += c
	counts[0] = int(counts[0]) + (total - sum)
	return counts

func _make_variant(kind: Dictionary, sources: Array, usable: Dictionary, kind_idx: int, v_idx: int) -> Dictionary:
	var radius: float = float(kind["radius"])
	var max_tri: int = 0
	for src in sources:
		for entry in usable[String(src[0])]:
			var t: int = _tri_count((entry as Dictionary)["mesh"])
			if t > max_tri:
				max_tri = t
	var total: int = 90
	if max_tri > 0 and max_tri * total > 6000:
		total = maxi(70, 6000 / max_tri)
	var ratios: Array = []
	for src in sources:
		ratios.append(float(src[1]))
	var counts: Array = _alloc(ratios, total)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 1100 + kind_idx * 1000 + v_idx * 37
	var tools: Dictionary = {}
	for si in sources.size():
		var src_name: String = String(sources[si][0])
		var pool: Array = usable[src_name]
		for j in int(counts[si]):
			var entry: Dictionary = pool[j % pool.size()]
			var mesh: Mesh = entry["mesh"]
			var d: float = radius * 0.92 * sqrt(rng.randf())
			var a: float = rng.randf() * TAU
			var pos: Vector3 = Vector3(cos(a) * d, 0.0, sin(a) * d)
			var yaw: float = rng.randf() * TAU
			var s: float = rng.randf_range(0.85, 1.25)
			var xf: Transform3D = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * s), pos)
			for surf in mesh.get_surface_count():
				var mat: Material = mesh.surface_get_material(surf)
				if mat == null:
					mat = mesh.surface_get_material(0)
				if not tools.has(mat):
					var made := SurfaceTool.new()
					made.begin(Mesh.PRIMITIVE_TRIANGLES)
					made.set_material(mat)
					tools[mat] = made
				(tools[mat] as SurfaceTool).append_from(mesh, surf, xf)
	var mesh := ArrayMesh.new()
	for mat: Variant in tools:
		(tools[mat] as SurfaceTool).commit(mesh)
	if mesh.get_surface_count() == 0:
		return {}
	var height: float = mesh.get_aabb().size.y
	return {"lods": [mesh], "height": height, "radius": radius}

