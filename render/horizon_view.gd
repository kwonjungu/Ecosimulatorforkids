# file: render/horizon_view.gd
extends RefCounted

const FarSeaShader := preload("res://render/shaders/far_sea.gdshader")
const WaterView := preload("res://render/water_view.gd")
const Water := preload("res://world/water.gd")
const SkyLib := preload("res://render/sky.gd")
const Region := preload("res://world/region.gd")

const SECTORS := 64
const SEA_RADII := [200.0, 360.0, 560.0, 1000.0, 1800.0, 2700.0, 3500.0]
const SEA_HEIGHTS := [-0.12, -0.04, 0.0, 0.0, 0.0, 0.0, 0.0]
const ISLAND_ANGLES := [0.62, 2.72, 4.68]
const ISLAND_DISTS := [1900.0, 2150.0, 1980.0]
const ISLAND_RADII := [250.0, 280.0, 220.0]
const ISLAND_HEIGHTS := [115.0, 135.0, 95.0]

var _root: Node3D = null
var _far_sea: MeshInstance3D = null
var _skirt: MeshInstance3D = null
var _sea_material: ShaderMaterial = null
var _island_material: StandardMaterial3D = null


static func _finite_float(value: Variant, fallback: float) -> float:
	var f: float = fallback
	if value is int:
		f = float(value)
	elif value is float:
		f = float(value)
	return f if is_finite(f) else fallback


## 흐림, 안개, 비 때의 안개색. 해가 진 뒤에는 하늘 셰이더의 구름층(선형 (0.55,0.57,0.61) x night_dim 0.008)과 같게, 해가 떠 있으면 예전 회색
static func overcast_gray(elevation: float) -> Color:
	var day := Color(0.55, 0.57, 0.61)
	var deck: Color = day.srgb_to_linear()
	var night: Color = Color(deck.r * 0.008, deck.g * 0.008, deck.b * 0.008).linear_to_srgb()
	return night.lerp(day, smoothstep(-0.30, 0.0, elevation))

## 밤에는 맑은 밤의 푸른 지평선색이 남지 않게 회색 몫을 더 준다
static func overcast_weight(overcast: float, elevation: float) -> float:
	return clampf(overcast * lerpf(1.18, 0.85, smoothstep(-0.30, 0.0, elevation)), 0.0, 1.0)

## 하늘과 안개가 쓰는 표를 그대로 쓴다. 따로 적어 두었더니 낮 수평선에 옅은 줄이 남았다(01-01)
static func _preset_color(preset: String) -> Color:
	return SkyLib.horizon_color(preset)


static func compute_horizon_fog(minute: float, weather: Dictionary, sky_blend: Dictionary) -> Dictionary:
	var _m: float = _finite_float(minute, 720.0)
	var kind: String = "CLEAR"
	var kind_v: Variant = weather.get("kind", "CLEAR")
	if kind_v is String:
		kind = kind_v
	var blend: float = clampf(_finite_float(sky_blend.get("blend", 0.5), 0.5), 0.0, 1.0)
	var overcast: float = clampf(_finite_float(sky_blend.get("overcast_blend", 0.0), 0.0), 0.0, 1.0)
	var elevation: float = _finite_float(sky_blend.get("sun_elevation", 0.0), 0.0)
	var preset_a: String = "DAY"
	var preset_b: String = "DAY"
	var pa: Variant = sky_blend.get("preset_a", "DAY")
	var pb: Variant = sky_blend.get("preset_b", "DAY")
	if pa is String:
		preset_a = pa
	if pb is String:
		preset_b = pb
	var day_factor: float = smoothstep(-0.15, 0.25, elevation)
	var color: Color = _preset_color(preset_a).lerp(_preset_color(preset_b), blend)
	# 흐린 안개색은 scenes/main_sky.gd 의 안개와 같은 식으로 낸다. 다르면 해 질 녘 수평선에 이음매가 보인다
	color = dusk_fog(color, elevation, 0.0).lerp(overcast_gray(elevation), overcast_weight(overcast, elevation))  # 맑은 색에만 얹고 흐림은 그 뒤에 섞는다
	var energy: float = lerpf(lerpf(0.55, 0.80, day_factor), 0.88, overcast)
	var depth_begin: float = lerpf(140.0, 45.0, overcast)
	if kind == "FOG":
		depth_begin = minf(depth_begin, 25.0)
	var depth_end: float = lerpf(2600.0, 900.0, overcast)
	if kind == "FOG":
		depth_end = minf(depth_end, 420.0)
	elif kind == "RAIN":
		depth_end = minf(depth_end, 780.0)
	var visibility: float = _finite_float(weather.get("visibility_m"), NAN)
	if kind == "FOG" and is_finite(visibility):
		depth_end = clampf(visibility, 100.0, 800.0)
		depth_begin = minf(depth_end * 0.1, 25.0)
	var aerial: float = lerpf(0.65, 0.25, overcast)
	if kind == "FOG":
		aerial = 0.20
	var sky_affect: float = lerpf(0.14, 0.72, overcast)
	if kind == "FOG":
		sky_affect = 0.80
	return {
		"color": color,
		"energy": energy,
		"depth_begin": depth_begin,
		"depth_end": depth_end,
		"depth_curve": 1.0,
		"density": lerpf(0.95, 1.0, overcast),
		"aerial_perspective": aerial,
		"sky_affect": sky_affect,
	}

