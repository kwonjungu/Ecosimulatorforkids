extends RefCounted
# 모닥불: 구운 일렁임 그림(camp_flame)을 위로 흘리는 불꽃 판과 가끔 튀는 불티. 점마다 도는 잡음은 쓰지 않는다.
# 불꽃 판은 motion_camp 의 Flame0~4 가 쓰던 자리와 크기 배율(높이 1, 너비 배율)을 그대로 받는다.

const FLAME := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform sampler2D flame_tex : repeat_enable, filter_linear_mipmap;
varying float seed;

void vertex() {
	// 세로축만 따라 카메라를 본다. 배율은 노드의 것을 그대로 쓴다
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 size = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	vec3 to = CAMERA_POSITION_WORLD - origin;
	vec3 right = normalize(vec3(to.z, 0.0, -to.x) + vec3(0.0001, 0.0, 0.0));
	seed = fract(dot(origin.xz, vec2(7.31, 3.77)));
	float h = VERTEX.y;
	float sway = (sin(TIME * 5.3 + seed * 40.0 - h * 4.0) + 0.6 * sin(TIME * 9.1 + seed * 17.0 - h * 7.0)) * 0.035 * h;
	vec3 world = origin + right * (VERTEX.x * size.x + sway) + vec3(0.0, h * size.y, 0.0);
	POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(world, 1.0));
}

void fragment() {
	float h = 1.0 - UV.y;
	float big = texture(flame_tex, vec2(UV.x * 0.7 + seed, UV.y * 0.55 + TIME * 0.85 + seed)).r;
	float fine = texture(flame_tex, vec2(UV.x * 1.3 - seed, UV.y * 0.9 + TIME * 1.6)).g;
	float x = (UV.x - 0.5) * 2.0 + (big - 0.5) * 1.3 * h;
	float wide = smoothstep(0.0, 0.16, h + 0.03) * (0.92 - 0.62 * h);
	float body = 1.0 - abs(x) / max(wide, 0.02);
	// 위로 갈수록 그림이 더 크게 깎아 끝이 찢어지고 조각이 떨어져 나간다
	float torn = body + (fine - 0.52) * 2.4 * h + (big - 0.5) * 0.9 - h * h * 0.55;
	float heat = clamp(torn * 0.85 + (0.55 - h) * 0.8, 0.0, 1.0);
	vec3 col = mix(vec3(0.5, 0.035, 0.004), vec3(1.0, 0.27, 0.012), smoothstep(0.05, 0.45, heat));
	col = mix(col, vec3(1.0, 0.72, 0.17), smoothstep(0.5, 0.95, heat));
	ALBEDO = col * (1.0 + 0.9 * smoothstep(0.4, 1.0, heat));
	ALPHA = smoothstep(0.02, 0.32, torn) * (1.0 - smoothstep(0.86, 1.0, h)) * smoothstep(0.0, 0.05, h) * 0.9;
}
"""

const SPARKS := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

void vertex() {
	// UV2: 때(0..1)와 성격. 떠오르며 흔들리고, 번갈아 몇 개만 보인다
	float rate = 0.45 + UV2.y * 0.5;
	float run = TIME * rate + UV2.x;
	float t = fract(run);
	float turn = floor(run);
	float pick = fract(sin(turn * 12.9898 + UV2.x * 78.233) * 43758.5453);
	float a = pick * 6.2831;
	vec3 at = vec3(cos(a), 0.0, sin(a)) * (0.04 + 0.14 * t);
	at.x += sin(t * 9.0 + a) * 0.05 * t;
	at.z += cos(t * 7.0 + a) * 0.05 * t;
	at.y = 0.25 + t * (0.7 + 1.2 * fract(pick * 7.0));
	vec3 world = (MODEL_MATRIX * vec4(at, 1.0)).xyz;
	vec4 view = VIEW_MATRIX * vec4(world, 1.0);
	float shown = step(0.55, fract(pick * 3.0));
	view.xy += (UV - 0.5) * 0.018 * (1.0 - t * 0.6) * shown;
	POSITION = PROJECTION_MATRIX * view;
	COLOR = vec4(1.0, mix(0.7, 0.2, t), 0.08, (1.0 - t) * smoothstep(0.0, 0.08, t));
}

void fragment() {
	float d = 1.0 - smoothstep(0.25, 0.5, length(UV - 0.5));
	ALBEDO = COLOR.rgb * 2.5;
	ALPHA = d * COLOR.a;
}
"""


static func _material(code: String) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = code
	var mat := ShaderMaterial.new()
	mat.shader = shader
	return mat


## 너비 0.36, 높이 1 의 세운 판. 흔들리도록 세로로 여섯 칸
static func flame_mesh(tex: Texture2D) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for row in 6:
		var a: float = row / 6.0
		var b: float = (row + 1) / 6.0
		for corner: Vector2 in [Vector2(0, a), Vector2(1, b), Vector2(1, a), Vector2(0, a), Vector2(0, b), Vector2(1, b)]:
			st.set_uv(Vector2(corner.x, 1.0 - corner.y))
			st.add_vertex(Vector3((corner.x - 0.5) * 0.36, corner.y, 0.0))
	st.index()
	var mesh: ArrayMesh = st.commit()
	var mat: ShaderMaterial = _material(FLAME)
	mat.set_shader_parameter("flame_tex", tex)
	mesh.surface_set_material(0, mat)
	return mesh


static func sparks() -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 28:
		for corner: Vector2 in [Vector2(0, 0), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0), Vector2(0, 1), Vector2(1, 1)]:
			st.set_uv(corner)
			st.set_uv2(Vector2(fposmod(i * 0.618034, 1.0), fposmod(i * 0.381966 + 0.13, 1.0)))
			st.add_vertex(Vector3(0.0, 0.5, 0.0))
	var mesh: ArrayMesh = st.commit()
	mesh.surface_set_material(0, _material(SPARKS))
	var node := MeshInstance3D.new()
	node.name = "CampSparks"
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.custom_aabb = AABB(Vector3(-0.6, 0.0, -0.6), Vector3(1.2, 2.6, 1.2))
	node.visibility_range_end = 40.0
	return node
