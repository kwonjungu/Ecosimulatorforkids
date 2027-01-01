extends RefCounted

const PRESETS := ["DAWN", "DAY", "DUSK", "NIGHT", "OVERCAST"]
const MINUTES_PER_DAY := 1440.0
const SkyShader := preload("res://render/shaders/sky.gdshader")

static var _shared_cloud_noise_tex: Texture2D = null

static func compute_sun_direction(minute: float) -> Vector3:
	var m: float = fposmod(minute, MINUTES_PER_DAY)
	var day_angle: float = (m / MINUTES_PER_DAY) * TAU - PI * 0.5
	var v: Vector3 = Vector3(cos(day_angle) * 0.85, sin(day_angle), 0.35)
	return v.normalized()

static func compute_blend(minute: float, weather: Dictionary = {}) -> Dictionary:
	if not is_finite(minute):
		minute = 0.0
	var m: float = fposmod(minute, MINUTES_PER_DAY)
	var preset_a: String = "NIGHT"
	var preset_b: String = "NIGHT"
	var blend: float = 0.0
	if m < 270.0:
		preset_a = "NIGHT"
		preset_b = "NIGHT"
		blend = 0.0
	elif m < 360.0:
		preset_a = "NIGHT"
		preset_b = "DAWN"
		blend = (m - 270.0) / 90.0
	elif m < 480.0:
		preset_a = "DAWN"
		preset_b = "DAY"
		blend = (m - 360.0) / 120.0
	elif m < 960.0:
		preset_a = "DAY"
		preset_b = "DAY"
		blend = 0.0
	elif m < 1080.0:
		preset_a = "DAY"
		preset_b = "DUSK"
		blend = (m - 960.0) / 120.0
	elif m < 1200.0:
		preset_a = "DUSK"
		preset_b = "NIGHT"
		blend = (m - 1080.0) / 120.0
	else:
		preset_a = "NIGHT"
		preset_b = "NIGHT"
		blend = 0.0
	blend = clampf(blend, 0.0, 1.0)
	var kind: String = ""
	if weather.has("kind"):
		kind = str(weather["kind"])
	elif weather.has("weather"):
		kind = str(weather["weather"])
	elif weather.has("state"):
		kind = str(weather["state"])
	var overcast_blend: float = 0.0
	match kind:
		"CLEAR":
			overcast_blend = 0.0
		"GUST":
			overcast_blend = 0.25
		"CLOUDY":
			overcast_blend = 0.70
		"FOG":
			overcast_blend = 0.75
		"RAIN":
			overcast_blend = 0.85
		_:
			overcast_blend = 0.0
	overcast_blend = clampf(overcast_blend, 0.0, 1.0)
	var weights: Dictionary = {}
	for p: String in PRESETS:
		weights[p] = 0.0
	if preset_a == preset_b:
		weights[preset_a] = 1.0
	else:
		weights[preset_a] = 1.0 - blend
		weights[preset_b] = blend
	var final_weights: Dictionary = {}
	for p: String in PRESETS:
		final_weights[p] = (1.0 - overcast_blend) * float(weights[p])
	final_weights["OVERCAST"] = float(final_weights["OVERCAST"]) + overcast_blend
	var sun_dir: Vector3 = compute_sun_direction(m)
	var elevation: float = clampf(sun_dir.y, -1.0, 1.0)
	var sun_intensity: float = (pow(maxf(0.0, elevation), 1.2) * 3.0 + maxf(0.0, elevation) * 0.4) * (1.0 - 0.9 * overcast_blend)
	var moon_phase: float = clampf(float(preload("res://world/water.gd").lunar_phase(minute)), 0.0, 1.0)
	if not is_finite(moon_phase):
		moon_phase = 0.0
	var moon_angle: float = TAU * moon_phase
	# 해의 길은 타원(x 0.85)을 정규화한 것이라, 원의 접선이 아니라 실제로 가는 쪽을 쓴다
	var path_dir: Vector3 = Vector3(-0.85 * sun_dir.y, sun_dir.x / 0.85, 0.0)
	var moon_tangent: Vector3 = (path_dir - sun_dir * path_dir.dot(sun_dir)).normalized()
	var moon_dir: Vector3 = (-sun_dir * cos(moon_angle) + moon_tangent * sin(moon_angle)).normalized()
	var moon_fraction: float = clampf((1.0 + cos(moon_angle)) / 2.0, 0.0, 1.0)
	var moon_intensity: float = 1.6 * maxf(0.0, moon_dir.y) * moon_fraction * (1.0 - 0.9 * overcast_blend)
	return {
		"minute_of_day": m,
		"preset_a": preset_a,
		"preset_b": preset_b,
		"blend": blend,
		"overcast_blend": overcast_blend,
		"sun_direction": sun_dir,
		"moon_direction": moon_dir,
		"moon_phase": moon_phase,
		"moon_fraction": moon_fraction,
		"sun_elevation": elevation,
		"sun_intensity": sun_intensity,
		"moon_intensity": moon_intensity,
		"weights": final_weights,
	}

