# file: render/flora_view.gd
extends RefCounted

const Grid = preload("res://core/grid.gd")
const CAP: float = 50.0
const SPECIES: Array[String] = ["P04", "P05", "P06", "P02", "P03", "P03_fruit"]

func update(host: Node3D, sim: RefCounted, world: RefCounted, player_xz: Vector2, time_sec: float, assets: Dictionary = {}) -> Dictionary:
	if host == null or sim == null or world == null:
		return {"ok": false}
	if not is_finite(player_xz.x) or not is_finite(player_xz.y) or not is_finite(time_sec):
		return {"ok": false}
	if not sim.has_method("get_plant_biomass_map") or not sim.has_method("get_state_view") or not sim.has_method("get_weather"):
		return {"ok": false}
	if not world.has_method("height_at"):
		return {"ok": false}
	var state_view: Dictionary = sim.get_state_view()
	var weather: Dictionary = sim.get_weather()
	if typeof(state_view) != TYPE_DICTIONARY or typeof(weather) != TYPE_DICTIONARY:
		return {"ok": false}
	var wind: float = 0.0
	var wind_raw: Variant = weather.get("wind_mps", 0.0)
	if typeof(wind_raw) == TYPE_FLOAT or typeof(wind_raw) == TYPE_INT:
		wind = float(wind_raw)
		if not is_finite(wind) or wind < 0.0:
			wind = 0.0
	var lean_max: float = 0.05 * (wind / 10.0)
	var tilt_rad: float = sin(time_sec * 1.6) * lean_max  # 자리 위상이 없는 기준값. 다발별 기울기는 _lean
	var kind_of: Dictionary = {"P04": "grass_seed", "P05": "flower_bell", "P06": "flower_daisy", "P02": "shrub", "P03": "shrub"}
	var usable: Dictionary = {}
	var any_usable: bool = false
	for sid: String in ["P04", "P05", "P06", "P02", "P03"]:
		var found: bool = false
		var kind: String = String(kind_of.get(sid, ""))
		var variants: Variant = assets.get(kind, [])
		if typeof(variants) == TYPE_ARRAY:
			for v: Variant in variants:
				if typeof(v) != TYPE_DICTIONARY:
					continue
				var variant: Dictionary = v
				var lods: Variant = variant.get("lods", [])
				if typeof(lods) == TYPE_ARRAY and not (lods as Array).is_empty() and (lods as Array)[0] is Mesh:
					found = true
					break
		usable[sid] = found
		if found:
			any_usable = true
	if assets.is_empty() or not any_usable:
		return {"ok": false}
	var player_cell: Vector2i = Grid.world_to_cell(player_xz)
	var has_state: bool = host.has_meta("flora_view_state")
	var state: Dictionary = (host.get_meta("flora_view_state") if has_state else {"placements": _empty_placements(), "plant_version": -1, "cell": Vector2i(-999, -999)})
	if not has_state:
		host.set_meta("flora_view_state", state)
	if player_cell.x < 0 or player_cell.y < 0:
		state["placements"] = _empty_placements()
		var pv: int = _version_of(state_view)
		if pv >= 0:
			state["plant_version"] = pv
		state["cell"] = player_cell
		host.set_meta("flora_view_state", state)
		_clear_root(host)
		return {"ok": true, "count": 0, "tilt_rad": tilt_rad}
	var version: int = _version_of(state_view)
	var version_valid: bool = version >= 0
	var need_recompute: bool = not has_state or not version_valid or int(state.get("plant_version", -1)) != version or state.get("cell", Vector2i(-999, -999)) != player_cell
	var placements: Dictionary = {}
	if need_recompute:
		var biomass: Dictionary = sim.get_plant_biomass_map()
		if typeof(biomass) != TYPE_DICTIONARY:
			return {"ok": false}
		placements = _compute_placements(biomass, world, player_cell)
		state["placements"] = placements
		state["plant_version"] = (version if version_valid else -1)
		state["cell"] = player_cell
		host.set_meta("flora_view_state", state)
	else:
		placements = state.get("placements", {})
	var count: int = 0
	for sid: String in ["P04", "P05", "P06", "P02", "P03"]:
		if bool(usable.get(sid, false)):
			count += int(placements.get(sid, []).size())
	_render(host, state, placements, lean_max, time_sec, _wind_dir(host), assets)
	return {"ok": true, "count": count, "tilt_rad": tilt_rad}

