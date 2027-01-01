# file: audio/sound_calls.gd
# move_out.py가 원래 함수를 글자 그대로 옮겼다. host는 부른 장면이다.
extends RefCounted

const MAX_VOICE_DISTANCE_M := 48.0
const MIN_DB := -60.0
const FISH_REFERENCE := 20.0
const CALL_BASE_RATE := {"A02": 0.16, "A05": 0.10, "A06": 0.14, "A07": 0.08, "A08": 0.12, "A09": 0.06, "A10": 0.05}


func _process_calls(host: Variant, animals: Array, counts: Dictionary, cam_pos: Vector3, minute: float, delta: float) -> int:
	var focus: float = host.get_listen_focus()
	var a06_range: float = lerpf(MAX_VOICE_DISTANCE_M, 64.0, focus)
	var a06_gain: float = lerpf(0.55, 1.0, focus)
	var voice_meta: Dictionary = {}
	if host._ear.has("voice_meta") and host._ear["voice_meta"] is Dictionary:
		voice_meta = host._ear["voice_meta"]
	for i in host._voice_players.size():
		if host._voice_active[i] != 1 or host._voice_species[i] != "A06":
			continue
		var meta: Dictionary = {}
		if voice_meta.has(i) and voice_meta[i] is Dictionary:
			meta = voice_meta[i]
		if String(meta.get("kind", "call")) != "call":
			continue
		var p: AudioStreamPlayer3D = host._voice_players[i]
		if not is_instance_valid(p):
			continue
		var dist: float = cam_pos.distance_to(p.position)
		var dist_factor: float = clampf(1.0 - dist / (a06_range + 0.001), 0.08, 1.0)
		var v: float = clampf(host._master * host._effects, 0.0, 1.0) * dist_factor * a06_gain
		p.max_distance = a06_range
		p.volume_db = MIN_DB if v <= 0.0005 else clampf(linear_to_db(v), MIN_DB, 0.0)
	var total: int = 0
	var h: float = minute / 60.0
	for id in CALL_BASE_RATE.keys():
		var range_m: float = a06_range if id == "A06" else MAX_VOICE_DISTANCE_M
		var nearby: Array = []
		var total_species: int = 0
		for a in animals:
			if not a is Dictionary:
				continue
			if String(a.get("species_id", "")) != id:
				continue
			total_species += 1
			var pos: Vector3 = host._pos_of(a)
			if cam_pos.distance_to(pos) <= range_m:
				nearby.append(a)
		var count_val: int = host._count_value(counts.get(id, -1)) if counts.has(id) else total_species
		if count_val <= 0:
			host._stop_species_voices(id)
			continue
		var eff_nearby: int = min(nearby.size(), count_val)
		if eff_nearby <= 0:
			host._stop_species_voices(id)
			continue
		var wet_day: bool = id == "A07" and float(host._amb_levels.get("rain", 0.0)) > 0.05
		var activity: float = 1.0 if host._active_at(id, h) or wet_day else 0.15
		if (id == "A08" or id == "A10") and float(host._amb_levels.get("rain", 0.0)) > 0.25:
			activity *= 0.25  # 빗속에서는 새가 거의 울지 않는다
		var rate: float = float(CALL_BASE_RATE[id]) * float(eff_nearby) * activity
		if id == "A08":
			var a04_count: int = 0
			if counts.has("A04"):
				a04_count = host._count_value(counts.get("A04", 0))
			else:
				for a in animals:
					if a is Dictionary and String(a.get("species_id", "")) == "A04":
						a04_count += 1
			var fish: float = clamp(float(a04_count) / FISH_REFERENCE, 0.0, 1.0)
			rate *= fish
		if rate <= 0.0:
			continue
		var acc: float = float(host._call_acc.get(id, 0.0)) + rate * delta
		var made: int = 0
		while acc >= 1.0 and made < 64:
			acc -= 1.0
			made += 1
			host._trigger_call(id, nearby, cam_pos)
		if acc >= 1.0:
			acc = fmod(acc, 1.0)
		host._call_acc[id] = acc
		if made > 0:
			host._call_counts[id] = int(host._call_counts.get(id, 0)) + made
			total += made
	return total

