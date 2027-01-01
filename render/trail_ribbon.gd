# file: render/trail_ribbon.gd
extends RefCounted

const StepGround := preload("res://render/step_ground.gd")
var _cells: Array[Vector2i] = []


func build(parent: Node3D, world: RefCounted, paths: Variant, textures: Dictionary = {}, seed_value: int = 7) -> Dictionary:
	if parent == null or not is_instance_valid(parent):
		return {"ok": false}
	if world == null or not is_instance_valid(world) or not world.has_method("height_at") or not world.has_method("water_at"):
		return {"ok": false}
	if textures.is_empty() or not (textures.get("ground_soil_albedo", null) is Texture2D):
		return {"ok": false}
	var parsed: Dictionary = _parse_paths(paths)
	if not bool(parsed.get("ok", false)):
		return {"ok": false}
	_clear_existing(parent)
	_cells.clear()
	var entries: Array = parsed.get("entries", [])
	var runs: Array = []
	for entry_v: Variant in entries:
		var stations: Array = _resample((entry_v as Array)[1] as PackedVector2Array)
		if stations.size() >= 2:
			_collect_runs(world, String((entry_v as Array)[0]), stations, seed_value, runs)
	if runs.is_empty():
		return {"ok": true, "root": null, "ribbons": 0, "vertices": 0}
	var mat: StandardMaterial3D = _make_material(textures)
	var root: Node3D = Node3D.new()
	root.name = "TrailRibbonRoot"
	parent.add_child(root)
	for cell: Vector2i in _cells:
		StepGround.trail[cell] = root.get_instance_id()
	var total_vertices: int = 0
	for run_v: Variant in runs:
		var run: Dictionary = run_v as Dictionary
		var inst: MeshInstance3D = MeshInstance3D.new()
		inst.name = String(run["name"])
		inst.mesh = run["mesh"] as ArrayMesh
		inst.material_override = mat
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(inst)
		total_vertices += int(run["vertices"])
	return {"ok": true, "root": root, "ribbons": runs.size(), "vertices": total_vertices}


func _clear_existing(parent: Node3D) -> void:
	for kid_v: Variant in parent.get_children():
		if kid_v is Node and (kid_v as Node).name == "TrailRibbonRoot":
			parent.remove_child(kid_v as Node)
			(kid_v as Node).free()


func _to_packed(arr: Array) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	for v: Variant in arr:
		if v is Vector2:
			out.append(v as Vector2)
	return out


func _parse_paths(paths: Variant) -> Dictionary:
	if paths is Dictionary:
		var dict: Dictionary = paths as Dictionary
		var keys: Array = dict.keys()
		keys.sort()
		var entries: Array = []
		for key_v: Variant in keys:
			var value: Variant = dict.get(key_v, null)
			if value is PackedVector2Array:
				entries.append([String(key_v), value as PackedVector2Array])
			elif value is Array:
				entries.append([String(key_v), _to_packed(value as Array)])
			else:
				return {"ok": false}
		return {"ok": true, "entries": entries}
	if paths is PackedVector2Array:
		return {"ok": true, "entries": [["trail", paths as PackedVector2Array]]}
	if paths is Array:
		var arr: Array = paths as Array
		if arr.is_empty():
			return {"ok": true, "entries": []}
		var all_vec: bool = true
		var all_lists: bool = true
		for el: Variant in arr:
			all_vec = all_vec and (el is Vector2)
			all_lists = all_lists and (el is PackedVector2Array or el is Array)
		if all_vec:
			return {"ok": true, "entries": [["trail", _to_packed(arr)]]}
		if not all_lists:
			return {"ok": false}
		var entries: Array = []
		for i: int in range(arr.size()):
			var el: Variant = arr[i]
			var pts: PackedVector2Array = (el as PackedVector2Array) if el is PackedVector2Array else _to_packed(el as Array)
			entries.append(["trail_" + str(i), pts])
		return {"ok": true, "entries": entries}
	return {"ok": false}


