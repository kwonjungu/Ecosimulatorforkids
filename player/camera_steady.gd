# file: player/camera_steady.gd
# 달릴 때 화면이 떨리지 않게 한다(사용자 01-01: "뛸 때 화면이 흔들리는 것처럼 보여서 어지러워").
# 1) 높이: 몸은 울퉁불퉁한 땅을 그대로 밟지만 카메라는 그 높이를 부드럽게 따라간다
# 2) 거리: 나무줄기가 사이를 스칠 때마다 팔이 확 줄었다 튕기던 것을, 잠깐 가린 줄기는 넘기고 줄인 팔은 천천히 편다
# 값은 모두 팔(SpringArm3D)의 meta 에 둔다. 몸의 자리와 걷기 계산은 건드리지 않는다
extends RefCounted

const VIEW: int = preload("res://world/solids.gd").VIEW_LAYER
const ARM_Y: float = 1.45  # controller 가 두는 팔 높이
const RISE_SEC: float = 0.22  # 높이를 따라가는 데 걸리는 시간. 비탈에서는 (빠르기 x 이 값)만큼 늦는다
const RISE_MAX_M: float = 0.35  # 이보다 뒤처지지 않는다
const JUMP_M: float = 1.5  # 이보다 멀면 옮겨진 것이다
const TRUNK_R: float = 0.5  # 이보다 가는 기둥꼴은 스쳐 지나가는 줄기로 본다
const TRUNK_SEC: float = 0.6  # 이만큼 계속 가리면 그때 당긴다
const PULL_MPS: float = 6.0
const PULL_TAU: float = 0.04  # 벽·바위에 닿으면 이 시간 상수로 당긴다(0.15초 안에 98%)
const OPEN_TAU: float = 0.13  # 벗어나면 0.4초 안팎에 돌아간다(95%)
const NUDGE_M: float = 0.15  # 땅 굴곡에 걸린 작은 차이는 이만큼까지 부드럽게 줄인다

## 팔의 높이. 걸음마다 한 번 부른다
static func rise(arm: SpringArm3D, body: Node, delta: float) -> void:
	var lift: Variant = body.get("_lift")
	if not (lift is float) or not arm.is_inside_tree() or not (body is Node3D):
		return
	var feet: float = (body as Node3D).global_position.y
	var want: float = feet + ARM_Y - float(lift)
	var now: float = float(arm.get_meta("steady_y", want))
	var pace: float = float(arm.get_meta("steady_dy", 0.0))
	if delta <= 0.0 or not is_finite(now) or absf(want - now) > JUMP_M:
		now = want
		pace = 0.0
	else:  # 튀지 않고 따라붙는 용수철
		var w: float = 2.0 / RISE_SEC
		var left: float = exp(-w * delta)
		var gap: float = now - want
		var push: float = (pace + w * gap) * delta
		pace = (pace - w * push) * left
		now = want + (gap + push) * left
		if absf(now - want) > RISE_MAX_M:
			now = want + clampf(now - want, -RISE_MAX_M, RISE_MAX_M)
	arm.set_meta("steady_y", now)
	arm.set_meta("steady_dy", pace)
	arm.position.y = now - feet

## 팔의 길이. near 는 지금 아무것에도 안 닿는 길이, past 는 가는 줄기를 없는 셈 친 길이(벽, 바위, 땅까지)
static func reach(arm: SpringArm3D, length: float, near: float, past: float, delta: float) -> float:
	var fresh: bool = not arm.has_meta("steady_len") or not is_equal_approx(float(arm.get_meta("steady_ask", -1.0)), length)
	arm.set_meta("steady_ask", length)
	var shown: float = near if fresh else float(arm.get_meta("steady_len"))
	var hid: float = float(arm.get_meta("steady_hid", 0.0))
	if near >= shown:
		hid = maxf(0.0, hid - delta)
		shown = _ease(shown, near, OPEN_TAU, delta)
	elif past >= shown - 0.001:  # 막은 것이 줄기뿐이다
		hid = minf(hid + delta, TRUNK_SEC)
		if hid >= TRUNK_SEC:
			shown = move_toward(shown, near, PULL_MPS * delta)
	elif shown - past <= NUDGE_M:
		shown = move_toward(shown, past, PULL_MPS * delta)
	else:
		shown = _ease(shown, past, PULL_TAU, delta)  # 벽, 바위, 땅은 빠르게, 그러나 뚝 끊기지 않게
	arm.set_meta("steady_len", shown)
	arm.set_meta("steady_hid", hid)
	return shown

static func _ease(from: float, to: float, tau: float, delta: float) -> float:
	var out: float = to + (from - to) * exp(-maxf(delta, 0.0) / tau)
	return to if absf(out - to) < 0.02 else out

const BESIDE_M: float = 0.6  # 카메라에서 이 안, 앞쪽에 줄기가 있으면 화면을 크게 가린다
const BESIDE_LEAST_M: float = 0.8  # 이보다 바짝 당기지는 않는다

## 줄기를 카메라 뒤로 보내는 팔 길이. trunks 는 [팔을 따라 사람에게서 잰 거리, 옆으로 벗어난 거리, 반지름].
## 당기기 전 길이로만 정하므로, 서 있으면 값이 늘 같아 당겼다 폈다 하지 않는다
static func trunk_length(length: float, trunks: Array) -> float:
	var out: float = length
	for again: int in 3:
		var best: float = out
		for t: Array in trunks:
			var along: float = t[0]
			var r: float = t[2]
			if along - r < out and Vector2(out - along, float(t[1])).length() - r < BESIDE_M and along - r - 0.08 >= BESIDE_LEAST_M:
				best = minf(best, along - r - 0.08)
		if is_equal_approx(best, out):
			break
		out = best
	return out

## 위 길이까지 부드럽게 당기고, 벗어나면 조금 더 천천히 편다
static func beside(arm: Node, length: float, trunks: Array, delta: float) -> float:
	var want: float = length - trunk_length(length, trunks)
	var cut: float = float(arm.get_meta("steady_cut", 0.0))
	cut = move_toward(cut, want, (1.5 if want > cut else 0.8) * delta)  # 빠르기에 한도를 두어 튀지 않게
	arm.set_meta("steady_cut", cut)
	return maxf(minf(length, BESIDE_LEAST_M), length - cut)

## 부딪힌 것이 가는 줄기인가
static func is_trunk(hit: Dictionary) -> bool:
	var other := hit.get("collider") as CollisionObject3D
	if other == null or (other.collision_layer & VIEW) == 0 or not hit.has("shape"):
		return false
	var owner_id: int = other.shape_find_owner(int(hit["shape"]))
	var capsule := other.shape_owner_get_shape(owner_id, 0) as CapsuleShape3D
	return capsule != null and capsule.radius < TRUNK_R
