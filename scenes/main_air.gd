# file: scenes/main_air.gd
extends RefCounted

const ParticleLib := preload("res://render/particles.gd")
const DirectorLib := preload("res://render/effect_director.gd")
const VolumeLib := preload("res://render/volumetrics.gd")

const WaterMist := preload("res://render/water_mist.gd")
const CHANNELS: Array = ["pollen", "falling_leaves", "grass_insects", "firefly", "spray", "dust", "morning_mist", "forest_rays", "splash", "rain"]

const WEATHER_KINDS: Array = ["CLEAR", "CLOUDY", "RAIN", "FOG", "GUST"]

const WaterLib := preload("res://world/water.gd")

func update(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Node3D):
		return {"ok": false}
	var player: Variant = host.get("_player")
	var world: Variant = host.get("_world")
	var sim: Variant = host.get("_sim")
	if player == null or world == null or sim == null:
		return {"ok": false}
	if not world.has_method("biome_at") or not world.has_method("height_at"):
		return {"ok": false}
	if not sim.has_method("get_total_minutes") or not sim.has_method("get_weather"):
		return {"ok": false}
	var air_root: Variant = _ensure_root(host)
	if air_root == null:
		return {"ok": false}
	var particles: Variant = _ensure_particles(host, air_root)
	var director: Variant = _ensure_director(host)
	var volumes: Variant = _ensure_volumes(host, air_root)
	if particles == null or director == null or volumes == null:
		return {"ok": false}
	var runtime: Dictionary = _ensure_runtime(host)
	var p: Vector3 = player.position
	var total_minutes: float = float(sim.get_total_minutes())
	var weather_value: Variant = sim.get_weather()
	var weather_now: Dictionary = weather_value if weather_value is Dictionary else {}
	var weather_kind_now: String = _normalize_kind(weather_now)
	var wind_now: float = _wind_mps(weather_now)
	var rain_now: float = 0.0
	var rain_value: Variant = weather_now.get("rain_mm_h", 0.0)
	if (rain_value is float or rain_value is int) and is_finite(float(rain_value)):
		rain_now = maxf(0.0, float(rain_value))
	var timer: float = float(runtime.get("air_timer", 0.0)) + delta
	var delta_sum: float = float(runtime.get("air_delta_sum", 0.0)) + delta
	var cached_value: Variant = runtime.get("air_cached_result", null)
	var has_cached: bool = cached_value is Dictionary
	var last_minutes: float = float(runtime.get("air_last_minutes", total_minutes))
	var minute_jump: bool = has_cached and absf(total_minutes - last_minutes) > 60.0
	var weather_changed: bool = has_cached and (weather_kind_now != String(runtime.get("air_weather_kind", "")) or absf(rain_now - float(runtime.get("air_weather_rain", -1.0))) > 0.001 or absf(wind_now - float(runtime.get("air_weather_wind", -1.0))) > 0.001)
	var last_pos_value: Variant = runtime.get("air_last_pos", p)
	var last_pos: Vector3 = last_pos_value if last_pos_value is Vector3 else p
	var moved_far: bool = has_cached and p.distance_to(last_pos) > 8.0
	var due: bool = timer >= 0.1 - 0.000001
	if has_cached and not due and not minute_jump and not weather_changed and not moved_far:
		runtime["air_timer"] = timer
		runtime["air_delta_sum"] = delta_sum
		var cached_result: Dictionary = cached_value
		var targets_value: Variant = runtime.get("air_targets", null)
		var follow_minute: int = posmod(int(total_minutes), 1440)
		if targets_value is Dictionary:
			if runtime.has("shore_job"):
				_shore_step(world, runtime)
				runtime["spray_at"] = _shore_known(runtime, Vector2(p.x, p.z))
			var follow_shore: Vector3 = runtime.get("spray_at", Vector3.INF)
			var follow_targets: Dictionary = targets_value
			var follow_wind_strength: float = clampf(wind_now / 10.0, 0.1, 1.5)
			var follow_wind_dir: Vector2 = Vector2(0.8, 0.6)
			if host.has_meta("wind_now"):
				var follow_wind_now_value: Variant = host.get_meta("wind_now")
				if follow_wind_now_value is Dictionary:
					var follow_wind_now_dict: Dictionary = follow_wind_now_value
					var follow_dir_value: Variant = follow_wind_now_dict.get("dir", null)
					if follow_dir_value is Vector2 and (follow_dir_value as Vector2).is_finite() and (follow_dir_value as Vector2).length() > 0.0:
						follow_wind_dir = (follow_dir_value as Vector2).normalized()
					var follow_strength_value: Variant = follow_wind_now_dict.get("strength", null)
					if (follow_strength_value is float or follow_strength_value is int) and is_finite(float(follow_strength_value)):
						follow_wind_strength = clampf(float(follow_strength_value), 0.0, 1.5)
			var follow_xz: Vector2 = Vector2(p.x, p.z)
			var follow_handles: Dictionary = runtime["handles"]
			for follow_name: String in ["pollen", "falling_leaves", "grass_insects", "firefly", "spray", "dust", "splash", "rain"]:
				var follow_target: float = clampf(float(follow_targets.get(follow_name, 0.0)), 0.0, 1.0)
				var follow_pos: Vector3 = Vector3(p.x, float(world.height_at(follow_xz)) + (8.0 if follow_name == "rain" else _particle_height(follow_name)), p.z)
				if follow_name == "spray":
					if follow_shore.is_finite():
						follow_pos = follow_shore
					else:  # 물가를 모르면 끈다. 마른 땅의 주인공 자리로 물보라를 옮기지 않는다
						follow_target = 0.0
				_update_particle(follow_name, follow_target, follow_pos, _max_distance(follow_name), particles, runtime, follow_wind_dir, follow_wind_strength)
				if (follow_name == "pollen" or follow_name == "grass_insects" or follow_name == "splash") and follow_target > 0.0 and follow_handles.has(follow_name):
					var follow_kind: String = follow_name
					var follow_sampler: Callable = func(center: Vector2, count: int) -> PackedVector3Array:
						var points: PackedVector3Array = _make_surface_points(world, follow_kind, center, count)
						return _open_sky(host, points) if follow_kind == "splash" else points
					particles.hug_surface(follow_kind, follow_xz, follow_sampler)
			for follow_name: String in ["morning_mist", "forest_rays"]:
				var follow_target: float = clampf(float(follow_targets.get(follow_name, 0.0)), 0.0, 1.0)
				var follow_pos: Vector3 = Vector3(p.x, float(world.height_at(follow_xz)) + _volume_height(follow_name), p.z)
				if follow_name == "morning_mist" and follow_target > 0.0 and bool(runtime.get("morning_mist_water_data", false)) and volumes.has_method("hug_surface"):
					_hug_mist_surface(volumes, runtime, follow_xz, world, follow_minute, weather_now, rain_now)
				var follow_now: float = (runtime.get("volume_now", {}) as Dictionary).get(follow_name, follow_target)
				_update_volume(follow_name, follow_now, follow_pos, _max_distance(follow_name), volumes, runtime)
		volumes.update_active(Vector3(p.x, p.y + 1.6, p.z), 512.0, 2)
		_gate_volumetric(host, volumes)
		host.set_meta("air_state", cached_result)
		return cached_result
	if due:
		runtime["air_timer"] = maxf(0.0, timer - 0.1) if has_cached else fmod(timer, 0.1)
	else:
		runtime["air_timer"] = timer
	runtime["air_delta_sum"] = 0.0
	runtime["air_last_minutes"] = total_minutes
	runtime["air_last_pos"] = p
	runtime["air_weather_kind"] = weather_kind_now
	runtime["air_weather_rain"] = rain_now
	runtime["air_weather_wind"] = wind_now
	var step_delta: float = delta_sum
	var xz: Vector2 = Vector2(p.x, p.z)
	var minute: int = posmod(int(total_minutes), 1440)
	var weather_raw: Variant = weather_now
	var weather_kind: String = weather_kind_now
	var wind_mps: float = wind_now
	var wind_strength: float = clampf(wind_mps / 10.0, 0.1, 1.5)
	var wind_dir: Vector2 = Vector2(0.8, 0.6)
	if host.has_meta("wind_now"):
		var wind_now_value: Variant = host.get_meta("wind_now")
		if wind_now_value is Dictionary:
			var wind_now_dict: Dictionary = wind_now_value
			var dir_value: Variant = wind_now_dict.get("dir", null)
			if dir_value is Vector2 and (dir_value as Vector2).is_finite() and (dir_value as Vector2).length() > 0.0:
				wind_dir = (dir_value as Vector2).normalized()
			var strength_value: Variant = wind_now_dict.get("strength", null)
			if (strength_value is float or strength_value is int) and is_finite(float(strength_value)):
				wind_strength = clampf(float(strength_value), 0.0, 1.5)
	var rain_mm_h: float = 0.0
	var rain_mm_h_value: Variant = weather_raw.get("rain_mm_h", 0.0)
	if (rain_mm_h_value is float or rain_mm_h_value is int) and is_finite(float(rain_mm_h_value)):
		rain_mm_h = maxf(0.0, float(rain_mm_h_value))
	var biome: String = String(world.biome_at(xz))
	var base: Dictionary = _director_base(director, p, biome, minute, weather_raw, step_delta)
	var handles: Dictionary = runtime["handles"]
	var anchors: Dictionary = runtime["anchors"]
	# 비 가림(rain_cover)을 먼저 잰다. 뒤에서 재면 불러온 직후와 지붕을 드나들 때 입자 비가 한 번 늦다
	_update_curtain(host, air_root, clampf(rain_mm_h / 12.0, 0.0, 1.0) if weather_kind == "RAIN" else 0.0, wind_dir * wind_strength * 10.0, minute, biome)
	var air_targets: Dictionary = {}
	for name: String in ["pollen", "falling_leaves", "grass_insects", "firefly", "spray", "dust", "rain"]:
		var target: float = clampf(_target_for(name, biome, minute, weather_kind, base, rain_mm_h), 0.0, 1.0)
		if name == "rain" and host.has_meta("rain_cover") and float(host.get_meta("rain_cover")) >= 0.9:
			target = 0.0  # 지붕 밑에서는 입자 빗줄기가 천장을 뚫고 내렸다. 바깥 비는 장막이 그린다
		var cur_pos: Vector3 = Vector3(p.x, float(world.height_at(xz)) + (8.0 if name == "rain" else _particle_height(name)), p.z)
		if name == "firefly" and target > 0.0:
			var waterways: Dictionary = {}
			var has_waterways: bool = false
			if world.has_method("get_world_data"):
				var world_data: Variant = world.get_world_data()
				if world_data is Dictionary and (world_data as Dictionary).get("waterways") is Dictionary:
					waterways = (world_data as Dictionary)["waterways"]
					has_waterways = not waterways.is_empty()
			if has_waterways:
				var captured_points: PackedVector3Array = _firefly_water_points(xz, minute, waterways, world, weather_raw)
				var sampler := func(_center: Vector2, _count: int) -> PackedVector3Array:
					return captured_points
				particles.hug_surface("firefly", xz + Vector2(2.0 * float(minute), 0.0), sampler)
				if captured_points.is_empty():
					target = 0.0
		if name == "spray":  # 물가에서만. 물이 곁에 없으면 0개
			var shore: Vector3 = _shore_point(world, runtime, xz, minute, weather_raw) if target > 0.0 else Vector3.INF
			runtime["spray_at"] = shore
			if shore.is_finite():
				cur_pos = shore
			else:
				target = 0.0
		air_targets[name] = target
		_update_particle(name, target, cur_pos, _max_distance(name), particles, runtime, wind_dir, wind_strength)
		if (name == "pollen" or name == "grass_insects") and target > 0.0 and handles.has(name):
			var hug_sampler := func(center: Vector2, count: int) -> PackedVector3Array:
				return _make_surface_points(world, name, center, count)
			particles.hug_surface(name, xz, hug_sampler)
	_update_splash(world, p, weather_raw, particles, runtime, wind_dir, wind_strength, host)
	air_targets["splash"] = 0.0 if _indoors(host) else clampf(rain_now / 12.0, 0.0, 1.0)
	var mist_water_data: bool = false
	if world.has_method("get_world_data"):
		var world_data_value: Variant = world.get_world_data()
		if world_data_value is Dictionary:
			var waterways_value: Variant = (world_data_value as Dictionary).get("waterways", null)
			if waterways_value is Dictionary and not (waterways_value as Dictionary).is_empty():
				mist_water_data = true
	runtime["morning_mist_water_data"] = mist_water_data
	for name: String in ["morning_mist", "forest_rays"]:
		var target: float = clampf(_target_for(name, biome, minute, weather_kind, base), 0.0, 1.0)
		target *= _hour_share(name, total_minutes)
		if name == "forest_rays" and host.has_meta("canopy_cover"):
			target *= clampf(float(host.get_meta("canopy_cover")) / 0.5, 0.0, 1.0)
		var cur_pos: Vector3 = Vector3(p.x, float(world.height_at(xz)) + _volume_height(name), p.z)
		if name == "morning_mist" and target > 0.0 and mist_water_data and volumes.has_method("hug_surface"):
			_hug_mist_surface(volumes, runtime, xz, world, minute, weather_raw, rain_now)
		air_targets[name] = target
		_update_volume(name, _eased(runtime, name, target, step_delta, minute_jump), cur_pos, _max_distance(name), volumes, runtime)
	var cam_pos: Vector3 = Vector3(p.x, p.y + 1.6, p.z)
	volumes.update_active(cam_pos, 512.0, 2)
	_gate_volumetric(host, volumes)
	WaterMist.follow(air_root, world, host.get("_env") as Environment, xz, float(minute), weather_raw)
	var effects: Dictionary = {}
	for name: String in CHANNELS:
		if name == "morning_mist" or name == "forest_rays":
			effects[name] = _volume_effect(name, volumes, anchors)
		else:
			effects[name] = _particle_effect(name, particles, handles, anchors)
	var active: Array = []
	for name: String in CHANNELS:
		var entry: Dictionary = effects[name]
		if bool(entry.get("on", false)):
			active.append(name)
	var result: Dictionary = {
		"ok": true,
		"minute": minute,
		"biome": biome,
		"weather": weather_kind,
		"effects": effects,
		"active": active,
		"particle_count": int(particles.get_total_emitting_particles()),
		"active_particles": int(particles.get_active_count()),
		"volume_count": int(volumes.get_volume_count()),
		"active_volumes": int(volumes.get_active_volume_count()),
	}
	runtime["air_targets"] = air_targets
	runtime["air_cached_result"] = result
	host.set_meta("air_state", result)
	if particles.has_method("set_light"):  # 해가 낮으면 물방울도 어둡게
		particles.set_light("spray", 0.2 + 0.7 * clampf(sin(PI * float(minute - 330) / 840.0), 0.0, 1.0))
		if particles.has_method("set_rain_lean"):
			particles.set_rain_lean(wind_dir * wind_strength * 10.0)
		for drop_kind: String in ["rain", "splash"]:  # 흐린 하늘 빛. 밤에 빗줄기가 희게 뜨지 않게
			var k: float = 0.15 + 0.75 * clampf(sin(PI * float(minute - 330) / 840.0), 0.0, 1.0)
			if drop_kind == "rain":  # 장막과 같은 밝기(장막은 선형 색). 숲 안의 짙은 가지 앞에서는 옅게
				var cover: float = float(host.get_meta("rain_cover")) if host.has_meta("rain_cover") else 0.0
				k = Color(k * 0.8 * (1.0 - 0.8 * cover if cover < 0.9 else 1.0), 0.0, 0.0).linear_to_srgb().r
			else:  # 튐도 빗줄기와 같은 색 공간. 선형 값을 그대로 넣으면 밤에 여섯 배 어두웠다
				k = Color(k * 0.8, 0.0, 0.0).linear_to_srgb().r
			particles.set_light(drop_kind, k)
	preload("res://render/rainbow.gd").new().tick(host)
	return result

