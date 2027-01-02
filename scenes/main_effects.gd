# file: scenes/main_effects.gd
# move_out.py가 원래 함수를 글자 그대로 옮겼다. host는 부른 장면이다.
extends RefCounted

const StepGround := preload("res://render/step_ground.gd")

const Grid = preload("res://core/grid.gd")


const FootBeat := preload("res://audio/foot_beat.gd")

const WaterEar := preload("res://audio/water_ear.gd")

const FireSound := preload("res://audio/fire_sound.gd")

func _setup_effects(host: Variant, seed_value: int) -> void:
	if host.has_meta("step_particles"):  # 다시 세울 때 옛 걸음 입자를 치운다. 손잡이를 잃으면 계속 뿜는다
		host.get_meta("step_particles").dispose()
		host.remove_meta("step_particles")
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
	preload("res://scenes/main_rain_traces.gd").new().record(host)  # 발자국보다 먼저. 나중이면 막 찍힌 자국이 씻기고 젖은 땅의 자국이 마른 것이 된다
	var tracking_minute: int = int(host.get_meta("tracking_minute", -1))
	var first_minute_frame: bool = minute != tracking_minute
	# 발자국은 한 프레임이 아니라 지난 1게임분의 이동으로 남긴다. 시각이 건너뛰면(불러오기) 모은 것을 버린다
	var walked: Dictionary = host.get_meta("walked", {}) as Dictionary
	# 첫 갱신(새 게임, 불러온 직후)과 시간이 건너뛴 갱신은 모으기만 하고 적지 않는다. 적으면 한 프레임의 움직임이 헛발자국이 된다
	var defer_record: bool = tracking_minute == -1 or absi(minute - tracking_minute) > 1
	var record_moves: bool = first_minute_frame and not defer_record
	if defer_record:
		walked.clear()
	if first_minute_frame:
		host.set_meta("tracking_minute", minute)
	host._sim.set("_player_pos", xz)  # 활성 갱신은 드문드문이어도 동물이 보는 내 자리는 매 프레임
	var active_at: Vector2 = host.get_meta("active_at", Vector2.INF) as Vector2
	var active_wait: float = float(host.get_meta("active_wait", 0.0)) + delta
	if active_wait >= 0.25 or active_at.distance_to(xz) >= 2.0 or not active_at.is_finite():
		var activation: Variant = host._sim.get_activation() if host._sim.has_method("get_activation") else null
		if activation is Object:
			activation.set("list_agents", false)  # 돌려받는 동물 목록(200마리 사본 두 벌)은 쓰지 않는다
		host._sim.update_activation(xz)
		host.set_meta("active_at", xz)
		active_wait = 0.0
	host.set_meta("active_wait", active_wait)
	var targets: Array = host.get_meta("targets", []) as Array
	targets.clear()
	var pending_moves: Array = []
	var wander: Object = host._sim.get_wander() as Object if host._sim.has_method("get_wander") else null
	if wander != null and wander.has_method("set_world") and not wander.has_world() and host.has_method("get_world_builder") and host.get_world_builder() != null:
		wander.set_world(Callable(host.get_world_builder(), "height_at"), preload("res://world/cover.gd").near.bind(host))
	var animal_results: Array = host._sim.step_animals(delta) as Array
	preload("res://ecology/wildlife_traces.gd").new().record(host, animal_results, minute, first_minute_frame)
	var animals: Array = []
	for animal_value in animal_results:
		var a: Dictionary = animal_value as Dictionary
		var position_3d: Vector3 = a.get("position_3d", Vector3.ZERO) as Vector3
		var far: bool = pos.distance_to(position_3d) > 80.0
		var wet: bool = bool(a.get("wet", false))
		if not walked.is_empty() and (wet or far) and walked.has(int(a.get("agent_id", 0))):
			# 물에 들거나 80m 밖으로 나가면 모은 걸음을 마지막 자리에 바로 남긴다. 돌아오면 새로 모은다(잇으면 자국 방향이 틀어진다)
			var left: Vector3 = walked[int(a.get("agent_id", 0))]
			walked.erase(int(a.get("agent_id", 0)))
			if left.z >= 0.3:  # 물가에서 들락거리는 잔걸음은 남기지 않는다
				var back: Vector2 = a.get("delta", Vector2.ZERO)  # 이번 몫은 모은 것에 없으니 끝점에서도 뺀다
				pending_moves.append({"species_id": String(a.get("species_id", "")), "position": (a.get("position", Vector2.ZERO) as Vector2) - back, "position_3d": position_3d - Vector3(back.x, 0.0, back.y), "moved_distance": left.z, "delta": Vector2(left.x, left.y)})
		if far:
			continue
		var species_id: String = String(a.get("species_id", ""))
		animals.append({"species_id": species_id, "position": position_3d, "action": a.get("action", ""), "eating": bool(a.get("eating", false)), "squirrel": a.get("squirrel", null), "agent_id": int(a.get("agent_id", 0))})
		var moved_distance: float = float(a.get("moved_distance", 0.0))
		var move_delta: Vector2 = Vector2.ZERO
		var raw_delta: Variant = a.get("delta", null)
		if raw_delta is Vector2:
			move_delta = raw_delta as Vector2
		if (species_id == "A03" or species_id == "A09") and not bool(a.get("wet", false)):
			var walker: int = int(a.get("agent_id", 0))
			var sum: Vector3 = walked.get(walker, Vector3.ZERO) as Vector3  # x, y는 이동 벡터 합, z는 걸은 거리 합
			sum += Vector3(move_delta.x, move_delta.y, maxf(0.0, moved_distance))
			if not record_moves:  # 기록하는 프레임의 몫은 모은 것에 섞지 않는다
				walked[walker] = sum
			elif sum.z > 0.0:
				pending_moves.append({"species_id": species_id, "position": a.get("position", Vector2.ZERO), "position_3d": position_3d, "heading": float(a.get("heading", 0.0)), "moved_distance": sum.z, "delta": Vector2(sum.x, sum.y)})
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
	if record_moves:
		walked.clear()
	host.set_meta("walked", walked)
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
	# 활성 갱신과 그다음 프레임의 동물 고르기를 피해 돈다. 프레임이 느리면(0.05초) 기다리지 않는다
	if elapsed >= 0.5 and (active_wait >= 0.03 or delta >= 0.05):
		traces.refresh(log, pos)
		elapsed = fposmod(elapsed, 0.5)  # 멈칫 뒤 밀린 몫은 버린다. 여러 프레임 잇달아 다시 그리지 않게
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
	var state: Dictionary = {"minute_of_day": minute % 1440, "biome": biome, "water_distance_m": host._water_distance_m(xz, biome), "animals": _by_water(host, animals, minute, weather), "species_counts": species_counts, "rain": rain, "wind_strength": wind_strength}
	if host._world.has_method("water_at"):
		state.merge(WaterEar.near(host._world, xz, minute % 1440, weather))
	var in_cabin: bool = _in_cabin(host)
	host.set_meta("in_cabin", in_cabin)
	if host.get("_player") is Node:
		preload("res://render/indoor_body.gd").tick(host._player, in_cabin)
	state["sheltered"] = in_cabin or _in_tent(host)
	sound.update(state, delta, pos)
	if host is Node:
		FireSound.tick(host, sound)
	var prev_foot: Vector2 = host.get_meta("foot_pos", xz) as Vector2
	var prev_foot_3d: Vector3 = Vector3(prev_foot.x, pos.y, prev_foot.y)
	if host.has_meta("foot_pos_3d"):
		var stored_foot_3d: Variant = host.get_meta("foot_pos_3d")
		if stored_foot_3d is Vector3:
			prev_foot_3d = stored_foot_3d as Vector3
	host.set_meta("foot_pos", xz)
	host.set_meta("foot_pos_3d", pos)
	var moved: float = prev_foot_3d.distance_to(pos)
	# 땅에서 떨어져 오르내리는 중이면 걸음이 아니다(내려앉는 소리는 따로 난다)
	var body: Variant = host.get("_player")
	var airborne: bool = body is CharacterBody3D and not body.is_on_floor() and absf(body.velocity.y) > 0.5 and absf(pos.y - prev_foot_3d.y) > 0.5 * delta and body.get("swimming") != true
	var stepped: bool = false
	var walking: bool = false
	# 몸(뼈대)이 있으면 발이 닿는 프레임에, 없으면 걸은 거리로 소리를 낸다
	var beat: RefCounted = host.get_meta("foot_beat") if host.has_meta("foot_beat") else null
	if beat == null:
		beat = FootBeat.new()
		host.set_meta("foot_beat", beat)
	var rigged: bool = body is Node3D and (body as Node3D).is_inside_tree() and beat.ready(body) and body.get("swimming") != true
	var downs: int = beat.tick(body, Vector2(body.velocity.x, body.velocity.z).length(), delta) if rigged else 0
	if moved > 0.0001 and moved <= maxf(6.0, 12.0 * delta) and not airborne and not (body is Object and body.get("swimming") == true):  # 헤엄에는 걸음이 없다
		walking = true
	if walking and (not rigged or downs > 0):
		var surface: String = "dirt"
		var is_water: bool = false
		var deck: String = ""
		if host._world.has_method("water_at"):
			# 걷는 것과 같은 수심으로 본다(습지의 마른 땅에서 첨벙거리지 않게)
			var water_value: Variant = host._wade(xz, minute, weather) if host.has_method("_wade") else host._world.water_at(xz, minute, weather)
			if water_value is Dictionary:
				if host is Node:
					deck = preload("res://scenes/main_deck.gd").surface(host, pos, water_value)
				is_water = float((water_value as Dictionary).get("depth", 0.0)) > 0.05
		if in_cabin:
			surface = "plank"
		elif deck != "":
			surface = deck
		elif is_water:
			surface = "water"
		else:
			surface = _ground(host, xz, biome)
		var steps: int = 0
		if rigged and sound.has_method("step_contact"):
			var flat := Vector2((body as CharacterBody3D).velocity.x, (body as CharacterBody3D).velocity.z)
			steps = int(sound.step_contact(surface, flat.length(), "floor" if in_cabin else ""))
		else:
			steps = int(sound.update_footsteps(moved, surface))
		if steps > 0:
			stepped = true
			host.set_meta("step_stop_time", 0.0)
			var step_particles: Variant = host.get_meta("step_particles") if host.has_meta("step_particles") else null
			if step_particles == null:
				step_particles = preload("res://render/particles.gd").new()
				step_particles.keep_visible = true
				step_particles.setup(host, 24, 4000)
				host.set_meta("step_particles", step_particles)
			if step_particles is Object and step_particles.has_method("spawn"):
				var prev_handle: int = int(host.get_meta("step_particle_handle", -1))
				if prev_handle >= 1 and step_particles.has_method("release"):
					step_particles.release(prev_handle)
				var particle_kind: String = "splash" if surface == "water" else "footstep"
				# 물 첨벙임은 motion_wade가 낸다. 진흙, 바위, 나무 바닥에서는 먼지가 나지 않는다
				var handle: int = -1 if surface == "mud" or surface == "rock" or surface == "plank" or surface == "floor" or (particle_kind == "splash" and host.has_meta("water_fx")) else int(step_particles.spawn(particle_kind, pos, 1.0))
				host.set_meta("step_particle_handle", handle if handle >= 1 else -1)
	if not stepped:
		_tick_step_particle_stop(host, delta, walking)
	if host.has_meta("tread"):
		(host.get_meta("tread") as RefCounted).call("tick", delta, log.events, xz, walking, animals)

