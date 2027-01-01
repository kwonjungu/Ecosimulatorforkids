extends RefCounted

## 주인공이 내는 자극. 한 프레임에 한 번 만들어 동물 계산(GDScript, Rust)에 함께 넘긴다
const SquirrelFlee := preload("res://ecology/squirrel_flee.gd")

const STEP_M := 2.0
const STEP_PER_MPS := 1.5
const SPLASH_M := 18.0
const CHOP_M := 30.0

static func read(store: Dictionary, player_pos: Vector2, dt: float, _waterways: Dictionary, _minute: int, _weather: Dictionary) -> Dictionary:
	var last: Variant = store.get("sense_at", null)
	var move: Vector2 = player_pos - (last as Vector2) if last is Vector2 else Vector2.ZERO
	store["sense_at"] = player_pos
	# 순간 이동(불러오기, 시험)은 달리기가 아니다
	if move.length() > 20.0 * maxf(dt, 0.05):
		move = Vector2.ZERO
	var vel: Vector2 = (store.get("sense_vel", Vector2.ZERO) as Vector2).lerp(move / dt, minf(1.0, dt * 8.0))
	store["sense_vel"] = vel
	var speed: float = vel.length()
	var noise: float = STEP_M + STEP_PER_MPS * speed if speed > 0.5 else 0.0
	# 첨벙 소리는 발이나 손이 실제로 물을 친 때만(scenes/motion_wade.gd가 물소리를 내며 남은 초를 적는다).
	# 물 칸 전체로 보면 그 안의 마른 모래를 걸어도 첨벙 소리가 났다
	var splash: float = float(store.get("splash", 0.0))
	if splash > 0.0:
		store["splash"] = splash - dt
		noise = maxf(noise, SPLASH_M)
	if store.get("chop", null) is Vector2:
		noise = maxf(noise, CHOP_M)
		store.erase("chop")
	var still: float = float(store.get("sense_still", 0.0)) + dt if speed < 0.3 else 0.0
	store["sense_still"] = still
	var sneak: bool = speed >= 0.3 and speed < 1.2  # 살금살금: 동물의 눈에는 서 있는 것처럼(걷기의 절반 거리), 발소리 거리는 빠르기대로
	return {"still": still, "vel": vel, "speed": 0.0 if sneak else speed, "noise": noise, "sight": 0.5 * SquirrelFlee.notice_distance(1.8, 0.0) if sneak else SquirrelFlee.notice_distance(speed, 0.0)}