func _wind_dir(host: Node3D) -> Vector2:
	var now: Variant = host.get_meta("wind_now") if host.has_meta("wind_now") else null
	if now is Dictionary:
		var dir: Variant = (now as Dictionary).get("dir")
		if dir is Vector2 and (dir as Vector2).is_finite() and (dir as Vector2).length() > 0.0001:
			return (dir as Vector2).normalized()
	return Vector2(0.0, 1.0)

func _version_of(view: Dictionary) -> int:
	if not view.has("plant_version"):
		return -1
	var v: Variant = view.get("plant_version")
	if typeof(v) == TYPE_INT:
		return int(v)
	if typeof(v) == TYPE_FLOAT and is_finite(float(v)) and float(v) == floorf(float(v)):
		return int(v)
	return -1

func _empty_placements() -> Dictionary:
	var d: Dictionary = {}
	for sid: String in SPECIES:
		d[sid] = []
	return d

func _make_state() -> Dictionary:
	var mats: Dictionary = {}
	mats["P04"] = _make_material(Color(0.35, 0.6, 0.25))
	mats["P05"] = _make_material(Color(0.85, 0.45, 0.65))
	mats["P06"] = _make_material(Color(0.95, 0.85, 0.45))
	mats["P02"] = _make_material(Color(0.2, 0.5, 0.45))
	mats["P03"] = _make_material(Color(0.45, 0.55, 0.25))
	mats["P03_fruit"] = _make_material(Color(0.9, 0.3, 0.25))
	return {"placements": _empty_placements(), "plant_version": -1, "cell": Vector2i(-999, -999), "mesh": _make_mesh(), "materials": mats}

func _make_material(col: Color) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = col
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

func _make_mesh() -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 0.0, 0.0), Vector3(0.5, 0.0, 0.0), Vector3(0.5, 1.0, 0.0), Vector3(-0.5, 1.0, 0.0), Vector3(0.0, 0.0, -0.5), Vector3(0.0, 0.0, 0.5), Vector3(0.0, 1.0, 0.5), Vector3(0.0, 1.0, -0.5)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, 1.0), Vector3(1.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0)])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0), Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7])
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _height_of(sid: String) -> float:
	match sid:
		"P04": return 0.6
		"P05": return 0.9
		"P06": return 0.5
		"P02": return 1.8
		"P03": return 2.0
	return 0.0

func _width_of(sid: String) -> float:
	match sid:
		"P04": return 1.2
		"P05": return 0.8
		"P06": return 0.8
		"P02": return 2.4
		"P03": return 2.4
	return 0.0

func _offsets_of(sid: String) -> Array:
	match sid:
		"P04": return [Vector2(-4.0, -4.0), Vector2(4.0, -4.0), Vector2(-4.0, 4.0), Vector2(4.0, 4.0)]
		"P05": return [Vector2(-4.0, 0.0), Vector2(4.0, 0.0)]
		"P06": return [Vector2(0.0, -4.0), Vector2(0.0, 4.0)]
		"P02": return [Vector2(0.0, 0.0)]
		"P03": return [Vector2(0.0, 0.0)]
	return []

func _compute_placements(biomass: Dictionary, world: RefCounted, player_cell: Vector2i) -> Dictionary:
	var placements: Dictionary = _empty_placements()
	var species: Array[String] = ["P04", "P05", "P06", "P02", "P03"]
	for dy: int in range(-3, 4):
		for dx: int in range(-3, 4):
			if dx * dx + dy * dy > 9:
				continue
			var cell: Vector2i = Vector2i(player_cell.x + dx, player_cell.y + dy)
			var cell_id: int = Grid.cell_id(cell)
			if cell_id < 0:
				continue
			var center: Vector2 = Grid.cell_center(cell)
			for sidx: int in range(species.size()):
				var sid: String = species[sidx]
				if not biomass.has(sid):
					continue
				var arr: Variant = biomass.get(sid)
				if typeof(arr) != TYPE_PACKED_FLOAT32_ARRAY:
					continue
				var data: PackedFloat32Array = arr
				if cell_id >= data.size():
					continue
				var b: float = data[cell_id]
				if b <= 0.0 or not is_finite(b):
					continue
				var scale: float = clampf(b / CAP, 0.1, 1.0)
				var h: float = _height_of(sid) * scale
				var w: float = _width_of(sid) * scale
				var k: int = 0
				for off: Vector2 in _offsets_of(sid):
					var rng: RandomNumberGenerator = RandomNumberGenerator.new()
					rng.seed = cell_id * 9176 + sidx * 131 + k * 17 + 12345
					var dxj: float = rng.randf_range(-2.5, 2.5)
					var dzj: float = rng.randf_range(-2.5, 2.5)
					var yaw: float = rng.randf_range(0.0, TAU)
					k += 1
					var gxz: Vector2 = center + off + Vector2(dxj, dzj)
					var y: float = float(world.height_at(gxz))
					if not is_finite(y):
						continue
					var origin: Vector3 = Vector3(gxz.x, y, gxz.y)
					placements[sid].append({"origin": origin, "height": h, "width": w, "yaw": yaw})
	return placements

