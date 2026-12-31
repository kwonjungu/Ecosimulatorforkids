# file: scenes/main_sky.gd
# move_out.py가 원래 함수를 글자 그대로 옮겼다. host는 부른 장면이다.
extends RefCounted

const SkyLib = preload("res://render/sky.gd")
const PostGrade = preload("res://render/post_grade.gd")


const HorizonView := preload("res://render/horizon_view.gd")

const WaterView := preload("res://render/water_view.gd")
const TerrainMesh := preload("res://render/terrain_mesh.gd")

func _make_environment(host: Variant) -> void:
	var we: WorldEnvironment = WorldEnvironment.new()
	we.name = "WorldEnvironment"
	host.add_child(we)
	host._env = Environment.new()
	host._sky_mat = SkyLib.make_material()
	var sky: Sky = Sky.new()
	sky.sky_material = host._sky_mat
	# 반사광은 여러 프레임에 나눠 만든다. 구름이 움직일 때마다 한 번에 다시 만들지 않는다
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	host._env.background_mode = Environment.BG_SKY
	host._env.sky = sky
	host._env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	host._env.ambient_light_color = Color(0.73, 0.74, 0.76)
	host._env.ambient_light_energy = 0.72
	host._env.tonemap_mode = Environment.TONE_MAPPER_AGX
	host._env.ssao_enabled = true
	var fog: Dictionary = HorizonView.compute_horizon_fog(720.0, {}, SkyLib.compute_blend(720.0, {}))
	host._env.fog_enabled = true
	host._env.fog_mode = Environment.FOG_MODE_DEPTH
	host._env.fog_depth_begin = float(fog.get("depth_begin", 140.0))
	host._env.fog_depth_end = float(fog.get("depth_end", 2600.0))
	host._env.fog_depth_curve = float(fog.get("depth_curve", 1.0))
	host._env.fog_density = float(fog.get("density", 0.95))
	host._env.fog_light_color = fog.get("color", Color(0.42, 0.68, 0.92)) as Color
	host._env.fog_light_energy = float(fog.get("energy", 0.80))
	host._env.fog_aerial_perspective = float(fog.get("aerial_perspective", 0.65))
	host._env.fog_sky_affect = float(fog.get("sky_affect", 0.14))
	host._env.glow_enabled = true
	host._env.glow_intensity = 0.55
	host._env.glow_strength = 0.9
	host._env.glow_bloom = 0.08
	host._env.glow_hdr_threshold = 0.95
	host._env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	host.set_meta("shade_exposure", 0.0)
	host.set_meta("base_exposure", 1.075)
	we.environment = host._env
	var horizon: RefCounted = HorizonView.new()
	var res: Dictionary = horizon.setup(host, WaterView.get_shared_normal_textures(), 2026)
	if bool(res.get("ok", false)):
		host.set_meta("horizon_view", horizon)

func _make_lights(host: Variant) -> void:
	host._sun = DirectionalLight3D.new()
	host._sun.name = "Sun"
	host._sun.shadow_enabled = true
	host._sun.directional_shadow_max_distance = 60.0
	host._sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	host.add_child(host._sun)
	host._moon = DirectionalLight3D.new()
	host._moon.name = "Moon"
	host._moon.shadow_enabled = false
	host._moon.light_color = Color(0.6, 0.75, 1.0)
	host.add_child(host._moon)


