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
uniform sampler2D planar_reflection_tex : hint_default_black, repeat_disable, source_color; // 되풀이하면 반대편 화면이 접혀 들어온다
uniform float has_planar_reflection : hint_range(0.0, 1.0) = 0.0;
uniform float reflection_strength : hint_range(0.0, 1.0) = 0.0;
uniform int ssr_steps : hint_range(0, 32) = 20; // 화면 공간 반사의 걸음 수. 0이면 끈다
uniform float water_alpha_shallow : hint_range(0.1, 1.0) = 0.55;
uniform float water_alpha_deep : hint_range(0.1, 1.0) = 0.94;
uniform float surf_on : hint_range(0.0, 1.0) = 1.0;
// 얕은 곳의 거품. 고인 물(호수, 습지)은 거의 없어야 한다. 있으면 뿌연 판이 되어 가장자리가 곧은 선으로 보인다
uniform float shore_foam : hint_range(0.0, 1.0) = 1.0;
uniform vec3 sun_color : source_color = vec3(1.0, 0.92, 0.78);

uniform float tide_level = 0.0;
uniform float wet_level = 0.25;
varying vec2 world_xz;
// 새 물의 조각만 1. UV2.y 는 옛 강이 흐름 세기 1.0 을 담아 써서 가름에 못 쓴다
varying float new_water;
// 호수와 습지 조각의 COLOR.a: 바다나 강 칸에 닿는 모서리가 0
varying float planar_near;

void vertex() {
	new_water = 0.0;
	planar_near = COLOR.a;
	// 물 조각은 CUSTOM0 = (고인 높이, 땅이 막는 높이, 땅, 표지)를 지닌다. world/water.gd profile_level 과 같은 식
	if (CUSTOM0.a > 3.5) {
		int flags = int(CUSTOM0.a + 0.5);
		float level = CUSTOM0.r;
		if ((flags & 1) != 0) level = max(level, tide_level);
		if ((flags & 2) != 0) level = max(level, wet_level);
		VERTEX.y = min(level, CUSTOM0.g);
		UV2.x = max(VERTEX.y - CUSTOM0.b, 0.0);
		new_water = 1.0; // 모서리 깊이가 모자라면 fragment 가 실제 깊이를 쓴다
	}
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;  // 갯바위 웅덩이는 제자리에 놓는 메쉬다
}

