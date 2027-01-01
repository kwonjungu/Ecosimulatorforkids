# file: audio/soundscape.gd
extends RefCounted

const Synth = preload("res://audio/synth.gd")
const Water := preload("res://world/water.gd")

const MAX_3D_VOICES := 12
const MAX_VOICE_DISTANCE_M := 48.0
const AMBIENCE_FADE_RATE := 0.8
const SHELTERED_GAIN := 0.6
const SHELTER_FADE_SEC := 0.5
const MIN_DB := -60.0
const FISH_REFERENCE := 20.0
const CALL_BASE_RATE := {"A02": 0.16, "A05": 0.10, "A06": 0.14, "A07": 0.08, "A08": 0.12, "A09": 0.06, "A10": 0.05}
const CALL_DURATION := {"A02": 0.60, "A05": 0.70, "A06": 0.50, "A07": 0.80, "A08": 1.20, "A09": 0.60, "A10": 0.50}

const ACTIVITY_WINDOWS := {"A02": [[19.0, 24.0], [0.0, 5.0]], "A05": [[5.0, 12.0], [16.0, 20.0]], "A06": [[19.0, 24.0], [0.0, 4.0], [5.0, 10.0]], "A07": [[17.0, 24.0], [0.0, 6.0]], "A08": [[6.0, 18.0]], "A09": [[7.0, 18.0]], "A10": [[5.0, 19.0]]}

const STRIDES := {"grass": 1.9, "sand": 1.7, "dirt": 1.8, "plank": 1.5, "water": 1.4, "mud": 1.6, "rock": 1.75, "gravel": 1.75, "floor": 1.5}
const StepVoice := preload("res://audio/step_voice.gd")
const EXTRA_SURFACES: Array[String] = ["gravel", "floor"]  # 발이 닿을 때만 쓰는 것
const SURFACE_GAIN := {"plank": 1.0, "water": 0.9, "sand": 0.65, "grass": 0.6, "mud": 0.7, "rock": 0.6, "gravel": 0.65, "floor": 0.9}

var _parent: Node3D = null
var _seed: int = 0
var _voice_players: Array = []
var _voice_active: PackedByteArray = PackedByteArray()
var _voice_until: PackedFloat32Array = PackedFloat32Array()
var _voice_seq: PackedInt32Array = PackedInt32Array()
var _voice_species: Array[String] = []
var _voice_counter: int = 0
var _amb_players: Dictionary = {}
var _amb_levels: Dictionary = {"wind": 0.0, "rain": 0.0, "waves": 0.0, "water": 0.0}
var _shelter_gain: float = 1.0
var _step_player: AudioStreamPlayer = null
var _rain_streams: Array = []  # [바깥 비, 지붕 밑의 둔한 비]
var _last_variant: Dictionary = {}
var _master: float = 1.0
var _ambience: float = 1.0
var _effects: float = 1.0
var _call_acc: Dictionary = {}
var _call_counts: Dictionary = {}
var _call_cursor: Dictionary = {}
var _time_sec: float = 0.0
var _step_accum: float = 0.0
var _wade_sound: bool = false
var _step_count: int = 0
var _last_surface: String = "dirt"

var _ear: Dictionary = {}

var _craft_player: AudioStreamPlayer = null
# 소리 합성은 하나에 10~45ms라 처음 낼 때 만들면 화면이 끊긴다. 켤 때 작업 스레드에서 미리 만든다
var _warm_task: int = -1
var _warm_box: Dictionary = {}
var _kept: Dictionary = {}  # reset 이 남긴 미리 만든 소리. 다음에 소리를 쓸 때 _ear 로 돌아간다

static func _warm_wavs(box: Dictionary, seed_value: int, call_ids: Array) -> void:
	var calls: Dictionary = {}
	for id: String in call_ids:
		calls[id] = Synth.make_call(id, seed_value + 53)
	var steps: Dictionary = {}
	for surface: String in STRIDES.keys():
		if not EXTRA_SURFACES.has(surface):
			steps[surface] = Synth.make_footstep(surface, seed_value + 67)
	var acts: Dictionary = {}
	for act: String in ["cloth", "grass_pull", "fruit_pop", "swish", "axe_hit", "dirt_dig", "craft_tap", "drink_gulp", "tree_crack", "tree_thud"]:
		acts[act] = Synth.make_action_sound(act, seed_value + 173)
	box["step_variants"] = StepVoice.make_all(STRIDES.keys(), seed_value)
	box["call_wavs"] = calls
	box["step_wavs"] = steps
	box["action_wavs"] = acts

func _take_warm(wait: bool) -> void:
	if not _kept.is_empty():
		_ear.merge(_kept)
		_kept = {}
	if _warm_task < 0 or (not wait and not WorkerThreadPool.is_task_completed(_warm_task)):
		return
	WorkerThreadPool.wait_for_task_completion(_warm_task)
	_warm_task = -1
	for key: String in _warm_box.keys():
		if not (_ear.get(key) is Dictionary):
			_ear[key] = {}
		(_ear[key] as Dictionary).merge(_warm_box[key])
	_warm_box = {}

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _warm_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_warm_task)

