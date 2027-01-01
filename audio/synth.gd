# file: audio/synth.gd
extends RefCounted

const SAMPLE_RATE := 22050
const BITS_PER_SAMPLE := 16
const MAX_AMPLITUDE := 0.9
const MAX_DC := 0.01
const NOISE_SIZE := 8192
const FOOTSTEP_SURFACES: Array[String] = ["grass", "sand", "dirt", "plank", "water", "mud", "rock", "gravel", "floor"]
const CALL_SPECIES: Array[String] = ["A02", "A05", "A06", "A07", "A08", "A09", "A10"]

static var _SIN: PackedFloat32Array = PackedFloat32Array()

static func _clamp_f(v: float, lo: float, hi: float) -> float:
	return maxf(lo, minf(hi, v))

static func _lcg(state: int) -> int:
	return (state * 1103515245 + 12345) & 2147483647

static func _noise(state: int) -> float:
	return float(state) / 2147483647.0 * 2.0 - 1.0

static func _seed_scale(seed_value: int) -> float:
	var s: int = abs(seed_value)
	return 0.7 + 0.15 * float(((s * 7 + 3) % 5))

static func _sine_table() -> PackedFloat32Array:
	if _SIN.is_empty():
		for i: int in range(1024):
			_SIN.append(sin(TAU * float(i) / 1024.0))
	return _SIN

static func _sine(phase: float) -> float:
	var t: PackedFloat32Array = _sine_table()
	var idx: int = int(fposmod(phase, TAU) / TAU * 1024.0) % 1024
	return t[idx]

static func _fix_loop(samples: PackedFloat32Array) -> void:
	var n: int = samples.size()
	if n < 512:
		return
	var first: float = samples[0]
	var k: int = 256
	for j: int in range(k):
		var idx: int = n - 1 - j
		var mix: float = float(j) / float(k)
		samples[idx] = first * (1.0 - mix) + samples[idx] * mix

static func _envelope(samples: PackedFloat32Array, fade_in: int, fade_out: int) -> void:
	var n: int = samples.size()
	for i: int in range(mini(fade_in, n)):
		samples[i] *= float(i) / float(maxi(fade_in, 1))
	var start: int = maxi(0, n - fade_out)
	for i: int in range(start, n):
		samples[i] *= float(n - 1 - i) / float(maxi(fade_out - 1, 1))

static func _make_wav(samples: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	if loop:
		_fix_loop(samples)
	var n: int = samples.size()
	var sum: float = 0.0
	for i: int in range(n):
		sum += samples[i]
	var mean: float = sum / float(maxi(n, 1))
	var ramp: int = clampi(n / 4, 1, 64)
	var wsum: float = 0.0
	if not loop:
		for i: int in range(n):
			var w: float = minf(1.0, float(mini(i, n - 1 - i)) / float(ramp))
			wsum += w
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * 2)
	for i: int in range(n):
		var v: float = 0.0
		if loop:
			v = _clamp_f(samples[i] - mean, -MAX_AMPLITUDE, MAX_AMPLITUDE)
		elif wsum > 0.0:
			var w: float = minf(1.0, float(mini(i, n - 1 - i)) / float(ramp))
			v = _clamp_f(samples[i] - sum * w / wsum, -MAX_AMPLITUDE, MAX_AMPLITUDE)
		else:
			v = _clamp_f(samples[i], -MAX_AMPLITUDE, MAX_AMPLITUDE)
		var code: int = int(round(v * 32767.0))
		data[i * 2] = code & 0xFF
		data[i * 2 + 1] = (code >> 8) & 0xFF
	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = data
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = n
	return wav

static func _one_shot(samples: PackedFloat32Array, fade_in: int, fade_out: int) -> AudioStreamWAV:
	_envelope(samples, fade_in, fade_out)
	return _make_wav(samples, false)

static func _loop_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	return _make_wav(samples, true)

static func make_wind(seed_value: int = 0, duration_sec: float = 3.0) -> AudioStreamWAV:
	var dur: float = _clamp_f(duration_sec, 0.5, 8.0)
	var n: int = int(round(dur * float(SAMPLE_RATE)))
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var state: int = _lcg(abs(seed_value) * 7919 + 13)
	var alpha: float = 0.025 + 0.01 * float(abs(seed_value) % 3)
	var lp: float = 0.0
	var phase0: float = 0.7 * float(abs(seed_value) % 7)
	var scale: float = _seed_scale(seed_value)
	for i: int in range(n):
		state = _lcg(state)
		var white: float = _noise(state)
		lp += alpha * (white - lp)
		var t: float = float(i) / float(SAMPLE_RATE)
		var env: float = 0.35 + 0.65 * (0.5 + 0.5 * _sine(TAU * 0.25 * t + phase0))
		env *= 1.0 + 0.15 * _sine(TAU * 0.13 * t + phase0 * 0.5)
		samples[i] = lp * 3.0 * env * 0.4 * scale
	return _loop_wav(samples)

