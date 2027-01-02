shader_type spatial;

uniform vec3 base_color : source_color = vec3(0.42, 0.30, 0.19);
uniform vec3 accent_color : source_color = vec3(0.26, 0.18, 0.12);
uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap;
uniform sampler2D normal_tex : hint_normal, repeat_enable, filter_linear_mipmap;
uniform float material_kind : hint_range(0, 5) = 0;
uniform float roughness_val : hint_range(0.05, 1.0) = 0.85;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.0;
uniform float uv_scale = 1.0;
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;
uniform float always_glow : hint_range(0.0, 1.0) = 0.0;
uniform float time_sec = 0.0;
uniform float sky_reflect = 0.0; // 창유리: 낮에 하늘이 비친다
uniform float cabin_window = 0.0; // 구운 오두막의 창: 낮에는 하늘과 나무, 밤에는 안의 불빛
uniform vec3 emission_color : source_color = vec3(1.0, 0.69, 0.40);
uniform float emission_strength : hint_range(0.0, 6.0) = 2.6;
uniform bool use_photo = false;
uniform sampler2D photo_albedo : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D photo_normal : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D photo_hra : hint_default_white, repeat_enable, filter_linear_mipmap;

void vertex() {
	// 지붕 널은 조금 크게 입혀야 겹친 줄이 몇 걸음 밖에서도 보인다
	if (material_kind > 1.5 && material_kind < 2.5) {
		UV *= 0.6;
	}
}

