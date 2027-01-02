extends RefCounted

const Grid = preload("res://core/grid.gd")

const KIND_ORDER: Array[String] = ["reed_bed", "cattail", "marsh_plant", "stream_stones", "pond_weed", "lily_pads"]
const OFFSETS: Array[Vector2] = [Vector2(-4.0, -4.0), Vector2(4.0, -4.0), Vector2(-4.0, 4.0), Vector2(4.0, 4.0)]
const PROBES: Array[Vector2] = [Vector2(4.0, 0.0), Vector2(-4.0, 0.0), Vector2(0.0, 4.0), Vector2(0.0, -4.0)]
const STATE_KEY: String = "waterside_view_state"
const JOB_KEY: String = "waterside_view_job"
const SALT_KEY: String = "waterside_view_salt"
## 이웃 칸으로 걷거나 시각만 바뀌면 다시 훑기를 프레임마다 이만큼씩 나눈다. 그동안 앞의 것이 그대로 보인다
const FRAME_USEC: int = 500


func update(host: Node3D, world: RefCounted, player_xz: Vector2, assets: Dictionary, minute: int, weather: Dictionary) -> Dictionary:
	if host == null or world == null:
		return {"ok": false}
	if not world.has_method("height_at") or not world.has_method("water_at"):
		return {"ok": false}
	if not is_finite(player_xz.x) or not is_finite(player_xz.y):
		return {"ok": false}
	if assets.is_empty():
		_clear_out_of_range(host)
		return {"ok": false}
	var ways: Variant = world.get("_waterways")  # 다른 동네의 물가는 region_scatter 가 놓는다(U5)
	if ways is Dictionary and (ways as Dictionary).has("region"):
		_clear_out_of_range(host)
		return {"ok": true, "count": 0}
	var meshes: Dictionary = {}
	var usable: Array[String] = _usable_kinds(assets, meshes)
	if usable.is_empty():
		_clear_out_of_range(host)
		return {"ok": false}
	var player_cell: Vector2i = Grid.world_to_cell(player_xz)
	if player_cell.x < 0 or player_cell.y < 0 or player_cell.x >= Grid.SIZE or player_cell.y >= Grid.SIZE:
		_clear_out_of_range(host)
		return {"ok": true, "count": 0}
	var rain: float = _rain_value(weather)
	var state: Dictionary = host.get_meta(STATE_KEY) if host.has_meta(STATE_KEY) else {}
	var placements: Dictionary = {}
	var world_id: int = world.get_instance_id()
	var same_source: bool = state.get("world_id", 0) == world_id and state.get("meshes", {}) == meshes
	if same_source and state.get("cell", Vector2i(-999, -999)) == player_cell and state.get("minute", -1) == minute and float(state.get("rain", -1.0)) == rain and state.get("kinds", []) == usable:
		placements = state.get("placements", {})
		host.remove_meta(JOB_KEY)
		if host.get_node_or_null("WatersideView") == null:
			_apply(host, placements, usable, meshes)
		return {"ok": true, "count": _total(placements)}
	var near: bool = same_source and state.get("kinds", []) == usable and host.get_node_or_null("WatersideView") != null
	if near:
		var moved: Vector2i = player_cell - (state.get("cell", Vector2i(-999, -999)) as Vector2i)
		near = maxi(absi(moved.x), absi(moved.y)) <= 1
	var job: Dictionary = host.get_meta(JOB_KEY) if near and host.has_meta(JOB_KEY) else {}
	if job.is_empty() or job.get("world_id", 0) != world_id or job.get("meshes", {}) != meshes or job["kinds"] != usable or maxi(absi(job["cell"].x - player_cell.x), absi(job["cell"].y - player_cell.y)) > 1:
		job = {"world_id": world_id, "meshes": meshes, "cell": player_cell, "minute": minute, "rain": rain, "weather": weather.duplicate(), "kinds": usable, "found": {}, "next": 0}
	# 같은 시각, 같은 비에 이미 본 자리는 다시 재지 않는다. 한 칸 옮기면 새로 들어온 칸만 잰다
	var known: Dictionary = state.get("found", {}) if same_source and state.get("minute", -1) == job["minute"] and float(state.get("rain", -1.0)) == float(job["rain"]) and state.get("kinds", []) == usable else {}
	var spots: Array = _spots(job["cell"])
	if not same_source or not host.has_meta(SALT_KEY):
		host.set_meta(SALT_KEY, {})
	var salt: Dictionary = host.get_meta(SALT_KEY)
	var start: int = Time.get_ticks_usec()
	while int(job["next"]) < spots.size():
		var spot: Array = spots[job["next"]]
		var spot_id: int = int(spot[0]) * 4 + int(spot[2])
		if near and not known.has(spot_id) and not salt.has(spot[0]):  # 소금기 묻기와 자리 훑기를 한 프레임에 겹치지 않는다
			salt[spot[0]] = _salty(world, spot[1], spot[2])
			if Time.get_ticks_usec() - start >= FRAME_USEC:
				break
		job["next"] = int(job["next"]) + 1
		if known.has(spot_id):
			job["found"][spot_id] = known[spot_id]
			continue
		job["found"][spot_id] = _scan_candidate(world, spot[0], spot[1], spot[2], job["minute"], job["weather"], usable, salt)
		if near and Time.get_ticks_usec() - start >= FRAME_USEC:
			break
	if int(job["next"]) < spots.size():
		host.set_meta(JOB_KEY, job)
		return {"ok": true, "count": _total(state["placements"])}
	placements = _empty(usable)
	for spot: Array in spots:
		var made: Array = job["found"][int(spot[0]) * 4 + int(spot[2])]
		if not made.is_empty():
			(placements[made[0]] as Array).append(made[1])
	host.remove_meta(JOB_KEY)
	host.set_meta(STATE_KEY, {"world_id": world_id, "meshes": meshes, "cell": job["cell"], "minute": job["minute"], "rain": job["rain"], "kinds": usable, "placements": placements, "found": job["found"]})
	# 훑은 결과가 앞과 같으면 노드를 다시 채우지 않는다
	if not near or placements != state["placements"]:
		_apply(host, placements, usable, meshes)
	return {"ok": true, "count": _total(placements)}


