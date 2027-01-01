# file: audio/nature_mood.gd
extends RefCounted

const SimRestore := preload("res://persistence/sim_restore.gd")

const MIX_RATE := 22050
const MIN_DB := -60.0
const THUNDER_DB := -8.0

func night_gain(minute_of_day: float, biome: String) -> float:
	if not is_finite(minute_of_day):
		return 0.0
	var m: float = fposmod(minute_of_day, 1440.0)
	var mult: float = 0.0
	match biome:
		"LOWLAND_FOREST", "ESTUARY":
			mult = 1.0
		"MEADOW":
			mult = 0.6
		"BEACH", "RIDGE":
			mult = 0.3
		_:
			mult = 0.0
	var peak: float = 0.5 * mult
	if m < 240.0:
		return peak
	if m < 300.0:
		return peak * (300.0 - m) / 60.0
	if m < 1140.0:
		return 0.0
	if m < 1260.0:
		return peak * (m - 1140.0) / 120.0
	return peak

func _encode_samples(samples: PackedFloat32Array) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i: int in range(samples.size()):
		var v: float = clampf(samples[i], -0.99, 0.99)
		bytes.encode_s16(i * 2, int(round(v * 32767.0)))
	return bytes

func make_chorus_wav(seed_value: int = 0) -> AudioStreamWAV:
	var count: int = MIX_RATE * 4
	var samples := PackedFloat32Array()
	samples.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var bug_phase: float = rng.randf() * TAU
	var frog_phase: float = rng.randf() * TAU
	var gate_phase: float = rng.randf() * TAU
	for i: int in range(count):
		var t: float = float(i) / float(MIX_RATE)
		var env: float = 0.5 + 0.5 * sin(TAU * 18.0 * t + gate_phase)
		var bug: float = 0.45 * env * sin(TAU * 4200.0 * t + bug_phase)
		var gate: float = 1.0 if sin(TAU * 4.0 * t + gate_phase) > 0.0 else 0.25
		var frog: float = 0.35 * gate * sin(TAU * 380.0 * t + frog_phase)
		samples[i] = bug + frog
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = count
	wav.data = _encode_samples(samples)
	return wav