static func make_waves(seed_value: int = 0, period_sec: float = 8.0, duration_sec: float = 16.0) -> AudioStreamWAV:
	var period: float = _clamp_f(period_sec, 6.0, 11.0)
	var dur: float = 2.0 * period if duration_sec <= 0.0 else _clamp_f(duration_sec, period, 20.0)
	var n: int = int(round(dur * float(SAMPLE_RATE)))
	var spp: float = period * float(SAMPLE_RATE)
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var state: int = _lcg(abs(seed_value) * 7919 + 29)
	var lp: float = 0.0
	var scale: float = _seed_scale(seed_value)
	for i: int in range(n):
		state = _lcg(state)
		var white: float = _noise(state)
		lp += 0.05 * (white - lp)
		var frac: float = fposmod(float(i), spp) / spp
		var env: float = 0.3 + 0.7 * (frac / 0.38) if frac < 0.38 else 1.0 - 0.7 * ((frac - 0.38) / 0.62)
		var bright: float = 0.9 if frac < 0.38 else 0.1
		samples[i] = env * 0.35 * (bright * white + (1.0 - bright) * lp * 4.0) * scale
	return _loop_wav(samples)

static func make_rain(seed_value: int = 0, intensity: float = 0.4, duration_sec: float = 2.5) -> AudioStreamWAV:
	var inten: float = _clamp_f(intensity, 0.0, 1.0)
	var dur: float = _clamp_f(duration_sec, 0.5, 6.0)
	var n: int = int(round(dur * float(SAMPLE_RATE)))
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var state: int = _lcg(abs(seed_value) * 7919 + 41)
	var lp: float = 0.0
	var bright: float = 0.3 + 0.7 * inten
	var amp: float = (0.05 + 0.5 * pow(inten, 1.3)) * _seed_scale(seed_value)
	for i: int in range(n):
		state = _lcg(state)
		var white: float = _noise(state)
		lp += 0.25 * (white - lp)
		samples[i] = ((1.0 - bright) * lp + bright * white) * amp
	return _loop_wav(samples)

## 모닥불: 낮은 숨소리 위에 드문드문 터지는 타닥
static func make_fire(seed_value: int = 0, duration_sec: float = 4.0) -> AudioStreamWAV:
	var n: int = int(round(_clamp_f(duration_sec, 1.0, 8.0) * float(SAMPLE_RATE)))
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var state: int = _lcg(abs(seed_value) * 7919 + 97)
	var lp: float = 0.0
	var pop: float = 0.0
	for i: int in range(n):
		state = _lcg(state)
		var white: float = _noise(state)
		lp += 0.02 * (white - lp)
		if state % 1700 == 0:
			pop = 0.25 + 0.55 * float((state >> 5) % 100) / 100.0
		pop *= 0.985
		samples[i] = clampf(lp * 0.9 + white * pop * pop, -0.8, 0.8)
	return _loop_wav(samples)

## 지붕이나 천 안에서 듣는 비: 높은 소리가 깎인 둔한 두드림
static func make_rain_inside(seed_value: int = 0, duration_sec: float = 2.5) -> AudioStreamWAV:
	var n: int = int(round(_clamp_f(duration_sec, 0.5, 6.0) * float(SAMPLE_RATE)))
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var state: int = _lcg(abs(seed_value) * 7919 + 41)
	var lp: float = 0.0
	var lp2: float = 0.0
	for i: int in range(n):
		state = _lcg(state)
		lp += 0.1 * (_noise(state) - lp)
		lp2 += 0.2 * (lp - lp2)
		var drop: float = fposmod(float(i) / float(SAMPLE_RATE), 0.17)
		samples[i] = clampf(lp2 * 1.6 + exp(-drop * 60.0) * _sine(TAU * 240.0 * drop) * 0.12, -0.8, 0.8)
	return _loop_wav(samples)

