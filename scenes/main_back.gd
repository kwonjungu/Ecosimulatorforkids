# file: scenes/main_back.gd
# 뒤 단추를 누르면 몸을 바로 돌리지 않고 HOLD_S 동안 뒤로 걷는다. 계속 누르거나 뛰면 돌아선다.
extends RefCounted

const HOLD_S: float = 1.0
const BACK_SCALE: float = 0.5  # 뒤로 걷는 속도는 걷기의 절반

# 이번 물리 걸음의 입력에 곱할 크기. 뒤로 걷는 시간은 몸에 적어 둔다
static func pace(visual: Node3D, dir: Vector2, want: Vector3, sprint: bool, delta: float) -> float:
	if visual == null:
		return 1.0
	var facing := Vector3(-sin(visual.rotation.y), 0.0, -cos(visual.rotation.y))
	if sprint or dir.y > -0.5 or want.length() < 0.1 or facing.dot(want.normalized()) > -0.7:
		visual.set_meta("back_for", 0.0)
		return 1.0
	var held: float = float(visual.get_meta("back_for", 0.0)) + delta
	visual.set_meta("back_for", held)
	return BACK_SCALE if held < HOLD_S else 1.0

static func turn(visual: Node3D, velocity: Vector3, delta: float) -> void:
	if visual == null or delta <= 0.0:
		return
	var held: float = float(visual.get_meta("back_for", 0.0))
	if held > 0.0 and held < HOLD_S:
		return
	if Vector2(velocity.x, velocity.z).length() <= 0.05:
		return
	var target_angle: float = atan2(-velocity.x, -velocity.z)
	visual.rotation.y = rotate_toward(visual.rotation.y, target_angle, deg_to_rad(540.0) * delta)