func _resample(raw_points: PackedVector2Array) -> Array:
	var cleaned: Array = []
	for p: Vector2 in raw_points:
		if not is_finite(p.x) or not is_finite(p.y):
			continue
		if not cleaned.is_empty() and (cleaned[cleaned.size() - 1] as Vector2).distance_to(p) < 0.01:
			continue
		cleaned.append(p)
	if cleaned.size() < 2:
		return []
	var cum: Array = [0.0]
	for i: int in range(1, cleaned.size()):
		cum.append(float(cum[i - 1]) + (cleaned[i - 1] as Vector2).distance_to(cleaned[i] as Vector2))
	var total: float = float(cum[cleaned.size() - 1])
	var out: Array = []
	var seg: int = 0
	var target: float = 0.0
	while target <= total + 0.00001:
		var d: float = minf(target, total)
		while seg < cleaned.size() - 2 and float(cum[seg + 1]) < d:
			seg += 1
		var seg_len: float = float(cum[seg + 1]) - float(cum[seg])
		var t: float = 0.0 if seg_len <= 0.0 else clampf((d - float(cum[seg])) / seg_len, 0.0, 1.0)
		out.append([(cleaned[seg] as Vector2).lerp(cleaned[seg + 1] as Vector2, t), d])
		target += 1.0
	var end_pos: Vector2 = cleaned[cleaned.size() - 1] as Vector2
	if ((out[out.size() - 1] as Array)[0] as Vector2).distance_to(end_pos) > 0.05:
		out.append([end_pos, total])
	return out


