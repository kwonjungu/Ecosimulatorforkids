# file: render/walk_gait.gd
# 걷기의 다리 길. 동작의 다리는 무릎이 내내 굽어 있어, 걷는 동안에는 발목 자리, 발 각, 엉덩이 높이를 여기서 정한다.
# 위상 u 는 동작의 걸음 위상(0 = 뒤꿈치가 닿는 때), cycle 은 한 바퀴(두 걸음)에 몸이 가는 거리(m)
extends RefCounted

const STANCE := 0.55  # 한 발이 땅에 있는 몫(forge/player 의 walk contact)
const FRONT := 0.34  # 닿을 때 발바닥을 편 발목이 엉덩이보다 앞선 거리
const HEEL := 0.06  # 발목에서 뒤꿈치까지
const BALL := 0.15  # 발목에서 앞꿈치까지
const STRIKE := 0.28  # 닿을 때 발끝을 든 각(rad)
const PUSH := 0.96  # 뗄 때 발끝을 내린 각(rad, 55도)
const BOB := 0.042  # 엉덩이가 두 발 디딤에서 내려가는 높이
# 흔드는 다리의 무릎 각: [흔드는 몫, 도]
const KNEE: Array = [[0.0, 32.0], [0.36, 64.0], [0.62, 46.0], [0.86, 12.0], [1.0, 4.0]]


## 곧게 선 엉덩이에서 내려간 높이
static func dip(u: float) -> float:
	return BOB * 0.5 * (1.0 + cos(TAU * 2.0 * u))


# 뒷걸음: 앞꿈치부터 뒤에 닿고, 발뒤꿈치를 내린 뒤 몸이 지나가고, 앞에서 앞코가 들리며 뗀다. 위상 0 = 앞꿈치가 닿는 때
const BACK_STANCE := 0.6  # forge/player 의 walk_back contact
const BACK_CLIP_AT := 0.4  # 뒷걸음 동작(걷기를 거꾸로 돌린 것)에서 "foot-1" 이 닿는 위상
const BACK_MID := -0.11 # 디딤 가운데의 발목(엉덩이보다 앞선 거리)
const BACK_TOE := 0.35  # 닿을 때 발끝을 내린 각(rad, 20도)
const BACK_LIFT := 0.22  # 뗄 때 발끝을 든 각
const BACK_KNEE: Array = [[0.0, 18.0], [0.4, 62.0], [0.75, 38.0], [1.0, 16.0]]


static func _back_stance(q: float, cycle: float, ankle: float) -> Array:
	var flat: float = BACK_MID + BACK_STANCE * cycle * (q - 0.5)
	var pitch: float = BACK_TOE * (1.0 - smoothstep(0.0, 0.25, q)) - BACK_LIFT * smoothstep(0.75, 1.0, q)
	var at: Vector2 = roll(pitch, ankle)
	return [flat + at.x, at.y, pitch, flat]


static func back_foot(u: float, cycle: float, ankle: float, thigh: float, shin: float) -> Dictionary:
	u = fposmod(u, 1.0)
	if u < BACK_STANCE:
		var s: Array = _back_stance(u / BACK_STANCE, cycle, ankle)
		return {"z": s[0], "y": s[1], "pitch": s[2], "flat": s[3], "down": true}
	var v: float = (u - BACK_STANCE) / (1.0 - BACK_STANCE)
	var from: Array = _back_stance(1.0, cycle, ankle)
	var to: Array = _back_stance(0.0, cycle, ankle)
	var z: float = lerpf(float(from[0]), float(to[0]), smoothstep(0.0, 1.0, v))
	var pitch: float = lerpf(float(from[2]), float(to[2]), smoothstep(0.1, 0.8, v))
	var knee: float = float(BACK_KNEE[-1][1])
	for i: int in range(1, BACK_KNEE.size()):
		if v <= float(BACK_KNEE[i][0]):
			knee = lerpf(float(BACK_KNEE[i - 1][1]), float(BACK_KNEE[i][1]), smoothstep(float(BACK_KNEE[i - 1][0]), float(BACK_KNEE[i][0]), v))
			break
	var far: float = sqrt(thigh * thigh + shin * shin + 2.0 * thigh * shin * cos(deg_to_rad(knee)))
	var hip: float = ankle + (thigh + shin) - dip(u - 0.05)
	var y: float = maxf(hip - sqrt(maxf(far * far - z * z, 0.01)), roll(pitch, ankle).y + 0.012 * sin(PI * v))
	y = lerpf(float(from[1]), y, smoothstep(0.0, 0.2, v))
	y = lerpf(y, float(to[1]), smoothstep(0.8, 1.0, v))
	return {"z": z, "y": y, "pitch": pitch, "flat": z, "down": false}


