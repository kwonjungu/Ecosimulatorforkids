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
uniform vec3 emission_color : source_color = vec3(1.0, 0.69, 0.40);
uniform float emission_strength : hint_range(0.0, 6.0) = 2.6;
uniform bool use_photo = false;
uniform sampler2D photo_albedo : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D photo_normal : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D photo_hra : hint_default_white, repeat_enable, filter_linear_mipmap;

void fragment() {
	vec2 uv_s = UV * uv_scale;
	if (use_photo) {
		vec3 hra = texture(photo_hra, UV).rgb;
		ALBEDO = texture(photo_albedo, UV).rgb * mix(0.85, 1.0, hra.r);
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
		vec3 mp = (inverse(MODEL_MATRIX) * INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		float moss_noise = texture(noise_tex, mp.xz * 0.11).r;
		float moss_mask = smoothstep(0.58, 0.68, moss_noise);
		ALBEDO = mix(ALBEDO, vec3(0.16, 0.25, 0.09), moss_mask * moss_amount);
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
}