## 비 장막. 처음(켠 직후, 불러온 직후)에는 바로 맞는 세기로, 그 뒤로는 천천히 짙어지고 옅어진다

func _ensure_root(host: Variant) -> Variant:
	if host.has_meta("air_root"):
		var existing: Variant = host.get_meta("air_root")
		if existing is Node3D:
			return existing
	var root: Node3D = Node3D.new()
	root.name = "AirRoot"
	host.add_child(root)
	host.set_meta("air_root", root)
	return root

func _ensure_particles(host: Variant, parent: Variant) -> Variant:
	if host.has_meta("air_particles"):
		var existing: Variant = host.get_meta("air_particles")
		if existing != null:
			return existing
	var instance: Variant = ParticleLib.new()
	instance.setup(parent, 24, 4000)
	host.set_meta("air_particles", instance)
	return instance

func _ensure_director(host: Variant) -> Variant:
	if host.has_meta("air_director"):
		var existing: Variant = host.get_meta("air_director")
		if existing != null:
			return existing
	var instance: Variant = DirectorLib.new()
	instance.setup({})
	host.set_meta("air_director", instance)
	return instance

# 부피 안개는 보이는 구역이 있을 때만 켠다. 전체 밀도는 0이라 구역 밖에는 아무것도 끼지 않는다
func _gate_volumetric(host: Variant, volumes: Variant) -> void:
	var env_value: Variant = host.get("_env")
	if not (env_value is Environment):
		return
	var env: Environment = env_value as Environment
	var wanted: bool = int(volumes.get_active_volume_count()) > 0
	if env.volumetric_fog_enabled == wanted:
		return
	env.volumetric_fog_density = 0.0
	env.volumetric_fog_length = 64.0
	env.volumetric_fog_anisotropy = 0.6
	env.volumetric_fog_ambient_inject = 0.6
	env.volumetric_fog_enabled = wanted