func _sanitize(path_name: String) -> String:
	var out: String = ""
	for c: String in path_name:
		var code: int = c.unicode_at(0)
		var keep: bool = (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or (code >= 48 and code <= 57) or code == 95
		out += c if keep else "_"
	return "trail" if out.is_empty() else out


func _direction(run: Array, idx: int) -> Vector2:
	if run.size() < 2:
		return Vector2.RIGHT
	var d: Vector2 = ((run[mini(idx + 1, run.size() - 1)] as Array)[0] as Vector2) - ((run[maxi(idx - 1, 0)] as Array)[0] as Vector2)
	return Vector2.RIGHT if d.length() == 0.0 else d.normalized()


func _is_dry(world: RefCounted, center: Vector2) -> bool:
	var w: Variant = world.water_at(center, 720, {})
	if not (w is Dictionary):
		return false
	var wd: Dictionary = w as Dictionary
	var ground: float = float(world.height_at(center))
	# depth 는 칸 기준이다. 물 칸이라도 땅이 수면보다 솟은 곳은 길이 이어진다
	return is_finite(ground) and (String(wd.get("kind", "")) == "DRY" or float(wd.get("surface_y", INF)) <= ground)


func _collect_runs(world: RefCounted, path_name: String, stations: Array, seed_value: int, runs: Array) -> void:
	var safe_name: String = _sanitize(path_name)
	var current: Array = []
	var run_index: int = 0
	for st_v: Variant in stations:
		if _is_dry(world, (st_v as Array)[0] as Vector2):
			current.append(st_v)
		elif not current.is_empty():
			run_index = _emit_run(world, safe_name, current, seed_value, run_index, runs)
			current = []
	if not current.is_empty():
		_emit_run(world, safe_name, current, seed_value, run_index, runs)


func _emit_run(world: RefCounted, safe_name: String, run: Array, seed_value: int, run_index: int, runs: Array) -> int:
	if run.size() < 2:
		return run_index
	var rows: Array = []
	for i: int in range(run.size()):
		var c: Vector2 = (run[i] as Array)[0] as Vector2
		var dir: Vector2 = _direction(run, i)
		var perp: Vector2 = Vector2(-dir.y, dir.x)
		var d: float = float((run[i] as Array)[1])
		# 가장자리는 풀려 눈에 보이는 폭은 이 값의 2/3 (0.6~0.9m), 다져진 가운데가 불규칙하게 넓고 좁다
		var half: float = (1.1 + 0.12 * sin(1.7 * d + float(seed_value) * 0.37) + 0.08 * sin(0.63 * d + float(seed_value))) * 0.5
		var p_l: Vector2 = c + perp * half
		var p_r: Vector2 = c - perp * half
		var y_l: float = float(world.height_at(p_l))
		var y_c: float = float(world.height_at(c))
		var y_r: float = float(world.height_at(p_r))
		if not is_finite(y_l) or not is_finite(y_c) or not is_finite(y_r):
			var next_idx: int = _emit_run(world, safe_name, run.slice(0, i), seed_value, run_index, runs)
			return _emit_run(world, safe_name, run.slice(i + 1), seed_value, next_idx, runs)
		rows.append([p_l, y_l, c, y_c, p_r, y_r])
		# 발밑 겉모습(render/step_ground.gd)도 다져진 가운데를 흙으로 본다
		var next: Vector2 = (run[mini(i + 1, run.size() - 1)] as Array)[0] as Vector2
		for j: int in range(5):
			for k: int in range(-2, 3):
				var on: Vector2 = c.lerp(next, float(j) / 5.0) + perp * half * float(k) * 0.3
				_cells.append(Vector2i(floori(on.x * 2.0), floori(on.y * 2.0)))
	runs.append({"name": "Trail_" + safe_name + "_" + str(run_index), "mesh": _build_mesh(world, rows), "vertices": rows.size() * 3})
	return run_index + 1


func _build_mesh(world: RefCounted, rows: Array) -> ArrayMesh:
	var verts: PackedVector3Array = PackedVector3Array()
	var norms: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var cols: PackedColorArray = PackedColorArray()
	var tangents: PackedFloat32Array = PackedFloat32Array()
	var idxs: PackedInt32Array = PackedInt32Array()
	for row_v: Variant in rows:
		var r: Array = row_v as Array
		for k: int in range(3):
			var xz: Vector2 = r[k * 2] as Vector2
			verts.append(Vector3(xz.x, float(r[k * 2 + 1]) + 0.03, xz.y))
			var n: Vector3 = _normal_at(world, xz)
			norms.append(n)
			var t: Vector3 = (Vector3.RIGHT - n * n.x).normalized()
			tangents.append_array(PackedFloat32Array([t.x, t.y, t.z, 1.0]))
			uvs.append(xz * 0.5)
			# 가운데는 밝게 다져진 흙, 가장자리는 풀빛이 도는 흙
			cols.append(Color(1.0, 1.0, 1.0, 1.0) if k == 1 else Color(0.7, 0.86, 0.5, 0.0))
	for s: int in range(rows.size() - 1):
		var a: int = s * 3
		var b: int = a + 3
		idxs.append_array(PackedInt32Array([a, b, a + 1, b, b + 1, a + 1, a + 1, b + 1, a + 2, b + 1, b + 2, a + 2]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idxs
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _normal_at(world: RefCounted, xz: Vector2) -> Vector3:
	var e: float = 0.5
	var h1: float = float(world.height_at(xz + Vector2(e, 0.0)))
	var h2: float = float(world.height_at(xz - Vector2(e, 0.0)))
	var h3: float = float(world.height_at(xz + Vector2(0.0, e)))
	var h4: float = float(world.height_at(xz - Vector2(0.0, e)))
	if not is_finite(h1) or not is_finite(h2) or not is_finite(h3) or not is_finite(h4):
		return Vector3.UP
	return Vector3(-(h1 - h2), 1.0, -(h3 - h4)).normalized()


func _make_material(textures: Dictionary) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_texture = textures.get("ground_soil_albedo", null) as Texture2D
	mat.vertex_color_use_as_albedo = true
	# 흙 그림은 젖은 흙처럼 거의 검다. 밟혀 마른 흙의 밝기로 올리고 밑의 땅이 조금 비치게 한다
	mat.albedo_color = Color(2.3, 2.55, 2.5, 0.82)
	for prop_v: Variant in mat.get_property_list():
		if String((prop_v as Dictionary).get("name", "")) == "texture_repeat":
			mat.set("texture_repeat", 1)
			break
	mat.roughness = 1.0
	mat.metallic = 0.0
	mat.metallic_specular = 0.08  # 기본 반사(0.5)는 비스듬히 볼 때 하늘빛이 얹혀 흙이 잿빛 검은 띠가 된다
	# 삼각형이 위에서 보면 뒷면이다(차례는 옛 시험이 정해 둠). 양면으로 그리면 엔진이 뒷면의 법선을 뒤집어
	# 땅 밑에서 비춘 것처럼 검은 띠가 된다. 앞면만 버리면 법선을 그대로 쓴다
	mat.cull_mode = BaseMaterial3D.CULL_FRONT
	var normal_tex: Variant = textures.get("ground_soil_normal", null)
	if normal_tex is Texture2D:
		mat.normal_enabled = true
		mat.normal_texture = normal_tex as Texture2D
	return mat