## 눈에 보이는 땅(sand, mud, grass, dirt, rock). 한 번 재는 값이 무거워 0.5m 움직였을 때만 다시 잰다

func _ground(host: Variant, xz: Vector2, biome: String) -> String:
	var kept: Array = host.get_meta("step_ground", [])
	if kept.size() == 2 and (kept[0] as Vector2).distance_to(xz) < 0.5:
		return kept[1]
	var kind: String = "dirt"
	if host._world.get("_waterways") is Dictionary:
		kind = StepGround.at(host._world, xz)
	elif biome == "BEACH":  # 땅 자료가 없는 세계는 군계 이름으로 본다
		kind = "sand"
	elif biome == "MEADOW" or biome == "LOWLAND_FOREST":
		kind = "grass"
	if kind == "dirt" and StepGround.rocky > 0.3:  # 돌 부스러기가 많은 흙은 자갈 소리
		kind = "gravel"
	host.set_meta("step_ground", [xz, kind])
	return kind

## 주인공이 오두막 벽 안에 있는가. 발소리, 빗소리, 비에 숙이기가 함께 쓴다
## 천막 안인가(천막은 야영지 가운데의 1.4 x 2.6m)

func _in_cabin(host: Variant) -> bool:
	var floor_body: Node = host.get_node_or_null("SettlementRoot/LM_settlement/Foundation/CabinFloor") as Node
	if floor_body == null:
		return false
	var foundation: Node3D = floor_body.get_parent() as Node3D
	var cabin: Node3D = foundation.get_parent() as Node3D if foundation != null else null
	if cabin == null:
		return false
	var local: Vector3 = cabin.global_transform.affine_inverse() * (host._player as Node3D).global_position
	return absf(local.x) < 2.33 and absf(local.z) < 1.93

