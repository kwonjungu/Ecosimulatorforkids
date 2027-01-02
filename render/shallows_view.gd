# file: render/shallows_view.gd
extends RefCounted

const RADIUS_M: float = 60.0
const STEP_M: float = 4.0
const RENEW_M: float = 16.0
const KINDS: Array = ["sea_rock", "tide_pool_rock", "kelp"]
const MID_TIDE := 720  # 물때가 0 m 인 분(world/water.gd tide_height). 바위는 물이 들고 나도 같은 자리에 있다. 지금 물때로 재면 16m 걸을 때나 불러올 때 바위가 생기고 사라진다

func update(host: Variant) -> Dictionary:
	if not (host is Object):
		return {"ok": false}
	if not host.has_method("get_player") or not host.has_method("get_world_builder") or not host.has_method("get_simulation"):
		return {"ok": false}
	var player: Variant = host.get_player()
	if not (player is Object):
		return {"ok": false}
	var pp_var: Variant = player.get("position")
	if player.has_method("is_inside_tree") and bool(player.call("is_inside_tree")):
		pp_var = player.get("global_position")
	if not (pp_var is Vector3):
		return {"ok": false}
	var pp: Vector3 = pp_var
	if not is_finite(pp.x) or not is_finite(pp.z):
		return {"ok": false}
	var pxz: Vector2 = Vector2(pp.x, pp.z)
	var world: Variant = host.get_world_builder()
	if not (world is Object):
		return {"ok": false}
	if not world.has_method("height_at") or not world.has_method("biome_at") or not world.has_method("water_at"):
		return {"ok": false}
	var sim: Variant = host.get_simulation()
	if not (sim is Object):
		return {"ok": false}
	if not sim.has_method("get_state_view") and not sim.has_method("get_total_minutes"):
		return {"ok": false}
	var minute: int = 0
	var minute_ok: bool = false
	if sim.has_method("get_total_minutes"):
		var total: Variant = sim.get_total_minutes()
		if _is_finite_number(total):
			minute = int(float(total)) % 1440
			if minute < 0:
				minute += 1440
			minute_ok = true
	if not minute_ok and sim.has_method("get_state_view"):
		var view: Variant = sim.get_state_view()
		if view is Dictionary and view.has("minute_of_day") and _is_finite_number(view["minute_of_day"]):
			minute = int(float(view["minute_of_day"]))
			minute_ok = true
	if not minute_ok:
		return {"ok": false}
	var weather: Dictionary = {}
	if sim.has_method("get_weather"):
		var w: Variant = sim.get_weather()
		if w is Dictionary:
			weather = w
	var seed_value: int = 2026
	if world.has_method("get_world_data"):
		var wd: Variant = world.get_world_data()
		if wd is Dictionary and wd.has("seed") and _is_finite_number(wd["seed"]):
			seed_value = int(float(wd["seed"]))
	if not host.has_meta("scatter_assets"):
		return {"ok": false}
	var assets: Variant = host.get_meta("scatter_assets")
	if not (assets is Dictionary) or assets.is_empty():
		return {"ok": false}
	var usable: Dictionary = {}
	for kind_name: String in KINDS:
		var indices: Array = []
		if assets.has(kind_name) and assets[kind_name] is Array:
			var arr: Array = assets[kind_name]
			for idx: int in range(arr.size()):
				var entry: Variant = arr[idx]
				if not (entry is Dictionary):
					continue
				if not entry.has("lods") or not (entry["lods"] is Array) or (entry["lods"] as Array).is_empty():
					continue
				var lods: Array = entry["lods"]
				if not (lods[0] is Mesh):
					continue
				if (lods[0] as Mesh).get_surface_count() < 1:
					continue
				indices.append(idx)
		usable[kind_name] = indices
	var any_usable: bool = false
	for kind_name: String in KINDS:
		if not (usable[kind_name] as Array).is_empty():
			any_usable = true
	if not any_usable:
		return {"ok": false}
	if host.has_meta("shallows_view_state"):
		var state: Variant = host.get_meta("shallows_view_state")
		if state is Dictionary and state.has("center") and state.has("placements") and state["center"] is Vector2 and state["placements"] is Dictionary:
			var old_center: Vector2 = state["center"]
			var old_placements: Dictionary = state["placements"]
			var valid: bool = true
			for kind_name: String in KINDS:
				if old_placements.has(kind_name) and not (old_placements[kind_name] is Array):
					valid = false
			if valid and pxz.distance_to(old_center) <= RENEW_M and int(state.get("world", 0)) == (world as Object).get_instance_id():
				var counts: Dictionary = {}
				var total_count: int = 0
				for kind_name: String in KINDS:
					var n: int = 0
					if old_placements.has(kind_name) and old_placements[kind_name] is Array:
						n = (old_placements[kind_name] as Array).size()
					counts[kind_name] = n
					total_count += n
				return {"ok": true, "count": total_count, "counts": counts, "updated": false, "center": pxz}
	var placements: Dictionary = {}
	for kind_name: String in KINDS:
		placements[kind_name] = []
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	var gx_min: int = floori((pxz.x - RADIUS_M) / STEP_M)
	var gx_max: int = floori((pxz.x + RADIUS_M) / STEP_M)
	var gz_min: int = floori((pxz.y - RADIUS_M) / STEP_M)
	var gz_max: int = floori((pxz.y + RADIUS_M) / STEP_M)
	for gz: int in range(gz_min, gz_max + 1):
		for gx: int in range(gx_min, gx_max + 1):
			rng.seed = absi(seed_value) * 1000003 + (gx + 1024) * 4099 + (gz + 1024) * 257 + 17
			var pos: Vector2 = Vector2(float(gx) * STEP_M + rng.randf_range(0.0, STEP_M), float(gz) * STEP_M + rng.randf_range(0.0, STEP_M))
			if pos.distance_to(pxz) > RADIUS_M:
				continue
			var roll: float = rng.randf()
			var kind_name: String = ""
			var scale_min: float = 0.0
			var scale_max: float = 0.0
			var sink: float = 0.0
			var tilt: float = 0.0
			var slope_max: float = 0.0
			if roll < 0.30:
				kind_name = "sea_rock"
				scale_min = 0.80
				scale_max = 1.35
				sink = 0.30
				tilt = 0.15
				slope_max = 80.0
			elif roll < 0.55:
				kind_name = "tide_pool_rock"
				scale_min = 0.80
				scale_max = 1.30
				sink = 0.25
				tilt = 0.20
				slope_max = 70.0
			elif roll < 0.80:
				kind_name = "kelp"
				scale_min = 0.85
				scale_max = 1.20
				sink = 0.10
				tilt = 0.25
				slope_max = 40.0
			else:
				continue
			var indices: Array = usable[kind_name]
			if indices.is_empty():
				continue
			if String(world.biome_at(pos)) != "OCEAN":
				continue
			var water: Variant = world.water_at(pos, MID_TIDE, weather)
			if not (water is Dictionary):
				continue
			if String(water.get("kind", "")) != "OCEAN":
				continue
			if not _is_finite_number(water.get("depth", 0.0)) or not _is_finite_number(water.get("surface_y", 0.0)):
				continue
			var depth: float = float(water["depth"])
			if depth < 0.3 or depth > 3.0:
				continue
			var h: Variant = world.height_at(pos)
			var hx: Variant = world.height_at(pos + Vector2(1.0, 0.0))
			var hz: Variant = world.height_at(pos + Vector2(0.0, 1.0))
			if not _is_finite_number(h) or not _is_finite_number(hx) or not _is_finite_number(hz):
				continue
			var grad: Vector2 = Vector2(float(hx) - float(h), float(hz) - float(h))
			if rad_to_deg(atan(grad.length())) > slope_max:
				continue
			var variant: int = int(indices[rng.randi_range(0, indices.size() - 1)])
			var s: float = rng.randf_range(scale_min, scale_max)
			var yaw: float = rng.randf_range(0.0, TAU)
			var tilt_basis: Basis = Basis()
			if grad.length() > 0.001:
				tilt_basis = Basis(Vector3(-grad.y, 0.0, grad.x).normalized(), atan(grad.length()) * tilt)
			var entry: Dictionary = (assets[kind_name] as Array)[variant]
			var asset_height: float = 0.0
			if entry.has("height") and _is_finite_number(entry["height"]):
				asset_height = float(entry["height"])
			if kind_name == "kelp":  # 칸마다 한 값인 수심이 아니라 보이는 바닥과 썰물(540분)의 물낯으로 잰다. 물 위로 솟지 않게
				var low: Dictionary = world.water_at(pos, 540, weather)
				depth = float(low.get("surface_y", 0.0)) - float(h)
				if String(low.get("kind", "")) != "OCEAN" or depth < 0.9:
					continue
			if kind_name == "kelp" and asset_height > 0.0:
				var fit: float = (depth - 0.05) / (asset_height * 0.9)
				if fit < scale_min:
					continue
				s = minf(s, fit)
			var basis: Basis = tilt_basis * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT * s, Vector3.UP * s, Vector3.BACK * s)
			var y: float = float(h) - asset_height * s * sink
			(placements[kind_name] as Array).append({"variant": variant, "xform": Transform3D(basis, Vector3(pos.x, y, pos.y))})
	host.set_meta("shallows_view_state", {"center": pxz, "placements": placements, "world": (world as Object).get_instance_id()})
	var root: Node3D = null
	var existing: Variant = host.get_node_or_null("ShallowsRoot")
	if existing is Node3D:
		root = existing
		root.transform = Transform3D.IDENTITY
	else:
		root = Node3D.new()
		root.name = "ShallowsRoot"
		root.transform = Transform3D.IDENTITY
		host.add_child(root)
	for child: Node in root.get_children():
		root.remove_child(child)
		if is_instance_valid(child):
			child.free()
	for kind_name: String in KINDS:
		var list: Array = placements[kind_name]
		if list.is_empty():
			continue
		var groups: Dictionary = {}
		for item: Variant in list:
			if item is Dictionary and item.has("variant") and item.has("xform"):
				var v: int = int(item["variant"])
				if not groups.has(v):
					groups[v] = []
				(groups[v] as Array).append(item["xform"])
		for variant: int in groups.keys():
			var transforms: Array = groups[variant]
			if transforms.is_empty():
				continue
			var variant_entry: Dictionary = (assets[kind_name] as Array)[variant]
			var lods: Array = variant_entry["lods"]
			var mesh: Mesh = lods[0]
			var data: PackedFloat32Array = PackedFloat32Array()
			data.resize(transforms.size() * 12)
			var offset: int = 0
			for xf: Variant in transforms:
				var tr: Transform3D = xf
				var bx: Vector3 = tr.basis.x
				var by: Vector3 = tr.basis.y
				var bz: Vector3 = tr.basis.z
				for row: int in range(3):
					data[offset] = bx[row]
					data[offset + 1] = by[row]
					data[offset + 2] = bz[row]
					data[offset + 3] = tr.origin[row]
					offset += 4
			var mm: MultiMesh = MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = false
			mm.use_custom_data = false
			mm.mesh = mesh
			mm.instance_count = transforms.size()
			mm.buffer = data
			mm.set_meta("trace_buffer", data)
			var instance: MultiMeshInstance3D = MultiMeshInstance3D.new()
			instance.name = kind_name + "_" + str(variant)
			instance.transform = Transform3D.IDENTITY
			instance.set_meta("shallows_kind", kind_name)
			instance.set_meta("shallows_variant", variant)
			instance.multimesh = mm
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(instance)
	var counts: Dictionary = {}
	var total_count: int = 0
	for kind_name: String in KINDS:
		var n: int = (placements[kind_name] as Array).size()
		counts[kind_name] = n
		total_count += n
	return {"ok": true, "count": total_count, "counts": counts, "updated": true, "center": pxz}

func _is_finite_number(v: Variant) -> bool:
	if v is int:
		return true
	if v is float:
		return is_finite(float(v))
	return false