func setup(parent: Node3D, seed_value: int = 0, max_voices: int = MAX_3D_VOICES) -> void:
	clear()
	_seed = seed_value
	_parent = parent
	if parent == null:
		return
	var count: int = clamp(max_voices, 1, MAX_3D_VOICES)
	for i in count:
		var p: AudioStreamPlayer3D = AudioStreamPlayer3D.new()
		p.name = "CallVoice%d" % i
		p.max_distance = MAX_VOICE_DISTANCE_M
		p.unit_size = 1.0
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		parent.add_child(p)
		_voice_players.append(p)
		_voice_active.append(0)
		_voice_until.append(0.0)
		_voice_seq.append(0)
		_voice_species.append("")
	var defs: Array = [
		["wind", Synth.make_wind(seed_value + 11, 2.0)],
		["rain", Synth.make_rain(seed_value + 23, 0.55, 2.0)],
		["waves", Synth.make_waves(seed_value + 37, 6.0, 6.0)],
		["water", Synth.make_stream(seed_value + 41, 2.0)],
	]
	for d in defs:
		var ap: AudioStreamPlayer = AudioStreamPlayer.new()
		ap.name = String(d[0])
		ap.stream = d[1]
		ap.volume_db = MIN_DB
		parent.add_child(ap)
		if parent.is_inside_tree():
			ap.play()
		else:
			ap.autoplay = true
		_amb_players[String(d[0])] = ap
		_amb_levels[String(d[0])] = 0.0
	_rain_streams = [_amb_players["rain"].stream, Synth.make_rain_inside(seed_value + 29, 2.0)]
	_limit_master()
	_step_player = AudioStreamPlayer.new()
	_step_player.name = "FootstepPlayer"
	_step_player.volume_db = MIN_DB
	parent.add_child(_step_player)
	_craft_player = AudioStreamPlayer.new()
	_craft_player.name = "CraftPlayer"
	_craft_player.volume_db = MIN_DB
	parent.add_child(_craft_player)
	_warm_box = {}
	_ear["eat_wav"] = make_eat_sound(_seed + 97)
	_warm_task = WorkerThreadPool.add_task(_warm_wavs.bind(_warm_box, _seed, CALL_BASE_RATE.keys()))

func clear() -> void:
	_take_warm(true)
	for p in _voice_players:
		if is_instance_valid(p):
			if p.get_parent() != null:
				p.get_parent().remove_child(p)
			p.free()
	_voice_players.clear()
	_voice_active = PackedByteArray()
	_voice_until = PackedFloat32Array()
	_voice_seq = PackedInt32Array()
	_voice_species.clear()
	for k in _amb_players.keys():
		var p: Node = _amb_players[k]
		if is_instance_valid(p):
			if p.get_parent() != null:
				p.get_parent().remove_child(p)
			p.free()
	_amb_players.clear()
	_rain_streams = []
	if is_instance_valid(_step_player):
		if _step_player.get_parent() != null:
			_step_player.get_parent().remove_child(_step_player)
		_step_player.free()
	_step_player = null
	if is_instance_valid(_craft_player):
		if _craft_player.get_parent() != null:
			_craft_player.get_parent().remove_child(_craft_player)
		_craft_player.free()
	_craft_player = null
	_parent = null
	_call_acc.clear()
	_call_counts.clear()
	_call_cursor.clear()
	_step_accum = 0.0
	_step_count = 0
	_last_surface = "dirt"
	_time_sec = 0.0
	_ear.clear()