func _find_child(parent: Node, name: String) -> Node:
	for child: Node in parent.get_children():
		if child.name == name:
			return child
	return null

func _clear_root(host: Node3D) -> void:
	var root: Node = _find_child(host, "FloraView")
	if root != null:
		for child: Node in root.get_children():
			root.remove_child(child)
			child.queue_free()

func _render(host: Node3D, state: Dictionary, placements: Dictionary, lean_max: float, time_sec: float, wind_dir: Vector2, assets: Dictionary) -> void:
	# 흔들림은 초당 20번이면 눈에 같다. 심은 것과 바람이 그대로면 그 사이 프레임은 아무것도 다시 쓰지 않는다
	var seen: Variant = state.get("drawn")
	if seen is Array and is_same(seen[0], placements) and absf(time_sec - float(seen[1])) < 0.05 and seen[2] == lean_max and seen[3] == wind_dir and is_same(seen[4], assets) and is_instance_valid(seen[5]) and host.get_node_or_null("FloraView") == seen[5]:
		return
	var root: Node3D = _find_child(host, "FloraView") as Node3D
	if root == null:
		root = Node3D.new()
		root.name = "FloraView"
		root.transform = Transform3D.IDENTITY
		host.add_child(root)
	else:
		root.transform = Transform3D.IDENTITY
	var packed: Dictionary = state.get("packed", {})
	var kind_of: Dictionary = {"P04": "grass_seed", "P05": "flower_bell", "P06": "flower_daisy", "P02": "shrub", "P03": "shrub"}
	for sid: String in ["P04", "P05", "P06", "P02", "P03"]:
		var all: Array = placements.get(sid, [])
		var meshes: Array[Mesh] = []
		var heights: Array[float] = []
		var kind: String = String(kind_of.get(sid, ""))
		var variants: Variant = assets.get(kind, [])
		if typeof(variants) == TYPE_ARRAY:
			for v: Variant in variants:
				if typeof(v) != TYPE_DICTIONARY:
					continue
				var candidate: Dictionary = v
				var lods: Variant = candidate.get("lods", [])
				if typeof(lods) == TYPE_ARRAY and not (lods as Array).is_empty() and (lods as Array)[0] is Mesh:
					meshes.append((lods as Array)[0] as Mesh)
					var h_raw: Variant = candidate.get("height", 1.0)
					if (typeof(h_raw) == TYPE_FLOAT or typeof(h_raw) == TYPE_INT) and is_finite(float(h_raw)) and float(h_raw) > 0.0:
						heights.append(float(h_raw))
					else:
						heights.append(1.0)
		var groups: Array = []
		for n: int in meshes.size():
			groups.append([])
		if not meshes.is_empty():
			var start: int = 1 if sid == "P03" else 0
			for p: Dictionary in all:
				var at: Vector3 = p.get("origin")
				var cell_id: int = Grid.cell_id(Grid.world_to_cell(Vector2(at.x, at.z)))
				groups[posmod(cell_id + start, meshes.size())].append(p)
		for child: Node in root.get_children():
			var label: String = String(child.name)
			if label.begins_with(sid + "_") and label.trim_prefix(sid + "_").is_valid_int() and int(label.trim_prefix(sid + "_")) >= meshes.size():
				root.remove_child(child)
				child.queue_free()
				if packed.erase(label):
					state["packed"] = packed
		if meshes.is_empty():
			var stale: Node = _find_child(root, sid)
			if stale != null:
				root.remove_child(stale)
				stale.queue_free()
				if packed.erase(sid):
					state["packed"] = packed
		for n: int in meshes.size():
			var list: Array = groups[n]
			var variant_mesh: Mesh = meshes[n]
			var variant_height: float = heights[n]
			var node_name: String = sid if n == 0 else sid + "_" + str(n)
			var node: Node = _find_child(root, node_name)
			if list.is_empty():
				if node != null:
					root.remove_child(node)
					node.queue_free()
				if packed.erase(node_name):
					state["packed"] = packed
				continue
			var mmi: MultiMeshInstance3D = node as MultiMeshInstance3D
			if mmi == null:
				mmi = MultiMeshInstance3D.new()
				mmi.name = node_name
				mmi.transform = Transform3D.IDENTITY
				root.add_child(mmi)
			else:
				mmi.transform = Transform3D.IDENTITY
			# 자리와 크기는 심은 것이 바뀔 때만 다시 만들고, 매 프레임에는 바람에 기우는 값만 고친다.
			var kept: Dictionary = packed.get(node_name, {})
			var fresh: bool = kept.is_empty() or mmi.multimesh == null or not is_same(kept.get("source"), all) or int(kept.get("variants", -1)) != meshes.size() or kept["mesh"] != variant_mesh or kept["mm"] != mmi.multimesh or float(kept["tall"]) != variant_height
			if fresh:
				kept = _pack(list, variant_mesh, variant_height)
				kept["source"] = all
				kept["variants"] = meshes.size()
				packed[node_name] = kept
				state["packed"] = packed
			elif lean_max < 0.0003 and float(kept["lean"]) < 0.0003:
				continue  # 바람이 없고 이미 서 있으면 다시 쓰지 않는다
			kept["lean"] = lean_max
			var data: PackedFloat32Array = _lean(kept, lean_max, time_sec, wind_dir)
			var mm: MultiMesh = kept["mm"]
			mm.buffer = data
			mm.set_meta("trace_buffer", data)
			if fresh:
				mmi.multimesh = mm
				mmi.material_override = null
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	state["drawn"] = [placements, time_sec, lean_max, wind_dir, assets, root]