func get_heard_cues(host: Variant, cam_pos: Vector3, cam_yaw: float = 0.0, cam_forward: Vector3 = Vector3.ZERO) -> Array:
	var horiz: Vector3 = Vector3(cam_forward.x, 0.0, cam_forward.z)
	var fwd: Vector3 = Vector3.ZERO
	if horiz.length() > 0.01:
		fwd = horiz.normalized()
	else:
		var yaw: float = cam_yaw if is_finite(cam_yaw) else 0.0
		fwd = Vector3(-sin(yaw), 0.0, -cos(yaw))
	var rgt: Vector3 = Vector3(-fwd.z, 0.0, fwd.x)
	var voice_meta: Dictionary = {}
	if host._ear.has("voice_meta") and host._ear["voice_meta"] is Dictionary:
		voice_meta = host._ear["voice_meta"]
	var cues: Array = []
	for i in host._voice_players.size():
		if host._voice_active[i] != 1:
			continue
		var p: AudioStreamPlayer3D = host._voice_players[i]
		if not is_instance_valid(p):
			continue
		var meta: Dictionary = {}
		if voice_meta.has(i) and voice_meta[i] is Dictionary:
			meta = voice_meta[i]
		var diff: Vector3 = Vector3(p.position.x - cam_pos.x, 0.0, p.position.z - cam_pos.z)
		var dist_h: float = diff.length()
		var direction: Vector3 = Vector3.ZERO
		if dist_h > 0.000001:
			direction = diff / dist_h
		var fwd_dot: float = fwd.dot(direction)
		var rgt_dot: float = rgt.dot(direction)
		var distance_m: float = cam_pos.distance_to(p.position)
		var loudness: float = 0.0 if p.volume_db <= MIN_DB + 0.01 else clampf(db_to_linear(p.volume_db), 0.0, 1.0)
		if loudness <= 0.0 or (p.max_distance > 0.0 and distance_m >= p.max_distance):
			continue
		cues.append({
			"species_id": host._voice_species[i],
			"kind": String(meta.get("kind", "call")),
			"position": p.position,
			"direction": direction,
			"distance_m": distance_m,
			"bearing_deg": rad_to_deg(atan2(rgt_dot, fwd_dot)),
			"pan": clampf(rgt_dot, -1.0, 1.0),
			"volume_db": p.volume_db,
			"loudness": loudness,
			"voice_index": i,
		})
	cues.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var la: float = float(a.get("loudness", 0.0))
		var lb: float = float(b.get("loudness", 0.0))
		if la != lb:
			return la > lb
		return float(a.get("distance_m", 0.0)) < float(b.get("distance_m", 0.0))
	)
	return cues

func make_eat_sound(host: Variant, seed_value: int = 0) -> AudioStreamWAV:
	var mix_rate: int = 22050
	var sample_count: int = 8820
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(sample_count)
	var lcg_state: int = (seed_value * 1103515245 + 12345) & 0x7fffffff
	var burst_starts: Array[float] = [0.03, 0.12, 0.21, 0.30]
	var burst_len: int = int(0.055 * float(mix_rate))
	var prev_noise: float = 0.0
	for i in sample_count:
		var t: float = float(i) / float(mix_rate)
		lcg_state = (lcg_state * 1103515245 + 12345) & 0x7fffffff
		var noise: float = (float(lcg_state) / 1073741823.5) - 1.0
		prev_noise = prev_noise * 0.55 + noise * 0.45
		var value: float = 0.0
		for bs in burst_starts:
			var offset: float = t - bs
			if offset >= 0.0 and offset < float(burst_len) / float(mix_rate):
				var frac: float = offset * float(mix_rate) / float(burst_len)
				var env: float = (1.0 - frac) * (1.0 - frac)
				var burst_noise: float = prev_noise * (0.65 + 0.35 * (1.0 - frac))
				value += burst_noise * env * 0.85
		samples[i] = value
	var mean_val: float = 0.0
	for s in samples:
		mean_val += s
	mean_val /= float(sample_count)
	for i in sample_count:
		samples[i] -= mean_val
	var fade_len: int = 64
	for i in fade_len:
		var f: float = float(i) / float(fade_len)
		samples[i] *= f
		samples[sample_count - 1 - i] *= f
	var peak: float = 0.0
	for s in samples:
		peak = maxf(peak, absf(s))
	if peak > 0.000001:
		var target_peak: float = 0.55
		var scale: float = target_peak / peak
		for i in sample_count:
			samples[i] *= scale
	var mean2: float = 0.0
	for s in samples:
		mean2 += s
	mean2 /= float(sample_count)
	for i in sample_count:
		samples[i] -= mean2
	var taper_len: int = 16
	for i in taper_len:
		var f: float = float(i) / float(taper_len)
		samples[i] *= f
		samples[sample_count - 1 - i] *= f
	var data: PackedByteArray = PackedByteArray()
	data.resize(sample_count * 2)
	for i in sample_count:
		var v: int = int(round(clamp(samples[i], -1.0, 1.0) * 32767.0))
		v = clamp(v, -32768, 32767)
		data[i * 2] = v & 0xff
		data[i * 2 + 1] = (v >> 8) & 0xff
	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = mix_rate
	wav.stereo = false
	wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
	wav.data = data
	return wav