func make_thunder_wav(seed_value: int = 0, duration_sec: float = 4.0) -> AudioStreamWAV:
	var dur: float = duration_sec
	if not is_finite(dur):
		dur = 4.0
	dur = clampf(dur, 3.0, 5.0)
	var count: int = int(round(dur * float(MIX_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var sine_freq: float = 70.0 + rng.randf() * 10.0
	var sine_phase: float = rng.randf() * TAU
	var lp: float = 0.0
	for i: int in range(count):
		var t: float = float(i) / float(MIX_RATE)
		lp += 0.03 * (rng.randf_range(-1.0, 1.0) - lp)
		var env: float = exp(-2.2 * t / dur)
		samples[i] = env * (1.4 * lp + 0.55 * sin(TAU * sine_freq * t + sine_phase))
	var mean: float = 0.0
	for i: int in range(count):
		mean += samples[i]
	mean /= float(max(count, 1))
	var peak: float = 0.0
	for i: int in range(count):
		samples[i] -= mean
		peak = max(peak, absf(samples[i]))
	if peak > 0.0001:
		var scale: float = 0.7 / peak
		for i: int in range(count):
			samples[i] *= scale
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
	wav.data = _encode_samples(samples)
	return wav

func _is_number_value(v: Variant) -> bool:
	var ty: int = typeof(v)
	if ty != TYPE_INT and ty != TYPE_FLOAT:
		return false
	return is_finite(float(v))

func _draw_interval(lcg_state: int) -> Array:
	var next_lcg: int = (lcg_state * 1103515245 + 12345) & 0x7fffffff
	var interval: float = 25.0 + float(next_lcg % 45001) / 1000.0
	return [next_lcg, interval]

func _find_child(host: Node, child_name: String) -> Node:
	for child: Node in host.get_children():
		if child.name == child_name:
			return child
	return null

func _free_named_children(host: Node) -> void:
	for child: Node in host.get_children().duplicate():
		if child.name == "NatureChorus" or child.name == "NatureThunder":
			if child is AudioStreamPlayer:
				(child as AudioStreamPlayer).stop()
			host.remove_child(child)
			child.free()

func reset(host: Node) -> void:
	if host == null or not is_instance_valid(host):
		return
	_free_named_children(host)
	if host.has_meta("nature_mood"):
		host.remove_meta("nature_mood")

func get_players(host: Node) -> Dictionary:
	if host == null or not is_instance_valid(host):
		return {}
	if not host.has_meta("nature_mood"):
		return {}
	var meta: Variant = host.get_meta("nature_mood")
	if typeof(meta) != TYPE_DICTIONARY:
		return {}
	var chorus: Variant = _find_child(host, "NatureChorus")
	var thunder: Variant = _find_child(host, "NatureThunder")
	var chorus_player: AudioStreamPlayer = null
	var thunder_player: AudioStreamPlayer = null
	if chorus != null and is_instance_valid(chorus) and chorus is AudioStreamPlayer:
		chorus_player = chorus as AudioStreamPlayer
	if thunder != null and is_instance_valid(thunder) and thunder is AudioStreamPlayer:
		thunder_player = thunder as AudioStreamPlayer
	return {"chorus": chorus_player, "thunder": thunder_player}

func get_thunder_count(host: Node) -> int:
	if host == null or not is_instance_valid(host):
		return 0
	if not host.has_meta("nature_mood"):
		return 0
	var meta: Variant = host.get_meta("nature_mood")
	if typeof(meta) != TYPE_DICTIONARY:
		return 0
	var value: Variant = (meta as Dictionary).get("thunder_count", 0)
	if _is_number_value(value):
		return int(value)
	return 0

func update(host: Node, state: Dictionary, delta: float) -> Dictionary:
	if host == null or not is_instance_valid(host):
		return {"ok": false}
	var d: float = delta
	if not is_finite(d) or d < 0.0:
		d = 0.0
	if d > 5.0:
		d = 5.0
	var minute: float = 0.0
	var minute_value: Variant = state.get("minute_of_day", null)
	if _is_number_value(minute_value):
		minute = fposmod(float(minute_value), 1440.0)
	var biome: String = ""
	var biome_value: Variant = state.get("biome", null)
	if typeof(biome_value) == TYPE_STRING and String(biome_value) != "":
		biome = String(biome_value)
	else:
		var w: Variant = host.get("_world")
		var p: Variant = host.get("_player")
		if w != null and p != null and w.has_method("biome_at"):
			var pos: Variant = p.get("position")
			if typeof(pos) == TYPE_VECTOR3:
				biome = String(w.biome_at(Vector2((pos as Vector3).x, (pos as Vector3).z)))
	var weather_value: Variant = state.get("weather", null)
	var weather_kind: String = ""
	if typeof(weather_value) == TYPE_DICTIONARY:
		weather_kind = String((weather_value as Dictionary).get("kind", ""))
	elif typeof(weather_value) == TYPE_STRING:
		weather_kind = String(weather_value)
	var sim: Variant = state.get("sim", null)
	if sim == null or typeof(sim) != TYPE_OBJECT:
		sim = host.get("_sim")
	var sim_id: int = 0
	if sim != null and typeof(sim) == TYPE_OBJECT:
		sim_id = (sim as Object).get_instance_id()
	var restore_calls: int = int(SimRestore.restore_calls)
	if host.has_meta("nature_mood"):
		var stored: Variant = host.get_meta("nature_mood")
		if typeof(stored) == TYPE_DICTIONARY:
			var stored_dict: Dictionary = stored as Dictionary
			if int(stored_dict.get("sim_id", -1)) != sim_id or int(stored_dict.get("restore_calls", -1)) != restore_calls:
				reset(host)
	var thunder_clock: float = 0.0
	var next_interval: float = 0.0
	var thunder_count: int = 0
	var lcg_state: int = 987654321
	var has_state: bool = false
	if host.has_meta("nature_mood"):
		var stored2: Variant = host.get_meta("nature_mood")
		if typeof(stored2) == TYPE_DICTIONARY:
			var stored_dict2: Dictionary = stored2 as Dictionary
			if _is_number_value(stored_dict2.get("thunder_clock", 0.0)):
				thunder_clock = float(stored_dict2.get("thunder_clock", 0.0))
			if _is_number_value(stored_dict2.get("next_interval", 0.0)):
				next_interval = float(stored_dict2.get("next_interval", 0.0))
			if _is_number_value(stored_dict2.get("thunder_count", 0)):
				thunder_count = int(stored_dict2.get("thunder_count", 0))
			if _is_number_value(stored_dict2.get("lcg_state", 987654321)):
				lcg_state = int(stored_dict2.get("lcg_state", 987654321))
			has_state = true
	if not has_state or next_interval < 25.0 or next_interval > 70.0:
		var drawn: Array = _draw_interval(lcg_state)
		lcg_state = int(drawn[0])
		next_interval = float(drawn[1])
	var chorus_node: Variant = _find_child(host, "NatureChorus")
	var thunder_node: Variant = _find_child(host, "NatureThunder")
	var chorus: AudioStreamPlayer = null
	var thunder: AudioStreamPlayer = null
	if chorus_node != null and thunder_node != null and is_instance_valid(chorus_node) and is_instance_valid(thunder_node) and chorus_node is AudioStreamPlayer and thunder_node is AudioStreamPlayer:
		chorus = chorus_node as AudioStreamPlayer
		thunder = thunder_node as AudioStreamPlayer
	else:
		_free_named_children(host)
		chorus = AudioStreamPlayer.new()
		chorus.name = "NatureChorus"
		chorus.stream = make_chorus_wav(2026)
		host.add_child(chorus)
		thunder = AudioStreamPlayer.new()
		thunder.name = "NatureThunder"
		thunder.stream = make_thunder_wav(2026, 4.0)
		host.add_child(thunder)
	var volume: float = 1.0
	var sound: Object = host.get_meta("sound") as Object if host.has_meta("sound") else null
	if is_instance_valid(sound) and sound.has_method("get_master_volume") and sound.has_method("get_ambience_volume"):
		volume = float(sound.call("get_master_volume")) * float(sound.call("get_ambience_volume"))
	var gain: float = night_gain(minute, biome) * volume
	if is_instance_valid(sound) and sound.has_method("get_ambience_level"):
		gain *= 1.0 - 0.65 * clampf(float(sound.call("get_ambience_level", "rain")) * 2.0, 0.0, 1.0)  # 빗속의 밤벌레
	if gain <= 0.0005:
		chorus.volume_db = MIN_DB
	else:
		chorus.volume_db = clampf(linear_to_db(gain), MIN_DB, 0.0)
	if not chorus.playing:
		chorus.play()
	thunder.volume_db = MIN_DB if volume <= 0.0 else maxf(MIN_DB, THUNDER_DB + linear_to_db(volume))
	var thunder_played: bool = false
	var is_storm: bool = weather_kind == "RAIN" or weather_kind == "GUST"
	if is_storm:
		thunder_clock += d
		if thunder_clock >= next_interval:
			thunder_clock = 0.0
			thunder.play()
			thunder_count += 1
			thunder_played = true
			var drawn2: Array = _draw_interval(lcg_state)
			lcg_state = int(drawn2[0])
			next_interval = float(drawn2[1])
	else:
		thunder_clock = 0.0
	host.set_meta("nature_mood", {
		"sim_id": sim_id,
		"restore_calls": restore_calls,
		"thunder_clock": thunder_clock,
		"next_interval": next_interval,
		"thunder_count": thunder_count,
		"lcg_state": lcg_state,
	})
	return {"ok": true, "night_gain": gain, "night_db": chorus.volume_db, "thunder_count": thunder_count, "thunder_played": thunder_played}