func update(state: Dictionary, delta: float, cam_pos: Vector3, time_sec: float = -1.0) -> Dictionary:
	_take_warm(false)
	var d: float = _num_or(delta, 0.0)
	d = clamp(d, 0.0, 5.0) if is_finite(d) else 0.0
	if time_sec >= 0.0 and is_finite(time_sec):
		_time_sec = time_sec
	else:
		_time_sec += d
	var cur_focus: float = clampf(float(_ear.get("focus", 0.0)), 0.0, 1.0)
	var speed: float = -1.0
	var cam_jump: float = 0.0
	if _ear.has("last_cam_pos") and _ear["last_cam_pos"] is Vector3:
		var jump_prev: Vector3 = _ear["last_cam_pos"]
		cam_jump = Vector2(jump_prev.x, jump_prev.z).distance_to(Vector2(cam_pos.x, cam_pos.z))
	if state.has("player_speed"):
		speed = maxf(0.0, _num_or(state.get("player_speed", 0.0), 0.0))
	elif _ear.has("last_cam_pos") and d > 0.0001 and _ear["last_cam_pos"] is Vector3:
		var prev_pos: Vector3 = _ear["last_cam_pos"]
		speed = Vector2(prev_pos.x, prev_pos.z).distance_to(Vector2(cam_pos.x, cam_pos.z)) / d
	if speed >= 0.0:
		var target_focus: float = 1.0 if speed <= 0.25 else 0.0
		var rate_f: float = 0.8 if target_focus > cur_focus else 2.5
		cur_focus = move_toward(cur_focus, target_focus, rate_f * d)
	var startle: float = clampf(float(_ear.get("startle", 0.0)), 0.0, 1.0)
	if speed >= 0.0 and cam_jump <= 5.0:
		var startle_target: float = 0.0
		var startle_rate: float = 0.85 / 8.0
		if speed >= 4.4:
			startle_target = 0.85
			startle_rate = 0.85 / 0.4
		elif speed > 0.25:
			startle_target = 0.5
			startle_rate = 0.5 / 1.5
		startle = move_toward(startle, startle_target, startle_rate * d)
	_ear["startle"] = clampf(startle, 0.0, 1.0)
	_ear["focus"] = clampf(cur_focus, 0.0, 1.0)
	_ear["last_cam_pos"] = cam_pos
	if state.has("cam_yaw"):
		_ear["cam_yaw"] = _num_or(state.get("cam_yaw", 0.0), 0.0)
	if state.get("cam_forward") is Vector3:
		_ear["cam_forward"] = state.get("cam_forward")
	var biome: String = String(state.get("biome", ""))
	var default_water_dist: float = 0.0
	if biome == "BEACH" or biome == "ROCKY_SHORE" or biome == "OCEAN" or biome == "ESTUARY" or biome == "FRESHWATER":
		default_water_dist = 0.0
	else:
		default_water_dist = 100.0
	var water_dist: float = clamp(_num_or(state.get("water_distance_m", default_water_dist), default_water_dist), 0.0, 1000000.0)
	var wind_s: float = clamp(_num_or(state.get("wind_strength", 0.0), 0.0), 0.0, 1.5)
	var rain_v: float = clamp(_num_or(state.get("rain", 0.0), 0.0), 0.0, 1.0)
	var minute: float = fposmod(_num_or(state.get("minute_of_day", 0.0), 0.0), 1440.0)
	var animals: Array = state.get("animals", [])
	if not animals is Array:
		animals = []
	var counts: Dictionary = state.get("species_counts", {})
	if not counts is Dictionary:
		counts = {}
	var targets: Dictionary = {}
	targets["rain"] = rain_v
	if biome == "LOWLAND_FOREST":
		targets["rain"] = targets["rain"] * 0.6
	elif biome == "RIDGE":
		targets["rain"] = targets["rain"] * 1.1
	var wind_base: float = wind_s / 1.5
	var wf: float = 1.0
	if biome == "RIDGE":
		wf = 1.15
	elif biome == "LOWLAND_FOREST":
		wf = 0.55
	elif biome == "MEADOW":
		wf = 0.85
	targets["wind"] = clamp(wind_base * wf, 0.0, 1.0)
	var wave_prox: float = clamp(1.0 - water_dist / 80.0, 0.0, 1.0)
	if biome == "BEACH" or biome == "ROCKY_SHORE" or biome == "OCEAN" or biome == "ESTUARY":
		targets["waves"] = wave_prox
	else:
		targets["waves"] = wave_prox * 0.35
	var tide_coef: float = 0.75 + 0.25 * ((Water.tide_height(int(minute)) + 0.85) / 1.7)
	if state.has("water_distance_m"):
		targets["waves"] = targets["waves"] * tide_coef
	var water_prox: float = clamp(1.0 - water_dist / 50.0, 0.0, 1.0)
	if biome == "FRESHWATER" or biome == "ESTUARY" or biome == "LOWLAND_FOREST" or biome == "MEADOW":
		targets["water"] = water_prox
	else:
		targets["water"] = water_prox * 0.35
	# 보이는 물까지의 거리를 받으면 그것을 따른다: 40m 안에서 가까울수록 크게
	if state.has("sea_m"):
		targets["waves"] = clamp(1.0 - _num_or(state.get("sea_m"), 1000.0) / 40.0, 0.0, 1.0) * tide_coef
		var still: float = 0.35 if state.get("still", false) == true else 1.0
		targets["water"] = clamp(1.0 - _num_or(state.get("fresh_m"), 1000.0) / 40.0, 0.0, 1.0) * still
	targets["water"] = targets["water"] + rain_v * 0.25
	var sheltered_value: Variant = state.get("sheltered", false)
	var sheltered: bool = false
	if sheltered_value is bool:
		sheltered = sheltered_value
	elif sheltered_value is int or sheltered_value is float:
		sheltered = float(sheltered_value) > 0.0
	elif sheltered_value is String:
		sheltered = String(sheltered_value).to_lower() == "true"
	var shelter_target: float = SHELTERED_GAIN if sheltered else 1.0
	var shelter_rate: float = (1.0 - SHELTERED_GAIN) / SHELTER_FADE_SEC
	_shelter_gain = clampf(move_toward(_shelter_gain, shelter_target, shelter_rate * d), SHELTERED_GAIN, 1.0)
	targets["rain"] = float(targets["rain"]) * _shelter_gain
	targets["wind"] = float(targets["wind"]) * _shelter_gain
	for k in targets.keys():
		var cur: float = float(_amb_levels.get(k, 0.0))
		_amb_levels[k] = move_toward(cur, float(targets[k]), AMBIENCE_FADE_RATE * d)
	_apply_ambience_db()
	_cleanup_voices()
	var triggered: int = 0
	if _parent != null:
		triggered = _process_calls(animals, counts, cam_pos, minute, d)
	var eat_triggered: int = 0
	if _parent != null and not _voice_players.is_empty():
		var focus: float = get_listen_focus()
		var eat_range: float = lerpf(22.0, 36.0, focus)
		var eat_gain: float = lerpf(0.45, 0.90, focus)
		var voice_meta: Dictionary = {}
		if _ear.has("voice_meta") and _ear["voice_meta"] is Dictionary:
			voice_meta = _ear["voice_meta"]
		for i in _voice_players.size():
			if _voice_active[i] != 1 or _voice_species[i] != "A06":
				continue
			var meta: Dictionary = {}
			if voice_meta.has(i) and voice_meta[i] is Dictionary:
				meta = voice_meta[i]
			if String(meta.get("kind", "call")) != "eat":
				continue
			var p: AudioStreamPlayer3D = _voice_players[i]
			if not is_instance_valid(p):
				continue
			var dist: float = cam_pos.distance_to(p.position)
			var dist_factor: float = clampf(1.0 - dist / (eat_range + 0.001), 0.06, 1.0)
			var v: float = clampf(_master * _effects, 0.0, 1.0) * dist_factor * eat_gain
			p.max_distance = eat_range
			p.volume_db = MIN_DB if v <= 0.0005 else clampf(linear_to_db(v), MIN_DB, 0.0)
		var eating_nearby: Array = []
		var a06_total: int = 0
		for a in animals:
			if not a is Dictionary:
				continue
			if String(a.get("species_id", "")) != "A06":
				continue
			a06_total += 1
			var is_eating: bool = false
			if a.has("eating"):
				var eat_flag: Variant = a.get("eating", false)
				if eat_flag is bool and eat_flag:
					is_eating = true
				elif eat_flag is int or eat_flag is float:
					if float(eat_flag) > 0.0:
						is_eating = true
				elif eat_flag is String:
					var eat_str: String = String(eat_flag).to_lower()
					if eat_str == "true" or eat_str == "yes" or eat_str == "1" or eat_str == "eating":
						is_eating = true
			else:
				var action_u: String = String(a.get("action", "")).to_upper()
				if action_u == "GRAZE" or action_u == "EAT" or action_u == "FORAGE":
					is_eating = true
				if String(a.get("state", "")).to_lower() == "eat":
					is_eating = true
				if String(a.get("kind", "")).to_lower() == "forage":
					is_eating = true
				var sq_var: Variant = a.get("squirrel", null)
				if sq_var is Dictionary:
					var sq: Dictionary = sq_var
					if String(sq.get("state", "")).to_lower() == "eat":
						is_eating = true
					if String(sq.get("kind", "")).to_lower() == "forage":
						is_eating = true
				var state_l: String = String(a.get("state", "")).to_lower()
				if state_l != "" and state_l != "eat":
					is_eating = false
				if sq_var is Dictionary:
					var sq_state_l: String = String((sq_var as Dictionary).get("state", "")).to_lower()
					if sq_state_l != "" and sq_state_l != "eat":
						is_eating = false
			if not is_eating:
				continue
			var pos: Vector3 = _pos_of(a)
			if cam_pos.distance_to(pos) <= eat_range:
				eating_nearby.append(a)
		var a06_count: int = _count_value(counts.get("A06", 0)) if counts.has("A06") else a06_total
		if a06_count > 0:
			var eff_eat: int = mini(eating_nearby.size(), a06_count)
			if eff_eat > 0:
				var eat_acc: float = float(_ear.get("eat_acc", 0.0)) + 0.85 * float(eff_eat) * d
				var made: int = 0
				while eat_acc >= 1.0 and made < 16:
					eat_acc -= 1.0
					made += 1
					var idx: int = -1
					for j in _voice_players.size():
						if _voice_active[j] == 0:
							idx = j
							break
					if idx == -1:
						var best_seq: int = 2147483647
						for j in _voice_players.size():
							if _voice_seq[j] < best_seq:
								best_seq = _voice_seq[j]
								idx = j
					if idx == -1:
						break
					var cached_wav: Variant = _ear.get("eat_wav", null)
					if not (cached_wav is AudioStreamWAV):
						_ear["eat_wav"] = make_eat_sound(_seed + 97)
					var chosen: Dictionary = eating_nearby[(made - 1) % eating_nearby.size()]
					var epos: Vector3 = _pos_of(chosen)
					var ep: AudioStreamPlayer3D = _voice_players[idx]
					if not is_instance_valid(ep):
						continue
					ep.stream = _ear["eat_wav"]
					ep.position = epos
					ep.max_distance = eat_range
					ep.panning_strength = 1.0
					var edist: float = cam_pos.distance_to(epos)
					var edf: float = clampf(1.0 - edist / (eat_range + 0.001), 0.06, 1.0)
					var ev: float = clampf(_master * _effects, 0.0, 1.0) * edf * eat_gain
					ep.volume_db = MIN_DB if ev <= 0.0005 else clampf(linear_to_db(ev), MIN_DB, 0.0)
					ep.play()
					_voice_active[idx] = 1
					_voice_until[idx] = _time_sec + 0.40
					_voice_species[idx] = "A06"
					_voice_seq[idx] = _voice_counter
					_voice_counter += 1
					if not (_ear.get("voice_meta", null) is Dictionary):
						_ear["voice_meta"] = {}
					var vm: Dictionary = _ear["voice_meta"]
					vm[idx] = {"species_id": "A06", "kind": "eat", "position": epos, "max_dist": eat_range}
					if not (_ear.get("eat_counts", null) is Dictionary):
						_ear["eat_counts"] = {}
					var ec: Dictionary = _ear["eat_counts"]
					ec["A06"] = int(ec.get("A06", 0)) + 1
					eat_triggered += 1
				_ear["eat_acc"] = eat_acc
	return {"ambience": _amb_levels.duplicate(), "calls_triggered": triggered, "active_voices": get_active_voice_count(), "listen_focus": get_listen_focus(), "eat_sounds_triggered": eat_triggered}