## 발바닥이 평평할 때의 발목 자리에서 pitch(+는 발끝 내림)만큼 앞꿈치나 뒤꿈치를 축으로 돈 발목: (앞으로, 위로)
static func roll(pitch: float, ankle: float) -> Vector2:
	var arm: float = BALL if pitch > 0.0 else -HEEL
	return Vector2(arm - arm * cos(pitch) + ankle * sin(pitch), ankle * cos(pitch) + arm * sin(pitch))


static func _stance(q: float, cycle: float, ankle: float) -> Array:
	var flat: float = FRONT * minf(cycle / 1.55, 1.0) - STANCE * cycle * q
	var pitch: float = -STRIKE * (1.0 - smoothstep(0.0, 0.18, q)) + PUSH * pow(clampf((q - 0.48) / 0.52, 0.0, 1.0), 1.5)
	var at: Vector2 = roll(pitch, ankle)
	return [flat + at.x, at.y, pitch, flat]


## 돌려주는 것: {"z": 엉덩이보다 앞선 거리, "y": 땅에서 발목 높이, "pitch", "flat": 디딘 발을 붙잡을 자리, "down"}
## ankle 은 선 자세의 발목 높이, thigh 와 shin 은 뼈 길이
static func foot(u: float, cycle: float, ankle: float, thigh: float, shin: float) -> Dictionary:
	u = fposmod(u, 1.0)
	if u < STANCE:
		var s: Array = _stance(u / STANCE, cycle, ankle)
		return {"z": s[0], "y": s[1], "pitch": s[2], "flat": s[3], "down": true}
	var v: float = (u - STANCE) / (1.0 - STANCE)
	var from: Array = _stance(1.0, cycle, ankle)
	var to: Array = _stance(0.0, cycle, ankle)
	var v2: float = v * v
	var v3: float = v2 * v
	var z: float = (2.0 * v3 - 3.0 * v2 + 1.0) * float(from[0]) + (v3 - 2.0 * v2 + v) * -0.16 + (-2.0 * v3 + 3.0 * v2) * float(to[0]) + (v3 - v2) * -0.2
	var pitch: float = lerpf(float(from[2]), float(to[2]), smoothstep(0.0, 0.8, v))
	var knee: float = float(KNEE[-1][1])
	for i: int in range(1, KNEE.size()):
		if v <= float(KNEE[i][0]):
			knee = lerpf(float(KNEE[i - 1][1]), float(KNEE[i][1]), smoothstep(float(KNEE[i - 1][0]), float(KNEE[i][0]), v))
			break
	var far: float = sqrt(thigh * thigh + shin * shin + 2.0 * thigh * shin * cos(deg_to_rad(knee)))
	var hip: float = ankle + (thigh + shin) - dip(u)
	var y: float = hip - sqrt(maxf(far * far - z * z, 0.01))
	y = maxf(y, roll(pitch, ankle).y + 0.012 * sin(PI * v))  # 앞코가 땅에 걸리지 않게
	# 앞뒤 끝은 디딤의 높이에 이어 붙인다
	y = lerpf(float(from[1]), y, smoothstep(0.0, 0.15, v))
	y = lerpf(y, float(to[1]), smoothstep(0.85, 1.0, v))
	return {"z": z, "y": y, "pitch": pitch, "flat": z, "down": false}