func _empty(usable: Array[String]) -> Dictionary:
	var out: Dictionary = {}
	for kind: String in usable:
		out[kind] = []
	return out


func _spots(player_cell: Vector2i) -> Array:
	var out: Array = []
	for dy: int in range(-3, 4):
		for dx: int in range(-3, 4):
			if dx * dx + dy * dy > 9:
				continue
			var cell: Vector2i = Vector2i(player_cell.x + dx, player_cell.y + dy)
			var cell_id: int = Grid.cell_id(cell)
			if cell_id < 0:
				continue
			var center: Vector2 = Grid.cell_center(cell)
			for oi: int in range(4):
				out.append([cell_id, center + OFFSETS[oi], oi])
	return out

func _usable_kinds(assets: Dictionary, meshes: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for kind: String in KIND_ORDER:
		var list: Array = []
		if not assets.has(kind):
			continue
		var variants: Variant = assets[kind]
		if not (variants is Array) or (variants as Array).is_empty():
			continue
		for variant: Variant in (variants as Array):
			if not (variant is Dictionary):
				continue
			var lods: Variant = (variant as Dictionary).get("lods", [])
			if not (lods is Array) or (lods as Array).is_empty():
				continue
			var mesh: Variant = (lods as Array)[0]
			if not (mesh is Mesh) or (mesh as Mesh).get_surface_count() < 1:
				continue
			list.append(mesh)
		if not list.is_empty():
			meshes[kind] = list
			out.append(kind)
	return out

func _rain_value(weather: Dictionary) -> float:
	var raw: Variant = weather.get("rain_mm_h", 0.0)
	if (raw is int or raw is float) and is_finite(float(raw)):
		return float(raw)
	return 0.0


## 이 자리에 설 것 [종류, 변환]. 없으면 빈 배열
func _scan_candidate(world: RefCounted, cell_id: int, xz: Vector2, offset_index: int, minute: int, weather: Dictionary, usable: Array[String], salt: Dictionary = {}) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = cell_id * 4 + offset_index + 1
	var at: Vector2 = xz + Vector2(rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0))
	var w: Variant = world.water_at(at, minute, weather)
	if not (w is Dictionary):
		return []
	var drawn: Dictionary = w
	var ask: RefCounted = preload("res://world/scatter.gd").old_water(world)  # 수련만 그려지는 물을 따른다
	if ask != world:
		w = ask.water_at(at, minute, weather)
	var kind: Variant = (w as Dictionary).get("kind", "")
	if not (kind is String):
		return []
	var depth: float = _num((w as Dictionary), "depth", 0.0)
	if not is_finite(depth):
		return []
	var height: float = world.height_at(at)
	if not is_finite(height):
		return []
	var surface_y: float = _num((w as Dictionary), "surface_y", height)
	if not is_finite(surface_y):
		return []
	var k: String = kind as String
	var is_shore: bool = false
	if k == "DRY" and depth == 0.0:
		is_shore = _probe(ask, at, minute, weather)
	var is_shallow: bool = k == "WETLAND" and depth > 0.0 and depth <= 0.4
	var ground: bool = is_shore or is_shallow
	var picks: Array[String] = []
	if ground:
		picks.append_array(["reed_bed", "cattail", "marsh_plant"])
	if k == "RIVER":
		picks.append("stream_stones")
	if k == "LAKE":
		picks.append("pond_weed")
	var lily_y: float = _num(drawn, "surface_y", height)
	if str(drawn.get("kind", "")) in ["LAKE", "WETLAND"] and lily_y - height > 0.05 and not (world.has_method("biome_at") and String(world.biome_at(xz)) == "ESTUARY"):  # 강화 하구에 수련은 없다(FINAL.md)
		picks.append("lily_pads")
	var open_kinds: Array[String] = []
	for name: String in picks:
		if usable.has(name):
			open_kinds.append(name)
	if open_kinds.is_empty():
		return []
	var kind_name: String = open_kinds[rng.randi() % open_kinds.size()]
	if kind_name in ["lily_pads", "pond_weed", "cattail"]:  # 소금기가 있는 물에는 살지 못한다
		var salt_key: int = -cell_id - 1 if kind_name == "lily_pads" else cell_id
		if not salt.has(salt_key):  # 시각이나 비와 상관없으니 칸마다 한 번만 묻는다
			salt[salt_key] = _salty(world if kind_name == "lily_pads" else ask, xz, offset_index)
		if salt[salt_key]:
			return []
	# 부들은 물 깊이 0~0.5 m 에만(따로 난 무리), 마른 땅의 갈대는 물에서 2 m 안에만 (판정 01-01 20:50)
	if kind_name == "cattail" and not is_shallow:
		return []
	if kind_name == "reed_bed" and not is_shallow and not preload("res://world/scatter.gd").water_within(ask, at, minute, weather):
		return []
	var yaw: float = rng.randf_range(0.0, TAU)
	var size: float = 0.8 + 0.45 * _hash01(at, 1.0)
	return [kind_name, Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * size), Vector3(at.x, lily_y if kind_name == "lily_pads" else height, at.y))]