const FarBirds := preload("res://render/far_birds.gd")

var _birds: RefCounted = null

func _make_mesh(verts: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, indices: PackedInt32Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _far_sea_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for ring: int in range(SEA_RADII.size()):
		var radius: float = SEA_RADII[ring]
		var y: float = SEA_HEIGHTS[ring]
		for sector: int in range(SECTORS):
			var angle: float = TAU * float(sector) / float(SECTORS)
			verts.append(Vector3(cos(angle) * radius, y, sin(angle) * radius))
			normals.append(Vector3.UP)
			colors.append(Color(1.0, 1.0, 1.0, 0.0))
	for ring: int in range(SEA_RADII.size() - 1):
		for sector: int in range(SECTORS):
			var nxt: int = (sector + 1) % SECTORS
			var a: int = ring * SECTORS + sector
			var b: int = ring * SECTORS + nxt
			var c: int = (ring + 1) * SECTORS + sector
			var d: int = (ring + 1) * SECTORS + nxt
			indices.append_array([a, b, d, a, d, c])
	return _make_mesh(verts, normals, colors, indices)


func _skirt_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for sector: int in range(SECTORS):
		var angle: float = TAU * float(sector) / float(SECTORS)
		var radial: Vector3 = Vector3(cos(angle), 0.0, sin(angle))
		verts.append(radial * 3500.0)
		normals.append(radial)
		colors.append(Color(1.0, 0.0, 1.0, 1.0))
		verts.append(Vector3(radial.x * 3500.0, 1.0, radial.z * 3500.0))
		normals.append(radial)
		colors.append(Color(1.0, 1.0, 1.0, 1.0))
	for sector: int in range(SECTORS):
		var nxt: int = (sector + 1) % SECTORS
		var b0: int = sector * 2
		var t0: int = sector * 2 + 1
		var b1: int = nxt * 2
		var t1: int = nxt * 2 + 1
		indices.append_array([b0, t1, b1, b0, t0, t1])
	return _make_mesh(verts, normals, colors, indices)


func _island_height(r_frac: float, angle: float, island_index: int) -> float:
	var max_h: float = ISLAND_HEIGHTS[island_index]
	if r_frac <= 0.0:
		return max_h * 0.98
	var ridge: float = 0.0
	for k: int in range(3):
		var peak_angle: float = float(island_index) * 1.31 + float(k) * 2.1
		var diff: float = wrapf(angle - peak_angle, -PI, PI)
		var radial_center: float = 0.30 + float(k) * 0.12
		ridge += exp(-(diff * diff) / (2.0 * 0.60 * 0.60) - ((r_frac - radial_center) * (r_frac - radial_center)) / (2.0 * 0.18 * 0.18))
	var h: float = (1.0 - pow(r_frac, 1.2)) * max_h * (0.55 + 0.30 * ridge)
	if r_frac >= 0.85:
		var t: float = (r_frac - 0.85) / 0.15
		h = lerpf(h, -8.0, t)
	return h


func _island_mesh(island_index: int) -> ArrayMesh:
	var base_radius: float = ISLAND_RADII[island_index]
	var max_h: float = ISLAND_HEIGHTS[island_index]
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for ring: int in range(8):
		var r_frac: float = float(ring) / 7.0
		for sector: int in range(32):
			var angle: float = TAU * float(sector) / 32.0
			var distort: float = 1.0 + 0.18 * sin(3.0 * angle + float(island_index) * 1.7) + 0.12 * cos(5.0 * angle + float(island_index)) + 0.07 * sin(8.0 * angle)
			var radius: float = base_radius * r_frac * distort
			var y: float = _island_height(r_frac, angle, island_index)
			verts.append(Vector3(cos(angle) * radius, y, sin(angle) * radius))
			var c: Color = Color(0.66, 0.58, 0.42).lerp(Color(0.18, 0.32, 0.20), clampf((y - 2.0) / 3.0, 0.0, 1.0))
			c = c.lerp(Color(0.46, 0.44, 0.42), clampf((y - max_h * 0.55) / 3.0, 0.0, 1.0))
			var jitter: float = fposmod(sin(float(ring) * 12.9898 + float(sector) * 78.233 + float(island_index) * 37.719) * 43758.5453, 1.0) * 0.12 - 0.06
			c = Color(c.r + jitter, c.g + jitter, c.b + jitter)
			colors.append(c)
	for ring: int in range(7):
		for sector: int in range(32):
			var nxt: int = (sector + 1) % 32
			var a: int = ring * 32 + sector
			var b: int = ring * 32 + nxt
			var c: int = (ring + 1) * 32 + sector
			var d: int = (ring + 1) * 32 + nxt
			indices.append_array([a, b, d, a, d, c])
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	for i: int in range(verts.size()):
		normals[i] = Vector3.UP
	var acc: Array = []
	acc.resize(verts.size())
	for i: int in range(verts.size()):
		acc[i] = Vector3.ZERO
	for tri: int in range(0, indices.size(), 3):
		var a: int = indices[tri]
		var b: int = indices[tri + 1]
		var c: int = indices[tri + 2]
		var n: Vector3 = (verts[b] - verts[a]).cross(verts[c] - verts[a])
		acc[a] = (acc[a] as Vector3) + n
		acc[b] = (acc[b] as Vector3) + n
		acc[c] = (acc[c] as Vector3) + n
	for i: int in range(verts.size()):
		var n: Vector3 = acc[i] as Vector3
		normals[i] = n.normalized() if n.length_squared() > 0.000001 else Vector3.UP
	return _make_mesh(verts, normals, colors, indices)

func setup(parent: Node3D, textures: Dictionary, seed_value: int = 2026) -> Dictionary:
	if parent == null or textures.is_empty():
		return {"ok": false}
	var tex_a: Variant = textures.get("wave_normal_a", null)
	var tex_b: Variant = textures.get("wave_normal_b", null)
	if not (tex_a is Texture2D) or not (tex_b is Texture2D):
		return {"ok": false}
	if is_instance_valid(_root):
		clear()
	_root = Node3D.new()
	_root.name = "HorizonRoot"
	parent.add_child(_root)
	_sea_material = ShaderMaterial.new()
	_sea_material.shader = FarSeaShader
	_sea_material.set_shader_parameter("wave_normal_a", tex_a)
	_sea_material.set_shader_parameter("wave_normal_b", tex_b)
	_far_sea = MeshInstance3D.new()
	_far_sea.name = "FarSea"
	_far_sea.mesh = _far_sea_mesh()
	_far_sea.material_override = _sea_material
	_far_sea.layers = 1 << 19
	_far_sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(_far_sea)
	_skirt = MeshInstance3D.new()
	_skirt.name = "HorizonSkirt"
	_skirt.visible = false # 하늘 셰이더가 수평선 아래까지 같은 색이라, 빛받은 치마는 밝은 띠만 만든다
	_skirt.mesh = _skirt_mesh()
	_skirt.material_override = _sea_material
	_skirt.layers = 1 << 19
	_skirt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(_skirt)
	_island_material = StandardMaterial3D.new()
	_island_material.vertex_color_use_as_albedo = true
	_island_material.vertex_color_is_srgb = true
	_island_material.roughness = 0.96
	_island_material.metallic = 0.0
	_island_material.albedo_color = Color(0.68, 0.74, 0.80)
	var angle_offset: float = fposmod(float(seed_value) * 0.6180339, TAU)
	for i: int in range(3):
		var inst := MeshInstance3D.new()
		inst.name = "DistantIsland_%d" % i
		inst.mesh = _island_mesh(i)
		inst.material_override = _island_material
		inst.layers = 1
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var angle: float = ISLAND_ANGLES[i] + angle_offset
		inst.position = Vector3(cos(angle) * ISLAND_DISTS[i], 0.0, sin(angle) * ISLAND_DISTS[i])
		_root.add_child(inst)
	_birds = FarBirds.new()
	_birds.call("build", _root, seed_value)
	update(Vector3(0.0, 2.0, 0.0), 720.0, {}, {}, 0.0)
	return {"ok": true, "root": _root, "islands": 3, "sea_radius": 3500.0}

## 해 진 뒤의 안개색은 하늘 셰이더(dusk_warm)의 지평선과 같은 살구색이다. 다르면 가장 먼 바다(안개 95%)가 수평선에 띠를 긋는다
static var fog_toward := 1.0  # 눈길이 해 진 쪽을 향하는 정도(main_sky 가 정한다). 반대쪽 안개는 푸른 땅 그림자 색이다

static func dusk_fog(color: Color, elevation: float, overcast: float, toward: float = -1.0) -> Color:
	var side: float = fog_toward if toward < 0.0 else toward
	var weight: float = (1.0 - smoothstep(-0.03, 0.02, elevation)) * smoothstep(-0.45, -0.30, elevation) * (1.0 - smoothstep(0.2, 0.75, overcast)) * 0.85
	var bright: float = lerpf(0.09, 1.0, smoothstep(-0.30, -0.04, elevation))
	var sunny: Color = color.lerp(Color(0.58 * bright, 0.33 * bright, 0.21 * bright).linear_to_srgb(), weight)
	var dim: float = lerpf(0.25, 1.0, smoothstep(-0.30, -0.02, elevation))
	var away_weight: float = (1.0 - smoothstep(-0.03, 0.02, elevation)) * smoothstep(-0.70, -0.50, elevation) * (1.0 - smoothstep(0.2, 0.75, overcast)) * 0.92
	var away: Color = color.lerp(Color(0.12 * dim, 0.14 * dim, 0.23 * dim).linear_to_srgb(), away_weight)
	return away.lerp(sunny, side)

var _tint_from: Array = [Color(), 0.0, 0.0]  # [맑은 지평선색, 해 높이, 흐림]

## 눈길이 바뀌면 먼 바다와 먼 섬 색만 다시 칠한다(할당 없음)
func tint() -> void:
	if not is_instance_valid(_root):
		return
	var elevation: float = _tint_from[1]
	var color: Color = dusk_fog(_tint_from[0], elevation, 0.0).lerp(overcast_gray(elevation), overcast_weight(_tint_from[2], elevation))
	_sea_material.set_shader_parameter("horizon_color", color)
	_island_material.albedo_color = Color(0.68, 0.74, 0.80).lerp(color, 0.45)

func update(cam_pos: Vector3, minute: float, weather: Dictionary, sky_blend: Dictionary, time_sec: float = 0.0) -> Dictionary:
	if not is_instance_valid(_root) or not cam_pos.is_finite() or not is_finite(minute):
		return {"ok": false}
	if _far_sea.visible == Region.here:  # 뭍 안쪽 동네에는 먼 바다도 먼 섬도 없다
		_far_sea.visible = not Region.here
		for child: Node in _root.get_children():
			if String(child.name).begins_with("DistantIsland"):
				(child as Node3D).visible = not Region.here
	var tide_y: float = Water.tide_height(int(minute))
	_far_sea.position = Vector3(cam_pos.x, tide_y, cam_pos.z)
	var skirt_h: float = maxf(6.0, cam_pos.y - tide_y + 8.0)
	_skirt.position = Vector3(cam_pos.x, tide_y - 0.5, cam_pos.z)
	_skirt.scale = Vector3(1.0, skirt_h, 1.0)
	var fog: Dictionary = compute_horizon_fog(minute, weather, sky_blend)
	var wind_mps: float = _finite_float(weather.get("wind_mps", 0.0), 0.0)
	var wind_len: float = clampf(wind_mps / 10.0, 0.0, 1.5)
	var wind_dir: Vector2 = Vector2(1.0, 0.3)
	var wind_dir_value: Variant = weather.get("wind_dir", Vector2(1.0, 0.3))
	if wind_dir_value is Vector2:
		var wind_candidate: Vector2 = wind_dir_value
		if wind_candidate.is_finite() and wind_candidate.length_squared() > 0.0:
			wind_dir = wind_candidate
	var wind_vec: Vector2 = wind_dir.normalized() * wind_len
	var wp: Dictionary = WaterView.compute_shader_params(int(minute), weather, wind_vec, null, 0.0, time_sec)
	var deep: Variant = wp.get("deep_color", Color(0.05, 0.25, 0.45))
	if not (deep is Color):
		deep = Color(0.05, 0.25, 0.45)
	var shown_end: float = float(get_meta("shown_end", NAN))  # 안개와 같은 빠르기로 옮겨 가는 끝거리
	var depth_end: float = shown_end if is_finite(shown_end) else _finite_float(fog.get("depth_end", 2600.0), 2600.0)
	var base_a: Color = _preset_color(str(sky_blend.get("preset_a", "DAY")))
	_tint_from[0] = base_a.lerp(_preset_color(str(sky_blend.get("preset_b", "DAY"))), clampf(_finite_float(sky_blend.get("blend", 0.5), 0.5), 0.0, 1.0))
	_tint_from[1] = _finite_float(sky_blend.get("sun_elevation", 0.0), 0.0)
	_tint_from[2] = clampf(_finite_float(sky_blend.get("overcast_blend", 0.0), 0.0), 0.0, 1.0)
	_sea_material.set_shader_parameter("time_sec", time_sec)
	_sea_material.set_shader_parameter("cam_xz", Vector2(cam_pos.x, cam_pos.z))
	_sea_material.set_shader_parameter("horizon_color", fog["color"])
	var sun_up: float = _finite_float(sky_blend.get("sun_elevation", 0.0), 0.0)
	_sea_material.set_shader_parameter("dusk_mirror", (1.0 - smoothstep(0.02, 0.2, sun_up)) * smoothstep(-0.45, -0.40, sun_up) * (1.0 - clampf(_finite_float(sky_blend.get("overcast_blend", 0.0), 0.0), 0.0, 1.0)))
	_sea_material.set_shader_parameter("deep_color", deep)
	_sea_material.set_shader_parameter("wind_dir_a", wp.get("wind_dir_a", Vector2(1.0, 0.3)))
	_sea_material.set_shader_parameter("wind_dir_b", wp.get("wind_dir_b", Vector2(0.3, 1.0)))
	_sea_material.set_shader_parameter("wave_speed_a", _finite_float(wp.get("wave_speed_a", 1.0), 1.0))
	_sea_material.set_shader_parameter("wave_speed_b", _finite_float(wp.get("wave_speed_b", 1.0), 1.0))
	_sea_material.set_shader_parameter("wave_strength", _finite_float(wp.get("wave_strength", 0.5), 0.5))
	_sea_material.set_shader_parameter("fade_start_m", maxf(400.0, depth_end * 0.45))
	_sea_material.set_shader_parameter("fade_end_m", minf(3400.0, maxf(1000.0, depth_end * 1.15)))
	_island_material.albedo_color = Color(0.68, 0.74, 0.80).lerp(fog["color"] as Color, 0.45)
	if _birds != null and is_instance_valid(_birds) and _birds.has_method("set_minute"):
		_birds.call("set_minute", minute)
		var host: Node = _root.get_parent()
		var world: Variant = host.get("_world") if host != null else null
		if world != null and world.has_method("height_at"):
			_birds.call("to_coast", cam_pos, Callable(world, "height_at"))
	return {"ok": true, "tide_y": tide_y, "skirt_height": skirt_h, "horizon_color": fog["color"]}

func get_root() -> Node3D:
	return _root if is_instance_valid(_root) else null


func clear() -> void:
	if _birds != null and is_instance_valid(_birds) and _birds.has_method("clear"):
		_birds.call("clear")
	if is_instance_valid(_root):
		var parent: Node = _root.get_parent()
		if parent != null:
			parent.remove_child(_root)
		_root.free()
	_root = null
	_far_sea = null
	_skirt = null
	_sea_material = null
	_island_material = null
	_birds = null

