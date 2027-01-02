# file: render/volumetrics.gd
extends RefCounted

const ZONES := ["forest", "lake", "wetland", "lantern"]
const MAX_VOLUMES := 12
const MAX_ACTIVE_VOLUMES := 2
const MAX_VOLUME_DIST_M := 120.0

var _parent: Node3D = null
var _ready: bool = false
var _max_volumes: int = MAX_VOLUMES
var _zones: Dictionary = {}
var _pool: Array = []
var _surface_centers: Dictionary = {}
var _surface_points: Dictionary = {}

func setup(parent: Node3D, max_volumes: int = MAX_VOLUMES) -> void:
	_parent = parent
	_max_volumes = maxi(0, max_volumes)
	_ready = parent != null

func _is_valid_vec3(v: Vector3) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)

func _surface_average(kind: String) -> Vector3:
	if not _surface_points.has(kind):
		return Vector3.INF
	var pts: PackedVector3Array = _surface_points[kind]
	if pts.is_empty():
		return Vector3.INF
	var avg: Vector3 = Vector3.ZERO
	for p in pts:
		avg += p
	return avg / float(pts.size())

func _make_node() -> FogVolume:
	var node: FogVolume = FogVolume.new()
	var mat: FogMaterial = FogMaterial.new()
	mat.density = 0.0
	mat.albedo = Color(0.85, 0.90, 0.95)
	mat.edge_fade = 0.7  # 상자 모서리가 보이지 않게
	node.material = mat
	node.visible = false
	return node

func _get_node() -> FogVolume:
	if not _pool.is_empty():
		return _pool.pop_back()
	var node: FogVolume = _make_node()
	_parent.add_child(node)
	return node

func register_zone(zone_id: String, kind: String, pos: Vector3, size: Vector3, base_density: float = 0.08, albedo: Color = Color(0.85, 0.90, 0.95)) -> bool:
	if not _ready or _parent == null:
		return false
	if zone_id.is_empty() or not ZONES.has(kind):
		return false
	if not _is_valid_vec3(pos) or not _is_valid_vec3(size):
		return false
	if size.x <= 0.0 or size.y <= 0.0 or size.z <= 0.0:
		return false
	if not is_finite(base_density):
		return false
	var avg: Vector3 = _surface_average(kind)
	if _is_valid_vec3(avg):
		pos = avg
	if _zones.has(zone_id):
		var existing: Dictionary = _zones[zone_id]
		var node: FogVolume = existing.get("node", null)
		if node != null and is_instance_valid(node):
			node.position = pos
			node.size = size
			if node.material is FogMaterial:
				(node.material as FogMaterial).albedo = albedo
		existing["kind"] = kind
		existing["position"] = pos
		existing["size"] = size
		existing["base_density"] = clampf(base_density, 0.0, 2.0)
		var density: float = float(existing["base_density"]) * float(existing["intensity"]) if existing["visible"] else 0.0
		existing["density"] = density
		if is_instance_valid(node) and node.material is FogMaterial:
			(node.material as FogMaterial).density = density
		return true
	if get_volume_count() >= _max_volumes:
		return false
	var node: FogVolume = _get_node()
	node.position = pos
	node.size = size
	node.visible = true
	if node.material is FogMaterial:
		var mat: FogMaterial = node.material
		mat.albedo = albedo
		mat.density = clampf(base_density, 0.0, 2.0)
	_zones[zone_id] = {
		"kind": kind,
		"position": pos,
		"size": size,
		"base_density": clampf(base_density, 0.0, 2.0),
		"intensity": 1.0,
		"density": clampf(base_density, 0.0, 2.0),
		"visible": true,
		"node": node,
	}
	return true

func set_zone_intensity(zone_id: String, intensity: float) -> bool:
	if not _zones.has(zone_id):
		return false
	var eff_int: float = 0.0 if not is_finite(intensity) else clampf(intensity, 0.0, 1.0)
	var info: Dictionary = _zones[zone_id]
	var eff_density: float = clampf(float(info.get("base_density", 0.0)) * eff_int, 0.0, 2.0)
	info["intensity"] = eff_int
	if eff_int <= 0.0:
		info["density"] = 0.0
		info["visible"] = false
	else:
		info["density"] = eff_density
		info["visible"] = true
	var node: FogVolume = info.get("node", null)
	if node != null and is_instance_valid(node):
		if eff_int <= 0.0:
			node.visible = false
			if node.material is FogMaterial:
				(node.material as FogMaterial).density = 0.0
		else:
			node.visible = true
			if node.material is FogMaterial:
				(node.material as FogMaterial).density = eff_density
	return true

func set_kind_intensity(kind: String, intensity: float) -> int:
	if not ZONES.has(kind):
		return 0
	var count: int = 0
	for zone_id in _zones.keys():
		var info: Dictionary = _zones[zone_id]
		if info.get("kind", "") == kind:
			if set_zone_intensity(String(zone_id), intensity):
				count += 1
	return count

