# file: render/far_birds.gd
extends RefCounted

const SHADER_CODE := """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;
uniform vec3 flock_center = vec3(0.0, 30.0, 0.0);
uniform float orbit_speed = 0.1;
uniform float flap_freq = 6.0;
uniform float flap_amp = 0.3;
uniform vec3 tint : source_color = vec3(0.20, 0.22, 0.26);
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
	v.y += sin(TIME * flap_freq + ph) * abs(VERTEX.x) * flap_amp;
	VERTEX = rot_y(v, head) + (roff - off);
}
void fragment() {
	ALBEDO = tint;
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
	var gull_mesh: ArrayMesh = _make_mesh(Vector3(0.0, 0.0, -1.5), Vector3(-2.5, 0.35, 0.9), Vector3(0.0, 0.15, 1.2), Vector3(2.5, 0.35, 0.9))
	var raptor_mesh: ArrayMesh = _make_mesh(Vector3(0.0, 0.0, -2.4), Vector3(-4.5, 0.5, 1.2), Vector3(0.0, 0.25, 2.0), Vector3(4.5, 0.5, 1.2))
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
	_add_flock("GullFlock_0", center_0, count_0, orbit_0, 0.0, gull_mesh, _make_material(shader, center_0, 0.12, 6.5, 0.30, Color(0.20, 0.22, 0.26)), rng, 3.0, 14.0, 32.0, 3.0)
	_add_flock("GullFlock_1", center_1, count_1, orbit_1, 0.0, gull_mesh, _make_material(shader, center_1, -0.10, 7.0, 0.28, Color(0.20, 0.22, 0.26)), rng, 3.0, 14.0, 32.0, 3.0)
	_add_flock("Raptor", center_2, 1, orbit_2, rng.randf_range(0.0, TAU), raptor_mesh, _make_material(shader, center_2, 0.06, 2.8, 0.12, Color(0.16, 0.12, 0.09)), rng, 4.0, 35.0, 65.0, 5.0)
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


func _make_mesh(nose: Vector3, left_tip: Vector3, tail: Vector3, right_tip: Vector3) -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([nose, left_tip, tail, right_tip])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _make_material(shader: Shader, center: Vector3, orbit_speed: float, flap_freq: float, flap_amp: float, tint: Color) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("flock_center", center)
	mat.set_shader_parameter("orbit_speed", orbit_speed)
	mat.set_shader_parameter("flap_freq", flap_freq)
	mat.set_shader_parameter("flap_amp", flap_amp)
	mat.set_shader_parameter("tint", tint)
	return mat


func _clear_root() -> void:
	if is_instance_valid(_root):
		var parent: Node = _root.get_parent()
		if parent != null:
			parent.remove_child(_root)
		_root.free()
	_root = null