## 불러온 뒤: 옛 자리의 발자국 그림, 젖은 발자국, 발먼지, 물살을 치운다
static func clear_steps(host: Variant) -> void:
	var motion: Node = host.get_node_or_null("MainMotion") if host is Node else null
	if motion != null:
		motion.call("reset_state")
	if host.has_meta("tread"):
		host.get_meta("tread").clear()
	host.remove_meta("player_tracks_last")
	for key: String in ["step_ground", "dust_checked"]:  # 옛 자리의 땅 소리와 먼지로 첫 발을 딛지 않게
		if host.has_meta(key):
			host.remove_meta(key)
	var tracks: Variant = host.get_meta("player_tracks_root") if host.has_meta("player_tracks_root") else null
	if is_instance_valid(tracks) and tracks is Node:
		for print_node: Node in (tracks as Node).get_children():
			print_node.free()
	var water_fx: Variant = host.get_meta("water_fx") if host.has_meta("water_fx") else null
	if is_instance_valid(water_fx) and water_fx.get("prints") != null:
		for i: int in water_fx.prints.instance_count:
			water_fx.prints.set_instance_color(i, Color(0, 0, 0, 0))
	if host.has_meta("step_particles"):
		host.get_meta("step_particles").dispose()
		host.remove_meta("step_particles")
	host.set_meta("step_particle_handle", -1)
	host.set_meta("step_stop_time", 0.0)
	# 옛 강의 물살이 남아 밀지 않게. 헤엄을 되살린 뒤에 불린다
	var body: Variant = host.get("_player")
	if body is Node3D:
		body.remove_meta("water_flow")
		if body.get("swimming") == true:  # 저장 자리의 물살(motion_wade 와 같은 세기)
			var here: Dictionary = host._wade(Vector2(body.position.x, body.position.z), host._current_minute(), host._sim.get_weather())
			var flow: Vector2 = here.get("flow", Vector2.ZERO)
			body.set_meta("water_flow", flow.normalized() * 0.3 if flow.length() > 0.01 else Vector2.ZERO)