func update_footsteps(distance_moved: float, surface: String) -> int:
	_take_warm(false)
	if surface == "":
		surface = "dirt"
	_last_surface = surface
	var norm: String = surface if STRIDES.has(surface) else "dirt"
	var dist: float = _num_or(distance_moved, 0.0)
	if not is_finite(dist) or dist <= 0.0 or _step_player == null:
		return 0
	_step_accum += dist
	var stride: float = float(STRIDES[norm])
	var steps: int = int(_step_accum / stride)
	if steps > 16:
		steps = 16
	if steps <= 0:
		return 0
	_step_accum -= float(steps) * stride
	if norm == "water" and _wade_sound:
		_step_count += steps  # 물소리는 play_wade가 발 닿는 때에 낸다
		return steps
	if not _ear.has("step_wavs") or not _ear["step_wavs"] is Dictionary:
		_ear["step_wavs"] = {}
	var step_wavs: Dictionary = _ear["step_wavs"]
	var wav: AudioStreamWAV = null
	if step_wavs.has(norm) and step_wavs[norm] is AudioStreamWAV:
		wav = step_wavs[norm]
	else:
		wav = Synth.make_footstep(norm, _seed + 67)
		step_wavs[norm] = wav
	_step_player.stream = wav
	_apply_step_volume(norm)
	var ratio: float = float(((_step_count * 7919 + 13) % 11)) / 10.0
	_step_player.pitch_scale = 0.93 + 0.14 * ratio
	_step_player.play()
	_step_count += steps
	return steps