func _update_sky(host: Variant) -> void:
	if host._sim == null or host._sun == null:
		return
	var minute: float = float(host._current_minute())
	var minute_fraction: float = 0.0
	if host._sim.has_method("get_minute_fraction"):
		minute_fraction = float(host._sim.get_minute_fraction())
		minute += minute_fraction
	var weather: Dictionary = host._sim.get_weather()
	var total: int = int(host._sim.get_total_minutes())
	var blend: Dictionary = SkyLib.compute_blend(float(total) + minute_fraction, weather)
	var moon_blend_dir: Vector3 = blend.get("moon_direction", Vector3.ZERO) as Vector3
	var goal: float = clampf(float(blend.get("overcast_blend", 0.0)), 0.0, 1.0)
	var shown: float = goal
	if host.has_meta("sky_overcast") and host.has_meta("sky_overcast_total") and host.has_meta("sky_overcast_time"):
		var prev_total: int = int(host.get_meta("sky_overcast_total"))
		var prev_shown: float = float(host.get_meta("sky_overcast"))
		var prev_time: float = float(host.get_meta("sky_overcast_time"))
		if absi(total - prev_total) <= 2 and host._time_sec > prev_time:
			var step_s: float = host._time_sec - prev_time
			shown = lerpf(prev_shown, goal, 1.0 - exp(-step_s / 20.0))
	host.set_meta("sky_overcast", shown)
	host.set_meta("sky_overcast_total", total)
	host.set_meta("sky_overcast_time", host._time_sec)
	blend["overcast_blend"] = shown
	# 달 방향은 compute_blend가 이미 하루 각도까지 셈했다. 밝기만 화면에 보이는(보간된) 흐림으로 다시 잰다
	var moon_fraction_now: float = clampf(float(blend.get("moon_fraction", 0.0)), 0.0, 1.0)
	var moon_strength: float = maxf(0.0, moon_blend_dir.y) * moon_fraction_now * (1.0 - 0.9 * shown)
	blend["moon_intensity"] = 1.6 * moon_strength
	if host._world != null:
		host._world.set_meta("sky_now", blend.duplicate(true))
	var raw_wind: float = float(weather.get("wind_mps", 0.0))
	var wind_mps: float = raw_wind if is_finite(raw_wind) else 0.0
	var wind_strength: float = clampf(wind_mps / 14.0, 0.05, 1.5)
	SkyLib.apply_to_material(host._sky_mat, blend, host._textures, host._time_sec, Vector2(1.0, 0.25), wind_strength)
	var dir: Vector3 = blend.get("sun_direction", Vector3.UP)
	var elevation: float = clampf(float(blend.get("sun_elevation", 0.0)), -1.0, 1.0)
	var up: Vector3 = Vector3.FORWARD if absf(dir.y) > 0.95 else Vector3.UP
	var overcast: float = clampf(float(blend.get("overcast_blend", 0.0)), 0.0, 1.0)
	var sun_factor: float = smoothstep(0.0, 0.35, elevation)
	host._sun.look_at_from_position(dir * 100.0, Vector3.ZERO, up)
	host._sun.light_energy = sun_factor * lerpf(2.2, 0.6, overcast)
	var warmth: float = 1.0 - clampf(elevation * 3.0, 0.0, 1.0)
	host._sun.light_color = Color(1.0, lerpf(0.95, 0.55, warmth), lerpf(0.86, 0.3, warmth))
	if moon_blend_dir != Vector3.ZERO:
		var moon_up: Vector3 = Vector3.FORWARD if absf(moon_blend_dir.y) > 0.95 else Vector3.UP
		host._moon.look_at_from_position(moon_blend_dir * 100.0, Vector3.ZERO, moon_up)
	host._moon.light_energy = 0.12 * (1.0 - sun_factor) * moon_strength
	var day_t: float = clampf((elevation + 0.2) / 0.65, 0.0, 1.0)
	var day_blend: float = day_t * day_t * (3.0 - 2.0 * day_t)
	var day_color: Color = Color(0.76, 0.78, 0.71)
	var blue: float = smoothstep(510.0, 570.0, minute) * (1.0 - smoothstep(990.0, 1050.0, minute))
	blue *= clampf(1.0 - overcast * 4.0, 0.0, 1.0)
	day_color = day_color.lerp(Color(0.77, 0.82, 0.87), blue)
	var night_color: Color = Color(0.44, 0.51, 0.66)
	if host._env != null:
		host._env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		host._env.ambient_light_color = night_color.lerp(day_color, day_blend)
		# 해가 지평선에 걸린 어스름은 하늘빛이 아직 밝다. 해가 꺼지는 때에 땅이 한밤보다 어두워지지 않게 둘레 빛을 얹는다
		var twilight: float = 1.0 - smoothstep(0.0, 0.30, absf(elevation))
		TerrainMesh.set_dusk(twilight)
		host._env.ambient_light_energy = (lerpf(1.80, 0.90, day_blend) + 0.60 * twilight) * lerpf(1.0, 0.85, overcast)
		var fog: Dictionary = HorizonView.compute_horizon_fog(minute, weather, blend)
		host._env.fog_enabled = true
		host._env.fog_mode = Environment.FOG_MODE_DEPTH
		host._env.fog_depth_begin = float(fog.get("depth_begin", 140.0))
		host._env.fog_depth_end = float(fog.get("depth_end", 2600.0))
		host._env.fog_depth_curve = float(fog.get("depth_curve", 1.0))
		host._env.fog_density = float(fog.get("density", 0.95))
		# 안개색은 하늘 지평선색과 잇는다
		var horizon_a: Color = SkyLib.horizon_color(str(blend.get("preset_a", "DAY")))
		var horizon_b: Color = SkyLib.horizon_color(str(blend.get("preset_b", "DAY")))
		var sky_horizon: Color = horizon_a.lerp(horizon_b, clampf(float(blend.get("blend", 0.0)), 0.0, 1.0))
		# 흐림 회색도 해가 지면 어두워진다. 하늘 셰이더의 night_dim과 같은 때에 바뀌고, 해가 떠 있으면 예전 색 그대로다
		var fog_gray: Color = Color(0.10, 0.13, 0.20).lerp(Color(0.55, 0.57, 0.61), smoothstep(-0.30, 0.0, elevation))
		host._env.fog_light_color = sky_horizon.lerp(fog_gray, overcast * 0.85)
		host._env.fog_light_energy = 1.0
		host._env.fog_aerial_perspective = float(fog.get("aerial_perspective", 0.65))
		host._env.fog_sky_affect = float(fog.get("sky_affect", 0.14))
	var grade: Dictionary = PostGrade.compute_grade(minute, weather)
	var grade_weight: float = smoothstep(0.20, 0.60, elevation) * (1.0 - overcast)
	grade["exposure"] = lerpf(float(grade.get("exposure", 1.075)), 1.12, grade_weight)
	grade["contrast"] = lerpf(float(grade.get("contrast", 1.02)), 1.06, grade_weight)
	# 저녁 노출 목표 1.20(advice 3_light): 어스름에만 조금 올린다
	grade["exposure"] = float(grade.get("exposure", 1.075)) + 0.08 * (1.0 - smoothstep(0.0, 0.30, absf(elevation)))
	var shade_boost: float = float(host.get_meta("shade_exposure") if host.has_meta("shade_exposure") else 0.0)
	host.set_meta("base_exposure", float(grade.get("exposure", 1.075)))
	PostGrade.apply_grade_to_environment(grade, host._env, shade_boost)
	var horizon_v: Variant = host.get_meta("horizon_view") if host.has_meta("horizon_view") else null
	if horizon_v == null:
		var horizon_new: RefCounted = HorizonView.new()
		var res: Dictionary = horizon_new.setup(host, WaterView.get_shared_normal_textures(), 2026)
		if bool(res.get("ok", false)):
			horizon_v = horizon_new
			host.set_meta("horizon_view", horizon_new)
	var cam_pos: Vector3 = Vector3(0.0, 2.0, 0.0)
	var cam: Camera3D = host.get_viewport().get_camera_3d()
	if cam != null and cam.is_inside_tree():
		cam_pos = cam.global_position
	elif host._player != null:
		cam_pos = host._player.global_position + Vector3(0.0, 1.5, 0.0)
	if horizon_v != null:
		(horizon_v as RefCounted).call("update", cam_pos, minute, weather, blend, host._time_sec)

func _update_shade_exposure(host: Variant, delta: float) -> float:
	if host._player == null or host._world == null or host._env == null or host._sim == null:
		return 0.0
	var biome: String = String(host._world.biome_at(Vector2(host._player.position.x, host._player.position.z)))
	var sun_up: float = clampf(host._sun.light_energy / 1.48, 0.0, 1.0) if host._sun != null else 0.0
	var target_shade: float = sun_up if biome == "LOWLAND_FOREST" else 0.0
	var prev: float = float(host.get_meta("shade_exposure", 0.0))
	var next_boost: float = PostGrade.step_shade_exposure(prev, target_shade, delta, 0.24, 1.5)
	host.set_meta("shade_exposure", next_boost)
	var base_exp: float = float(host.get_meta("base_exposure", 1.075))
	host._env.tonemap_exposure = base_exp + next_boost
	return next_boost
