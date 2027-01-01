shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque;

uniform vec3 deep_color : source_color = vec3(0.03, 0.14, 0.24);
uniform vec3 horizon_color : source_color = vec3(0.46, 0.72, 0.94);
uniform float time_sec = 0.0;
uniform vec2 cam_xz = vec2(0.0, 0.0);
uniform float dusk_mirror : hint_range(0.0, 1.0) = 0.0;  // 어스름에만: 먼 바다가 하늘을 비춰 수평선의 진한 띠가 없게
uniform vec2 wind_dir_a = vec2(1.0, 0.0);
uniform vec2 wind_dir_b = vec2(0.6, 0.8);
uniform float wave_speed_a : hint_range(0.0, 4.0) = 0.35;
uniform float wave_speed_b : hint_range(0.0, 4.0) = 0.25;
uniform float wave_scale_a : hint_range(0.005, 1.0) = 0.06;
uniform float wave_scale_b : hint_range(0.005, 1.0) = 0.13;
uniform float wave_strength : hint_range(0.0, 1.0) = 0.25;
uniform float fade_start_m : hint_range(100.0, 3000.0) = 1200.0;
uniform float fade_end_m : hint_range(400.0, 4000.0) = 3200.0;
uniform sampler2D wave_normal_a : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D wave_normal_b : hint_normal, repeat_enable, filter_linear_mipmap;

varying vec2 world_xz;
varying float rim_mask;

float horizon_fade(float dist_m, float start_m, float end_m, float rim_blend) {
	return clamp(max(smoothstep(start_m, max(end_m, start_m + 1.0), dist_m), rim_blend), 0.0, 1.0);
}

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	rim_mask = COLOR.a;
}

void fragment() {
	float dist_m = length(world_xz - cam_xz);
	float fade = horizon_fade(dist_m, fade_start_m, fade_end_m, rim_mask);
	vec2 uv_a = world_xz * wave_scale_a + wind_dir_a * time_sec * wave_speed_a;
	vec2 uv_b = world_xz * wave_scale_b + wind_dir_b * time_sec * wave_speed_b;
	vec3 n_a = texture(wave_normal_a, uv_a).rgb * 2.0 - 1.0;
	vec3 n_b = texture(wave_normal_b, uv_b).rgb * 2.0 - 1.0;
	vec3 n = vec3(n_a.x + n_b.x, 1.0, n_a.y + n_b.y);
	n = mix(vec3(0.0, 1.0, 0.0), n, wave_strength * (1.0 - fade));
	n = normalize(n);
	NORMAL = normalize((MODEL_MATRIX * vec4(n, 0.0)).xyz);
	float mirror = dusk_mirror * smoothstep(60.0, 420.0, dist_m);
	// 어스름에는 수평선 바로 아래 몇 화소(내려다보는 각 0.6도 안)만 걷어 하늘이 보이게 한다. 비추기로는 하늘의 푸른 쪽이 섞여 띠가 남았다.
	// 거리로 자르면 언덕에서 바다가 끊긴다
	float down = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).y;
	if (dusk_mirror * (1.0 - smoothstep(0.008, 0.012, down)) > fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))))) {
		discard;
	}
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = 0.04 + 0.96 * pow(1.0 - ndv, 4.0);
	// 빛받은 지평선색은 하늘보다 밝아 수평선 앞에 흰 띠가 생긴다. 바다는 멀리서도 하늘보다 조금 짙게 둔다
	vec3 sea_col = mix(deep_color, horizon_color, fresnel * 0.45);
	ALBEDO = mix(sea_col, horizon_color * 0.45, fade);
	ROUGHNESS = mix(0.24, 1.0, fade);
	SPECULAR = mix(0.55, 0.0, fade);
	EMISSION = horizon_color * (fade * 0.08);
	METALLIC = mirror;
	ALBEDO = mix(ALBEDO, vec3(0.62), mirror);
	SPECULAR = mix(SPECULAR, 0.5, mirror);
	ROUGHNESS = mix(ROUGHNESS, 0.04, mirror);
	EMISSION *= 1.0 - mirror;
}