func _ensure_volumes(host: Variant, parent: Variant) -> Variant:
	if host.has_meta("air_volumes"):
		var existing: Variant = host.get_meta("air_volumes")
		if existing != null:
			return existing
	var instance: Variant = VolumeLib.new()
	instance.setup(parent, 12)
	host.set_meta("air_volumes", instance)
	return instance

func _ensure_runtime(host: Variant) -> Dictionary:
	var runtime: Dictionary = {}
	if host.has_meta("air_runtime"):
		var existing: Variant = host.get_meta("air_runtime")
		if existing is Dictionary:
			runtime = existing
	for key: String in ["handles", "anchors", "suppressed", "strengths"]:
		if not (runtime.get(key) is Dictionary):
			runtime[key] = {}
	host.set_meta("air_runtime", runtime)
	return runtime

func _normalize_kind(weather_raw: Variant) -> String:
	var kind: Variant = weather_raw.get("kind", "CLEAR")
	if not (kind is String):
		return "CLEAR"
	if not WEATHER_KINDS.has(kind):
		return "CLEAR"
	return kind

func _wind_mps(weather_raw: Variant) -> float:
	var raw: Variant = weather_raw.get("wind_mps", 2.0)
	var value: float = 2.0
	if typeof(raw) == TYPE_FLOAT or typeof(raw) == TYPE_INT:
		value = float(raw)
	if not is_finite(value):
		return 2.0
	return value

