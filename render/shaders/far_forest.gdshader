shader_type spatial;
render_mode cull_disabled, specular_disabled;
// 6_t44 먼 숲. 눈을 바라보는 나무 그림(forge/trees/far_atlas.py). 가까이는 실제 나무가 있으므로 그 밖에서 한 그루씩 자라난다(고리 선이 없다)
// 묶음의 나무는 돌리지 않고 키와 너비만 준다(render/far_forest.gd plant). 그래서 여기서 눈 쪽으로 돌린 것이 그대로 맞는다
uniform sampler2D trees : source_color, filter_linear_mipmap, repeat_disable;
uniform float grow_from = 360.0;
uniform float grow_to = 420.0;
uniform float square = 0.0;  // 1이면 거리를 동서와 남북 가운데 먼 쪽으로 잰다. 진짜 땅과 나무가 깔리는 칸이 네모라 그 가장자리에 맞추려는 것이다
uniform float gain = 1.08;  // 그림에 잎 사이의 그늘이 들어 있다. 48m 밖의 나무 사진 판(Foliage, card:far_*)과 같은 밝기로 잇는다
varying vec2 v_uv;
varying float v_tone;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;  // 묶음(MultiMesh)에서는 나무마다의 자리가 이미 들어 있다. 또 더하면 거리가 틀려 바로 앞에서도 자란다
	vec2 to_eye = CAMERA_POSITION_WORLD.xz - origin.xz;
	float d = length(to_eye);
	vec2 face = to_eye / max(d, 0.001);
	// 나무마다 자라는 거리를 흩는다
	float away = mix(d, max(abs(to_eye.x), abs(to_eye.y)), square);
	float grow = smoothstep(grow_from, grow_to, away + (INSTANCE_CUSTOM.w - 0.5) * 30.0);
	float across = VERTEX.x;
	NORMAL = normalize(vec3(face.x * 0.55 + face.y * across * 1.3, 0.55 + 0.35 * VERTEX.y, face.y * 0.55 - face.x * across * 1.3));
	VERTEX = vec3(face.y * across, VERTEX.y, -face.x * across) * grow;
	float u = mix(UV.x, 1.0 - UV.x, INSTANCE_CUSTOM.z);
	v_uv = vec2((INSTANCE_CUSTOM.x + 0.02 + 0.96 * u) / 8.0, (INSTANCE_CUSTOM.y + 0.01 + 0.985 * UV.y) * 0.5);
	v_tone = INSTANCE_CUSTOM.w;
}

void fragment() {
	vec4 leaf = texture(trees, v_uv);
	// 작은 단계일수록 잎 사이의 성긴 곳이 먼저 사라진다. 단계만큼 도로 채운다
	ALPHA = leaf.a * (1.0 + 0.25 * max(textureQueryLod(trees, v_uv).x, 0.0));
	ALPHA_SCISSOR_THRESHOLD = 0.42;
	float own = fract(v_tone * 53.0);
	ALBEDO = leaf.rgb * gain * mix(0.82, 1.14, own) * mix(vec3(1.05, 1.0, 0.92), vec3(0.95, 1.0, 1.04), fract(v_tone * 19.0));
	NORMAL = normalize(FRONT_FACING ? NORMAL : -NORMAL);
	ROUGHNESS = 1.0;
}