func _pack(list: Array, mesh: Mesh, tall: float) -> Dictionary:
	var data: PackedFloat32Array = PackedFloat32Array()
	data.resize(list.size() * 12)
	var turn: PackedVector3Array = PackedVector3Array()
	for p: Dictionary in list:
		var origin: Vector3 = p.get("origin")
		var high: Variant = p.get("height", 0.0)
		var yaw_raw: Variant = p.get("yaw", 0.0)
		var s: float = 0.0
		if (high is float or high is int) and is_finite(float(high)):
			s = float(high) / tall
		var yaw: float = 0.0
		if (yaw_raw is float or yaw_raw is int) and is_finite(float(yaw_raw)):
			yaw = float(yaw_raw)
		var k: int = turn.size() * 12
		turn.append(Vector3(sin(yaw) * s, cos(yaw) * s, s))
		data[k] = cos(yaw) * s
		data[k + 3] = origin.x
		data[k + 7] = origin.y
		data[k + 8] = -sin(yaw) * s
		data[k + 11] = origin.z
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = false
	mm.use_custom_data = false
	mm.instance_count = list.size()
	mm.mesh = mesh
	return {"list": list, "mesh": mesh, "tall": tall, "mm": mm, "data": data, "turn": turn, "lean": 0.0}


# 바람 방향으로 눕히고, 위상이 along만큼 늦어 24m 파장의 결이 바람 쪽으로 흘러간다.
# 다발 변환 = 수평축(wind.y, 0, -wind.x) 둘레 기울기 * yaw * 크기
func _lean(kept: Dictionary, lean_max: float, time_sec: float, wind_dir: Vector2) -> PackedFloat32Array:
	var data: PackedFloat32Array = kept["data"]
	var ax: float = wind_dir.y
	var az: float = -wind_dir.x
	var clock: float = time_sec * 1.6
	var per_meter: float = TAU / 24.0
	var k: int = 0
	for v: Vector3 in kept["turn"]:
		var tilt: float = sin(clock - per_meter * (data[k + 3] * wind_dir.x + data[k + 11] * wind_dir.y)) * lean_max
		var c: float = cos(tilt)
		var si: float = sin(tilt)
		var t: float = 1.0 - c
		var r00: float = c + ax * ax * t
		var r02: float = ax * az * t
		var r22: float = c + az * az * t
		var ss: float = v.x
		var cs: float = v.y
		data[k] = r00 * cs - r02 * ss
		data[k + 1] = -az * si * v.z
		data[k + 2] = r00 * ss + r02 * cs
		data[k + 4] = az * si * cs + ax * si * ss
		data[k + 5] = c * v.z
		data[k + 6] = az * si * ss - ax * si * cs
		data[k + 8] = r02 * cs - r22 * ss
		data[k + 9] = ax * si * v.z
		data[k + 10] = r02 * ss + r22 * cs
		k += 12
	return data
