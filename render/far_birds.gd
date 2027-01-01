# file: render/far_birds.gd
extends RefCounted

const SHADER_CODE := """shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, specular_disabled;
uniform vec3 flock_center = vec3(0.0, 30.0, 0.0);
uniform float orbit_speed = 0.1;
uniform float flap_freq = 6.0;
uniform float flap_amp = 0.3;
uniform vec3 tint : source_color = vec3(0.20, 0.22, 0.26);
uniform float bird_scale = 1.0;
uniform float white_belly = 0.0;  // 아래에서 올려다보면 날개 끝만 빼고 희다(갈매기)
varying float under;
uniform float near_hide = 0.0;  // 이 안(수평 m)에서는 사라진다. 머리 위의 장식 맹금이 진짜 맹금처럼 보이지 않게
vec3 rot_y(vec3 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z);
}
void vertex() {
	vec3 ipos = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 off = ipos - flock_center;
	float a = TIME * orbit_speed;
	vec3 roff = rot_y(off, a);
	float head = atan(-off.z, off.x) + a;
	float ph = fract(sin(dot(ipos.xz, vec2(12.9898, 78.233))) * 43758.5453) * 6.28318;
	vec3 v = VERTEX;
	// 안쪽 날개가 먼저 오르내리고 손목 바깥은 늦게 따라 꺾인다. 가끔은 활공한다
	float beat = sin(TIME * flap_freq + ph);
	float late = sin(TIME * flap_freq + ph - 1.1);
	float glide = smoothstep(-0.2, 0.5, sin(TIME * 0.45 + ph * 3.0));
	float inner = min(abs(VERTEX.x), 1.15);
	float outer = max(abs(VERTEX.x) - 1.15, 0.0);
	v.y += glide * (beat * inner + late * outer * 1.6) * flap_amp;
	v *= bird_scale;
	if (near_hide > 0.0) {
		v *= smoothstep(near_hide * 0.7, near_hide, distance(CAMERA_POSITION_WORLD.xz, flock_center.xz + roff.xz));
	}
	VERTEX = rot_y(v, head) + (roff - off);
	under = smoothstep(-2.0, 2.0, (MODEL_MATRIX * vec4(VERTEX, 1.0)).y - CAMERA_POSITION_WORLD.y);
}
void fragment() {
	// 선착장 갈매기와 같은 새: 회색 윗면, 검은 날개 끝, 흰 아랫면
	ALBEDO = tint * mix(COLOR.rgb, vec3(1.0), white_belly * under * step(0.2, COLOR.g));
	ROUGHNESS = 0.9;
}
"""

var _root: Node3D = null
var _minute: int = 720


