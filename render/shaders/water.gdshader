shader_type spatial;
// 굴절 자리 검사 방식은 Arnklit/Waterways river.shader에서 옮김. MIT License, Copyright (c) 2021 Kasper Arnklit Frandsen
render_mode blend_mix, cull_disabled, depth_draw_opaque;

uniform vec3 shallow_color : source_color = vec3(0.14, 0.48, 0.50);
uniform vec3 deep_color : source_color = vec3(0.03, 0.14, 0.24);
uniform vec3 foam_color : source_color = vec3(0.90, 0.94, 0.96);
uniform vec3 sky_color : source_color = vec3(0.55, 0.72, 0.90);
uniform float time_sec = 0.0;
uniform vec2 wind_dir = vec2(1.0, 0.0);
uniform float wind_strength : hint_range(0.0, 1.5) = 0.25;
uniform vec2 wind_dir_a = vec2(1.0, 0.0);
uniform vec2 wind_dir_b = vec2(0.6, 0.8);
uniform float wave_speed_a : hint_range(0.0, 4.0) = 0.4;
uniform float wave_speed_b : hint_range(0.0, 4.0) = 0.3;
uniform float wave_strength : hint_range(0.0, 1.0) = 0.25;
uniform float wave_scale_a : hint_range(0.05, 4.0) = 0.35;
uniform float wave_scale_b : hint_range(0.05, 4.0) = 0.72;
uniform sampler2D wave_normal_a : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D wave_normal_b : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_linear_mipmap;
uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform vec3 absorption_coeff = vec3(0.38, 0.14, 0.08);
uniform float refraction_strength : hint_range(0.0, 0.1) = 0.025;
uniform float reflection_flip_x : hint_range(0.0, 1.0) = 0.0;
uniform float depth_fade : hint_range(0.1, 20.0) = 4.0;
uniform float foam_depth_m : hint_range(0.05, 2.0) = 0.45;
uniform float foam_strength : hint_range(0.0, 1.0) = 0.5;
uniform float fresnel_power : hint_range(1.0, 8.0) = 5.0;
uniform sampler2D planar_reflection_tex : hint_default_black;
uniform float has_planar_reflection : hint_range(0.0, 1.0) = 0.0;
uniform float reflection_strength : hint_range(0.0, 1.0) = 0.0;
uniform float water_alpha_shallow : hint_range(0.1, 1.0) = 0.55;
uniform float water_alpha_deep : hint_range(0.1, 1.0) = 0.94;
uniform float surf_on : hint_range(0.0, 1.0) = 1.0;
uniform vec3 sun_color : source_color = vec3(1.0, 0.92, 0.78);

varying vec2 world_xz;

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;  // 갯바위 웅덩이는 제자리에 놓는 메쉬다
}

uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform vec2 wave_offset_a = vec2(0.0, 0.0);
uniform vec2 wave_offset_b = vec2(0.0, 0.0);

uniform float rain_mm_h : hint_range(0.0, 50.0) = 0.0;

// 주인공 둘레의 파문(x, z, 시작 때, 닿는 반지름)과 다리가 가르는 물살(x, z, 방향)
uniform vec4 ripples[12];
uniform float ripple_now = 0.0;
uniform vec3 ripple_near = vec3(0.0, 0.0, 0.0);
uniform vec4 wake = vec4(0.0, 0.0, 0.0, 1.0);
uniform float wake_strength = 0.0;

// 물낯 기울기
vec2 stir(vec2 p) {
	vec2 slope = vec2(0.0);
	for (int i = 0; i < 12; i++) {
		float life = 0.7 + ripples[i].w;
		float t = (ripple_now - ripples[i].z) / life;
		if (t <= 0.0 || t >= 1.0) {
			continue;
		}
		vec2 off = p - ripples[i].xy;
		float d = max(length(off), 0.001);
		float q = (d - 0.07 - ripples[i].w * 1.3 * sqrt(t)) / (0.07 + 0.09 * t);
		if (abs(q) < 2.6) {
			// 둘레를 따라 고르지 않게: 자로 그은 고리는 가짜로 보인다
			float ang = atan(off.y, off.x);
			float uneven = 0.65 + 0.35 * sin(ang * 3.0 + float(i) * 2.3 + d * 7.0) + 0.2 * sin(ang * 7.0 - d * 13.0);
			slope += off / d * sin(q * 3.2) * exp(-q * q * 1.1) * pow(1.0 - t, 1.7) * uneven;
		}
	}
	if (wake_strength > 0.0) {
		vec2 off = p - wake.xy;
		vec2 dir = wake.zw;
		vec2 side = vec2(-dir.y, dir.x);
		float back = -dot(off, dir);
		float lat = dot(off, side);
		if (back > -0.1 && back < 1.8) {
			// 갈라지는 결은 일렁이며 끊긴다. 곧은 줄 두 개로 보이지 않게
			float sway = 0.05 * sin(back * 11.0 - ripple_now * 7.0);
			float q = (abs(lat) - 0.13 - back * 0.36 - sway) / (0.07 + back * 0.07);
			float broken = 0.6 + 0.4 * sin(back * 17.0 - ripple_now * 9.0 + sign(lat));
			slope += side * sign(lat) * sin(q * 2.6) * exp(-q * q) * (1.0 - back / 1.8) * smoothstep(-0.1, 0.2, back) * broken * wake_strength * 0.55;
		}
		// 몸 앞에 솟아 양옆으로 갈라지는 물마루
		vec2 bow = p - wake.xy - dir * 0.06;
		float d = max(length(bow), 0.001);
		float ahead = dot(bow, dir) / d;
		if (ahead > -0.3 && d < 0.85) {
			float q = (d - 0.32) / 0.12;
			slope += bow / d * sin(q * 2.4) * exp(-q * q * 0.8) * smoothstep(-0.3, 0.5, ahead) * wake_strength * 1.8;
		}
	}
	return slope;
}