## 발이 땅에 닿은 순간의 소리. 조각 고르기와 크기는 step_voice
func step_contact(surface: String, speed: float, voice: String = "") -> int:
	_take_warm(false)
	if surface == "" or not STRIDES.has(surface):
		surface = "dirt"
	_last_surface = surface
	if _step_player == null:
		return 0
	_step_count += 1
	if surface != "water" or not _wade_sound:  # 물소리는 play_wade가 낸다
		StepVoice.play(self, surface, speed, voice)
	return 1

## 겹친 소리가 1.0 을 넘어 찌그러지지 않게 마지막에 한 번 누른다
static func _limit_master() -> void:
	for i: int in AudioServer.get_bus_effect_count(0):
		if AudioServer.get_bus_effect(0, i) is AudioEffectHardLimiter:
			return
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = -0.5
	AudioServer.add_bus_effect(0, limiter)

## 발이 물에 닿는 때의 소리. 깊을수록 낮고, 빠를수록 크다
func play_wade(depth: float, strength: float) -> void:
	_take_warm(false)
	_wade_sound = true
	if _step_player == null:
		return
	if not _ear.has("step_wavs") or not _ear["step_wavs"] is Dictionary:
		_ear["step_wavs"] = {}
	var step_wavs: Dictionary = _ear["step_wavs"]
	if not (step_wavs.get("water") is AudioStreamWAV):
		step_wavs["water"] = Synth.make_footstep("water", _seed + 67)
	_step_player.stream = step_wavs["water"]
	_ear["wade_strength"] = clampf(strength, 0.0, 1.0)
	_apply_step_volume("water")
	if _master * _effects * 0.9 > 0.0005:
		_step_player.volume_db = clampf(_step_player.volume_db + lerpf(-4.0, 4.0, clampf(strength, 0.0, 1.0)), MIN_DB, 0.0)
	_step_player.pitch_scale = lerpf(1.15, 0.7, clampf(depth, 0.0, 1.0)) * (0.95 + 0.1 * float((_step_count * 7919 + 13) % 11) / 10.0)
	_step_player.play()
	_step_count += 1

