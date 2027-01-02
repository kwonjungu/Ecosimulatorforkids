shader_type spatial;
render_mode cull_back;
// 돈대의 거칠게 다듬은 화강암. COLOR.r = 돌마다의 임의 값
uniform sampler2D albedo_tex : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D surf_tex : repeat_enable, filter_linear_mipmap_anisotropic;
uniform float base_y = 0.0;
varying vec3 wp;
varying vec3 wn;
varying float stone;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
	stone = COLOR.r;
}

float tri(vec3 w, float k, float o) {
	return texture(surf_tex, wp.zy * k + o).b * w.x + texture(surf_tex, wp.xz * k + o).b * w.y + texture(surf_tex, wp.xy * k + o).b * w.z;
}

void fragment() {
	vec3 w = pow(abs(normalize(wn)), vec3(4.0));
	w /= w.x + w.y + w.z;
	vec3 p = wp * 1.6 + vec3(stone * 7.0);
	vec3 tex = texture(albedo_tex, p.zy).rgb * w.x + texture(albedo_tex, p.xz).rgb * w.y + texture(albedo_tex, p.xy).rgb * w.z;
	float grain = dot(tex, vec3(0.333)) / max(dot(textureLod(albedo_tex, vec2(0.5), 12.0).rgb, vec3(0.333)), 0.01);
	float fine = tri(w, 2.6, 0.0) + tri(w, 8.0, 0.4) - 1.0;
	vec3 col = mix(vec3(0.105, 0.098, 0.090), vec3(0.285, 0.258, 0.218), fract(stone * 7.31));  // 멀리서도 돌 낱낱이 보이게 밝기 차를 크게
	col = mix(col, vec3(0.215, 0.162, 0.115), step(0.82, fract(stone * 3.77)) * 0.7);      // 누런 돌
	col *= mix(1.0, grain, 0.8) * (1.0 + 0.5 * fine);
	float lichen = smoothstep(0.58, 0.68, tri(w, 0.9, 0.7));
	col = mix(col, vec3(0.30, 0.31, 0.27), lichen * 0.45);
	col = mix(col, vec3(0.26, 0.15, 0.04), smoothstep(0.66, 0.72, tri(w, 1.7, 0.33)) * 0.55);  // 누런 지의
	col = mix(col, vec3(0.035, 0.032, 0.028), smoothstep(0.55, 0.75, tri(w, 0.35, 0.15)) * 0.45);  // 물때
	float low = 1.0 - smoothstep(-0.1, 0.9, wp.y - base_y);
	col = mix(col, vec3(0.065, 0.082, 0.026), smoothstep(0.45, 0.65, tri(w, 1.3, 0.85) + low * 0.35 - 0.2) * low);
	ALBEDO = col;
	vec3 s = texture(surf_tex, vec2(wp.x + wp.z, wp.y) * 1.3).rgb;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(wn + vec3(s.r - 0.5, s.g - 0.5, s.b - 0.5) * 0.55), 0.0)).xyz);
	ROUGHNESS = 0.92;
	SPECULAR = 0.2;
}
