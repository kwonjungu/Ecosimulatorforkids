# file: scenes/main_effects.gd
# move_out.py가 원래 함수를 글자 그대로 옮겼다. host는 부른 장면이다.
extends RefCounted

const Grid = preload("res://core/grid.gd")


func _setup_effects(host: Variant, seed_value: int) -> void:
	if host.has_meta("sound"):
		var old_sound: RefCounted = host.get_meta("sound") as RefCounted
		if old_sound != null:
			old_sound.clear()
	if host.has_meta("traces"):
		var old_traces: Node3D = host.get_meta("traces") as Node3D
		if old_traces != null:
			old_traces.free()
	var traces_class := preload("res://render/traces.gd")
	var trace_log_class := preload("res://ecology/trace_log.gd")
	var soundscape_class := preload("res://audio/soundscape.gd")
	var trail_class := preload("res://play/trail.gd")
	var case_book_class := preload("res://play/case_book.gd")
	var notebook_class := preload("res://play/notebook.gd")
	var sound: RefCounted = soundscape_class.new()
	var log: RefCounted = null
	if host._sim != null:
		log = host._sim.get_trace_log() as RefCounted
	if log == null:
		log = trace_log_class.new()
	var traces: Node3D = traces_class.new()
	host.add_child(traces)
	sound.setup(host, seed_value)
	if host.has_meta("settings"):
		var settings: Variant = host.get_meta("settings")
		if settings is RefCounted and (settings as RefCounted).has_method("apply_to_sound"):
			settings.apply_to_sound(sound)
	host.set_meta("traces", traces)
	host.set_meta("log", log)
	host.set_meta("sound", sound)
	host.set_meta("trace_elapsed", 0.0)
	host.set_meta("trail", trail_class.new())
	var book: RefCounted = case_book_class.new()
	host.set_meta("case_book", book)
	host.set_meta("case", book.get_case())
	host.set_meta("notebook", notebook_class.new())
	host.set_meta("targets", [])
	host.set_meta("tracking_minute", -1)
	host.set_meta("foot_pos", Vector2(host._player.position.x, host._player.position.z) if host._player != null else Vector2.ZERO)
	host.set_meta("foot_pos_3d", host._player.position if host._player != null else Vector3.ZERO)
	host.set_meta("step_particle_handle", -1)

