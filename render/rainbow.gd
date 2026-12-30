# file: render/rainbow.gd
extends RefCounted

const SkyLib := preload("res://render/sky.gd")

const SEGMENTS: int = 48
const BAND_COUNT: int = 7
const OUTER_RADIUS: float = 104.0
const BAND_WIDTH: float = 2.0
const GROUND_LIFT: float = 2.0
const BAND_COLORS: Array[Color] = [
	Color(0.95, 0.20, 0.15, 0.65),
	Color(1.00, 0.55, 0.12, 0.65),
	Color(1.00, 0.90, 0.25, 0.65),
	Color(0.25, 0.85, 0.35, 0.65),
	Color(0.20, 0.55, 0.95, 0.65),
	Color(0.30, 0.28, 0.78, 0.65),
	Color(0.62, 0.32, 0.88, 0.65),
]

const LEGACY_DISTANCE: float = 650.0
const LEGACY_INNER: float = 615.0
const LEGACY_OUTER: float = 650.0
const LEGACY_SEGMENTS: int = 96
const LEGACY_BANDS: Array[Color] = [
	Color(0.95, 0.18, 0.16),
	Color(1.0, 0.55, 0.12),
	Color(1.0, 0.92, 0.25),
	Color(0.28, 0.82, 0.32),
	Color(0.20, 0.48, 0.95),
	Color(0.52, 0.22, 0.82),
]


func tick(host: Variant) -> Dictionary:
	if host == null or not (host is Node3D) or not is_instance_valid(host):
		return {"ok": false}
	var sim: Variant = host.get("_sim")
	var player: Variant = host.get("_player")
	if not _has_method(sim, "get_weather"):
		return {"ok": false}
	if player == null or not (player is Node3D) or not is_instance_valid(player):
		return {"ok": false}
	var world: Variant = host.get("_world")
	if _has_method(world, "height_at"):
		return _tick_world(host as Node3D, sim, player as Node3D, world)
	if _has_method(sim, "get_total_minutes"):
		var camera: Camera3D = (player as Node3D).get_node_or_null("SpringArm3D/Camera3D") as Camera3D
		if camera != null:
			return _tick_legacy(host as Node3D, sim, camera)
	return {"ok": false}


func _tick_world(host: Node3D, sim: Variant, player: Node3D, world: Variant) -> Dictionary:
	var visible_now: bool = false
	var weather_value: Variant = sim.get_weather()
	if weather_value is Dictionary:
		var weather: Dictionary = weather_value
		var kind_value: Variant = weather.get("kind", "")
		var kind: String = kind_value if kind_value is String else ""
		var since: float = -1.0
		var since_value: Variant = weather.get("minutes_since_rain", -1)
		if since_value is int or since_value is float:
			var since_number: float = float(since_value)
			if is_finite(since_number):
				since = since_number
		if kind == "CLEAR" and since >= 0.0 and since <= 25.0:
			visible_now = true
			if _has_method(sim, "get_total_minutes"):
				var sun: Vector3 = SkyLib.compute_sun_direction(float(sim.get_total_minutes()))
				visible_now = sun.y >= 0.03 and sun.y <= 0.55
	var node: Node3D = _ensure_node(host)
	var p: Vector3 = player.position
	var y: float = p.y
	var ground_value: Variant = world.height_at(Vector2(p.x, p.z))
	if (ground_value is int or ground_value is float) and is_finite(float(ground_value)):
		y = float(ground_value) + GROUND_LIFT
	node.position = Vector3(p.x, y, p.z)
	node.rotation = Vector3.ZERO
	node.visible = visible_now
	return {"ok": true, "visible": visible_now}


