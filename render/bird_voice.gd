extends RefCounted
## 마을·물새 소리(t74). audio/synth.gd 의 도구로 짧은 소리를 한 번 만들어 두고 자리에서 낸다

const Synth := preload("res://audio/synth.gd")
const RATE := 22050
const REACH_M := {"sparrow": 24.0, "magpie": 60.0, "turtledove": 40.0, "tit": 28.0, "spotbill": 55.0, "egret": 45.0, "goose": 320.0, "cricket": 22.0, "treefrog": 40.0}

var _made := {}
var _players: Array[AudioStreamPlayer3D] = []
var _next := 0

## 첫 울음에서 멈칫하지 않게 시작할 때 다 만들어 둔다
func prepare() -> void:
	for id: String in REACH_M:
		for what: String in ["chirp", "flush"]:
			_made[id + what] = make(id, what)

## 새 우는 소리(chirp)와 날아갈 때의 날갯짓(flush)
static func make(id: String, what: String) -> AudioStreamWAV:
	var notes: Array = []  # [시작 s, 길이 s, 시작 Hz, 끝 Hz, 거칠기, 크기]
	if what == "flush":
		var beat := 0.11 if id == "turtledove" else (0.09 if id in ["spotbill", "egret"] else 0.07)
		for i in 9:
			notes.append([i * beat * (1.0 - i * 0.02), 0.035, 190.0, 120.0, 0.95, 0.55 - i * 0.045])
	else:
		match id:
			"sparrow":
				notes = [[0.0, 0.06, 4800.0, 3600.0, 0.1, 0.3], [0.12, 0.05, 4500.0, 3900.0, 0.1, 0.25]]
			"magpie":  # 깍, 깍, 깍
				for i in 4:
					notes.append([i * 0.16, 0.09, 2100.0, 1500.0, 0.55, 0.5])
			"turtledove":  # 구구 국구
				notes = [[0.0, 0.28, 520.0, 560.0, 0.05, 0.4], [0.36, 0.22, 540.0, 500.0, 0.05, 0.4], [0.78, 0.18, 430.0, 430.0, 0.05, 0.35], [1.02, 0.3, 470.0, 420.0, 0.05, 0.35]]
			"tit":  # 쯔쯔 삐이
				for i in 3:
					notes.append([i * 0.26, 0.09, 6200.0, 6000.0, 0.02, 0.22])
					notes.append([i * 0.26 + 0.11, 0.11, 4100.0, 4000.0, 0.02, 0.25])
			"spotbill":  # 꽥 꽥
				for i in 3:
					notes.append([i * 0.24, 0.15, 620.0, 440.0, 0.45, 0.5 - i * 0.08])
			"goose":  # 끼룩 끼룩
				for i in 4:
					notes.append([i * 0.3 + 0.05 * (i % 2), 0.14, 760.0 + 90.0 * (i % 2), 620.0, 0.3, 0.45])
			"cricket":  # 귀뚤 귀뚤
				for i in 3:
					for j in 5:
						notes.append([i * 0.55 + j * 0.032, 0.022, 4600.0, 4500.0, 0.02, 0.2])
			"treefrog":  # 빠르게 잇는 꽥꽥
				for i in 7:
					notes.append([i * 0.17, 0.09, 1700.0, 1350.0, 0.5, 0.42])
			"egret":
				notes = [[0.0, 0.3, 900.0, 650.0, 0.75, 0.35]]
	if notes.is_empty():
		return null
	var length := 0.0
	for n: Array in notes:
		length = maxf(length, float(n[0]) + float(n[1]))
	var samples := PackedFloat32Array()
	samples.resize(int((length + 0.02) * RATE))
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(id + what)
	for n: Array in notes:
		var from := int(float(n[0]) * RATE)
		var count := int(float(n[1]) * RATE)
		var phase := 0.0
		var low := 0.0
		for i in count:
			var u := float(i) / float(count)
			phase += TAU * lerpf(n[2], n[3], u) / RATE
			var tone := sin(phase) + 0.35 * sin(2.0 * phase) * float(n[4])
			low = lerpf(low, rng.randf_range(-1.0, 1.0), 0.35)
			samples[from + i] += lerpf(tone, tone * low * 2.0 if what != "flush" else low * 2.2, n[4]) * sin(PI * u) * float(n[5])
	var wav := AudioStreamWAV.new()
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -0.9, 0.9) * 32767.0))
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	return wav

func play(host: Node, under: Node3D, list: Array) -> void:
	for s: Dictionary in list:
		var id := String(s.get("kind", ""))
		if not REACH_M.has(id):
			continue
		var key := id + String(s.get("what", ""))
		if not _made.has(key):
			_made[key] = make(id, String(s.get("what", "")))
		if _made[key] == null:
			continue
		if _players.is_empty():
			for i in 4:
				var p := AudioStreamPlayer3D.new()
				under.add_child(p)
				_players.append(p)
		var player := _players[_next]
		_next = (_next + 1) % _players.size()
		var loud := 1.0
		var mixer: Variant = host.get_meta("sound") if host.has_meta("sound") else null  # audio/soundscape.gd 의 음량
		if mixer is RefCounted and mixer.get("_master") != null:
			loud = clampf(float(mixer.get("_master")) * float(mixer.get("_effects")), 0.0, 1.0)
		if loud <= 0.001 or not player.is_inside_tree():
			continue
		player.stream = _made[key]
		player.position = s.get("at", Vector3.ZERO)
		player.max_distance = REACH_M[id]
		player.unit_size = 40.0 if id == "goose" else 8.0
		player.volume_db = linear_to_db(loud) - 6.0
		player.play()