func _update_effects(host: Variant, delta: float) -> void:
	if host._sim == null or host._player == null or host._world == null:
		return
	_update_wind(host, delta)
	if not host.has_meta("traces") or not host.has_meta("sound"):
		return
	var traces: Node3D = host.get_meta("traces") as Node3D
	var sound: RefCounted = host.get_meta("sound") as RefCounted
	var log: RefCounted = host._sim.get_trace_log() as RefCounted
	if log == null and host.has_meta("log"):
		log = host.get_meta("log") as RefCounted
	if log != null:
		host.set_meta("log", log)
	if traces == null or log == null or sound == null:
		return
	var pos: Vector3 = host._player.position
	preload("res://scenes/main_extras.gd").update(host, pos, delta)
	var xz: Vector2 = Vector2(pos.x, pos.z)
	var minute: int = int(host._sim.get_total_minutes())
	log.advance(minute)
	var tracking_minute: int = int(host.get_meta("tracking_minute", -1))
	var first_minute_frame: bool = minute != tracking_minute
	if first_minute_frame:
		host.set_meta("tracking_minute", minute)
	host._sim.set("_player_pos", xz)  # 활성 갱신은 드문드문이어도 동물이 보는 내 자리는 매 프레임
	var active_at: Vector2 = host.get_meta("active_at", Vector2.INF) as Vector2
	var active_wait: float = float(host.get_meta("active_wait", 0.0)) + delta
	if active_wait >= 0.25 or active_at.distance_to(xz) >= 2.0 or not active_at.is_finite():
		host._sim.update_activation(xz)
		host.set_meta("active_at", xz)
		active_wait = 0.0
	host.set_meta("active_wait", active_wait)
	var targets: Array = host.get_meta("targets", []) as Array
	targets.clear()
	var pending_moves: Array = []
	var animal_results: Array = host._sim.step_animals(delta) as Array
	preload("res://ecology/wildlife_traces.gd").new().record(host, animal_results, minute, first_minute_frame)
	var animals: Array = []
	for animal_value in animal_results:
		var a: Dictionary = animal_value as Dictionary
		var position_3d: Vector3 = a.get("position_3d", Vector3.ZERO) as Vector3
		if pos.distance_to(position_3d) > 80.0:
			continue
		var species_id: String = String(a.get("species_id", ""))
		animals.append({"species_id": species_id, "position": position_3d, "action": a.get("action", ""), "eating": bool(a.get("eating", false)), "squirrel": a.get("squirrel", null), "agent_id": int(a.get("agent_id", 0))})
		var moved_distance: float = float(a.get("moved_distance", 0.0))
		var move_delta: Vector2 = Vector2.ZERO
		var raw_delta: Variant = a.get("delta", null)
		if raw_delta is Vector2:
			move_delta = raw_delta as Vector2
		if first_minute_frame and moved_distance > 0.0 and (species_id == "A02" or species_id == "A03" or species_id == "A09"):
			pending_moves.append({"species_id": species_id, "position": a.get("position", Vector2.ZERO), "position_3d": position_3d, "heading": float(a.get("heading", 0.0)), "moved_distance": moved_distance, "delta": move_delta})
		var agent_id: int = int(a.get("agent_id", 0))
		if species_id == "A06" and agent_id > 0:
			targets.append(a)
	for pending_value in pending_moves:
		var pending: Dictionary = pending_value as Dictionary
		if String(pending.get("species_id", "")) == "A06":
			continue
		var pending_position: Vector2 = pending.get("position", Vector2.ZERO) as Vector2
		var pending_position_3d: Vector3 = pending.get("position_3d", Vector3.ZERO) as Vector3
		var pending_heading: float = float(pending.get("heading", 0.0))
		var pending_distance: float = float(pending.get("moved_distance", 0.0))
		var pending_delta: Vector2 = pending.get("delta", Vector2.ZERO) as Vector2
		log.record("move", String(pending.get("species_id", "")), Grid.cell_id(Grid.world_to_cell(pending_position)), minute, pending_position_3d, pending_delta)
	host.set_meta("targets", targets)
	var renderer: RefCounted = (host.get_meta("animal_renderer") if host.has_meta("animal_renderer") else null) as RefCounted
	if renderer == null:
		renderer = preload("res://render/animal_views.gd").new() as RefCounted
		host.set_meta("animal_renderer", renderer)
	var view_assets: Dictionary = host.get_meta("view_assets", {}) as Dictionary
	var animal_scenes: Dictionary = view_assets.get("animals", {}) as Dictionary
	var animal_views: Dictionary = renderer.update(host, animal_results, animal_scenes, pos, delta) as Dictionary
	host.set_meta("animal_views", animal_views)
	var wings: RefCounted = (host.get_meta("animal_wings") if host.has_meta("animal_wings") else null) as RefCounted
	if wings == null:
		wings = preload("res://scenes/motion_wings.gd").new() as RefCounted
		host.set_meta("animal_wings", wings)
	wings.tick(host, delta)
	if host.has_method("watch_animals"):
		host.call("watch_animals", targets, host.get_meta("animal_views", {}))
	var elapsed: float = float(host.get_meta("trace_elapsed")) + delta
	if elapsed >= 0.5:
		traces.refresh(log, pos)
		elapsed -= 0.5
	host.set_meta("trace_elapsed", elapsed)
	var weather: Dictionary = host._sim.get_weather() as Dictionary
	var rain: float = clampf(float(weather.get("rain_mm_h", 0.0)) / 12.0, 0.0, 1.0)
	var wind_strength: float = clampf(float(weather.get("wind_mps", 0.0)) / 10.0, 0.0, 1.5)
	var biome: String = String(host._world.biome_at(xz))
	var species_counts: Dictionary = host.get_meta("live_totals", {}) as Dictionary
	var totals_wait: float = float(host.get_meta("live_totals_wait", 1.0)) + delta
	if totals_wait >= 1.0 and host._sim.has_method("get_all_live_totals"):
		species_counts = host._sim.get_all_live_totals() as Dictionary
		host.set_meta("live_totals", species_counts)
		totals_wait = 0.0
	host.set_meta("live_totals_wait", totals_wait)
	var state: Dictionary = {"minute_of_day": minute % 1440, "biome": biome, "water_distance_m": host._water_distance_m(xz, biome), "animals": animals, "species_counts": species_counts, "rain": rain, "wind_strength": wind_strength}
	sound.update(state, delta, pos)
	var prev_foot: Vector2 = host.get_meta("foot_pos", xz) as Vector2
	var prev_foot_3d: Vector3 = Vector3(prev_foot.x, pos.y, prev_foot.y)
	if host.has_meta("foot_pos_3d"):
		var stored_foot_3d: Variant = host.get_meta("foot_pos_3d")
		if stored_foot_3d is Vector3:
			prev_foot_3d = stored_foot_3d as Vector3
	host.set_meta("foot_pos", xz)
	host.set_meta("foot_pos_3d", pos)
	var moved: float = prev_foot_3d.distance_to(pos)
	var stepped: bool = false
	var walking: bool = false
	if moved > 0.0001 and moved <= maxf(6.0, 12.0 * delta):
		walking = true
		var surface: String = "dirt"
		var is_water: bool = false
		if host._world.has_method("water_at"):
			var water_value: Variant = host._world.water_at(xz, minute, weather)
			if water_value is Dictionary:
				is_water = float((water_value as Dictionary).get("depth", 0.0)) > 0.05
		var in_cabin: bool = false
		var cabin_floor: StaticBody3D = host.get_node_or_null("SettlementRoot/LM_settlement/Foundation/CabinFloor") as StaticBody3D
		if cabin_floor != null:
			var foundation: Node3D = cabin_floor.get_parent() as Node3D
			if foundation != null:
				var cabin: Node3D = foundation.get_parent() as Node3D
				if cabin != null:
					var local: Vector3 = cabin.global_transform.affine_inverse() * host._player.global_position
					in_cabin = absf(local.x) < 2.33 and absf(local.z) < 1.93
		if in_cabin:
			surface = "plank"
		elif is_water:
			surface = "water"
		elif biome == "BEACH":
			surface = "sand"
		elif biome == "MEADOW" or biome == "LOWLAND_FOREST":
			surface = "grass"
		else:
			surface = "dirt"
		var steps: int = int(sound.update_footsteps(moved, surface))
		if steps > 0:
			stepped = true
			host.set_meta("step_stop_time", 0.0)
			var step_particles: Variant = host.get_meta("step_particles") if host.has_meta("step_particles") else null
			if step_particles == null:
				step_particles = preload("res://render/particles.gd").new()
				step_particles.setup(host, 24, 4000)
				host.set_meta("step_particles", step_particles)
			if step_particles is Object and step_particles.has_method("spawn"):
				var prev_handle: int = int(host.get_meta("step_particle_handle", -1))
				if prev_handle >= 1 and step_particles.has_method("release"):
					step_particles.release(prev_handle)
				var particle_kind: String = "splash" if surface == "water" else "footstep"
				var handle: int = int(step_particles.spawn(particle_kind, pos, 1.0))
				host.set_meta("step_particle_handle", handle if handle >= 1 else -1)
	if not stepped:
		_tick_step_particle_stop(host, delta, walking)