func set_volumes(master: float, ambience: float, effects: float) -> void:
	_master = _vol(master)
	_ambience = _vol(ambience)
	_effects = _vol(effects)
	_apply_ambience_db()
	if _step_player != null:
		var steps: Variant = _ear.get("step_wavs")
		if _ear.has("wade_strength") and steps is Dictionary and _step_player.stream is AudioStreamWAV and _step_player.stream == steps.get("water"):
			_apply_step_volume("water")
			if _master * _effects * 0.9 > 0.0005:
				var offset: float = lerpf(-4.0, 4.0, float(_ear["wade_strength"]))
				_step_player.volume_db = clampf(_step_player.volume_db + offset, MIN_DB, 0.0)
		else:
			_apply_step_volume(_last_surface if STRIDES.has(_last_surface) else "dirt")
	var fx_gain: float = clampf(_master * _effects, 0.0, 1.0)
	if is_instance_valid(_craft_player):
		_craft_player.volume_db = MIN_DB if fx_gain <= 0.0005 else clampf(linear_to_db(fx_gain), MIN_DB, 0.0)
	var cam_pos: Vector3 = Vector3.ZERO
	var has_cam_pos: bool = false
	var last_cam_pos: Variant = _ear.get("last_cam_pos", null)
	if last_cam_pos is Vector3:
		cam_pos = last_cam_pos
		has_cam_pos = true
	var focus: float = get_listen_focus()
	var voice_meta: Dictionary = {}
	var voice_meta_raw: Variant = _ear.get("voice_meta", null)
	if voice_meta_raw is Dictionary:
		voice_meta = voice_meta_raw
	for i in _voice_players.size():
		if _voice_active[i] != 1 or not is_instance_valid(_voice_players[i]):
			continue
		var p: AudioStreamPlayer3D = _voice_players[i]
		var meta: Dictionary = {}
		var meta_raw: Variant = voice_meta.get(i, null)
		if meta_raw is Dictionary:
			meta = meta_raw
		var kind: String = String(meta.get("kind", "call"))
		var max_dist: float = float(meta.get("max_dist", p.max_distance))
		if max_dist <= 0.0:
			max_dist = MAX_VOICE_DISTANCE_M
		var gain: float = 1.0
		var min_df: float = 0.08
		if kind == "eat":
			gain = lerpf(0.45, 0.90, focus)
			min_df = 0.06
		elif _voice_species[i] == "A06":
			gain = lerpf(0.55, 1.0, focus)
			min_df = 0.08
		var dist: float = 0.0
		if has_cam_pos:
			dist = cam_pos.distance_to(p.position)
		var dist_factor: float = clampf(1.0 - dist / (max_dist + 0.001), min_df, 1.0)
		var hush_gain: float = 1.0
		if _voice_species[i] == "A05" or _voice_species[i] == "A07":
			hush_gain = 1.0 - clampf(float(_ear.get("startle", 0.0)), 0.0, 1.0)
		var v: float = fx_gain * dist_factor * gain * hush_gain
		p.volume_db = MIN_DB if v <= 0.0005 else clampf(linear_to_db(v), MIN_DB, 0.0)

func get_master_volume() -> float:
	return _master

func get_ambience_volume() -> float:
	return _ambience

func get_effects_volume() -> float:
	return _effects

func get_ambience_level(kind: String) -> float:
	return float(_amb_levels.get(kind, 0.0))

func get_ambience_db(kind: String) -> float:
	var p: AudioStreamPlayer = get_ambience_player(kind)
	return p.volume_db if p != null else MIN_DB

func get_ambience_player(kind: String) -> AudioStreamPlayer:
	var p: AudioStreamPlayer = _amb_players.get(kind, null)
	return p if p != null else null

func get_active_voice_count() -> int:
	var n: int = 0
	for a in _voice_active:
		if a == 1:
			n += 1
	return n

func get_voice_pool_size() -> int:
	return _voice_players.size()

func get_voice_nodes() -> Array:
	return _voice_players.duplicate()

func get_call_count(species_id: String) -> int:
	return int(_call_counts.get(species_id, 0))

func get_total_call_count() -> int:
	var n: int = 0
	for v in _call_counts.values():
		n += int(v)
	return n

func get_footstep_player() -> AudioStreamPlayer:
	return _step_player

func get_step_count() -> int:
	return _step_count

func get_last_surface() -> String:
	return _last_surface

func get_time_sec() -> float:
	return _time_sec

func _vol(v: float) -> float:
	return clamp(v, 0.0, 1.0) if is_finite(v) else 1.0

func _num_or(v: Variant, fallback: float) -> float:
	if v is int or v is float:
		var f: float = float(v)
		return f if is_finite(f) else fallback
	return fallback

func _count_value(v: Variant) -> int:
	if v is int or v is float:
		var f: float = float(v)
		return int(f) if is_finite(f) else 0
	return 0

func _apply_ambience_db() -> void:
	var gain: float = clamp(_master * _ambience, 0.0, 1.0)
	for k in _amb_players.keys():
		var p: AudioStreamPlayer = _amb_players[k]
		var v: float = float(_amb_levels.get(k, 0.0)) * gain
		if k == "rain" and _rain_streams.size() == 2:  # 지붕 밑에서는 둔한 소리로 바꾼다
			var wanted: AudioStream = _rain_streams[1 if _shelter_gain < 0.8 else 0]
			if p.stream != wanted:
				p.stream = wanted
				if p.is_inside_tree():
					p.play()
		p.volume_db = MIN_DB if v <= 0.0005 else clamp(linear_to_db(v), MIN_DB, 0.0)

func _apply_step_volume(norm: String) -> void:
	if _step_player == null:
		return
	var mult: float = float(SURFACE_GAIN.get(norm, 0.8))
	var v: float = clamp(_master * _effects, 0.0, 1.0) * mult
	_step_player.volume_db = MIN_DB if v <= 0.0005 else clamp(linear_to_db(v), MIN_DB, 0.0)

func _cleanup_voices() -> void:
	for i in _voice_players.size():
		if _voice_active[i] == 1 and _time_sec >= _voice_until[i]:
			_voice_active[i] = 0
			var p: AudioStreamPlayer3D = _voice_players[i]
			if is_instance_valid(p):
				p.stop()

func _pos_of(a: Dictionary) -> Vector3:
	var v: Variant = a.get("position", Vector3.ZERO)
	if v is Vector3:
		return v
	if v is Vector2:
		return Vector3(v.x, 0.0, v.y)
	return Vector3.ZERO