uniform float overcast_blend : hint_range(0.0, 1.0) = 0.0;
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
		if (length(off) < 0.001) {
			continue; // 파문 한가운데의 atan(0, 0) 은 NaN 이 되어 검게 번진다
		}
		float d = length(off);
		float q = (d - 0.07 - ripples[i].w * 1.3 * sqrt(t)) / (0.07 + 0.09 * t);
		if (abs(q) < 2.6) {
			// 둘레를 따라 고르지 않게: 자로 그은 고리는 가짜로 보인다
			float ang = atan(off.y, off.x);
			float uneven = 0.65 + 0.35 * sin(ang * 3.0 + float(i) * 2.3 + d * 7.0) + 0.2 * sin(ang * 7.0 - d * 13.0);
			slope += off / d * sin(q * 3.2) * exp(-q * q * 1.1) * pow(1.0 - t, 1.7) * smoothstep(0.0, 0.3, t) * uneven;  // 갓 생긴 좁고 센 고리는 발밑의 검은 구덩이로 보인다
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

// 눈 좌표의 점을 화면에서 찾아 그 자리에 그려진 것의 눈 좌표 z 를 준다. 하늘이면 -1e9
float scene_z(vec2 uv, mat4 inv_proj) {
	float d = textureLod(depth_tex, uv, 0.0).r;
	if (d <= 0.000001) {
		return -1e9;
	}
	vec4 v = inv_proj * vec4(uv * 2.0 - 1.0, d, 1.0);
	return v.z / v.w;
}

vec2 on_screen(vec3 p, mat4 proj) {
	vec4 c = proj * vec4(p, 1.0);
	return c.xy / c.w * 0.5 + 0.5;
}

// 물낯에서 비친 방향을 따라 화면의 깊이를 더듬는다. rgb = 만난 곳의 화면 색, a = 믿는 정도(못 만나면 0)
vec4 mirrored(vec3 from, vec3 dir, float water_y, float blur, mat4 proj, mat4 inv_proj, mat4 inv_view) {
	float step_len = max(0.4, -from.z * 0.04);
	float grow = ssr_steps >= 16 ? 1.3 : 1.65;
	float before = 0.0;
	float t = step_len;
	vec2 uv = vec2(0.0);
	for (int i = 0; i < ssr_steps; i++) {
		vec3 p = from + dir * t;
		if (p.z > -0.2) {
			break;
		}
		uv = on_screen(p, proj);
		if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
			break;
		}
		float z = scene_z(uv, inv_proj);
		float behind = z - p.z;
		// 앞을 가린 주인공이나 갈대(깊이 차이가 크다)는 만난 것으로 치지 않고 지나간다
		if (behind > 0.0 && behind < step_len * 1.5 + 0.5) {
			float lo = before;
			float hi = t;
			for (int k = 0; k < 3; k++) {
				float mid = (lo + hi) * 0.5;
				vec3 q = from + dir * mid;
				if (scene_z(on_screen(q, proj), inv_proj) - q.z > 0.0) {
					hi = mid;
				} else {
					lo = mid;
				}
			}
			uv = on_screen(from + dir * hi, proj);
			z = scene_z(uv, inv_proj);
			vec2 ndc = uv * 2.0 - 1.0;
			vec4 at = inv_proj * vec4(ndc, textureLod(depth_tex, uv, 0.0).r, 1.0);
			if ((inv_view * vec4(at.xyz / at.w, 1.0)).y > water_y + 0.03) {
				vec2 edge = smoothstep(vec2(0.0), vec2(0.08), uv) * (1.0 - smoothstep(vec2(0.92, 1.01), vec2(1.0, 1.02), uv));
				return vec4(textureLod(screen_tex, uv, blur).rgb, edge.x * edge.y);
			}
		}
		before = t;
		step_len *= grow;
		t += step_len;
	}
	// 걸음이 닿지 않는 먼 산과 숲: 비친 방향의 끝(무한히 먼 곳)에 그려진 것이 물보다 멀면 그것이 비친다
	vec4 far_clip = proj * vec4(dir, 0.0);
	if (far_clip.w > 0.0) {
		uv = far_clip.xy / far_clip.w * 0.5 + 0.5;
		if (uv.x > 0.0 && uv.x < 1.0 && uv.y > 0.0 && uv.y < 1.0) {
			float z = scene_z(uv, inv_proj);
			if (z > -900.0 && z < from.z - 60.0) {  // 900 m 밖(먼 섬 윤곽)을 비추면 수평선이 파인 것처럼 보인다
				vec2 edge = smoothstep(vec2(0.0), vec2(0.08), uv) * (1.0 - smoothstep(vec2(0.92), vec2(1.0), uv));
				return vec4(textureLod(screen_tex, uv, blur).rgb, edge.x * edge.y);
			}
		}
	}
	return vec4(0.0);
}

