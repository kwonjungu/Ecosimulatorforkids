shader_type spatial;
// 발자국: 색을 칠하지 않고 밑의 땅을 곱해 어둡게 한다. 밤, 그늘, 젖은 땅에서도 땅과 같은 빛을 받는다.
// 파인 바닥, 해를 등진 벽(어두움), 해를 보는 벽(밝음), 밀려 올라온 테두리. 모양은 알약꼴(양 끝과 반지름)을 이어 만든다.
render_mode unshaded, blend_mul, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec4 bars[24]; // 양 끝(cm): 왼쪽 -x, 앞 +y
uniform float radii[24];
uniform int bar_count = 0;
uniform vec2 plane_cm = vec2(14.0, 9.0);
uniform float depth_cm = 0.5;
uniform float soft_cm = 0.35; // 벽의 폭
uniform float tread = 0.0; // 신발 밑창 무늬
uniform vec3 light_dir = vec3(0.4, 0.8, 0.3); // 땅에서 해 쪽
uniform float light_power = 0.6; // 흐리거나 밤이면 작다
uniform float shallow = 0.0; // 1: 사람 발자국. 얕게 눌린 자국(바닥과 벽이 검게 내려가지 않는다)

varying vec3 side_axis;
varying vec3 fore_axis;
varying float size_scale;

void vertex() {
	side_axis = normalize(MODEL_MATRIX[0].xyz);
	fore_axis = -normalize(MODEL_MATRIX[2].xyz);
	size_scale = length(MODEL_MATRIX[0].xyz);
}

// 가장 가까운 알약꼴의 겉까지 거리(cm). 안쪽은 음수
float reach(vec2 p) {
	float best = 100.0;
	for (int i = 0; i < bar_count; i++) {
		vec2 a = bars[i].xy;
		vec2 ba = bars[i].zw - a;
		vec2 pa = p - a;
		float t = clamp(dot(pa, ba) / max(dot(ba, ba), 0.0001), 0.0, 1.0);
		best = min(best, length(pa - ba * t) - radii[i]);
	}
	return best;
}

// x 높이(cm), y 눌린 정도(0~1)
vec2 ground(vec2 p, float soft) {
	float d = reach(p) - soft * 0.3; // 가는 발가락도 바닥까지 눌리고, 멀리서는 그만큼 넓게 남는다
	float press = 1.0 - smoothstep(-soft * 0.55, soft * 0.55, d);
	float rim = smoothstep(-soft * 0.2, soft * 0.6, d) * (1.0 - smoothstep(soft * 0.6, soft * 2.6, d));
	float bars_up = tread * press * 0.45 * smoothstep(-0.2, 0.5, sin(p.y * 4.2 + abs(p.x) * 0.9));
	return vec2(rim * 0.32 - press + bars_up, press) * vec2(depth_cm, 1.0);
}

void fragment() {
	vec2 p = (vec2(UV.x, 1.0 - UV.y) - 0.5) * plane_cm;
	float fresh = clamp(COLOR.a, 0.0, 1.0);
	float wet = 1.0 - smoothstep(0.24, 0.33, COLOR.r);
	// 오래될수록, 멀수록 가장자리가 무너져 흐려진다
	float pixel = max(fwidth(p.x), fwidth(p.y));
	float soft = max(soft_cm * mix(2.2, 1.0, fresh), pixel);
	float e = max(soft * 0.35, pixel * 0.5);
	vec2 here = ground(p, soft);
	float gx = (ground(p + vec2(e, 0.0), soft).x - ground(p - vec2(e, 0.0), soft).x) / (2.0 * e);
	float gy = (ground(p + vec2(0.0, e), soft).x - ground(p - vec2(0.0, e), soft).x) / (2.0 * e);
	vec3 up = normalize(cross(side_axis, fore_axis));
	up *= sign(up.y + 0.0001);
	vec3 bent = normalize(up - side_axis * gx - fore_axis * gy);
	vec3 sun = normalize(light_dir);
	float flat_lit = max(dot(up, sun), 0.2);
	float sunny = clamp(max(dot(bent, sun), 0.0) / flat_lit, 0.35, 1.45);
	float open_sky = 0.55 + 0.45 * bent.y; // 벽은 하늘을 덜 본다
	float lit = mix(open_sky, sunny * mix(1.0, open_sky, 0.4), light_power);
	vec3 packed = mix(vec3(0.50, 0.45, 0.40), vec3(0.34, 0.31, 0.29), wet); // 눌려 물기가 배고 그늘진 바닥. 옅으면 서서 볼 때 안 보인다(12-31). 젖으면 더 어둡다
	// 검은 구멍으로 보이던 것(01-01): 바닥은 덜 어둡게, 해를 등진 벽도 0.74 아래로는 안 내려간다
	packed = mix(packed, mix(vec3(0.63, 0.58, 0.53), vec3(0.52, 0.48, 0.45), wet), shallow);
	lit = mix(lit, clamp(mix(1.0, lit, 0.6), 0.74, 1.25), shallow);
	vec3 tone = mix(vec3(1.0), packed, here.y) * lit;
	// 판의 네모난 끝이 보이지 않게
	vec2 margin = plane_cm * 0.5 - abs(p);
	float edge = smoothstep(0.0, 0.35, min(margin.x, margin.y));
	ALBEDO = mix(vec3(1.0), tone, smoothstep(0.0, 0.55, fresh) * edge);
}