## 이 자리가 든 칸이 만조 바닷물 곁인가
func _salty(world: RefCounted, xz: Vector2, offset_index: int) -> bool:
	return preload("res://world/scatter.gd").near_sea(world, xz - OFFSETS[offset_index])

func _probe(world: RefCounted, xz: Vector2, minute: int, weather: Dictionary) -> bool:
	for p: Vector2 in PROBES:
		var w: Variant = world.water_at(xz + p, minute, weather)
		if not (w is Dictionary):
			continue
		var d: float = _num(w as Dictionary, "depth", 0.0)
		if is_finite(d) and d > 0.0:
			return true
	return false


func _num(d: Dictionary, key: String, fallback: float) -> float:
	if not d.has(key):
		return fallback
	var v: Variant = d[key]
	if v is int or v is float:
		return float(v)
	return fallback


func _total(placements: Dictionary) -> int:
	var total: int = 0
	for key: Variant in placements.keys():
		total += (placements[key] as Array).size()
	return total


func _clear_out_of_range(host: Node3D) -> void:
	var root: Node = host.get_node_or_null("WatersideView")
	if root != null:
		host.remove_child(root)
		root.free()
	host.remove_meta(JOB_KEY)
	if host.has_meta(STATE_KEY):
		host.set_meta(STATE_KEY, {"cell": Vector2i(-999, -999), "minute": -1, "rain": -1.0, "kinds": [], "placements": {}})


