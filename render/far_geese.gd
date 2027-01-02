extends RefCounted
## 쇠기러기 떼(t74): 아침과 저녁에 높은 하늘을 V 자로 건너간다. 먼 새(far_birds.gd)의 메시를 쓴다

const FarBirds := preload("res://render/far_birds.gd")
const SPEED_MPS := 13.0
const HIGH_M := 105.0
const RUN_M := 1100.0   # 한 번 건너는 길이

const SHADER_CODE := """shader_type spatial;
render_mode cull_disabled, specular_disabled;
void vertex() {
	float ph = fract(sin(dot(MODEL_MATRIX[3].xz - NODE_POSITION_WORLD.xz, vec2(12.9898, 78.233))) * 43758.5453) * 6.28318;
	VERTEX.y += sin(TIME * 5.5 + ph) * abs(VERTEX.x) * 0.45;
}
void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.95;
}
"""

var flocks: Array[MultiMeshInstance3D] = []
var _gone := [120.0, 620.0]

func build(parent: Node3D) -> void:
	var maker: RefCounted = FarBirds.new()
	# 쇠기러기: 펼친 길이 1.5 m, 갈색 몸과 날개, 어두운 날개 끝
	var mesh: ArrayMesh = maker.call("_make_mesh", 0.75, Color(0.22, 0.18, 0.14), Color(0.19, 0.16, 0.13), Color(0.07, 0.06, 0.06))
	var shader := Shader.new()
	shader.code = SHADER_CODE
	var mat := ShaderMaterial.new()
	mat.shader = shader
	var rng := RandomNumberGenerator.new()
	rng.seed = 74
	for count: int in [17, 11]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = count
		for i in count:  # 앞의 한 마리, 그 뒤로 양쪽에 비스듬히(한쪽이 더 길다)
			var rank := (i + 1) / 2
			var side := 1.0 if i % 2 == 1 else -1.0
			if rank > count / 3:
				side = 1.0
				rank = i - count / 3
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(side * rank * 2.1 + rng.randf_range(-0.4, 0.4), rng.randf_range(-0.5, 0.5), rank * 2.4 + rng.randf_range(-0.6, 0.6))))
		var node := MultiMeshInstance3D.new()
		node.name = "Geese_%d" % flocks.size()
		node.multimesh = mm
		node.material_override = mat
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.visible = false
		parent.add_child(node)
		flocks.append(node)

## 아침(6~9시)에는 논이 있는 뭍 쪽(동)으로, 저녁(16시 반~19시)에는 돌아간다
static func heading(minute: int) -> float:
	var m := posmod(minute, 1440)
	if m >= 360 and m < 540:
		return 1.0
	if m >= 990 and m < 1140:
		return -1.0
	return 0.0

## 지금 낸 울음 자리(없으면 빈 목록)
func update(at: Vector3, minute: int, dt: float) -> Array:
	var way := heading(minute)
	var calls: Array = []
	for k in flocks.size():
		var node := flocks[k]
		node.visible = way != 0.0
		if way == 0.0:
			continue
		var before: float = _gone[k]
		_gone[k] = fposmod(before + SPEED_MPS * dt, RUN_M)
		var dir := Vector3(way, 0.0, -0.35 * way).normalized()
		var side := dir.cross(Vector3.UP)
		var jumped: bool = _gone[k] < before or not node.has_meta("from")
		if jumped:  # 한 번 건너면 지금 있는 곳 위로 새 길을 잡는다(먼 끝에서 먼 끝으로라 눈앞에서 튀지 않는다)
			node.set_meta("from", Vector3(at.x, HIGH_M + 14.0 * k, at.z) + side * (110.0 if k == 0 else -160.0))
		node.position = (node.get_meta("from") as Vector3) + dir * (_gone[k] - RUN_M * 0.5)
		node.rotation.y = atan2(-dir.x, -dir.z)
		if fposmod(_gone[k], 70.0) < SPEED_MPS * dt:
			calls.append({"kind": "goose", "what": "chirp", "at": node.position})
	return calls