static func make_stream(seed_value: int = 0, duration_sec: float = 2.5) -> AudioStreamWAV:
	var dur: float = _clamp_f(duration_sec, 0.5, 6.0)
	var n: int = int(round(dur * float(SAMPLE_RATE)))
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var state: int = _lcg(abs(seed_value) * 7919 + 53)
	var prev: float = 0.0
	var scale: float = _seed_scale(seed_value)
	for i: int in range(n):
		state = _lcg(state)
		var white: float = _noise(state)
		var t: float = float(i) / float(SAMPLE_RATE)
		var drop: float = fposmod(t, 0.11)
		var burst: float = exp(-drop * 40.0) * _sine(TAU * 1800.0 * drop) * 0.3
		samples[i] = ((white - 0.6 * prev) * 0.35 + burst) * scale
		prev = white
	return _loop_wav(samples)

static func make_footstep(surface: String, seed_value: int = 0) -> AudioStreamWAV:
	var surf: String = surface
	if not FOOTSTEP_SURFACES.has(surf):
		surf = "dirt"
	var dur: float = 0.12
	var amp: float = 0.35
	var thump: float = 120.0
	match surf:
		"grass":
			dur = 0.12
			amp = 0.35
			thump = 120.0
		"sand":
			dur = 0.15
			amp = 0.55
			thump = 0.0
		"dirt":
			dur = 0.13
			amp = 0.45
			thump = 100.0
		"plank":
			dur = 0.09
			amp = 0.4
			thump = 80.0
		"water":
			dur = 0.18
			amp = 0.5
			thump = 0.0
		"mud":  # 낮고 질척한 소리
			dur = 0.2
			amp = 0.45
			thump = 65.0
		"rock":  # 짧고 딱딱한 소리
			dur = 0.06
			amp = 0.4
			thump = 310.0
		"gravel":  # 자잘한 돌이 서로 비벼 여러 번 잘게 부딪는다
			dur = 0.16
			amp = 0.5
			thump = 0.0
		"floor":  # 집 마루: 널 다리보다 낮고 길게 울린다
			dur = 0.14
			amp = 0.4
			thump = 62.0
	var n: int = int(round(dur * float(SAMPLE_RATE)))
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var state: int = _lcg(abs(seed_value) * 7919 + 67)
	var lp: float = 0.0
	var bright: bool = surf == "sand" or surf == "water"
	for i: int in range(n):
		state = _lcg(state)
		var white: float = _noise(state)
		lp += 0.08 * (white - lp)
		var t: float = float(i) / float(SAMPLE_RATE)
		var decay: float = exp(-t * 18.0)
		var v: float = (white * 0.7 + lp * 2.0) * decay if bright else lp * 3.0 * decay
		if surf == "mud":  # 눌렸다가 늦게 떨어지는 두 번의 철벅
			v = lp * 3.2 * (exp(-t * 14.0) + 0.7 * exp(-pow((t - 0.11) * 40.0, 2.0)))
		elif surf == "rock":
			v = (white - lp) * 0.7 * exp(-t * 110.0)
		elif surf == "gravel":
			var grain: float = fposmod(t * (1.0 + 0.04 * sin(t * 190.0)), 0.019)
			v = (white - lp) * exp(-grain * 420.0) * exp(-t * 16.0) * 1.3
		if thump > 0.0:
			v += _sine(TAU * thump * t) * exp(-t * 25.0) * 0.35
		samples[i] = v * amp * _seed_scale(seed_value)
	return _one_shot(samples, 150, maxi(1, n / 2))

static func make_axe(seed_value: int = 0) -> AudioStreamWAV:
	var n: int = 7725
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var state: int = _lcg(abs(seed_value) * 7919 + 71)
	var lp: float = 0.0
	for i: int in range(n):
		state = _lcg(state)
		var white: float = _noise(state)
		lp += 0.1 * (white - lp)
		var t: float = float(i) / float(SAMPLE_RATE)
		samples[i] = (_sine(TAU * 65.0 * t) * exp(-t * 12.0) * 0.7 + lp * 3.0 * exp(-t * 18.0) * 0.5) * _seed_scale(seed_value)
	return _one_shot(samples, 100, 2000)

static func make_pickup(seed_value: int = 0) -> AudioStreamWAV:
	var n: int = 5500
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var freq: float = 520.0 + 120.0 * float(abs(seed_value) % 4)
	for i: int in range(n):
		var t: float = float(i) / float(SAMPLE_RATE)
		samples[i] = (_sine(TAU * freq * t) + 0.15 * _sine(TAU * freq * 2.0 * t)) * exp(-t * 8.0) * 0.5 * _seed_scale(seed_value)
	return _one_shot(samples, 80, 1500)