func _apply(host: Node3D, placements: Dictionary, usable: Array[String], meshes: Dictionary) -> void:
	var root: Node3D = host.get_node_or_null("WatersideView") as Node3D
	if root == null:
		root = Node3D.new()
		root.name = "WatersideView"
		root.transform = Transform3D.IDENTITY
		host.add_child(root)
	root.transform = Transform3D.IDENTITY
	var wanted: Array[String] = []
	for kind: String in usable:
		var variants: Array = meshes[kind]
		var count: int = variants.size()
		var groups: Array = []
		for v: int in range(count):
			groups.append([])
		for xf: Transform3D in placements.get(kind, []):
			var pick: int = int(_hash01(Vector2(xf.origin.x, xf.origin.z), 2.0) * float(count)) % count
			(groups[pick] as Array).append(xf)
		for v: int in range(count):
			if (groups[v] as Array).is_empty():
				continue
			var label: String = kind if count == 1 else "%s_%d" % [kind, v]
			_build_kind(root, label, groups[v], variants[v] as Mesh)
			wanted.append(label)
	for child: Node in root.get_children():
		if not wanted.has(String(child.name)):
			root.remove_child(child)
			child.free()

func _remove_kind(root: Node3D, kind: String) -> void:
	var node: Node = root.get_node_or_null(kind)
	if node != null:
		root.remove_child(node)
		node.free()


func _build_kind(root: Node3D, kind: String, list: Array, mesh: Mesh) -> void:
	var node: MultiMeshInstance3D = root.get_node_or_null(kind) as MultiMeshInstance3D
	if node == null:
		node = MultiMeshInstance3D.new()
		node.name = kind
		root.add_child(node)
	node.transform = Transform3D.IDENTITY
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = false
	mm.use_custom_data = false
	mm.mesh = mesh  # 자료보다 먼저. 나중에 넣으면 GPU에서 되읽는다(render/mesh_swap.gd)
	mm.instance_count = list.size()
	var data: PackedFloat32Array = PackedFloat32Array()
	data.resize(list.size() * 12)
	for i: int in range(list.size()):
		var xf: Transform3D = list[i] as Transform3D
		var o: int = i * 12
		data[o] = xf.basis.x.x
		data[o + 1] = xf.basis.y.x
		data[o + 2] = xf.basis.z.x
		data[o + 3] = xf.origin.x
		data[o + 4] = xf.basis.x.y
		data[o + 5] = xf.basis.y.y
		data[o + 6] = xf.basis.z.y
		data[o + 7] = xf.origin.y
		data[o + 8] = xf.basis.x.z
		data[o + 9] = xf.basis.y.z
		data[o + 10] = xf.basis.z.z
		data[o + 11] = xf.origin.z
	mm.buffer = data
	node.multimesh = mm
	node.set_meta("trace_buffer", data)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _hash01(xz: Vector2, salt: float) -> float:
	return fposmod(sin(xz.x * 12.9898 + xz.y * 78.233 + salt * 37.719) * 43758.5453, 1.0)