func _in_window(h: float, w: Array) -> bool:
	var start: float = float(w[0])
	var end: float = float(w[1])
	if start <= end:
		return h >= start and h < end
	return h >= start or h < end

func _process_calls(animals: Array, counts: Dictionary, cam_pos: Vector3, minute: float, delta: float) -> int:
	return preload("res://audio/sound_calls.gd").new()._process_calls(self, animals, counts, cam_pos, minute, delta)

func _stop_species_voices(id: String) -> void:
	for i in _voice_players.size():
		if _voice_active[i] == 1 and _voice_species[i] == id:
			_voice_active[i] = 0
			var p: AudioStreamPlayer3D = _voice_players[i]
			if is_instance_valid(p):
				p.stop()

func _trigger_call(id: String, nearby: Array, cam_pos: Vector3) -> void:
	var idx: int = -1
	for i in _voice_players.size():
		if _voice_active[i] == 0:
			idx = i
			break
	if idx == -1:
		var oldest: int = 0
		for i in _voice_players.size():
			if _voice_seq[i] < _voice_seq[oldest]:
				oldest = i
		idx = oldest
	var cursor: int = int(_call_cursor.get(id, 0))
	var animal: Dictionary = nearby[cursor % nearby.size()]
	_call_cursor[id] = cursor + 1
	var pos: Vector3 = _pos_of(animal)
	var focus: float = get_listen_focus()
	var max_dist: float = MAX_VOICE_DISTANCE_M
	var focus_gain: float = 1.0
	if id == "A06":
		max_dist = lerpf(MAX_VOICE_DISTANCE_M, 64.0, focus)
		focus_gain = lerpf(0.55, 1.0, focus)
	var p: AudioStreamPlayer3D = _voice_players[idx]
	if not _ear.has("call_wavs") or not _ear["call_wavs"] is Dictionary:
		_ear["call_wavs"] = {}
	var call_wavs: Dictionary = _ear["call_wavs"]
	var wav: AudioStreamWAV = null
	if call_wavs.has(id) and call_wavs[id] is AudioStreamWAV:
		wav = call_wavs[id]
	else:
		wav = Synth.make_call(id, _seed + 53)
		call_wavs[id] = wav
	p.stream = wav
	p.position = pos
	p.max_distance = max_dist
	p.panning_strength = 1.0
	p.pitch_scale = 1.0
	var dist: float = cam_pos.distance_to(pos)
	var dist_factor: float = clampf(1.0 - dist / (max_dist + 0.001), 0.08, 1.0)
	var hush_gain: float = 1.0
	if id == "A05" or id == "A07":
		hush_gain = 1.0 - clampf(float(_ear.get("startle", 0.0)), 0.0, 1.0)
	var v: float = clampf(_master * _effects, 0.0, 1.0) * dist_factor * focus_gain * hush_gain
	p.volume_db = MIN_DB if v <= 0.0005 else clampf(linear_to_db(v), MIN_DB, 0.0)
	p.play()
	_voice_active[idx] = 1
	var stream_len: float = 0.0
	if p.stream != null:
		stream_len = p.stream.get_length()
	if stream_len > 0.0:
		_voice_until[idx] = _time_sec + stream_len
	else:
		_voice_until[idx] = _time_sec + float(CALL_DURATION.get(id, 0.60))
	_voice_seq[idx] = _voice_counter
	_voice_counter += 1
	_voice_species[idx] = id
	if not _ear.has("voice_meta") or not _ear["voice_meta"] is Dictionary:
		_ear["voice_meta"] = {}
	var voice_meta: Dictionary = _ear["voice_meta"]
	voice_meta[idx] = {"species_id": id, "kind": "call", "position": pos, "max_dist": max_dist}

func _active_at(id: String, h: float) -> bool:
	if not ACTIVITY_WINDOWS.has(id):
		return false
	var windows: Array = ACTIVITY_WINDOWS[id]
	for w in windows:
		var start: float = float(w[0])
		var end: float = float(w[1])
		if h >= start and h < end:
			return true
	return false

func get_listen_focus() -> float:
	return clampf(float(_ear.get("focus", 0.0)), 0.0, 1.0)

func get_heard_cues(cam_pos: Vector3, cam_yaw: float = 0.0, cam_forward: Vector3 = Vector3.ZERO) -> Array:
	return preload("res://audio/sound_calls.gd").new().get_heard_cues(self, cam_pos, cam_yaw, cam_forward)

func make_eat_sound(seed_value: int = 0) -> AudioStreamWAV:
	return preload("res://audio/sound_calls.gd").new().make_eat_sound(self, seed_value)

func get_eat_sound_count(species_id: String = "A06") -> int:
	if _ear.has("eat_counts") and _ear["eat_counts"] is Dictionary:
		var counts: Dictionary = _ear["eat_counts"]
		if counts.has(species_id):
			return _count_value(counts.get(species_id, 0))
	return 0