static func _make_shared_cloud_noise_tex() -> Texture2D:
	if _shared_cloud_noise_tex != null:
		return _shared_cloud_noise_tex
	var noise_a: FastNoiseLite = FastNoiseLite.new()
	noise_a.seed = 20240517
	noise_a.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_a.frequency = 1.0 / 128.0
	noise_a.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_a.fractal_octaves = 5
	var noise_b: FastNoiseLite = FastNoiseLite.new()
	noise_b.seed = 987654321
	noise_b.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_b.frequency = 1.0 / 128.0
	noise_b.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_b.fractal_octaves = 5
	var noise_c: FastNoiseLite = FastNoiseLite.new()
	noise_c.seed = 4471
	noise_c.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise_c.frequency = 1.0 / 48.0
	noise_c.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	noise_c.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_c.fractal_octaves = 3
	# 셋째 인자는 invert다. 뒤집기는 아래 255 - 값 한 번만 해야 셀 가운데가 밝은 뭉친 덩이가 된다
	var img_c: Image = noise_c.get_seamless_image(512, 512)
	if img_c.get_format() != Image.FORMAT_L8:
		img_c.convert(Image.FORMAT_L8)
	var data_c: PackedByteArray = img_c.get_data()
	var img_a: Image = noise_a.get_seamless_image(512, 512)
	if img_a.get_format() != Image.FORMAT_L8:
		img_a.convert(Image.FORMAT_L8)
	var img_b: Image = noise_b.get_seamless_image(512, 512)
	if img_b.get_format() != Image.FORMAT_L8:
		img_b.convert(Image.FORMAT_L8)
	# 알파: 넓은 무리 무늬. 큰 구름이 모이는 곳과 빈 하늘을 나눈다
	var noise_d: FastNoiseLite = FastNoiseLite.new()
	noise_d.seed = 7719
	noise_d.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise_d.frequency = 1.0 / 220.0
	noise_d.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise_d.fractal_octaves = 2
	var img_d: Image = noise_d.get_seamless_image(512, 512)
	if img_d.get_format() != Image.FORMAT_L8:
		img_d.convert(Image.FORMAT_L8)
	var data_d: PackedByteArray = img_d.get_data()
	var data_a: PackedByteArray = img_a.get_data()
	var data_b: PackedByteArray = img_b.get_data()
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(512 * 512 * 4)
	for i: int in range(512 * 512):
		var va: int = data_a[i]
		var vb: int = data_b[i]
		bytes[i * 4] = va
		bytes[i * 4 + 1] = vb
		bytes[i * 4 + 2] = 255 - int(data_c[i])
		bytes[i * 4 + 3] = data_d[i]
	var img: Image = Image.create_from_data(512, 512, false, Image.FORMAT_RGBA8, bytes)
	img.generate_mipmaps()
	var tex: Texture2D = ImageTexture.create_from_image(img)
	_shared_cloud_noise_tex = tex
	return tex

static func horizon_color(preset: String) -> Color:
	match preset:
		"DAWN":
			return Color(0.92, 0.62, 0.42)
		"DUSK":
			return Color(0.88, 0.50, 0.34)
		"NIGHT":
			return Color(0.06, 0.10, 0.22)
		"OVERCAST":
			return Color(0.62, 0.66, 0.72)
	return Color(0.46, 0.72, 0.96)

static func make_material(textures: Dictionary = {}) -> ShaderMaterial:
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = SkyShader
	apply_to_material(mat, compute_blend(720.0, {}), textures, 0.0, Vector2(1.0, 0.25), 0.25)
	return mat