func _director_base(director: Variant, p: Vector3, biome: String, minute: int, weather_raw: Variant, delta: float) -> Dictionary:
	var weather_dict: Dictionary = {}
	if weather_raw is Dictionary:
		weather_dict = weather_raw
	var result: Variant = director.decide(Vector3(p.x, p.y + 1.6, p.z), biome, float(minute), weather_dict, "HIGH", delta)
	if not (result is Dictionary):
		return {}
	var parts: Variant = result.get("particles", {})
	if parts is Dictionary:
		return parts
	return {}

func _target_for(name: String, biome: String, minute: int, kind: String, base: Dictionary, rain_mm_h: float = 0.0) -> float:
	if name == "rain":
		if kind != "RAIN":
			return 0.0
		return clampf(rain_mm_h / 12.0, 0.0, 1.0)
	if name == "pollen":
		if biome != "MEADOW" or minute < 420 or minute >= 1020 or (kind != "CLEAR" and kind != "CLOUDY"):
			return 0.0
		return float(base.get("pollen", 0.0))
	if name == "falling_leaves":
		if biome != "LOWLAND_FOREST" or minute < 480 or minute >= 1080 or kind != "GUST":
			return 0.0
		return float(base.get("falling_leaves", 0.0))
	if name == "grass_insects":
		if (biome != "MEADOW" and biome != "LOWLAND_FOREST") or minute < 480 or minute >= 1080 or (kind != "CLEAR" and kind != "CLOUDY"):
			return 0.0
		return 0.50
	if name == "firefly":
		if biome != "ESTUARY" or (minute < 1140 and minute >= 300) or (kind != "CLEAR" and kind != "CLOUDY"):
			return 0.0
		return float(base.get("firefly", 0.0))
	if name == "spray":
		if biome != "ROCKY_SHORE" or kind == "FOG":
			return 0.0
		return float(base.get("spray", 0.0))
	if name == "morning_mist":
		if (biome != "FRESHWATER" and biome != "ESTUARY") or minute < 240 or minute >= 600 or (kind != "CLOUDY" and kind != "FOG"):
			return 0.0
		return float(base.get("mist", 0.0))
	if name == "forest_rays":
		if biome != "LOWLAND_FOREST" or minute < 300 or minute >= 600 or (kind != "CLEAR" and kind != "CLOUDY" and kind != "FOG"):
			return 0.0
		return 0.80
	if name == "dust":
		if (biome != "BEACH" and biome != "RIDGE") or kind != "GUST":
			return 0.0
		return 0.80
	return 0.0

## 새벽 안개와 빛줄기는 정해진 시각에 뚝 끊지 않고 30분에 걸쳐 생기고 옅어진다
func _hour_share(name: String, total_minutes: float) -> float:
	var minute: float = fposmod(total_minutes, 1440.0)
	var from: float = 240.0 if name == "morning_mist" else 300.0
	return smoothstep(from, from + 30.0, minute) * (1.0 - smoothstep(570.0, 600.0, minute))

## 세기는 6초에 0에서 1까지. 처음 보는 때와 시간을 건너뛴 때(잠)는 바로
func _eased(runtime: Dictionary, name: String, target: float, delta: float, jumped: bool) -> float:
	var all: Dictionary = runtime.get("volume_now", {})
	var now: float = target if jumped or not all.has(name) else move_toward(float(all[name]), target, delta / 6.0)
	all[name] = now
	runtime["volume_now"] = all
	return now

func _particle_height(name: String) -> float:
	if name == "pollen":
		return 1.0
	if name == "falling_leaves":
		return 2.6
	if name == "grass_insects":
		return 0.35
	if name == "firefly":
		return 0.9
	if name == "dust":
		return 0.25
	if name == "rain":
		return 12.0
	if name == "splash":
		return 0.05
	return 0.6