func update_active(cam_pos: Vector3, max_dist_m: float = MAX_VOLUME_DIST_M, max_active: int = MAX_ACTIVE_VOLUMES) -> int:
	if not _is_valid_vec3(cam_pos):
		return 0
	var dist_limit: float = 0.0 if not is_finite(max_dist_m) else maxf(0.0, max_dist_m)
	var limit: int = maxi(0, max_active)
	var candidates: Array = []
	var distances: Dictionary = {}
	for zone_id in _zones.keys():
		var info: Dictionary = _zones[zone_id]
		var eff_density: float = clampf(float(info.get("base_density", 0.0)) * float(info.get("intensity", 0.0)), 0.0, 2.0)
		if eff_density <= 0.0:
			continue
		var pos: Vector3 = info.get("position", Vector3.ZERO)
		var d: float = cam_pos.distance_to(pos)
		if d <= dist_limit:
			candidates.append(zone_id)
			distances[zone_id] = d
	candidates.sort_custom(func(a, b): return distances[a] < distances[b])
	var chosen: Array = candidates.slice(0, limit)
	var active_count: int = 0
	for zone_id in _zones.keys():
		var info: Dictionary = _zones[zone_id]
		var node: FogVolume = info.get("node", null)
		var is_active: bool = chosen.has(zone_id)
		if is_active:
			var eff_density: float = clampf(float(info.get("base_density", 0.0)) * float(info.get("intensity", 0.0)), 0.0, 2.0)
			info["density"] = eff_density
			info["visible"] = true
			if node != null and is_instance_valid(node):
				node.visible = true
				if node.material is FogMaterial:
					(node.material as FogMaterial).density = eff_density
			active_count += 1
		else:
			info["density"] = 0.0
			info["visible"] = false
			if node != null and is_instance_valid(node):
				node.visible = false
				if node.material is FogMaterial:
					(node.material as FogMaterial).density = 0.0
	return active_count

func remove_zone(zone_id: String) -> bool:
	if not _zones.has(zone_id):
		return false
	var info: Dictionary = _zones[zone_id]
	var node: FogVolume = info.get("node", null)
	_zones.erase(zone_id)
	if node != null and is_instance_valid(node):
		node.visible = false
		if node.material is FogMaterial:
			(node.material as FogMaterial).density = 0.0
		_pool.append(node)
	return true

func clear_all() -> void:
	_surface_centers.clear()
	_surface_points.clear()
	for zone_id in _zones.keys():
		remove_zone(String(zone_id))

func get_volume_count() -> int:
	return _zones.size()

func get_active_volume_count() -> int:
	var count: int = 0
	for zone_id in _zones.keys():
		var info: Dictionary = _zones[zone_id]
		var node: FogVolume = info.get("node", null)
		if node != null and is_instance_valid(node) and node.visible:
			count += 1
	return count

func get_zone_info(zone_id: String) -> Dictionary:
	if not _zones.has(zone_id):
		return {}
	var info: Dictionary = _zones[zone_id]
	var node: FogVolume = info.get("node", null)
	var current_density: float = float(info.get("density", 0.0))
	var current_visible: bool = bool(info.get("visible", false))
	if node != null and is_instance_valid(node):
		current_visible = node.visible
		if node.material is FogMaterial:
			current_density = (node.material as FogMaterial).density
	return {
		"kind": info.get("kind", ""),
		"position": info.get("position", Vector3.ZERO),
		"size": info.get("size", Vector3.ZERO),
		"base_density": float(info.get("base_density", 0.0)),
		"intensity": float(info.get("intensity", 0.0)),
		"density": current_density,
		"visible": current_visible,
	}

func hug_surface(kind: String, center: Vector2, sampler: Callable) -> void:
	if not ZONES.has(kind) or not sampler.is_valid():
		return
	if not is_finite(center.x) or not is_finite(center.y):
		return
	var snapped: Vector2 = Vector2(round(center.x / 2.0) * 2.0, round(center.y / 2.0) * 2.0)
	if _surface_centers.get(kind, Vector2(1.0e30, 1.0e30)) == snapped:
		return
	_surface_centers[kind] = snapped
	var result: Variant = sampler.call(snapped, 90)
	var points: PackedVector3Array = PackedVector3Array()
	if result is Vector3:
		var p: Vector3 = result
		if _is_valid_vec3(p):
			points.append(p)
	elif result is PackedVector3Array:
		points = (result as PackedVector3Array).duplicate()
	elif result is Array:
		for v in result:
			if v is Vector3:
				var q: Vector3 = v
				if _is_valid_vec3(q):
					points.append(q)
	_surface_points[kind] = points
	if not points.is_empty():
		var avg: Vector3 = Vector3.ZERO
		for p in points:
			avg += p
		avg /= float(points.size())
		for zone_id in _zones.keys():
			var info: Dictionary = _zones[zone_id]
			if info.get("kind", "") == kind:
				var node: FogVolume = info.get("node", null)
				if node != null and is_instance_valid(node):
					node.position = avg
				info["position"] = avg

func get_surface_points(kind: String) -> PackedVector3Array:
	if not _surface_points.has(kind):
		return PackedVector3Array()
	return (_surface_points[kind] as PackedVector3Array).duplicate()

func dispose() -> void:
	for zone_id in _zones.keys():
		var info: Dictionary = _zones[zone_id]
		var node: FogVolume = info.get("node", null)
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.free()
	_zones.clear()
	for node in _pool:
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.free()
	_pool.clear()
	_surface_centers.clear()
	_surface_points.clear()
	_ready = false
	_parent = null