func _tick_step_particle_stop(host: Variant, delta: float, walking: bool) -> void:
	var handle: int = int(host.get_meta("step_particle_handle", -1))
	if handle < 1:
		host.set_meta("step_stop_time", 0.0)
		return
	if walking:
		host.set_meta("step_stop_time", 0.0)
		return
	var step_particles: Variant = host.get_meta("step_particles") if host.has_meta("step_particles") else null
	if not (step_particles is Object) or not step_particles.has_method("release"):
		return
	var stop_time: float = float(host.get_meta("step_stop_time", 0.0)) + delta
	if stop_time < 0.25:
		host.set_meta("step_stop_time", stop_time)
		return
	step_particles.release(handle)
	host.set_meta("step_particle_handle", -1)
	host.set_meta("step_stop_time", 0.0)

func _update_wind(host: Variant, delta: float) -> Dictionary:
	if host._sim == null or host._world == null:
		return {"ok": false}
	var dir: Vector2 = Vector2(1.0, 0.3).normalized()
	var dt: float = delta if is_finite(delta) and delta >= 0.0 else 0.0
	var w: Dictionary = host._sim.get_weather() as Dictionary
	var raw: float = float(w.get("wind_mps", 0.0))
	if not is_finite(raw) or raw < 0.0:
		raw = 0.0
	elif raw > 30.0:
		raw = 30.0
	var kind: String = String(w.get("kind", ""))
	var gust_target: float = 1.0 if kind == "GUST" else 0.0
	var speed: float = 0.0
	var gust_env: float = 0.0
	var clock: float = 0.0
	if not host.has_meta("wind_speed_mps"):
		speed = raw
		gust_env = gust_target
		clock = 0.0
	else:
		var factor: float = clampf(dt / 3.0, 0.0, 1.0)
		speed = lerpf(float(host.get_meta("wind_speed_mps", 0.0)), raw, factor)
		gust_env = lerpf(float(host.get_meta("wind_gust_env", 0.0)), gust_target, factor)
		clock = float(host.get_meta("wind_clock", 0.0)) + dt
	var along: float = 0.0
	if host._player != null:
		var p: Vector3 = host._player.position
		along = p.x * dir.x + p.z * dir.y
	var phase: float = TAU * (clock / 8.0 - along / 120.0)
	var gust: float = 0.3 * gust_env * sin(phase)
	var speed_now: float = maxf(0.0, speed * (1.0 + gust))
	var strength: float = clampf(speed_now / 10.0, 0.0, 1.5)
	host.set_meta("wind_speed_mps", speed)
	host.set_meta("wind_gust_env", gust_env)
	host.set_meta("wind_clock", clock)
	var wind_now: Dictionary = {"speed_mps": speed_now, "dir": dir, "strength": strength, "gust": gust}
	host.set_meta("wind_now", wind_now)
	host._world.set_meta("wind_now", wind_now)
	if not host.has_meta("wind_globals"):
		var found: Array = []
		var param_names: Array[StringName] = RenderingServer.global_shader_parameter_get_list()
		for param_value in param_names:
			var param_name: String = String(param_value)
			if param_name == "grove_wind" or param_name == "grove_wind_dir":
				found.append(param_name)
		host.set_meta("wind_globals", found)
	var names: Array = host.get_meta("wind_globals")
	var sent: Array = [strength, dir]
	if not names.is_empty() and host.get_meta("wind_sent", []) != sent:
		for param_name in names:
			if param_name == "grove_wind":
				RenderingServer.global_shader_parameter_set("grove_wind", strength)
			elif param_name == "grove_wind_dir":
				RenderingServer.global_shader_parameter_set("grove_wind_dir", dir)
		host.set_meta("wind_sent", sent)
	var cloud_offset: Vector2 = host.get_meta("cloud_offset", Vector2.ZERO)
	cloud_offset += dir * (strength * 0.02 * dt)
	host.set_meta("cloud_offset", cloud_offset)
	var sky_mat: Variant = host.get("_sky_mat")
	if sky_mat is ShaderMaterial:
		sky_mat.set_shader_parameter("wind_dir", dir)
		sky_mat.set_shader_parameter("wind_strength", strength)
		sky_mat.set_shader_parameter("cloud_offset", cloud_offset)
	return wind_now