func _volume_height(name: String) -> float:
	if name == "morning_mist":
		return 0.9
	return 7.0

func _max_distance(name: String) -> float:
	if name == "grass_insects":
		return 96.0
	if name == "firefly":
		return 64.0
	if name == "morning_mist":
		return 256.0
	if name == "forest_rays":
		return 512.0
	return 128.0

func _spawn(name: String, cur_pos: Vector3, target: float, particles: Variant, runtime: Dictionary, wind_dir: Vector2, wind_strength: float) -> void:
	var handle: int = int(particles.spawn(name, cur_pos, target, wind_dir, wind_strength))
	var handles: Dictionary = runtime["handles"]
	var anchors: Dictionary = runtime["anchors"]
	var strengths: Dictionary = runtime["strengths"]
	if handle < 1:
		handles.erase(name)
		strengths.erase(name)
		return
	handles[name] = handle
	anchors[name] = cur_pos
	strengths[name] = target
	# 비는 뿜기 시작할 때 곧게 서 있다. 같은 프레임에 바람을 얹어 나중에 갑자기 기울지 않게 한다
	if name == "rain" and particles.has_method("move"):
		particles.move(handle, cur_pos, target, wind_dir, wind_strength)

func _release_handle(name: String, particles: Variant, runtime: Dictionary) -> void:
	var handles: Dictionary = runtime["handles"]
	if handles.has(name):
		particles.release(int(handles[name]))
	handles.erase(name)

func _update_particle(name: String, target: float, cur_pos: Vector3, limit: float, particles: Variant, runtime: Dictionary, wind_dir: Vector2, wind_strength: float) -> void:
	var handles: Dictionary = runtime["handles"]
	var anchors: Dictionary = runtime["anchors"]
	var suppressed: Dictionary = runtime["suppressed"]
	var strengths: Dictionary = runtime["strengths"]
	if target <= 0.0:
		_release_handle(name, particles, runtime)
		anchors.erase(name)
		suppressed.erase(name)
		strengths.erase(name)
		return
	if anchors.has(name) and anchors[name] is Vector3:
		var anchor: Vector3 = anchors[name]
		var dist: float = anchor.distance_to(cur_pos)
		if dist > limit:
			if bool(suppressed.get(name, false)):
				_spawn(name, cur_pos, target, particles, runtime, wind_dir, wind_strength)
				if handles.has(name):
					suppressed[name] = false
				return
			_release_handle(name, particles, runtime)
			strengths.erase(name)
			suppressed[name] = true
			return
		if bool(suppressed.get(name, false)):
			if dist > limit * 0.5:
				return
			suppressed[name] = false
			anchors[name] = cur_pos
			if not handles.has(name):
				_spawn(name, cur_pos, target, particles, runtime, wind_dir, wind_strength)
			return
		if handles.has(name):
			var stored: float = float(strengths.get(name, -1.0))
			if dist > 2.0 or absf(stored - target) > 0.10:
				# 다시 시작하지 않고 옮긴다(비 1,000개를 8m마다 새로 만들면 프레임이 튄다)
				if particles.has_method("move") and particles.move(int(handles[name]), cur_pos, target, wind_dir, wind_strength):
					anchors[name] = cur_pos
					strengths[name] = target
				elif dist > 8.0 or absf(stored - target) > 0.10:
					_release_handle(name, particles, runtime)
					_spawn(name, cur_pos, target, particles, runtime, wind_dir, wind_strength)
			return
		_spawn(name, cur_pos, target, particles, runtime, wind_dir, wind_strength)
		return
	_spawn(name, cur_pos, target, particles, runtime, wind_dir, wind_strength)

func _zone_id(name: String) -> String:
	if name == "morning_mist":
		return "air_morning_mist"
	return "air_forest_rays"

func _zone_kind(name: String) -> String:
	if name == "morning_mist":
		return "wetland"
	return "forest"

func _zone_size(name: String) -> Vector3:
	if name == "morning_mist":
		return Vector3(72.0, 3.0, 72.0)  # 물 위에 낮고 넓게
	return Vector3(32.0, 18.0, 32.0)

func _zone_density(name: String) -> float:
	if name == "morning_mist":
		return 0.08
	return 0.022

func _zone_albedo(name: String) -> Color:
	if name == "morning_mist":
		return Color(0.87, 0.87, 0.86)  # 하늘색을 닮은 회백색(푸르게 보였다)
	return Color(1.0, 0.93, 0.72)

func _register(name: String, cur_pos: Vector3, volumes: Variant) -> bool:
	return bool(volumes.register_zone(_zone_id(name), _zone_kind(name), cur_pos, _zone_size(name), _zone_density(name), _zone_albedo(name)))

func _zone_exists(volumes: Variant, zone_id: String) -> bool:
	var info: Variant = volumes.get_zone_info(zone_id)
	return info is Dictionary and not (info as Dictionary).is_empty()

