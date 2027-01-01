extends RefCounted
# 발이 닿은 순간의 소리: 바닥마다 네 조각 가운데 앞의 것과 다른 것을 고르고, 빠를수록 크게 낸다. host 는 soundscape 다.

const Synth := preload("res://audio/synth.gd")
const VARIANTS := 4


static func make_all(surfaces: Array, seed_value: int) -> Dictionary:
	var out: Dictionary = {}
	for surface: String in surfaces:
		out[surface] = made(surface, seed_value)
	return out


static func made(surface: String, seed_value: int) -> Array:
	var list: Array = []
	for k: int in VARIANTS:
		list.append(Synth.make_footstep(surface, seed_value + 67 + k * 101))
	return list


## 살금살금 -13dB, 걷기 -6dB, 달리기 0dB
static func gait_db(speed: float) -> float:
	if speed < 1.8:
		return lerpf(-13.0, -6.0, clampf(speed - 0.8, 0.0, 1.0))
	return lerpf(-6.0, 0.0, clampf((speed - 1.8) / 4.0, 0.0, 1.0))


## surface 는 밟은 땅, voice 는 낼 소리(집 마루처럼 다를 때)
static func play(host: Object, surface: String, speed: float, voice: String) -> void:
	var sound: String = surface if voice == "" else voice
	var player: AudioStreamPlayer = host._step_player
	if not (host._ear.get("step_variants") is Dictionary):
		host._ear["step_variants"] = {}
	var all: Dictionary = host._ear["step_variants"]
	if not (all.get(sound) is Array):
		all[sound] = made(sound, host._seed)
	var index: int = (int(host._last_variant.get(sound, 0)) + 1 + (host._step_count * 7919) % (VARIANTS - 1)) % VARIANTS
	host._last_variant[sound] = index
	player.stream = all[sound][index]
	host._apply_step_volume(sound)
	player.volume_db = clampf(player.volume_db + gait_db(speed), -60.0, 0.0)
	player.pitch_scale = 0.93 + 0.14 * float((host._step_count * 7919 + 13) % 11) / 10.0
	player.play()