void fragment() {
	vec2 uv_s = UV * uv_scale;
	float gap = 0.0; // 지붕 널 사이 틈: 이끼가 먼저 낀다
	if (use_photo) {
		vec3 hra = texture(photo_hra, UV).rgb;
		ALBEDO = texture(photo_albedo, UV).rgb * mix(0.85, 1.0, hra.r);
		gap = 1.0 - smoothstep(0.08, 0.20, dot(ALBEDO, vec3(0.3, 0.59, 0.11)));
		ROUGHNESS = clamp(hra.g, 0.05, 1.0);
		AO = hra.b;
		NORMAL_MAP = texture(photo_normal, UV).rgb;
	} else {
		float grain = texture(noise_tex, uv_s).r;
		float detail = texture(noise_tex, uv_s * 3.0).g;
		float shade = clamp(0.85 + (grain - 0.5) * 0.3 + (detail - 0.5) * 0.1, 0.7, 1.1);
		vec3 col = base_color * shade;
		NORMAL_MAP_DEPTH = 1.0;
		if (material_kind < 0.5) {
			vec3 m = (inverse(MODEL_MATRIX) * INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
			float x = abs(m.x) + abs(m.z);
			float y = m.y;
			float board_u = x * 0.24;
			float board_v = y * 2.4;
			float streak = texture(noise_tex, vec2(board_u, board_v) * uv_scale).r;
			float edge = abs((y - 0.6) - floor((y - 0.6) / 0.3 + 0.5) * 0.3);
			if (y >= 3.3) {
				edge = abs((y - 3.3) - floor((y - 3.3) / 0.17 + 0.5) * 0.17);
			}
			float board_shade = (0.88 + 0.24 * streak) * (0.58 + 0.42 * smoothstep(0.002, 0.012, edge));
			col = base_color * board_shade;
			float board_depth = 0.12;
			NORMAL_MAP_DEPTH = board_depth;
		} else if (material_kind < 1.5) {
			col = mix(col, vec3(0.45, 0.43, 0.40), 0.35);
		} else if (material_kind < 2.5) {
			col = mix(col, accent_color, clamp((detail - 0.5) * 2.0, 0.0, 1.0) * 0.5);
			// 겹쳐 인 널: 비탈 아래로 0.22m 마다 한 줄, 줄마다 어긋난 0.17m 폭의 널. UV 는 0.6 배 한 m (x 마룻대, y 비탈)
			float row = UV.y / 0.132;
			float across = UV.x / 0.102 + fract(floor(row) * 0.47);
			float seam = smoothstep(0.0, 0.16, fract(row)) * smoothstep(0.0, 0.08, 0.5 - abs(fract(across) - 0.5));
			float plank = fract(sin(dot(vec2(floor(across), floor(row)), vec2(12.9898, 78.233))) * 43758.5453);
			float streak = texture(noise_tex, vec2(UV.x * 4.0, UV.y * 0.42)).r;
			col *= (0.78 + 0.34 * plank) * (0.85 + 0.30 * streak) * (0.50 + 0.50 * seam);
			gap = 1.0 - seam;
		} else if (material_kind < 3.5) {
			col = mix(col, vec3(0.55, 0.42, 0.28), 0.5);
		} else if (material_kind < 4.5) {
			col = mix(col, vec3(0.25, 0.27, 0.30), 0.5);
		} else {
			col = base_color;
			NORMAL_MAP_DEPTH = 0.0;
		}
		ALBEDO = col;
		ROUGHNESS = roughness_val;
		AO = 1.0;
		NORMAL_MAP = texture(normal_tex, uv_s).rgb;
	}
	float moss_amount = 0.6;
	if (material_kind > 1.5 && material_kind < 2.5) {
		// 이끼는 그늘진 쪽(낮의 해는 +z), 널 틈, 처마 끝에 손바닥만 하게 흐릿하게 낀다
		vec3 mp = (inverse(MODEL_MATRIX) * INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		float shaded = smoothstep(-0.3, 0.6, -(INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).z);
		float eave = smoothstep(1.3, 2.1, abs(mp.x));
		float moss_noise = texture(noise_tex, mp.xz * 1.3 + mp.y * 0.4).r;
		float moss_mask = smoothstep(0.52, 0.72, moss_noise);
		float place = clamp(0.35 + 0.35 * shaded + 0.5 * eave + 0.5 * gap, 0.0, 1.0);
		ALBEDO = mix(ALBEDO, ALBEDO * vec3(0.55, 0.95, 0.40) + vec3(0.018, 0.034, 0.006), moss_mask * place * moss_amount);
	}
	METALLIC = metallic_val;
	EMISSION = emission_color * emission_strength * always_glow * night_factor * (0.9 + 0.1 * sin(time_sec * 3.0));
	if (sky_reflect > 0.0 && material_kind > 4.5) {
		vec3 r = (INV_VIEW_MATRIX * vec4(reflect(-VIEW, NORMAL), 0.0)).xyz;
		vec3 sky = mix(vec3(0.07, 0.09, 0.05), vec3(0.30, 0.36, 0.42), smoothstep(-0.12, 0.02, r.y));
		sky = mix(sky, vec3(0.13, 0.22, 0.36), smoothstep(0.05, 0.6, r.y));
		float glint = 0.55 + 0.45 * texture(noise_tex, UV * 0.4).r;
		EMISSION += sky * glint * sky_reflect * (1.0 - night_factor) * 0.8;
	}
	if (cabin_window > 0.5 && material_kind > 4.5) {
		vec3 m = (inverse(MODEL_MATRIX) * INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		if (m.z < 2.15) { // 그보다 앞은 문 옆 등불 유리
			// 창 가운데(u)와 문살에서의 거리. 창 자리는 forge/house/cabin.py OPENINGS
			float u = m.x < -2.3 ? m.z : m.x;
			float c = (m.x < -2.3 || abs(m.x) < 0.7) ? 0.0 : sign(m.x) * 1.45;
			float h = clamp((m.y - 1.42) / 0.76, 0.0, 1.0);
			float bars = min(abs(u - c), min(abs(m.y - 1.66), abs(m.y - 1.94)));
			float near = 1.0 - smoothstep(3.0, 6.0, length(VERTEX)); // 가까이서는 문으로 보이는 방과 어긋나지 않게
			vec3 r = (INV_VIEW_MATRIX * vec4(reflect(-VIEW, NORMAL), 0.0)).xyz;
			float ry = r.y + (h - 0.45) * 0.5;
			float a = atan(r.x, r.z) + (u - c) * 0.35;
			float line = 0.05 + 0.22 * smoothstep(0.25, 0.75, texture(noise_tex, vec2(a * 0.7 + c, 0.37)).r);
			float leaf = texture(noise_tex, vec2(a * 3.0, ry * 3.5)).r;
			vec3 out_sky = mix(vec3(0.30, 0.38, 0.46), vec3(0.13, 0.23, 0.40), smoothstep(0.15, 0.6, ry));
			vec3 trees = mix(vec3(0.030, 0.050, 0.028), vec3(0.11, 0.17, 0.085), leaf);
			vec3 seen = mix(trees, out_sky, smoothstep(-0.09, 0.09, ry - line - (leaf - 0.5) * 0.3));
			float streak = smoothstep(0.06, 0.0, abs(fract((u - c) * 0.9 + m.y * 0.6) - 0.5));
			float room = texture(noise_tex, vec2(u * 0.8 + c, m.y * 0.8)).r;
			float glow = mix(0.85, 0.08, smoothstep(0.0, 0.9, h)) * (0.4 + 0.6 * smoothstep(0.02, 0.1, bars)) * (0.88 + 0.24 * room);
			ALBEDO = vec3(0.01, 0.013, 0.016);
			ROUGHNESS = 0.08;
			EMISSION = (seen + vec3(0.025) * streak) * (1.0 - night_factor) * mix(0.9, 0.6, near)
				+ emission_color * emission_strength * night_factor * glow * mix(1.0, 0.4, near);
		}
	}
}

