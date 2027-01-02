shader_type spatial;
render_mode cull_back;
// 능선 너럭바위(forge/slab/slab.py). mask: R 금, G 흙, B 물 흐른 자국, A 0 이면 비운 가장자리(땅이 보인다), 그 위는 판마다 밝기
uniform sampler2D albedo_tex : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D surf_tex : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D mask_tex : repeat_disable, filter_linear_mipmap_anisotropic;
varying vec3 wp;
varying vec3 wn;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

// 눕은 면은 위에서, 선 면(턱)은 옆에서 본 무늬를 읽는다(위에서 씌우면 세로로 늘어나 주름치마가 된다)
float tri(vec3 w, float k, float o) {
	return texture(surf_tex, wp.zy * k + o).b * w.x + texture(surf_tex, wp.xz * k + o).b * w.y + texture(surf_tex, wp.xy * k + o).b * w.z;
}

void fragment() {
	vec4 m = texture(mask_tex, UV);
	if (m.a < 0.22) discard;
	vec3 w = pow(abs(normalize(wn)), vec3(4.0));
	w /= w.x + w.y + w.z;
	vec3 p = wp * 1.1;
	vec3 tex = texture(albedo_tex, p.zy).rgb * w.x + texture(albedo_tex, p.xz).rgb * w.y + texture(albedo_tex, p.xy).rgb * w.z;
	float grain = dot(tex, vec3(0.333)) / max(dot(textureLod(albedo_tex, vec2(0.5), 12.0).rgb, vec3(0.333)), 0.01);
	float side = 1.0 - smoothstep(0.55, 0.86, normalize(wn).y);
	float broad = tri(w, 0.055, 0.3);
	float stain = tri(w, 0.17, 0.1);
	float fine = tri(w, 2.3, 0.0) + tri(w, 7.0, 0.4) - 1.0;
	vec3 col = vec3(0.228, 0.208, 0.180) * mix(1.0, grain, 0.85) * mix(0.78, 1.2, broad) * (1.0 + 0.35 * fine);
	col *= mix(0.80, 1.14, clamp((m.a - 0.35) / 0.65, 0.0, 1.0));
	float lichen = smoothstep(0.62, 0.72, tri(w, 0.41, 0.7));
	col = mix(col, col * vec3(0.55, 0.58, 0.52), lichen * 0.7);
	col = mix(col, col * vec3(1.05, 0.93, 0.80), smoothstep(0.5, 0.75, stain) * 0.55);
	col = mix(col, vec3(0.035, 0.032, 0.028), m.b * 0.55 * (1.0 - side));   // 검은 물때 줄
	float blot = tri(w, 0.23, 0.55) * 0.6 + tri(w, 1.3, 0.2) * 0.4;
	col = mix(col, vec3(0.045, 0.040, 0.033) * mix(0.8, 1.4, grain * 0.5), smoothstep(0.56, 0.70, blot) * 0.6);
	col = mix(col, vec3(0.17, 0.125, 0.075) * mix(0.6, 1.4, clamp(grain * 0.5 + fine, 0.0, 1.0)), m.g * (1.0 - side));
	// 이끼는 틈과 아랫단(턱 밑, 턱의 아래쪽)에만. 판 위에는 없다
	float damp = clamp(m.r * 1.6 + smoothstep(0.35, 0.8, m.g) * (0.5 + side), 0.0, 1.0);
	float mossy = smoothstep(0.42, 0.62, tri(w, 1.1, 0.85)) * damp;
	col = mix(col, vec3(0.070, 0.082, 0.028) * mix(0.6, 1.5, clamp(grain * 0.5 + fine, 0.0, 1.0)), mossy * 0.8);
	col *= 1.0 - 0.82 * m.r * (1.0 - side * 0.8);
	col *= 1.0 - 0.34 * (1.0 - smoothstep(0.35, 0.8, normalize(wn).y));
	ALBEDO = col;
	vec3 s = mix(texture(surf_tex, wp.xz * 0.5).rgb, texture(surf_tex, vec2(wp.x + wp.z, wp.y) * 0.9).rgb, side);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(wn + vec3(s.r - 0.5, 0.0, s.g - 0.5) * 0.75), 0.0)).xyz);
	ROUGHNESS = 0.9;
	SPECULAR = 0.25;
}