func _update_volume(name: String, target: float, cur_pos: Vector3, limit: float, volumes: Variant, runtime: Dictionary) -> void:
	var anchors: Dictionary = runtime["anchors"]
	var suppressed: Dictionary = runtime["suppressed"]
	var strengths: Dictionary = runtime["strengths"]
	var zone_id: String = _zone_id(name)
	if target <= 0.0:
		if _zone_exists(volumes, zone_id):
			volumes.set_zone_intensity(zone_id, 0.0)
		anchors.erase(name)
		suppressed.erase(name)
		strengths.erase(name)
		return
	if name == "morning_mist" and bool(runtime.get("morning_mist_water_data", false)):
		var pts: PackedVector3Array = PackedVector3Array()
		if volumes.has_method("get_surface_points"):
			var raw_pts: Variant = volumes.get_surface_points("wetland")
			if raw_pts is PackedVector3Array:
				pts = raw_pts
		if pts.is_empty():
			if _zone_exists(volumes, zone_id):
				volumes.set_zone_intensity(zone_id, 0.0)
			anchors.erase(name)
			suppressed.erase(name)
			strengths.erase(name)
			return
	var zone_exists: bool = _zone_exists(volumes, zone_id)
	if not anchors.has(name) or not (anchors[name] is Vector3) or not zone_exists:
		if not _register(name, cur_pos, volumes):
			return
		anchors[name] = cur_pos
		suppressed[name] = false
		volumes.set_zone_intensity(zone_id, target)
		strengths[name] = target
		return
	var anchor: Vector3 = anchors[name]
	var dist: float = anchor.distance_to(cur_pos)
	if dist > limit:
		if bool(suppressed.get(name, false)):
			if not _register(name, cur_pos, volumes):
				return
			anchors[name] = cur_pos
			suppressed[name] = false
			volumes.set_zone_intensity(zone_id, target)
			strengths[name] = target
			return
		volumes.set_zone_intensity(zone_id, 0.0)
		suppressed[name] = true
		return
	if bool(suppressed.get(name, false)):
		if dist > limit * 0.5:
			volumes.set_zone_intensity(zone_id, 0.0)
			return
		suppressed[name] = false
		if not _register(name, cur_pos, volumes):
			return
		anchors[name] = cur_pos
		volumes.set_zone_intensity(zone_id, target)
		strengths[name] = target
		return
	var stored: float = float(strengths.get(name, -1.0))
	var next_pos: Vector3 = anchor.lerp(cur_pos, 0.08)
	if not _register(name, next_pos, volumes):
		return
	anchors[name] = next_pos
	volumes.set_zone_intensity(zone_id, target)
	strengths[name] = target

func _particle_effect(name: String, particles: Variant, handles: Dictionary, anchors: Dictionary) -> Dictionary:
	var handle: int = -1
	var on: bool = false
	var intensity: float = 0.0
	var amount: int = 0
	if handles.has(name):
		handle = int(handles[name])
		var info: Variant = particles.get_active_info(handle)
		if info is Dictionary and not (info as Dictionary).is_empty():
			var info_dict: Dictionary = info
			on = bool(info_dict.get("emitting", false)) and bool(info_dict.get("visible", false))
			intensity = float(info_dict.get("intensity", 0.0))
			amount = int(round(float(info_dict.get("amount", 0)) * float(info_dict.get("amount_ratio", 0.0))))
		else:
			handle = -1
	var anchor: Vector3 = Vector3.ZERO
	if anchors.has(name) and anchors[name] is Vector3:
		anchor = anchors[name]
	return {
		"on": on,
		"kind": name,
		"intensity": intensity,
		"amount": amount,
		"handle": handle,
		"max_distance_m": _max_distance(name),
		"anchor": anchor,
		"density": 0.0,
	}

func _volume_effect(name: String, volumes: Variant, anchors: Dictionary) -> Dictionary:
	var zone_id: String = _zone_id(name)
	var info: Variant = volumes.get_zone_info(zone_id)
	var on: bool = false
	var intensity: float = 0.0
	var anchor: Vector3 = Vector3.ZERO
	var density: float = 0.0
	if info is Dictionary and not (info as Dictionary).is_empty():
		var info_dict: Dictionary = info
		density = float(info_dict.get("density", 0.0))
		intensity = float(info_dict.get("intensity", 0.0))
		on = bool(info_dict.get("visible", false)) and density > 0.0
		if info_dict.get("position") is Vector3:
			anchor = info_dict["position"]
	elif anchors.has(name) and anchors[name] is Vector3:
		anchor = anchors[name]
	return {
		"on": on,
		"kind": _zone_kind(name),
		"intensity": intensity,
		"amount": 0,
		"handle": -1,
		"max_distance_m": _max_distance(name),
		"anchor": anchor,
		"density": density,
	}

## 가장 가까운 바닷가 물 경계(12m 안). 같은 2m 칸과 10분 안에서는 다시 재지 않는다.
## 열여섯 방향을 한 장에 다 재면 1ms가 넘어서, 처음 한 번만 다 재고 그 뒤로는 한 장에 한 방향씩 나눈다. 그동안은 앞서 찾은 물가를 쓴다
func _shore_point(world: Variant, runtime: Dictionary, at: Vector2, minute: int, weather: Dictionary) -> Vector3:
	if not world.has_method("water_at"):
		return Vector3.INF
	var key := Vector3i(roundi(at.x / 2.0), roundi(at.y / 2.0), minute / 10)
	if not runtime.has("shore_job") and runtime.get("shore_key") != key:
		var first: bool = not runtime.has("shore_key")
		runtime["shore_job"] = {"key": key, "at": at, "minute": minute, "weather": weather, "i": 0, "near": 12.5, "best": Vector3.INF, "wet": _sea_at(world, at, minute, weather) != null}
		while first and runtime.has("shore_job"):
			_shore_step(world, runtime)
	elif runtime.has("shore_job"):
		_shore_step(world, runtime)
	return _shore_known(runtime, at)

## 알고 있는 물가. 순간이동처럼 멀어졌으면 없는 것으로 본다
func _shore_known(runtime: Dictionary, at: Vector2) -> Vector3:
	var known: Vector3 = runtime.get("shore_point", Vector3.INF)
	return known if known.is_finite() and Vector2(known.x, known.z).distance_to(at) < 15.0 else Vector3.INF

