shader_type spatial;
render_mode cull_disabled;
// 돈대 안마당의 마른 풀. COLOR.r = 0 이면 바닥 얼룩, 0 보다 크면 풀 포기(1 누런, 0.5 푸른 기)
uniform sampler2D surf_tex : repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 wp;

float h21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), f.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float big = vnoise(wp.xz * 0.45);
	float mid = vnoise(wp.xz * 1.7 + 3.0);
	float fine = vnoise(wp.xz * 14.0);
	vec3 straw = vec3(0.420, 0.320, 0.145) * mix(0.75, 1.25, fine);
	if (COLOR.r > 0.0) {
		ALBEDO = mix(vec3(0.115, 0.140, 0.045), straw * mix(0.85, 1.2, COLOR.g), step(0.75, COLOR.r));
	} else {
		ALBEDO = mix(straw * 1.1, vec3(0.190, 0.230, 0.080), smoothstep(0.42, 0.72, mid * 0.45 + big * 0.25 + fine * 0.3));
	}
	ROUGHNESS = 0.95;
	SPECULAR = 0.1;
	BACKLIGHT = ALBEDO * 0.3;
}