static func make_menu(seed_value: int = 0) -> AudioStreamWAV:
	var n: int = 2646
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var freq: float = 400.0 + 80.0 * float(abs(seed_value) % 5)
	var phase0: float = float(abs(seed_value) % 4) * 0.7
	for i: int in range(n):
		var t: float = float(i) / float(SAMPLE_RATE)
		samples[i] = _sine(TAU * freq * t + phase0) * 0.4 * _seed_scale(seed_value)
	return _one_shot(samples, 200, 800)

static func make_call(species_id: String, seed_value: int = 0) -> AudioStreamWAV:
	var sp: String = species_id
	if not CALL_SPECIES.has(sp):
		sp = "A02"
	var dur: float = 0.6
	match sp:
		"A05":
			dur = 0.7
		"A06":
			dur = 0.5
		"A07":
			dur = 0.8
		"A08":
			dur = 1.2
		"A09":
			dur = 0.6
		"A10":
			dur = 0.5
	var n: int = int(round(dur * float(SAMPLE_RATE)))
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var state: int = _lcg(abs(seed_value) * 7919 + 83)
	var lp: float = 0.0
	var prev: float = 0.0
	var phase: float = 0.0
	var factor: float = 1.0 + 0.05 * float((abs(seed_value) % 3) - 1)
	var scale: float = _seed_scale(seed_value)
	for i: int in range(n):
		state = _lcg(state)
		var white: float = _noise(state)
		lp += 0.05 * (white - lp)
		var t: float = float(i) / float(SAMPLE_RATE)
		var v: float = 0.0
		match sp:
			"A02":
				var am: float = 1.0 - 0.5 * (0.5 + 0.5 * _sine(TAU * 9.0 * t))
				v = _sine(TAU * 480.0 * factor * t) * am * 0.45
			"A05":
				var env1: float = exp(-t * 6.0)
				var env2: float = exp(-maxf(0.0, t - 0.35) * 6.0) if t >= 0.35 else 0.0
				v = (lp * 0.5 + white * 0.3) * (env1 + env2) * 1.2
			"A06":
				var cp: float = fposmod(t, 0.07)
				v = exp(-cp * 120.0) * (white - prev) * 0.6
			"A07":
				# 개구리 울음: 낮은 음을 짧게 세 번
				var cp7: float = fposmod(t, 0.27)
				var gate: float = sin(PI * cp7 / 0.14) if cp7 < 0.14 else 0.0
				v = (_sine(TAU * 180.0 * factor * t) + 0.35 * _sine(TAU * 540.0 * factor * t)) * (0.6 + 0.4 * _sine(TAU * 38.0 * t)) * gate * 0.45
			"A08":
				var freq: float = 750.0 + 400.0 * (t / dur)
				phase += TAU * freq / float(SAMPLE_RATE)
				v = _sine(phase) * 0.45
			"A09":
				v = _sine(TAU * 85.0 * factor * t) * (1.0 + 0.4 * _sine(TAU * 23.0 * t)) * 0.45
			"A10":
				var freq2: float = 2800.0 + 800.0 * (t / dur)
				phase += TAU * freq2 / float(SAMPLE_RATE)
				v = _sine(phase) * 0.45
		samples[i] = v * scale
		prev = white
	return _one_shot(samples, 200, maxi(1, n / 4))