## 한 방향을 재고, 열여섯째면 결과를 바꿔 넣는다
func _shore_step(world: Variant, runtime: Dictionary) -> void:
	var job: Dictionary = runtime["shore_job"]
	var at: Vector2 = job["at"]
	var minute: int = job["minute"]
	var weather: Dictionary = job["weather"]
	var wet_here: bool = job["wet"]
	var near: float = job["near"]
	var dir := Vector2.from_angle(TAU * float(job["i"]) / 16.0)
	var d: float = 1.0
	while d < near + 1.0:
		if (_sea_at(world, at + dir * d, minute, weather) != null) != wet_here:
			var lo: float = d - 1.0
			var hi: float = d
			for k: int in range(3):
				var mid: float = (lo + hi) * 0.5
				if (_sea_at(world, at + dir * mid, minute, weather) != null) != wet_here:
					hi = mid
				else:
					lo = mid
			var wet: Vector2 = at + dir * (lo if wet_here else hi)
			var water: Variant = _sea_at(world, wet, minute, weather)
			if water != null and hi < near:
				job["near"] = hi
				job["best"] = Vector3(wet.x, float(water) + 0.05, wet.y)
			break
		d += 1.0
	job["i"] = int(job["i"]) + 1
	if int(job["i"]) >= 16:
		runtime["shore_key"] = job["key"]
		runtime["shore_point"] = job["best"]
		runtime.erase("shore_job")

## 바다 물이면 수면 높이, 아니면 null
func _sea_at(world: Variant, at: Vector2, minute: int, weather: Dictionary) -> Variant:
	var w: Variant = world.water_at(at, minute, weather)
	if w is Dictionary and String(w.get("kind", "DRY")) == "OCEAN" and float(w.get("depth", 0.0)) > 0.0:
		return float(w.get("surface_y", 0.0))
	return null

func _make_surface_points(world: Variant, kind: String, center: Vector2, count: int) -> PackedVector3Array:
	if world == null or not world.has_method("height_at") or count <= 0 or not is_finite(center.x) or not is_finite(center.y):
		return PackedVector3Array()
	var lift: float = _particle_height(kind)
	var out := PackedVector3Array()
	for i in range(count):
		var frac: float = (float(i) + 0.5) / float(count)
		var angle: float = float(i) * 2.399963
		var radius: float = 1.5 + 13.5 * sqrt(frac)
		if kind == "splash":  # 튐은 작아서 가까이에서만 보인다. 가까이에 모은다
			radius = 0.4 + 4.6 * sqrt(frac)
		var xz := Vector2(center.x + cos(angle) * radius, center.y + sin(angle) * radius)
		var gy: float = float(world.height_at(xz))
		if is_finite(gy):
			out.append(Vector3(xz.x, gy + lift, xz.y))
	return out

## world 를 주면 그 물을 따른다: 섬 모양 2의 새 강은 물길 자료(waterways)만으로는 알 수 없다
func _firefly_water_points(xz: Vector2, minute: int, waterways: Dictionary, world: Variant = null, weather: Dictionary = {}) -> PackedVector3Array:
	if waterways.is_empty():
		return PackedVector3Array()
	var points: PackedVector3Array = WaterLib.hover_points(xz, 90, minute, waterways)
	var kept: PackedVector3Array = PackedVector3Array()
	var ask: bool = world is Object and (world as Object).has_method("water_at")
	for i: int in points.size():
		var pt: Vector3 = points[i]
		var at := Vector2(pt.x, pt.z)
		var info: Dictionary = world.water_at(at, minute, weather) if ask else WaterLib.water_at(at, minute, {}, waterways)
		if float(info.get("depth", 0.0)) > 0.0:
			if ask:
				pt.y = float(info.get("surface_y", 0.0)) + 0.3 + 0.8 * float((i * 37) % 10) / 9.0  # 높이는 hover_points 와 같은 식
			kept.append(pt)
	return kept

func _hug_mist_surface(volumes: Variant, runtime: Dictionary, center: Vector2, world: Variant, minute: int, weather: Dictionary, rain: float) -> void:
	if runtime.get("mist_sample_minute") != minute or runtime.get("mist_sample_rain") != rain:
		var centers: Variant = volumes.get("_surface_centers")
		if centers is Dictionary:
			(centers as Dictionary).erase("wetland")
		runtime["mist_sample_minute"] = minute
		runtime["mist_sample_rain"] = rain
	volumes.hug_surface("wetland", center, Callable(self, "_mist_water_points").bind(world, minute, weather))


func _mist_water_points(center: Vector2, count: int, world: Variant, minute: int, weather: Dictionary) -> PackedVector3Array:
	var result: PackedVector3Array = PackedVector3Array()
	if world == null or count <= 0:
		return result
	if not world.has_method("water_at"):
		return result
	for i: int in range(count):
		var frac: float = float((i * 7919) % 100) / 100.0
		var radius: float = 2.0 + 22.0 * frac
		var angle: float = TAU * float(i) / float(count) + 0.37 * float(i % 3)
		var pt_xz: Vector2 = center + Vector2(cos(angle), sin(angle)) * radius
		var w_value: Variant = world.water_at(pt_xz, minute, weather)
		if not (w_value is Dictionary):
			continue
		var w: Dictionary = w_value as Dictionary
		if String(w.get("kind", "DRY")) == "DRY":
			continue
		var depth_value: Variant = w.get("depth", 0.0)
		if not (depth_value is float or depth_value is int):
			continue
		if float(depth_value) <= 0.0:
			continue
		var surface_y_value: Variant = w.get("surface_y", NAN)
		if surface_y_value is float or surface_y_value is int:
			var surface_y: float = float(surface_y_value)
			if is_finite(surface_y):
				result.append(Vector3(pt_xz.x, surface_y + 2.0, pt_xz.y))
	return result