func _tick_step_particle_stop(host: Variant, delta: float, walking: bool) -> void:
	var handle: int = int(host.get_meta("step_particle_handle", -1))
	if handle < 1:
		host.set_meta("step_stop_time", 0.0)
		return
	var left: bool = walking and _left_dust(host)  # 먼지 안 나는 바닥으로 넘어갔으면 다음 걸음을 안 기다리고 거둔다
	if walking and not left:
		host.set_meta("step_stop_time", 0.0)
		return
	var step_particles: Variant = host.get_meta("step_particles") if host.has_meta("step_particles") else null
	if not (step_particles is Object) or not step_particles.has_method("release"):
		return
	var stop_time: float = float(host.get_meta("step_stop_time", 0.0)) + delta
	if stop_time < 0.25 and not left:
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
	# 설정 창을 열면 구름 결(time_sec)이 멈춘다. 구름 자리도 함께 멈춘다. 나무와 풀은 셰이더 시계로 흔들려 그대로 흐른다
	if not bool(host.get_meta("settings_open", false)):
		cloud_offset += dir * (strength * 0.02 * dt)
	host.set_meta("cloud_offset", cloud_offset)
	var sky_mat: Variant = host.get("_sky_mat")
	if sky_mat is ShaderMaterial:
		sky_mat.set_shader_parameter("wind_dir", dir)
		sky_mat.set_shader_parameter("wind_strength", strength)
		sky_mat.set_shader_parameter("cloud_offset", cloud_offset)
	return wind_now