static func make_action_sound(sound_id: String, seed_value: int = 0) -> AudioStreamWAV:
	var id: String = sound_id
	match id:
		"cloth", "grass_pull", "fruit_pop", "swish", "axe_hit", "dirt_dig", "craft_tap", "drink_gulp", "tree_crack", "tree_thud":
			pass
		_:
			id = "cloth"
	if id == "axe_hit":
		return make_axe(seed_value)
	if id == "fruit_pop":
		return make_pickup(seed_value)
	var dur: float = 0.30
	var bed_lp: float = 0.16
	var bed_amp: float = 0.5
	var bed_swell: float = 2.2
	var bursts: Array[PackedFloat32Array] = []
	match id:
		"cloth":
			dur = 0.30
			bed_lp = 0.16
			bed_amp = 0.5
			bed_swell = 2.2
		"grass_pull":
			dur = 0.34
			bed_lp = 0.05
			bed_amp = 0.25
			bed_swell = 3.0
			for k: int in range(7):
				var burst: PackedFloat32Array = PackedFloat32Array([0.015 + 0.043 * float(k), 0.030, 0.0, 0.0, 150.0, 0.9, 0.55])
				bursts.append(burst)
		"swish":
			dur = 0.45
			bed_lp = 0.09
			bed_amp = 0.45
			bed_swell = 1.1
		"dirt_dig":
			dur = 0.46
			bed_lp = 0.06
			bed_amp = 0.15
			bed_swell = 0.8
			bursts.append(PackedFloat32Array([0.03, 0.13, 0.0, 0.0, 26.0, 0.55, 0.75]))
			bursts.append(PackedFloat32Array([0.24, 0.14, 95.0, 60.0, 20.0, 0.35, 0.5]))
		"craft_tap":
			dur = 0.56
			bed_lp = 0.20
			bed_amp = 0.12
			bed_swell = 1.6
			bursts.append(PackedFloat32Array([0.05, 0.10, 240.0, 240.0, 34.0, 0.15, 0.7]))
			bursts.append(PackedFloat32Array([0.21, 0.10, 250.0, 250.0, 34.0, 0.15, 0.7]))
			bursts.append(PackedFloat32Array([0.37, 0.10, 235.0, 235.0, 34.0, 0.15, 0.7]))
		"drink_gulp":
			dur = 0.62
			bed_lp = 0.30
			bed_amp = 0.10
			bed_swell = 0.9
			bursts.append(PackedFloat32Array([0.07, 0.14, 150.0, 92.0, 16.0, 0.2, 0.8]))
			bursts.append(PackedFloat32Array([0.25, 0.14, 145.0, 88.0, 16.0, 0.2, 0.8]))
			bursts.append(PackedFloat32Array([0.43, 0.14, 140.0, 84.0, 16.0, 0.2, 0.8]))
	# 쓰러지는 나무. 한 줄 = [때, 길이, 시작 높이, 끝 높이, 잦아듦, 소음 몫, 크기]
	if id == "tree_crack":  # 뚝 갈라지고 결이 찢어지며 삐걱 기운다
		dur = 1.7
		bed_lp = 0.05
		bed_amp = 0.06
		bed_swell = 1.3
		for row: Array in [[0.0, 0.09, 0.0, 0.0, 55.0, 1.0, 1.0], [0.07, 0.07, 0.0, 0.0, 80.0, 1.0, 0.6], [0.19, 0.16, 190.0, 90.0, 28.0, 0.75, 0.85], [0.42, 0.05, 0.0, 0.0, 90.0, 1.0, 0.45], [0.55, 0.6, 150.0, 70.0, 3.5, 0.3, 0.3], [0.83, 0.05, 0.0, 0.0, 85.0, 1.0, 0.4], [1.12, 0.09, 0.0, 0.0, 55.0, 1.0, 0.55], [1.24, 0.4, 115.0, 55.0, 6.0, 0.4, 0.3]]:
			bursts.append(PackedFloat32Array(row))
	elif id == "tree_thud":  # 땅에 닿는 둔한 울림, 잎과 가지, 한 번 튕김
		dur = 1.3
		bed_lp = 0.03
		bed_amp = 0.08
		bed_swell = 0.6
		for row: Array in [[0.0, 0.75, 66.0, 36.0, 6.0, 0.12, 1.0], [0.0, 0.25, 0.0, 0.0, 16.0, 1.0, 0.5], [0.02, 1.0, 0.0, 0.0, 4.0, 1.0, 0.18], [0.3, 0.3, 58.0, 40.0, 13.0, 0.15, 0.35]]:
			bursts.append(PackedFloat32Array(row))
	var n: int = int(round(dur * float(SAMPLE_RATE)))
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(n)
	var state: int = _lcg(abs(seed_value) * 7919 + 101)
	var lp: float = 0.0
	for i: int in range(n):
		state = _lcg(state)
		var white: float = _noise(state)
		lp += bed_lp * (white - lp)
		var t: float = float(i) / float(SAMPLE_RATE)
		var v: float = lp * 3.0 * bed_amp * (0.55 + 0.45 * _sine(TAU * bed_swell * t + 0.7 * float(abs(seed_value) % 3)))
		for burst: PackedFloat32Array in bursts:
			var at: float = burst[0]
			var len_sec: float = burst[1]
			var f0: float = burst[2]
			var f1: float = burst[3]
			var decay: float = burst[4]
			var noise_mix: float = burst[5]
			var amp: float = burst[6]
			var offset: float = t - at
			if offset >= 0.0 and offset < len_sec:
				var tone: float = _sine(TAU * (f0 * offset + (f1 - f0) * offset * offset / (2.0 * len_sec))) * (1.0 - noise_mix) + (white - lp) * 2.0 * noise_mix
				v += tone * exp(-offset * decay) * amp
		samples[i] = v
	var peak: float = 0.0
	for i: int in range(n):
		peak = maxf(peak, absf(samples[i]))
	if peak > 0.000001:
		var gain: float = 0.62 / peak
		for i: int in range(n):
			samples[i] *= gain
	return _one_shot(samples, 96, 400)