func _tick_legacy(host: Node3D, sim: Variant, camera: Camera3D) -> Dictionary:
	var weather_value: Variant = sim.get_weather()
	var weather: Dictionary = weather_value if weather_value is Dictionary else {}
	var kind: String = str(weather.get("kind", ""))
	var since_value: Variant = weather.get("minutes_since_rain", -1)
	var since: float = float(since_value) if (since_value is int or since_value is float) else -1.0
	var sun: Vector3 = SkyLib.compute_sun_direction(float(posmod(int(sim.get_total_minutes()), 1440)))
	var alpha: float = 0.0
	if (kind == "CLEAR" or kind == "CLOUDY") and since >= 0.0 and since <= 25.0 and sun.y >= 0.03 and sun.y <= 0.55:
		alpha = 0.35 * clampf(minf(since / 3.0, (25.0 - since) / 10.0), 0.0, 1.0)
	var node: MeshInstance3D = host.get_node_or_null("Rainbow") as MeshInstance3D
	if alpha <= 0.0:
		if node != null:
			node.visible = false
		return {"ok": true, "visible": false, "alpha": 0.0}
	if node == null:
		node = _build_legacy()
		host.add_child(node)
	var up: Vector3 = (Vector3.UP - sun * sun.y).normalized()
	var origin: Vector3 = camera.global_position - sun * LEGACY_DISTANCE
	node.global_transform = Transform3D(Basis(up.cross(sun).normalized(), up, sun), origin)
	var mat: StandardMaterial3D = node.material_override as StandardMaterial3D
	if mat != null:
		mat.albedo_color = Color(1.0, 1.0, 1.0, alpha)
	node.visible = true
	return {"ok": true, "visible": true, "alpha": alpha}


func _has_method(target: Variant, method_name: String) -> bool:
	if target == null or not (target is Object) or not is_instance_valid(target):
		return false
	return (target as Object).has_method(method_name)


func _ensure_node(host: Node3D) -> Node3D:
	if host.has_meta("rainbow"):
		var existing: Variant = host.get_meta("rainbow")
		if is_instance_valid(existing) and existing is Node3D:
			return existing as Node3D
	var created: Node3D = _create_node()
	host.add_child(created)
	host.set_meta("rainbow", created)
	return created


func _create_node() -> Node3D:
	var rainbow: Node3D = Node3D.new()
	rainbow.name = "Rainbow"
	var arc: MeshInstance3D = MeshInstance3D.new()
	arc.name = "Arc"
	var mesh: ArrayMesh = _build_mesh()
	arc.mesh = mesh
	arc.material_override = mesh.surface_get_material(0)
	arc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rainbow.add_child(arc)
	return rainbow


func _build_mesh() -> ArrayMesh:
	var vertices: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	for band: int in range(BAND_COUNT):
		var outer: float = OUTER_RADIUS - BAND_WIDTH * float(band)
		var inner: float = outer - BAND_WIDTH
		var color: Color = BAND_COLORS[band]
		for i: int in range(SEGMENTS):
			var a0: float = PI * float(i) / float(SEGMENTS)
			var a1: float = PI * float(i + 1) / float(SEGMENTS)
			var d0: Vector3 = Vector3(cos(a0), sin(a0), 0.0)
			var d1: Vector3 = Vector3(cos(a1), sin(a1), 0.0)
			vertices.append(d0 * inner)
			colors.append(color)
			vertices.append(d0 * outer)
			colors.append(color)
			vertices.append(d1 * outer)
			colors.append(color)
			vertices.append(d0 * inner)
			colors.append(color)
			vertices.append(d1 * outer)
			colors.append(color)
			vertices.append(d1 * inner)
			colors.append(color)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.surface_set_material(0, material)
	return mesh


func _build_legacy() -> MeshInstance3D:
	var vertices: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var width: float = (LEGACY_OUTER - LEGACY_INNER) / float(LEGACY_BANDS.size())
	for band: int in range(LEGACY_BANDS.size()):
		var r1: float = LEGACY_OUTER - width * float(band)
		var r0: float = r1 - width
		var band_color: Color = LEGACY_BANDS[band]
		for i: int in range(LEGACY_SEGMENTS):
			var a0: float = PI * float(i) / float(LEGACY_SEGMENTS)
			var a1: float = PI * float(i + 1) / float(LEGACY_SEGMENTS)
			var d0: Vector3 = Vector3(cos(a0), sin(a0), 0.0)
			var d1: Vector3 = Vector3(cos(a1), sin(a1), 0.0)
			for v: Vector3 in [d0 * r0, d0 * r1, d1 * r1, d0 * r0, d1 * r1, d1 * r0]:
				vertices.append(v)
				colors.append(band_color)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.vertex_color_use_as_albedo = true
	material.disable_fog = true
	var node: MeshInstance3D = MeshInstance3D.new()
	node.name = "Rainbow"
	node.mesh = mesh
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node