## 걷는 발밑이 먼지가 안 나는 곳(집 안, 바위, 진흙, 널, 물 첨벙)인가. 0.25m 움직였을 때만 다시 본다
func _left_dust(host: Variant) -> bool:
	if not host.has_meta("foot_pos_3d"):
		return false
	var pos: Vector3 = host.get_meta("foot_pos_3d")
	var xz := Vector2(pos.x, pos.z)
	if (host.get_meta("dust_checked", Vector2.INF) as Vector2).distance_to(xz) < 0.25:
		return false
	host.set_meta("dust_checked", xz)
	if _in_cabin(host):
		return true
	var deck: String = ""
	var depth: float = 0.0
	if host._world.has_method("water_at"):
		var minute: int = int(host._sim.get_total_minutes())
		var weather: Dictionary = host._sim.get_weather()
		var water: Dictionary = host._wade(xz, minute, weather) if host.has_method("_wade") else host._world.water_at(xz, minute, weather)
		depth = float(water.get("depth", 0.0))
		deck = preload("res://scenes/main_deck.gd").surface(host, pos, water)
	if deck != "":
		return deck == "plank" or deck == "rock"
	if depth > 0.05:
		return host.has_meta("water_fx")
	var ground: Array = host.get_meta("step_ground", [])
	return ground.size() == 2 and (ground[0] as Vector2).distance_to(xz) < 0.6 and ground[1] in ["mud", "rock"]

func _in_tent(host: Variant) -> bool:
	var camp: Node3D = host.get_node_or_null("SettlementRoot/LM_camp") as Node3D
	if camp == null or not camp.is_inside_tree():
		return false
	var local: Vector3 = camp.global_transform.affine_inverse() * (host._player as Node3D).global_position
	return absf(local.x) < 0.9 and absf(local.z) < 1.3

## 개구리(A07)는 물 곁 8m 안의 것만 운다

func _by_water(host: Variant, animals: Array, minute: int, weather: Dictionary = {}) -> Array:
	return animals.filter(func(a: Dictionary) -> bool:
		if String(a.get("species_id", "")) != "A07" or not host._world.has_method("water_at"):
			return true
		var p: Vector3 = a.get("position", Vector3.ZERO)
		for k: int in 9:
			var at := Vector2(p.x, p.z) + (Vector2.ZERO if k == 8 else Vector2.from_angle(TAU * k / 8.0) * 8.0)
			if float((host._world.water_at(at, minute % 1440, weather) as Dictionary).get("depth", 0.0)) > 0.02:
				return true
		return false)