func _update_splash(world: Variant, p: Vector3, weather_raw: Dictionary, particles: Variant, runtime: Dictionary, wind_dir: Vector2, wind_strength: float, host: Variant = null) -> void:
	var rain_mm_h: float = 0.0
	var value: Variant = weather_raw.get("rain_mm_h", 0.0)
	if (value is float or value is int) and is_finite(float(value)):
		rain_mm_h = maxf(0.0, float(value))
	var target: float = 0.0 if _indoors(host) else clampf(rain_mm_h / 12.0, 0.0, 1.0)
	var xz := Vector2(p.x, p.z)
	var cur_pos := Vector3(p.x, float(world.height_at(xz)) + _particle_height("splash"), p.z)
	_update_particle("splash", target, cur_pos, _max_distance("splash"), particles, runtime, wind_dir, wind_strength)
	var handles: Dictionary = runtime["handles"]
	if target > 0.0 and handles.has("splash"):
		var sampler := func(center: Vector2, count: int) -> PackedVector3Array:
			var kind_of := func(at: Vector2) -> String:
				if world.has_method("water_at") and host is Object and (host as Object).get("_sim") != null:
					var sim: Object = (host as Object).get("_sim")
					if String((world.water_at(at, sim.get_total_minutes(), sim.get_weather()) as Dictionary).get("kind", "DRY")) != "DRY":
						return "water"
				return preload("res://render/step_ground.gd").at(world, at)
			return splash_spots(_open_sky(host, _make_surface_points(world, "splash", center, count)), kind_of)
		particles.hug_surface("splash", xz, sampler)

static func _indoors(host: Variant) -> bool:
	return host is Object and (host as Object).has_meta("in_cabin") and bool((host as Object).get_meta("in_cabin"))

## 바닥에 따라: 맨땅, 돌, 모래, 진흙은 다 튀고, 풀밭은 열에 하나만, 물은 셰이더의 물결만. 숨길 자리는 땅속으로 내린다
static func splash_spots(points: PackedVector3Array, kind_of: Callable) -> PackedVector3Array:
	var out := points.duplicate()
	for i: int in out.size():
		var kind: String = String(kind_of.call(Vector2(out[i].x, out[i].z)))
		if kind == "water":
			out[i].y -= 30.0
		elif kind == "grass" and i % 10 != 0:
			out[i].y -= 1.0
	return out

## 지붕과 다리 밑의 마른 땅에는 빗방울이 튀지 않는다
static func _open_sky(host: Variant, points: PackedVector3Array) -> PackedVector3Array:
	if not host is Node:
		return points
	var roofs: Array = preload("res://world/footprints.gd").of(host, preload("res://world/footprints.gd").ROOFED)
	if roofs.is_empty():
		return points
	var out := PackedVector3Array()
	for point: Vector3 in points:
		if not preload("res://world/footprints.gd").inside(roofs, Vector2(point.x, point.z), 0.0):
			out.append(point)
	return out


## 다른 저장을 불러오면 옛 자리의 효과를 모두 버린다(물보라 자리, 켜 둔 입자와 안개, 서서히 섞던 값). 비 장막은 바로 맞춘다
static func forget_shore(host: Object) -> void:  # 시험의 흉내 장면은 Node가 아니다
	host.set_meta("rain_snap", true)
	if host.has_meta("rain_cover"):
		host.remove_meta("rain_cover")
	for pair: Array in [["air_particles", "release_all"], ["air_particles", "clear_surface"], ["air_volumes", "clear_all"], ["air_director", "reset"]]:
		var held: Variant = host.get_meta(pair[0]) if host.has_meta(pair[0]) else null
		if held is Object and held.has_method(pair[1]):
			held.call(pair[1])
	var runtime: Variant = host.get_meta("air_runtime") if host.has_meta("air_runtime") else null
	if runtime is Dictionary:
		for key: String in ["shore_job", "shore_key", "shore_point", "spray_at", "air_cached_result", "air_targets", "mist_sample_minute", "mist_sample_rain", "volume_now"]:
			(runtime as Dictionary).erase(key)
		for key: String in ["handles", "anchors", "suppressed", "strengths"]:
			if (runtime as Dictionary).get(key) is Dictionary:
				(runtime[key] as Dictionary).clear()

func _update_curtain(host: Variant, parent: Variant, target: float, wind_ms: Vector2, minute: int, biome: String) -> void:
	var curtain: Variant = host.get_meta("rain_curtain") if host.has_meta("rain_curtain") else null
	var snap: bool = host.has_meta("rain_snap")  # 불러오기가 남긴 표시
	if snap:
		host.remove_meta("rain_snap")
	if curtain == null or not is_instance_valid(curtain):
		if target <= 0.0:
			host.set_meta("rain_seen_dry", true)
			return
		curtain = preload("res://render/rain_curtain.gd").new()
		parent.add_child(curtain)
		host.set_meta("rain_curtain", curtain)
		snap = snap or not host.has_meta("rain_seen_dry")
	if host.has_method("get_settings"):
		var settings: Variant = host.get_settings()
		if settings != null and is_instance_valid(settings) and settings.has_method("get_state"):
			var state: Variant = settings.get_state()
			curtain.low = state is Dictionary and state.get("graphics_tier", "HIGH") == "LOW"
	var light: float = 0.15 + 0.75 * clampf(sin(PI * float(minute - 330) / 840.0), 0.0, 1.0)
	var cover: float = _rain_cover(host, biome) if target > 0.0 else 0.0
	host.set_meta("rain_cover", cover)
	curtain.aim(target, wind_ms, light, cover, snap)

## 지붕 밑과 집 안은 1, 숲 안은 조금. 머리 위로 광선 하나만 쏜다

func _rain_cover(host: Variant, biome: String) -> float:
	if host.has_meta("in_cabin") and bool(host.get_meta("in_cabin")):
		return 1.0
	var body: Variant = host.get("_player")
	if body is CollisionObject3D and body.is_inside_tree():
		var from: Vector3 = body.global_position + Vector3(0.0, 1.8, 0.0)
		var ray := PhysicsRayQueryParameters3D.create(from, from + Vector3(0.0, 6.0, 0.0))
		ray.exclude = [body.get_rid()]
		if not body.get_world_3d().direct_space_state.intersect_ray(ray).is_empty():
			return 1.0
	return 0.45 if biome.ends_with("FOREST") else 0.0