func reset() -> void:
	for p in _voice_players:
		if is_instance_valid(p):
			p.stop()
	if is_instance_valid(_step_player):
		_step_player.stop()
	if is_instance_valid(_craft_player):
		_craft_player.stop()
	for i in _voice_active.size():
		_voice_active[i] = 0
	for i in _voice_until.size():
		_voice_until[i] = 0.0
	for i in _voice_seq.size():
		_voice_seq[i] = 0
	for i in _voice_species.size():
		_voice_species[i] = ""
	_voice_counter = 0
	_step_accum = 0.0
	_step_count = 0
	_time_sec = 0.0
	_last_surface = "dirt"
	_call_acc.clear()
	_call_counts.clear()
	_call_cursor.clear()
	# 미리 만든 소리 자료는 남기고 재생 상태만 지운다. 다시 만들면 첫 발소리와 울음에서 프레임이 6~40ms 늘어난다
	for k: String in ["call_wavs", "step_wavs", "step_variants", "action_wavs", "eat_wav"]:
		if _ear.has(k):
			_kept[k] = _ear[k]
	_ear.clear()
	for k in _amb_levels.keys():
		_amb_levels[k] = 0.0
	_shelter_gain = 1.0
	_apply_ambience_db()

func play_action(kind: String, stage: String, position: Vector3) -> Dictionary:
	_take_warm(false)
	var kinds: Array[String] = ["pick_low", "pick_high", "inspect", "chop", "plant", "craft", "drink", "fell"]
	if not kinds.has(kind) or (stage != "start" and stage != "contact"):
		return {"ok": false}
	if _parent == null or _voice_players.is_empty():
		return {"ok": false}
	var sound_id: String = "cloth"
	if stage == "contact":
		match kind:
			"pick_low":
				sound_id = "grass_pull"
			"pick_high":
				sound_id = "fruit_pop"
			"inspect":
				sound_id = "swish"
			"chop":
				sound_id = "axe_hit"
			"plant":
				sound_id = "dirt_dig"
			"craft":
				sound_id = "craft_tap"
			"drink":
				sound_id = "drink_gulp"
			"fell":
				sound_id = "tree_thud"
	elif kind == "fell":
		sound_id = "tree_crack"
	if not _ear.has("action_wavs") or not _ear["action_wavs"] is Dictionary:
		_ear["action_wavs"] = {}
	var action_wavs: Dictionary = _ear["action_wavs"]
	var wav: AudioStreamWAV = null
	if action_wavs.has(sound_id) and action_wavs[sound_id] is AudioStreamWAV:
		wav = action_wavs[sound_id]
	else:
		wav = Synth.make_action_sound(sound_id, _seed + 173)
		action_wavs[sound_id] = wav
	var plays: int = int(_ear.get("action_plays", 0))
	_ear["action_plays"] = plays + 1
	var h: int = ((_seed + 311 + plays * 7919) * 2654435761) & 0x7fffffff
	var pitch: float = 0.94 + 0.12 * float((h >> 7) & 1023) / 1023.0
	var db_jitter: float = -1.5 + 3.0 * float((h >> 17) & 1023) / 1023.0
	var idx: int = -1
	for i in _voice_players.size():
		if _voice_active[i] == 0:
			idx = i
			break
	if idx == -1:
		var oldest: int = 0
		for i in _voice_players.size():
			if _voice_seq[i] < _voice_seq[oldest]:
				oldest = i
		idx = oldest
	var p: AudioStreamPlayer3D = _voice_players[idx]
	p.stream = wav
	p.position = position
	p.max_distance = MAX_VOICE_DISTANCE_M
	p.panning_strength = 1.0
	p.pitch_scale = pitch
	var cam: Vector3 = position
	var cam_raw: Variant = _ear.get("last_cam_pos", null)
	if cam_raw is Vector3:
		cam = cam_raw
	var dist_factor: float = clampf(1.0 - cam.distance_to(position) / (MAX_VOICE_DISTANCE_M + 0.001), 0.08, 1.0)
	var v: float = clampf(_master * _effects, 0.0, 1.0) * dist_factor * db_to_linear(db_jitter)
	p.volume_db = MIN_DB if v <= 0.0005 else clampf(linear_to_db(v), MIN_DB, 0.0)
	p.play()
	_voice_active[idx] = 1
	_voice_seq[idx] = _voice_counter
	_voice_counter += 1
	_voice_species[idx] = "player"
	_voice_until[idx] = _time_sec + maxf(wav.get_length(), 0.05)
	if not _ear.has("voice_meta") or not _ear["voice_meta"] is Dictionary:
		_ear["voice_meta"] = {}
	var voice_meta: Dictionary = _ear["voice_meta"]
	voice_meta[idx] = {"species_id": "player", "kind": "action", "position": position, "max_dist": MAX_VOICE_DISTANCE_M, "sound_id": sound_id}
	return {"ok": true, "kind": kind, "stage": stage, "sound_id": sound_id, "voice_index": idx, "pitch_scale": pitch, "volume_db": p.volume_db, "duration_sec": wav.get_length()}

func play_craft(recipe_id: String, ok: bool) -> int:
	if not ok:
		return 0
	if _craft_player == null or not is_instance_valid(_craft_player):
		return 0
	var wav: AudioStreamWAV = Synth.make_axe(_seed + 211) if recipe_id == "make_axe" else Synth.make_menu(_seed + 211)
	if wav == null:
		return 0
	_craft_player.stream = wav
	var v: float = clampf(_master * _effects, 0.0, 1.0)
	_craft_player.volume_db = MIN_DB if v <= 0.0005 else clampf(linear_to_db(v), MIN_DB, 0.0)
	_craft_player.play()
	return 1