void fragment() {
	float depth_m = clamp(UV2.x, 0.0, 30.0);
	vec2 uv_a = world_xz * wave_scale_a + wave_offset_a - UV * time_sec * wave_scale_a * 0.5;
	vec2 uv_b = world_xz * wave_scale_b + wave_offset_b - UV * time_sec * wave_scale_b * 0.5;
	// 바람 방향에 흐른 시간을 곱하면 바람이 조금만 돌아도 무늬가 튄다. 쌓은 거리를 쓴다
	vec2 uv_c = world_xz * wave_scale_a * 0.4 + wave_offset_a * 0.65;
	vec3 n_a = texture(wave_normal_a, uv_a).rgb * 2.0 - 1.0;
	vec3 n_b = texture(wave_normal_b, uv_b).rgb * 2.0 - 1.0;
	vec3 n_c = texture(wave_normal_a, uv_c).rgb * 2.0 - 1.0;
	float dist = length(VERTEX);
	float atten = 1.0 / (1.0 + dist * dist * 0.0008);
	float perturb_x = (n_a.x + n_b.x + n_c.x) * (1.0 / 3.0) * wave_strength * (0.5 + wind_strength) * atten;
	float perturb_z = (n_a.y + n_b.y + n_c.y) * (1.0 / 3.0) * wave_strength * (0.5 + wind_strength) * atten;
	float rain_ix = floor((world_xz.x - 0.17) / 0.6);
	float rain_iz = floor((world_xz.y - 0.17) / 0.6);
	float rain_h1 = sin(rain_ix * 127.1 + rain_iz * 311.7 + 74.7) * 43758.5453;
	rain_h1 = rain_h1 - floor(rain_h1);
	float rain_h2 = sin(rain_ix * 127.1 + rain_iz * 311.7 + 149.4) * 43758.5453;
	rain_h2 = rain_h2 - floor(rain_h2);
	float rain_h3 = sin(rain_ix * 127.1 + rain_iz * 311.7 + 224.1) * 43758.5453;
	rain_h3 = rain_h3 - floor(rain_h3);
	float rain_h4 = sin(rain_ix * 127.1 + rain_iz * 311.7 + 298.8) * 43758.5453;
	rain_h4 = rain_h4 - floor(rain_h4);
	float rain_cx = 0.17 + (rain_ix + 0.40 + 0.20 * rain_h1) * 0.6;
	float rain_cz = 0.17 + (rain_iz + 0.40 + 0.20 * rain_h2) * 0.6;
	float rain_age01 = time_sec / 0.85 + rain_h3;
	float rain_age = (rain_age01 - floor(rain_age01)) * 0.85;
	float rain_radius = rain_age * (0.24 * (0.70 + 0.45 * rain_h4));
	float rain_dx = world_xz.x - rain_cx;
	float rain_dz = world_xz.y - rain_cz;
	float rain_dist = sqrt(rain_dx * rain_dx + rain_dz * rain_dz);
	float rain_q = abs((rain_dist - rain_radius) / 0.035);
	float rain_s = clamp(rain_mm_h / 12.0, 0.0, 1.0) * exp(-rain_q * rain_q) * (1.0 - rain_age / 0.85) * smoothstep(0.0, 0.068, rain_age);
	float rain_dir_x = rain_dist > 0.0001 ? rain_dx / rain_dist : 0.0;
	float rain_dir_z = rain_dist > 0.0001 ? rain_dz / rain_dist : 0.0;
	perturb_x += rain_dir_x * rain_s * 0.45;
	perturb_z += rain_dir_z * rain_s * 0.45;
	vec2 stirred = vec2(0.0);
	if (distance(world_xz, ripple_near.xy) < ripple_near.z) {
		stirred = stir(world_xz);
	}
	vec3 world_perturb = vec3(perturb_x + stirred.x * 0.24, 1.0, perturb_z + stirred.y * 0.24);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(world_perturb), 0.0)).xyz);
	float crest = clamp(length(vec2(world_perturb.x, world_perturb.z)) * 2.0, 0.0, 1.0);
	float scene_depth = texture(depth_tex, SCREEN_UV).r;
	vec4 scene_view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, scene_depth, 1.0);
	float gap_m = max(VERTEX.z - scene_view.z / scene_view.w, 0.0);
	// 굴절한 자리가 물보다 앞의 것(바위, 다리)이면 원래 자리를 읽는다. 방식은 Arnklit/Waterways river.shader(MIT, 2021 Kasper Arnklit Frandsen)
	// 화면 밖을 읽으면 끝 줄이 되풀이돼 아래 끝에 세로줄이 선다. 가장자리에서는 덜 어긋나게 한다
	vec2 room = min(SCREEN_UV, 1.0 - SCREEN_UV);
	vec2 refract_uv = SCREEN_UV + clamp(NORMAL.xy * refraction_strength * clamp(gap_m, 0.0, 1.0), -room, room);
	float refract_depth = textureLod(depth_tex, refract_uv, 0.0).r;
	vec4 refract_view = INV_PROJECTION_MATRIX * vec4(refract_uv * 2.0 - 1.0, refract_depth, 1.0);
	if (refract_view.z / refract_view.w > VERTEX.z) {
		refract_uv = SCREEN_UV;
	}
	vec4 refracted = textureLod(screen_tex, refract_uv, 0.0);
	// 얕으면 바닥이 그대로, 깊을수록 붉은빛부터 사라지고 물빛이 덮는다. 하늘이 어두우면 물빛도 어둡다
	vec3 absorb = exp(-absorption_coeff * depth_m);
	float alpha_mix = clamp(depth_m / depth_fade, 0.0, 1.0);
	float sky_level = clamp(dot(sky_color, vec3(0.2126, 0.7152, 0.0722)) * 3.5, 0.02, 1.0);
	vec3 water_col = mix(shallow_color, deep_color, alpha_mix) * sky_level;
	float cover = mix(water_alpha_shallow, water_alpha_deep, alpha_mix) * (1.0 - absorb.r);
	// 물속에 잠긴 것(식물, 돌, 바닥)은 수면 아래 깊이만큼 빛이 줄고 푸르러진다
	vec4 seen_view = refract_view.z / refract_view.w > VERTEX.z ? scene_view : refract_view;
	float under = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).y - (INV_VIEW_MATRIX * vec4(seen_view.xyz / seen_view.w, 1.0)).y;
	vec3 sunk = mix(vec3(1.0), vec3(0.24, 0.42, 0.50), smoothstep(0.0, 0.16, under));
	vec3 body = mix(refracted.rgb * absorb * sunk, water_col, cover);
	// 바닥에서 솟아 물속에 선 것(식물, 돌)은 햇빛 받은 색이 남아 허옇게 떠 보였다. 끝은 보이고 깊을수록 물빛에 묻힌다
	// 잎은 파랑이 거의 없어 모래, 자갈, 펄과 갈린다(UV2의 깊이는 실제 바닥보다 얕아 가르는 데 못 쓴다)
	float leafy = smoothstep(0.45, 0.2, refracted.b / max(max(refracted.r, refracted.g), 0.001)) * step(0.0, under);
	float bury = leafy * (1.0 - exp(-3.0 * under)) * 0.9;
	body = mix(body, water_col * cover, bury);
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = 0.02 + 0.98 * pow(1.0 - clamp(ndv, 0.0, 1.0), fresnel_power);
	vec2 refl_uv = vec2(mix(SCREEN_UV.x, 1.0 - SCREEN_UV.x, reflection_flip_x), 1.0 - SCREEN_UV.y);
	vec3 planar_col = texture(planar_reflection_tex, refl_uv + stirred * 0.022).rgb;
	// 기운 물낯은 하늘을 비추거나 어두운 물속을 보인다
	vec3 to_eye = (INV_VIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz - (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float tipped = clamp(dot(stirred, normalize(to_eye.xz + vec2(0.0001))), -1.0, 1.0);
	body = mix(body, mix(vec3(dot(sky_color, vec3(0.33))), sky_color, 0.35), max(tipped, 0.0) * 0.22) * (1.0 + min(tipped, 0.0) * 0.22);
	float mirror = has_planar_reflection * reflection_strength;
	float foam_factor = clamp(foam_strength * (1.0 - clamp(depth_m / foam_depth_m, 0.0, 1.0)) * (0.95 + 0.4 * (world_perturb.x + world_perturb.z)), 0.0, 1.0);
	float surf_noise = sin(world_xz.x * 0.35) + sin(world_xz.y * 0.27);
	float surf_phase = depth_m * 9.0 + time_sec * 1.6 + surf_noise;
	float surf_mask = 1.0 - smoothstep(0.7, 1.2, depth_m);
	float surf = smoothstep(0.6, 1.0, sin(surf_phase)) * surf_mask * foam_strength;
	foam_factor = clamp(foam_factor + surf * surf_on, 0.0, 1.0);
	ALBEDO = mix(vec3(0.0), foam_color, foam_factor);
	float shore = smoothstep(0.0, 0.25, gap_m);
	ALPHA = shore;
	// 먼 물은 물결을 지우는 대신 거칠게 해 반짝임이 번지게 한다. 평면 반사를 쓸 때는 엔진 하늘 반사를 줄인다
	SPECULAR = mix(0.5, 0.15, mirror);
	ROUGHNESS = mix(clamp(0.15 - wind_strength * 0.06, 0.05, 0.15), 0.3, smoothstep(10.0, 200.0, dist));
	vec3 sun_view = normalize((VIEW_MATRIX * vec4(sun_direction, 0.0)).xyz);
	float sun_dot = dot(reflect(-normalize(VIEW), normalize(NORMAL)), sun_view);
	float glint = pow(max(sun_dot, 0.0), 600.0) * crest * smoothstep(-0.02, 0.05, sun_direction.y) * (1.0 - smoothstep(80.0, 160.0, dist));
	ALBEDO = ALBEDO + vec3(glint * 0.5);
	EMISSION = (body * (1.0 - fresnel) + planar_col * mirror * fresnel) * (1.0 - foam_factor)
		+ sun_color * pow(max(sun_dot, 0.0), 600.0) * smoothstep(-0.02, 0.05, sun_direction.y) * (1.0 - smoothstep(80.0, 160.0, dist)) * 4.0 * (1.0 - foam_factor) * shore;
}

float water_fresnel(float ndv, float power) {
	return 0.02 + 0.98 * pow(1.0 - clamp(ndv, 0.0, 1.0), power);
}

float water_sparkle(float ndh, float roughness, float crest) {
	return pow(clamp(ndh, 0.0, 1.0), 20.0 / max(roughness, 0.01)) * clamp(crest, 0.0, 1.0);
}

float rain_ring_radius(float ix, float iz, float t_sec) {
	return ((t_sec / 0.85 + (sin(ix * 127.1 + iz * 311.7 + 3.0 * 74.7) * 43758.5453 - floor(sin(ix * 127.1 + iz * 311.7 + 3.0 * 74.7) * 43758.5453))) - floor(t_sec / 0.85 + (sin(ix * 127.1 + iz * 311.7 + 3.0 * 74.7) * 43758.5453 - floor(sin(ix * 127.1 + iz * 311.7 + 3.0 * 74.7) * 43758.5453)))) * 0.85 * (0.24 * (0.70 + 0.45 * (sin(ix * 127.1 + iz * 311.7 + 4.0 * 74.7) * 43758.5453 - floor(sin(ix * 127.1 + iz * 311.7 + 4.0 * 74.7) * 43758.5453))));
}

float rain_ring_center_x(float wx, float wz) {
	return 0.17 + ((floor((wx - 0.17) / 0.6)) + 0.40 + 0.20 * (sin(floor((wx - 0.17) / 0.6) * 127.1 + floor((wz - 0.17) / 0.6) * 311.7 + 1.0 * 74.7) * 43758.5453 - floor(sin(floor((wx - 0.17) / 0.6) * 127.1 + floor((wz - 0.17) / 0.6) * 311.7 + 1.0 * 74.7) * 43758.5453))) * 0.6;
}

float rain_ring_center_z(float wx, float wz) {
	return 0.17 + ((floor((wz - 0.17) / 0.6)) + 0.40 + 0.20 * (sin(floor((wx - 0.17) / 0.6) * 127.1 + floor((wz - 0.17) / 0.6) * 311.7 + 2.0 * 74.7) * 43758.5453 - floor(sin(floor((wx - 0.17) / 0.6) * 127.1 + floor((wz - 0.17) / 0.6) * 311.7 + 2.0 * 74.7) * 43758.5453))) * 0.6;
}

float rain_ring_strength(float wx, float wz, float cx, float cz, float radius, float age, float rain_rate) {
	return clamp(rain_rate / 12.0, 0.0, 1.0) * exp(-pow(abs((sqrt((wx - cx) * (wx - cx) + (wz - cz) * (wz - cz)) - radius) / 0.035), 2.0)) * (1.0 - age / 0.85) * smoothstep(0.0, 0.068, age);
}
