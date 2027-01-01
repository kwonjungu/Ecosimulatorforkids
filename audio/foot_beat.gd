extends RefCounted
# 몸의 발뼈를 보고 발이 땅에 닿는 프레임을 알려 준다. 발소리는 걸은 거리가 아니라 이 때에 낸다.
# 닿음: 앞으로 내딛던(몸보다 빠르던) 발이 땅에 대해 거의 멈추는 순간.

const FEET: Array = ["foot1", "foot-1"]
const SWING := 1.3  # 몸 빠르기의 이 배를 넘으면 내딛는 중
const PLANTED := 0.5
const NEAR_M := 0.14  # 낮은 자리에서 이 안이어야 디딘 것

var _skeleton: Skeleton3D = null
var _feet: Array = []
var _state: Array = [{}, {}]


func ready(body: Node3D) -> bool:
	if _skeleton != null and is_instance_valid(_skeleton) and _skeleton.is_visible_in_tree():
		return true
	for found: Node in body.find_children("*", "Skeleton3D", true, false):
		var skeleton := found as Skeleton3D
		var ids: Array = [skeleton.find_bone(FEET[0]), skeleton.find_bone(FEET[1])]
		if skeleton.is_visible_in_tree() and not ids.has(-1):
			_skeleton = skeleton
			_feet = ids
			_state = [{}, {}]
			return true
	return false


## 이번 프레임에 디딘 발의 수
func tick(body: Node3D, body_speed: float, delta: float) -> int:
	var down: int = 0
	for side in 2:
		var at: Vector3 = (_skeleton.global_transform * _skeleton.get_bone_global_pose(_feet[side])).origin
		var state: Dictionary = _state[side]
		var flat := Vector2(at.x, at.z)
		var speed: float = flat.distance_to(state.get("at", flat)) / maxf(delta, 0.001)
		state["at"] = flat
		if step(state, speed, body_speed, at.y - body.global_position.y):
			down += 1
	return down


## 발 하나의 빠르기와 높이를 넣는다. 디딘 순간이면 참
static func step(state: Dictionary, speed: float, body_speed: float, height: float) -> bool:
	var low: float = minf(float(state.get("low", height)) + 0.0006, height)
	state["low"] = low
	if body_speed < 0.25 or speed > 20.0:  # 서 있거나 순간 이동
		state["swing"] = false
	elif speed > SWING * body_speed:
		state["swing"] = true
	elif bool(state.get("swing", false)) and speed < PLANTED * body_speed and height < low + NEAR_M:
		state["swing"] = false
		return true
	return false