static func apply_to_material(mat: ShaderMaterial, blend_state: Dictionary, textures: Dictionary = {}, time_sec: float = 0.0, wind_dir: Vector2 = Vector2(1.0, 0.25), wind_strength: float = 0.25) -> void:
	if mat == null:
		return
	var blend: float = 0.0
	if blend_state.has("blend"):
		blend = float(blend_state["blend"])
	var overcast: float = 0.0
	if blend_state.has("overcast_blend"):
		overcast = float(blend_state["overcast_blend"])
	var sun_dir: Vector3 = Vector3(0.0, 0.94, 0.33)
	if blend_state.has("sun_direction"):
		sun_dir = blend_state["sun_direction"] as Vector3
	var moon_dir: Vector3 = -sun_dir
	if blend_state.has("moon_direction"):
		moon_dir = blend_state["moon_direction"] as Vector3
	var sun_intensity: float = 1.0
	if blend_state.has("sun_intensity"):
		sun_intensity = float(blend_state["sun_intensity"])
	var moon_intensity: float = 0.0
	if blend_state.has("moon_intensity"):
		moon_intensity = float(blend_state["moon_intensity"])
	var preset_a: String = "DAY"
	if blend_state.has("preset_a"):
		preset_a = str(blend_state["preset_a"])
	var preset_b: String = preset_a
	if blend_state.has("preset_b"):
		preset_b = str(blend_state["preset_b"])
	var top_a: Color = Color(0.08, 0.36, 0.86)
	var horizon_a: Color = Color(0.46, 0.72, 0.96)
	match preset_a:
		"DAWN":
			top_a = Color(0.16, 0.30, 0.62)
			horizon_a = Color(0.92, 0.62, 0.42)
		"DUSK":
			top_a = Color(0.14, 0.22, 0.52)
			horizon_a = Color(0.88, 0.50, 0.34)
		"NIGHT":
			top_a = Color(0.02, 0.04, 0.12)
			horizon_a = Color(0.06, 0.10, 0.22)
		"OVERCAST":
			top_a = Color(0.42, 0.48, 0.56)
			horizon_a = Color(0.62, 0.66, 0.72)
		_:
			top_a = Color(0.08, 0.36, 0.86)
			horizon_a = Color(0.46, 0.72, 0.96)
	var top_b: Color = Color(0.08, 0.36, 0.86)
	var horizon_b: Color = Color(0.46, 0.72, 0.96)
	match preset_b:
		"DAWN":
			top_b = Color(0.16, 0.30, 0.62)
			horizon_b = Color(0.92, 0.62, 0.42)
		"DUSK":
			top_b = Color(0.14, 0.22, 0.52)
			horizon_b = Color(0.88, 0.50, 0.34)
		"NIGHT":
			top_b = Color(0.02, 0.04, 0.12)
			horizon_b = Color(0.06, 0.10, 0.22)
		"OVERCAST":
			top_b = Color(0.42, 0.48, 0.56)
			horizon_b = Color(0.62, 0.66, 0.72)
		_:
			top_b = Color(0.08, 0.36, 0.86)
			horizon_b = Color(0.46, 0.72, 0.96)
	var norm_wind: Vector2 = Vector2.RIGHT
	if wind_dir != Vector2.ZERO:
		norm_wind = wind_dir.normalized()
	var tex_a: Texture2D = null
	for key: String in ["sky_tex_a", "a", "tex_a", "preset_a", "DAWN", "DAY"]:
		if textures.has(key) and textures[key] is Texture2D:
			tex_a = textures[key] as Texture2D
			break
	var tex_b: Texture2D = null
	for key: String in ["sky_tex_b", "b", "tex_b", "preset_b"]:
		if textures.has(key) and textures[key] is Texture2D:
			tex_b = textures[key] as Texture2D
			break
	var tex_overcast: Texture2D = null
	for key: String in ["sky_tex_overcast", "overcast", "tex_overcast", "OVERCAST"]:
		if textures.has(key) and textures[key] is Texture2D:
			tex_overcast = textures[key] as Texture2D
			break
	var found_a: bool = tex_a != null
	var found_b: bool = tex_b != null
	var found_overcast: bool = tex_overcast != null
	var overcast_needed: bool = clampf(overcast, 0.0, 1.0) > 0.0
	var use_textures_value: float = 1.0 if found_a and found_b and (not overcast_needed or found_overcast) else 0.0
	mat.set_shader_parameter("sky_tex_a", null)
	mat.set_shader_parameter("sky_tex_b", null)
	mat.set_shader_parameter("sky_tex_overcast", null)
	if tex_a != null:
		mat.set_shader_parameter("sky_tex_a", tex_a)
	if tex_b != null:
		mat.set_shader_parameter("sky_tex_b", tex_b)
	if tex_overcast != null:
		mat.set_shader_parameter("sky_tex_overcast", tex_overcast)
	mat.set_shader_parameter("blend", clampf(blend, 0.0, 1.0))
	mat.set_shader_parameter("overcast_blend", clampf(overcast, 0.0, 1.0))
	mat.set_shader_parameter("sun_direction", sun_dir)
	mat.set_shader_parameter("moon_direction", moon_dir)
	mat.set_shader_parameter("sun_intensity", maxf(0.0, sun_intensity))
	mat.set_shader_parameter("moon_intensity", maxf(0.0, moon_intensity))
	mat.set_shader_parameter("time_sec", time_sec)
	var minute_of_day: float = 0.0
	if blend_state.has("minute_of_day"):
		var raw_minute: float = float(blend_state["minute_of_day"])
		minute_of_day = fposmod(raw_minute, 1440.0) if is_finite(raw_minute) else 0.0
	mat.set_shader_parameter("minute_of_day", minute_of_day)
	mat.set_shader_parameter("wind_dir", norm_wind)
	mat.set_shader_parameter("wind_strength", clampf(wind_strength, 0.0, 1.5))
	mat.set_shader_parameter("fallback_top_a", top_a)
	mat.set_shader_parameter("fallback_horizon_a", horizon_a)
	mat.set_shader_parameter("fallback_top_b", top_b)
	mat.set_shader_parameter("fallback_horizon_b", horizon_b)
	mat.set_shader_parameter("cloud_coverage", lerpf(0.28, 0.82, clampf(overcast, 0.0, 1.0)))
	var cloud_found: bool = false
	for key: String in ["cloud_noise_tex", "cloud_noise", "noise", "cloud"]:
		if textures.has(key) and textures[key] is Texture2D:
			mat.set_shader_parameter("cloud_noise_tex", textures[key] as Texture2D)
			cloud_found = true
			break
	if not cloud_found:
		mat.set_shader_parameter("cloud_noise_tex", _make_shared_cloud_noise_tex())
	mat.set_shader_parameter("use_textures", use_textures_value)