func build(parent: Node3D, seed_value: int) -> Dictionary:
	if parent == null:
		return {"ok": false}
	_clear_root()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var shader := Shader.new()
	shader.code = SHADER_CODE
	var gull_mesh: ArrayMesh = _make_mesh(2.5, Color(1.0, 1.0, 1.0), Color(0.55, 0.57, 0.62), Color(0.06, 0.06, 0.07))
	var raptor_mesh: ArrayMesh = _make_mesh(4.5, Color(0.9, 0.85, 0.75), Color(0.8, 0.7, 0.6), Color(0.35, 0.3, 0.25))
	var count_0: int = rng.randi_range(7, 12)
	var count_1: int = rng.randi_range(7, 12)
	var angle_0: float = rng.randf_range(0.0, TAU)
	var dist_0: float = rng.randf_range(230.0, 400.0)
	var center_y_0: float = rng.randf_range(24.0, 36.0)
	var center_0 := Vector3(cos(angle_0) * dist_0, center_y_0, sin(angle_0) * dist_0)
	var angle_1: float = fposmod(angle_0 + PI + rng.randf_range(-0.6, 0.6), TAU)
	var dist_1: float = rng.randf_range(230.0, 400.0)
	var center_y_1: float = rng.randf_range(24.0, 36.0)
	var center_1 := Vector3(cos(angle_1) * dist_1, center_y_1, sin(angle_1) * dist_1)
	var angle_2: float = rng.randf_range(0.0, TAU)
	var dist_2: float = rng.randf_range(330.0, 660.0)
	var center_y_2: float = rng.randf_range(116.0, 124.0)
	var center_2 := Vector3(cos(angle_2) * dist_2, center_y_2, sin(angle_2) * dist_2)
	var orbit_0: float = rng.randf_range(18.0, 28.0)
	var orbit_1: float = rng.randf_range(18.0, 28.0)
	var orbit_2: float = rng.randf_range(44.0, 58.0)
	_root = Node3D.new()
	_root.name = "FarBirds"
	parent.add_child(_root)
	_add_flock("GullFlock_0", center_0, count_0, orbit_0, 0.0, gull_mesh, _make_material(shader, center_0, 0.12, 6.5, 0.30, Color(0.82, 0.84, 0.86), 0.28), rng, 3.0, 14.0, 32.0, 3.0)
	_add_flock("GullFlock_1", center_1, count_1, orbit_1, 0.0, gull_mesh, _make_material(shader, center_1, -0.10, 7.0, 0.28, Color(0.82, 0.84, 0.86), 0.28), rng, 3.0, 14.0, 32.0, 3.0)
	for flock: String in ["GullFlock_0", "GullFlock_1"]:
		((_root.get_node(flock) as MultiMeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("white_belly", 1.0)
	_add_flock("Raptor", center_2, 1, orbit_2, rng.randf_range(0.0, TAU), raptor_mesh, _make_material(shader, center_2, 0.06, 2.8, 0.12, Color(0.22, 0.16, 0.11), 0.235), rng, 4.0, 35.0, 65.0, 5.0)
	((_root.get_node("Raptor") as MultiMeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("near_hide", 260.0)
	set_minute(_minute)
	return {"ok": true, "root": _root, "gulls": count_0 + count_1, "raptor": 1, "birds": count_0 + count_1 + 1}


func set_minute(minute: int) -> void:
	_minute = ((minute % 1440) + 1440) % 1440
	var shown: bool = _minute >= 300 and _minute < 1200
	if is_instance_valid(_root):
		_root.visible = shown


func _add_flock(node_name: String, center: Vector3, count: int, orbit_radius: float, start_angle: float, mesh: Mesh, material: Material, rng: RandomNumberGenerator, radial_jitter: float, min_radius: float, max_radius: float, y_jitter: float) -> void:
	var mm := MultiMesh.new()
	mm.use_colors = false
	mm.use_custom_data = false
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count
	var data := PackedFloat32Array()
	for i: int in range(count):
		var ang: float = start_angle + TAU * float(i) / float(count) + rng.randf_range(-0.12, 0.12)
		var rad: float = clampf(orbit_radius + rng.randf_range(-radial_jitter, radial_jitter), min_radius, max_radius)
		var oy: float = rng.randf_range(-y_jitter, y_jitter)
		var origin := Vector3(cos(ang) * rad, oy, sin(ang) * rad)
		var xf := Transform3D(Basis.IDENTITY, origin)
		for row: int in range(3):
			data.append(xf.basis.x[row])
			data.append(xf.basis.y[row])
			data.append(xf.basis.z[row])
			data.append(xf.origin[row])
	mm.buffer = data
	mm.set_meta("trace_buffer", data)
	var inst := MultiMeshInstance3D.new()
	inst.name = node_name
	inst.position = center
	inst.multimesh = mm
	inst.material_override = material
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(inst)


## 몸통, 꼬리, 두 번 꺾이는 날개. 코가 -Z, 폭은 2 * half
func _make_mesh(half: float, body: Color, wing: Color, tip: Color) -> ArrayMesh:
	var u: float = half / 2.5
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var normals := PackedVector3Array()
	var tri := func(a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
		for p: Vector3 in [a, b, c]:
			verts.append(p * u)
			colors.append(color)
			normals.append(Vector3.UP)
	var nose := Vector3(0, 0.02, -0.95)
	var back := Vector3(0, 0.22, -0.1)
	var belly := Vector3(0, -0.2, -0.1)
	var rear := Vector3(0, 0.02, 0.8)
	for s: float in [-1.0, 1.0]:
		var side := Vector3(0.2 * s, 0, -0.1)
		tri.call(nose, side, back, body)
		tri.call(back, side, rear, body)
		tri.call(nose, belly, side, body)
		tri.call(belly, rear, side, body)
		var root_f := Vector3(0.15 * s, 0.04, -0.42)
		var root_b := Vector3(0.15 * s, 0.04, 0.22)
		var wrist_f := Vector3(1.15 * s, 0.16, -0.5)
		var wrist_b := Vector3(1.15 * s, 0.12, 0.08)
		var hand_f := Vector3(1.85 * s, 0.12, -0.28)
		var hand_b := Vector3(1.75 * s, 0.1, 0.12)
		var end := Vector3(2.5 * s, 0.08, 0.28)
		tri.call(root_f, wrist_f, wrist_b, wing)
		tri.call(root_f, wrist_b, root_b, wing)
		tri.call(wrist_f, hand_f, hand_b, wing)
		tri.call(wrist_f, hand_b, wrist_b, wing)
		tri.call(hand_f, end, hand_b, tip)
		tri.call(rear, Vector3(0.22 * s, 0.02, 1.2), Vector3(0, 0.02, 1.12), body)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## 갈매기 무리를 보는 이에게서 가까운 바다 위로 옮긴다. 보는 이가 250m 넘게 움직였을 때만 다시 찾는다
func to_coast(from: Vector3, height_at: Callable) -> void:
	if not is_instance_valid(_root):
		return
	var spread: float = -0.22
	for flock: String in ["GullFlock_0", "GullFlock_1"]:
		var node: MultiMeshInstance3D = _root.get_node_or_null(flock)
		spread = -spread
		if node == null or (node.has_meta("at_sea") and (node.get_meta("at_sea") as Vector2).distance_to(Vector2(from.x, from.z)) < 250.0):
			continue
		var out: Vector2 = Vector2(from.x, from.z)
		var dir: Vector2 = (out.normalized() if out.length() > 1.0 else Vector2.RIGHT).rotated(spread)
		var r: float = 0.0
		while r < 1500.0 and float(height_at.call(dir * r)) > -0.5:
			r += 8.0
		var spot: Vector2 = dir * (r + 50.0)
		node.position = Vector3(spot.x, node.position.y, spot.y)
		node.set_meta("at_sea", out)
		(node.material_override as ShaderMaterial).set_shader_parameter("flock_center", node.position)


func _make_material(shader: Shader, center: Vector3, orbit_speed: float, flap_freq: float, flap_amp: float, tint: Color, bird_scale: float = 1.0) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("flock_center", center)
	mat.set_shader_parameter("orbit_speed", orbit_speed)
	mat.set_shader_parameter("flap_freq", flap_freq)
	mat.set_shader_parameter("flap_amp", flap_amp)
	mat.set_shader_parameter("tint", tint)
	mat.set_shader_parameter("bird_scale", bird_scale)
	return mat


func _clear_root() -> void:
	if is_instance_valid(_root):
		var parent: Node = _root.get_parent()
		if parent != null:
			parent.remove_child(_root)
		_root.free()
	_root = null