// 굴절한 자리. 화면 끝 12% 안에서는 어긋남이 스르르 0이 된다(m98). 끝에서 자르기만 하면 끝 줄 하나가 되풀이돼 세로 줄무늬 띠가 선다
vec2 bent(vec2 uv, vec2 push) {
	return uv + push * smoothstep(vec2(0.0), vec2(0.12), min(uv, 1.0 - uv));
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
	// 잔물결(m98): 잔잔한 날에도 물낯은 거울이 아니다. 없으면 비친 해가 크고 뿌연 흰 덩어리 하나로 뜬다
	vec2 fine = texture(wave_normal_b, world_xz * 1.7 + wave_offset_b * 2.1).rg + texture(wave_normal_a, world_xz.yx * 2.9 - wave_offset_a * 1.6).rg - 1.0;
	fine *= (0.10 + 0.20 * clamp(wind_strength, 0.0, 1.0)) * (1.0 - smoothstep(15.0, 60.0, dist));
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(world_perturb + vec3(fine.x, 0.0, fine.y)), 0.0)).xyz);
	vec2 level_up = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xy; // 잔잔한 물낯의 법선. 이만큼은 물결이 아니라 카메라 기울기다
	float crest = clamp(length(vec2(world_perturb.x, world_perturb.z)) * 2.0, 0.0, 1.0);
	float scene_depth = texture(depth_tex, SCREEN_UV).r;
	vec4 scene_view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, scene_depth, 1.0);
	float gap_m = max(VERTEX.z - scene_view.z / scene_view.w, 0.0);
	// 굴절한 자리가 물보다 앞의 것(바위, 다리)이면 원래 자리를 읽는다. 방식은 Arnklit/Waterways river.shader(MIT, 2021 Kasper Arnklit Frandsen)
	vec2 refract_uv = bent(SCREEN_UV, (NORMAL.xy - level_up) * refraction_strength * 2.0 * clamp(gap_m, 0.0, 1.0));
	float refract_depth = textureLod(depth_tex, refract_uv, 0.0).r;
	vec4 refract_view = INV_PROJECTION_MATRIX * vec4(refract_uv * 2.0 - 1.0, refract_depth, 1.0);
	float water_y = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).y;
	// 물 뒤로 솟은 마른 둑과 줄기도 물속이 아니다(m77). 2 cm 는 물결의 여유
	bool dry = refract_view.z / refract_view.w > VERTEX.z || (INV_VIEW_MATRIX * vec4(refract_view.xyz / refract_view.w, 1.0)).y > water_y + 0.02;
	if (dry) {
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
	vec4 seen_view = dry ? scene_view : refract_view;
	float under = water_y - (INV_VIEW_MATRIX * vec4(seen_view.xyz / seen_view.w, 1.0)).y;
	// 새 물의 모서리(16 m)는 뭍에 닿으면 깊이 0이라 그 사이의 깊은 곳까지 거품 색이 허옇게 덮였다
	if (new_water > 0.5 && under > depth_m) {
		depth_m = min(under, 30.0);
		absorb = exp(-absorption_coeff * depth_m);
		alpha_mix = clamp(depth_m / depth_fade, 0.0, 1.0);
		water_col = mix(shallow_color, deep_color, alpha_mix) * sky_level;
		cover = mix(water_alpha_shallow, water_alpha_deep, alpha_mix) * (1.0 - absorb.r);
	}
	// 새 물은 실제 깊이가 얕아 갈대 밑동이 맑게 비친다. 청록을 곱하면 형광 하늘색이 되므로 누르는 색을 쓴다
	vec3 sunk = mix(vec3(1.0), new_water > 0.5 ? vec3(0.32, 0.36, 0.30) : vec3(0.24, 0.42, 0.50), smoothstep(0.0, 0.8, under));  // t104: 16 cm 안에서 다 눌리면 얕은 펄에 금이 선다
	vec3 body = mix(refracted.rgb * absorb * sunk, water_col, cover);
	// 바닥에서 솟아 물속에 선 것(식물, 돌)은 햇빛 받은 색이 남아 허옇게 떠 보였다. 끝은 보이고 깊을수록 물빛에 묻힌다
	// 잎은 파랑이 거의 없어 모래, 자갈, 펄과 갈린다(UV2의 깊이는 실제 바닥보다 얕아 가르는 데 못 쓴다)
	float leafy = (1.0 - smoothstep(0.2, 0.45, refracted.b / max(max(refracted.r, refracted.g), 0.001))) * step(0.0, under);
	// 잎과 누런 갈대 줄기는 초록이 빨강에 가깝다. 노을빛 모래와 펄은 빨강이 훨씬 세어 파랑 비율만으로는 갈리지 않는다
	leafy *= smoothstep(0.78, 0.86, refracted.g / max(refracted.r, 0.001));
	float bury = leafy * (1.0 - exp(-3.0 * max(under, 0.0))) * 0.9; // 수면보다 높은 배경에서 지수가 넘친다
	// 깊은 물빛에 묻는다. 얕은 물빛(청록)에 묻으면 잠긴 줄기가 형광색으로 뜨고, cover 를 곱하면 검게 뭉개진다
	body = mix(body, deep_color * sky_level, bury);
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = 0.02 + 0.98 * pow(1.0 - clamp(ndv, 0.0, 1.0), fresnel_power);
	vec2 refl_uv = vec2(mix(SCREEN_UV.x, 1.0 - SCREEN_UV.x, reflection_flip_x), 1.0 - SCREEN_UV.y);
	vec3 planar_col = texture(planar_reflection_tex, refl_uv + stirred * 0.022).rgb;
	// 기운 물낯은 하늘을 비추거나 어두운 물속을 보인다
	vec3 to_eye = (INV_VIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz - (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float tipped = clamp(dot(stirred, normalize(to_eye.xz + vec2(0.0001))), -1.0, 1.0);
	body = mix(body, mix(vec3(dot(sky_color, vec3(0.33))), sky_color, 0.35), max(tipped, 0.0) * 0.22) * (1.0 + min(tipped, 0.0) * 0.22);
	float planar = has_planar_reflection * smoothstep(0.0, 0.5, planar_near); // 16 m 칸의 앞 8 m 에서 다 켜진다
	float mirror = planar * reflection_strength;
	float foam_factor = clamp(foam_strength * (1.0 - clamp(depth_m / foam_depth_m, 0.0, 1.0)) * (0.95 + 0.4 * (world_perturb.x + world_perturb.z)), 0.0, 1.0);
	// 새 물은 거품을 실제 깊이로 잰다. 얕은 모래톱마다 흰 띠가 서므로 물가 한 줄에만 둔다
	if (new_water > 0.5) {
		foam_factor *= 1.0 - smoothstep(0.04, 0.10, depth_m);
	}
	foam_factor *= shore_foam;
	float surf_noise = sin(world_xz.x * 0.35) + sin(world_xz.y * 0.27);
	float surf_phase = depth_m * 9.0 + time_sec * 1.6 + surf_noise;
	float surf_mask = 1.0 - smoothstep(0.7, 1.2, depth_m);
	if (new_water > 0.5) {
		surf_mask = 1.0 - smoothstep(0.10, 0.25, depth_m);
	}
	float surf = smoothstep(0.6, 1.0, sin(surf_phase)) * surf_mask * foam_strength;
	foam_factor = clamp(foam_factor + surf * surf_on, 0.0, 1.0);
	ALBEDO = mix(vec3(0.0), foam_color, foam_factor);
	float shore = smoothstep(0.0, 0.25, gap_m);
	ALPHA = shore;
	// 먼 물은 물결을 지우는 대신 거칠게 해 반짝임이 번지게 한다. 평면 반사를 쓸 때는 엔진 하늘 반사를 줄인다
	SPECULAR = mix(0.5, 0.15, mirror);
	ROUGHNESS = mix(clamp(0.15 - wind_strength * 0.06, 0.05, 0.15), 0.3, smoothstep(10.0, 200.0, dist));
	float close = 1.0 - smoothstep(10.0, 60.0, dist); // 잔물결이 보이는 거리. 반짝임은 작고 밝게, 먼 데서는 예전처럼 번지게
	ROUGHNESS = mix(ROUGHNESS, 0.06, close);
	vec3 sun_view = normalize((VIEW_MATRIX * vec4(sun_direction, 0.0)).xyz);
	float sun_dot = dot(reflect(-normalize(VIEW), normalize(NORMAL)), sun_view);
	// 흐림과 비, 안개에 해가 가리면 반짝임도 준다. 하늘 셰이더의 해와 같은 비율이다
	float sun_seen = 1.0 - smoothstep(0.2, 0.75, overcast_blend) * 0.95;
	float glint = pow(max(sun_dot, 0.0), 600.0) * crest * smoothstep(-0.02, 0.05, sun_direction.y) * (1.0 - smoothstep(80.0, 160.0, dist));
	glint *= sun_seen; // 옛 시험이 glint 식 줄만 읽어 따로 곱한다
	ALBEDO = ALBEDO + vec3(glint * 0.5);
	EMISSION = (body * (1.0 - fresnel) + planar_col * mirror * fresnel) * (1.0 - foam_factor)
		+ sun_color * sun_seen * pow(max(sun_dot, 0.0), mix(600.0, 2400.0, close)) * smoothstep(-0.02, 0.05, sun_direction.y) * (1.0 - smoothstep(80.0, 160.0, dist)) * mix(4.0, 9.0, close) * (1.0 - foam_factor) * shore;
	// 먼 바다를 비스듬히 보면 하늘이 거의 그대로 비친다. 반사 그림은 1보다 약하게 섞여 수평선에 진한 띠가 섰다.
	// 엔진의 하늘 반사(거울)로 넘긴다. 해·구름·노을 색이 하늘과 같이 따라온다
	float far_base = smoothstep(60.0, 420.0, dist) * smoothstep(0.55, 0.95, 1.0 - ndv) * (1.0 - foam_factor);
	float far_sky = far_base * (1.0 - has_planar_reflection); // 비친 산과 나무가 있는 물은 덮지 않는다
	far_sky += far_base * (has_planar_reflection - planar); // 물 종류 경계에서 평면 반사가 옅어진 만큼만 하늘로
	far_sky *= mix(0.15, 1.0, smoothstep(-0.12, 0.04, sun_direction.y)); // 밤에는 먼 바다의 하늘 거울이 하늘보다 두 배 밝은 줄로 섰다
	METALLIC = far_sky;
	ALBEDO = mix(ALBEDO, vec3(0.5 * mix(0.6, 1.0, smoothstep(-0.12, 0.04, sun_direction.y))), far_sky);
	SPECULAR = mix(SPECULAR, 0.5, far_sky);
	ROUGHNESS = mix(ROUGHNESS, 0.04, far_sky);
	EMISSION *= 1.0 - far_sky;
	// 기슭과 산이 물에 비친다. 내려다볼 때(fresnel 이 작다)와 420 m 밖은 건너뛰고, 못 만나면 위의 하늘 그대로다
	if (planar < 0.99 && ssr_steps > 0 && FRONT_FACING && fresnel > 0.045 && dist < 420.0 && foam_factor < 0.9) {
		// 옆으로 흔들림은 줄이고 앞뒤 기울기는 살려 비친 그림이 세로로 늘어지게 한다
		vec2 ahead = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xz + vec2(0.00001));
		vec2 side = vec2(-ahead.y, ahead.x);
		vec2 tilt = ahead * dot(world_perturb.xz, ahead) * 0.8 + side * dot(world_perturb.xz, side) * 0.25;
		vec3 n_ssr = normalize((VIEW_MATRIX * vec4(normalize(vec3(tilt.x, 1.0, tilt.y)), 0.0)).xyz);
		vec3 dir = reflect(normalize(VERTEX), n_ssr);
		if ((INV_VIEW_MATRIX * vec4(dir, 0.0)).y > 0.004) {
			float water_y = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).y;
			vec4 hit = mirrored(VERTEX, dir, water_y, clamp(wind_strength * 2.5, 0.0, 3.0), PROJECTION_MATRIX, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
			// 바람이 세면 흐려진다. 420 m 앞에서 서서히 하늘로
			float seen = hit.a * (1.0 - smoothstep(300.0, 420.0, dist)) * (1.0 - 0.45 * clamp(wind_strength, 0.0, 1.0)) * (1.0 - foam_factor);
			seen *= 1.0 - planar; // 평면 반사가 옅어지는 만큼만 채운다
			float weight = seen * clamp(fresnel * 1.6 + 0.08, 0.0, 0.92);
			EMISSION = EMISSION * (1.0 - weight) + hit.rgb * weight;
			METALLIC *= 1.0 - seen;
			SPECULAR *= 1.0 - seen;
			ALBEDO *= 1.0 - weight;
		}
	}
	// 비: 눈앞(발치 6 m 안)의 빗방울 고리는 기울기만으로는 어두운 물에서 안 보인다. 같은 고리 값으로 하늘빛을 얹는다
	EMISSION += (sky_color.rgb * 0.26 + vec3(0.01)) * rain_s * (1.0 - smoothstep(8.0, 12.0, length(VERTEX))) * (1.0 - foam_factor);
	// 밑에서 본 물낯: 바로 위는 바깥이 비쳐 보이고 비스듬할수록 물빛이 덮는다. 위에서 보는 식을 그대로 쓰면 새까맣고 구멍이 난다
	if (!FRONT_FACING) {
		NORMAL = normalize((VIEW_MATRIX * vec4(normalize(-world_perturb), 0.0)).xyz);
		float window = smoothstep(0.25, 0.75, dot(NORMAL, normalize(VIEW)));
		// 밑에서는 법선이 뒤집혔으니 굴절 자리도 뒤집힌 법선으로 다시 낸다
		vec2 under_uv = bent(SCREEN_UV, (NORMAL.xy + level_up) * refraction_strength * 2.0 * clamp(gap_m, 0.0, 1.0));
		// 굴절한 자리가 수면보다 앞의 것(바위, 기둥, 몸)이면 원래 자리를 읽는다
		vec4 up_view = INV_PROJECTION_MATRIX * vec4(under_uv * 2.0 - 1.0, textureLod(depth_tex, under_uv, 0.0).r, 1.0);
		if (up_view.z / up_view.w > VERTEX.z) {
			under_uv = SCREEN_UV;
		}
		ALBEDO = vec3(0.0);
		ALPHA = 1.0;
		SPECULAR = 0.0;
		ROUGHNESS = 1.0;
		EMISSION = mix(mix(shallow_color, deep_color, 0.5) * sky_level, textureLod(screen_tex, under_uv, 0.0).rgb * vec3(0.7, 0.85, 0.9), window);
	}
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
