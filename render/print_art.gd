# file: render/print_art.gd
# 발자국 모양: 종마다 실제 발의 바닥과 발가락을 알약꼴 [왼오른 x, 앞뒤 y, 끝 x, 끝 y, 반지름](cm)으로 적는다. 그리기는 track_print.gdshader
extends RefCounted

const PRINT := preload("res://render/shaders/track_print.gdshader")
const TRACE_CM := Vector2(14.0, 9.0)  # render/traces.gd 의 판. 종의 크기 배율은 그 판에 곱해진다
const BOOT_CM := Vector2(13.0, 29.0)

static var _made: Dictionary = {}
static var _light: Vector3 = Vector3(0.4, 0.8, 0.3)
static var _power: float = 0.6


## 종(A02 …)이나 "boot", "scuffle"의 재질. 땅에 발자국을 남기지 않는 종(나는 것, 헤엄치는 것)은 빈 모양이다
static func material(kind: String) -> ShaderMaterial:
	if _made.has(kind):
		return _made[kind]
	var bars := PackedVector4Array()
	var radii := PackedFloat32Array()
	for b: Array in shape(kind):
		bars.append(Vector4(b[0], b[1], b[2], b[3]))
		radii.append(b[4])
	var count: int = bars.size()
	bars.resize(24)
	radii.resize(24)
	var mat := ShaderMaterial.new()
	mat.shader = PRINT
	mat.set_shader_parameter("bars", bars)
	mat.set_shader_parameter("radii", radii)
	mat.set_shader_parameter("bar_count", count)
	mat.set_shader_parameter("plane_cm", BOOT_CM if kind == "boot" else TRACE_CM)
	mat.set_shader_parameter("depth_cm", 1.0 if kind == "boot" else (1.0 if kind == "A09" else 0.65))
	mat.set_shader_parameter("soft_cm", 0.55 if kind == "boot" else 0.32)
	mat.set_shader_parameter("tread", 1.0 if kind == "boot" else 0.0)
	mat.set_shader_parameter("light_dir", _light)
	mat.set_shader_parameter("light_power", _power)
	_made[kind] = mat
	return mat


## 해의 방향과 세기. 흐리거나 밤이면 그림자 없이 하늘빛만 받는다
static func light_from(sun: DirectionalLight3D) -> void:
	if sun == null or not sun.is_inside_tree():
		return
	var to_sun: Vector3 = sun.global_basis.z.normalized()
	var power: float = clampf(sun.light_energy, 0.0, 1.0) * smoothstep(0.0, 0.15, to_sun.y) if sun.visible else 0.0
	if to_sun.distance_to(_light) < 0.02 and absf(power - _power) < 0.03:
		return
	_light = to_sun
	_power = power
	for mat: ShaderMaterial in _made.values():
		mat.set_shader_parameter("light_dir", _light)
		mat.set_shader_parameter("light_power", _power)


static func shape(kind: String) -> Array:
	match kind:
		"A02":  # 가는 발끝 셋
			return [[-1.6, -1.5, -2.6, 2.6, 0.55], [0.0, -2.2, 0.0, 3.2, 0.55], [1.6, -1.5, 2.6, 2.6, 0.55]]
		"A03":  # 옆으로 걷는 게: 양쪽에 뾰족한 발끝 셋씩
			return [[-5.6, 2.6, -4.4, 1.8, 0.45], [-6.0, 0.0, -4.6, 0.0, 0.45], [-5.4, -2.8, -4.2, -1.9, 0.45],
				[5.6, 2.6, 4.4, 1.8, 0.45], [6.0, 0.0, 4.6, 0.0, 0.45], [5.4, -2.8, 4.2, -1.9, 0.45]]
		"A05":  # 멧토끼의 깡충 자국: 앞쪽(+y)에 긴 뒷발 둘이 나란히, 뒤쪽에 둥근 앞발 둘이 앞뒤로
			return [[-2.5, 0.5, -2.8, 2.6, 0.85], [2.5, 0.5, 2.8, 2.6, 0.85], [-3.4, 3.4, -3.5, 3.7, 0.25], [-2.3, 3.7, -2.3, 4.0, 0.25],
				[2.3, 3.7, 2.3, 4.0, 0.25], [3.4, 3.4, 3.5, 3.7, 0.25], [0.45, -1.4, 0.45, -1.1, 0.75], [-0.35, -3.6, -0.35, -3.3, 0.7]]
		"A06":  # 다람쥐 뒷발: 긴 발가락 다섯과 발바닥 볼록살
			return [[-1.5, -0.6, 1.5, -0.6, 1.0], [0.0, -3.4, 0.0, -1.2, 0.95], [-2.6, 0.4, -3.9, 1.7, 0.42], [-1.35, 1.0, -1.75, 3.6, 0.45],
				[0.0, 1.1, 0.0, 4.0, 0.45], [1.35, 1.0, 1.75, 3.6, 0.45], [2.6, 0.4, 3.9, 1.7, 0.42]]
		"A07":  # 앉았다 뛰는 개구리: 바깥에 물갈퀴 뒷발, 안쪽 앞에 작은 앞발
			return _mirror([[3.3, -2.6, 3.0, -1.4, 0.3], [3.0, -1.4, 1.9, -0.2, 0.14], [3.0, -1.4, 2.8, 0.5, 0.14], [3.0, -1.4, 3.8, 0.9, 0.15], [3.0, -1.4, 4.6, 0.1, 0.13],
				[1.3, 1.2, 1.3, 1.5, 0.24], [1.3, 1.5, 0.5, 2.1, 0.11], [1.3, 1.5, 1.2, 2.6, 0.11], [1.3, 1.5, 2.1, 2.3, 0.11]])
		"A08":  # 왜가리: 가늘고 긴 앞발가락 셋, 뒤로 뻗은 발가락 하나
			return [[0.0, -0.4, 0.2, 4.1, 0.26], [0.0, -0.4, 3.0, 3.0, 0.25], [0.0, -0.4, -3.0, 3.0, 0.25], [0.0, -0.4, -0.5, -4.0, 0.24]]
		"A09":  # 큰 네발 짐승: 넓은 발볼과 굵은 발가락 넷, 얕은 발톱 자국
			return [[-1.5, -2.1, 1.5, -2.1, 1.35], [0.0, -1.3, 0.0, -1.0, 1.3], [-3.7, 0.2, -3.9, 0.9, 0.85], [-1.45, 1.9, -1.55, 2.6, 0.88], [1.45, 1.9, 1.55, 2.6, 0.88], [3.7, 0.2, 3.9, 0.9, 0.85],
				[-1.7, 3.8, -1.75, 4.0, 0.14], [1.7, 3.8, 1.75, 4.0, 0.14], [-4.35, 2.05, -4.45, 2.25, 0.13], [4.35, 2.05, 4.45, 2.25, 0.13]]
		"boot":  # 앞볼, 허리, 뒤꿈치
			return [[-0.3, 4.6, 0.2, 9.2, 4.2], [0.3, -4.0, 0.0, 4.0, 2.7], [0.3, -9.4, 0.3, -7.6, 3.4]]
		"scuffle":  # 뒤엉킨 자국: 발가락 셋
			return [[0.0, -1.2, 0.0, -0.2, 1.1], [-0.9, 0.9, -1.6, 2.6, 0.4], [0.0, 1.1, 0.0, 3.0, 0.42], [0.9, 0.9, 1.6, 2.6, 0.4]]
	return []


static func _mirror(right: Array) -> Array:
	var out: Array = right.duplicate(true)
	for b: Array in right:
		out.append([-b[0], b[1], -b[2], b[3], b[4]])
	return out
