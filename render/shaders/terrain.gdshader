shader_type spatial;
// textureGrad에 넘기는 미분을 분기 밖에서 한 번 구하는 법, 높이로 섞는 식 exp2(k*log2(w+h))*w:
//   TokisanGames/Terrain3D src/shaders/main.glsl (MIT, (c) 2023-2026 Cory Petkovsek, Roope Palmroos, and Contributors)
// 먼 땅을 거리로 풀 색에 잇는 생각: 2Retr0/GodotGrass ground.gdshader (MIT, (c) 2024 Ethan Truong). 코드는 새로 썼다
uniform vec3 color_grass : source_color = vec3(0.24, 0.36, 0.14);
uniform vec3 color_dirt : source_color = vec3(0.30, 0.22, 0.14);
uniform vec3 color_sand : source_color = vec3(0.66, 0.58, 0.42);
uniform vec3 color_rock : source_color = vec3(0.36, 0.35, 0.33);
uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap;
uniform sampler2D normal_tex : hint_normal, repeat_enable, filter_linear_mipmap;
uniform float noise_scale_macro : hint_range(0.01, 1.0) = 0.06;
uniform float noise_scale_detail : hint_range(0.1, 4.0) = 0.55;
uniform float triplanar_scale : hint_range(0.05, 2.0) = 0.25;
uniform float triplanar_sharpness : hint_range(1.0, 16.0) = 4.0;
uniform float height_blend_sharpness : hint_range(0.01, 1.0) = 0.15;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;
uniform float cliff_slope_start : hint_range(0.0, 1.0) = 0.35;
uniform float cliff_slope_end : hint_range(0.0, 1.0) = 0.68;
uniform float wetness_darken : hint_range(0.0, 0.8) = 0.35;
uniform float roughness_base : hint_range(0.1, 1.0) = 0.85;
uniform float roughness_wet : hint_range(0.05, 0.8) = 0.22;
uniform float ridge_rock_height : hint_range(20.0, 120.0) = 42.0;
uniform bool use_photo = false;
uniform float photo_uv_scale : hint_range(0.02, 2.0) = 0.25;
uniform float photo_uv_scale_b : hint_range(0.01, 1.0) = 0.09;
uniform sampler2D ground_grass_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_grass_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_grass_hra : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_soil_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_soil_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_soil_hra : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_leaflitter_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_leaflitter_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_leaflitter_hra : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_sand_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_sand_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_sand_hra : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_mud_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_mud_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_mud_hra : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_gravel_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_gravel_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_gravel_hra : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_cliff_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_cliff_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_cliff_hra : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec3 v_extra_w;
varying float v_custom_a;
void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_extra_w = vec3(CUSTOM0.x, CUSTOM0.y, CUSTOM0.z);
	v_custom_a = CUSTOM0.a;
	// 메시에 접선이 없으면 엔진이 -X로 채워 요철이 뒤집힌다(볼록이 오목으로). 그림은 xz로 입히므로 +X가 맞다
	TANGENT = normalize(vec3(1.0, 0.0, 0.0) - NORMAL * NORMAL.x + vec3(0.0, 0.0, 0.0001));
	BINORMAL = cross(NORMAL, TANGENT);
}
uniform vec3 far_grass_tint = vec3(2.4, 1.9, 0.9);
uniform float height_mix_k : hint_range(1.0, 40.0) = 8.0;
// 해가 지평선에 걸린 정도(main_sky가 넣는다). 어스름에 흙이 보라색으로 죽지 않게 흙색을 조금 살린다
uniform float dusk : hint_range(0.0, 1.0) = 0.0;
uniform float cloud_shadow_strength : hint_range(0.0, 0.6) = 0.22;

// 정수로 섞는다. sin(...)*43758 식은 이웃 칸끼리 반올림이 어긋나 칸 경계에 곧은 금이 보인다
float cell_hash(ivec2 c) {
	uint h = uint(c.x) * 374761393u + uint(c.y) * 668265263u;
	h = (h ^ (h >> 13u)) * 1274126177u;
	h = h ^ (h >> 16u);
	return float(h & 65535u) / 65535.0;
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	ivec2 c = ivec2(i);
	return mix(mix(cell_hash(c), cell_hash(c + ivec2(1, 0)), f.x), mix(cell_hash(c + ivec2(0, 1)), cell_hash(c + ivec2(1, 1)), f.x), f.y);
}

// d1, d2는 uv1, uv2의 화면 미분 (xy = dFdx, zw = dFdy)
vec3 sample_layer(sampler2D alb_t, sampler2D nrm_t, sampler2D hra_t, vec2 uv1, vec2 uv2, vec4 d1, vec4 d2, float mix_f, out vec3 out_n, out vec3 out_hra) {
	vec3 alb = mix(textureGrad(alb_t, uv1, d1.xy, d1.zw).rgb, textureGrad(alb_t, uv2, d2.xy, d2.zw).rgb, mix_f);
	out_n = textureGrad(nrm_t, uv1, d1.xy, d1.zw).rgb;
	out_hra = textureGrad(hra_t, uv1, d1.xy, d1.zw).rgb;
	return alb;
}

vec3 sample_rock_triplanar(vec3 p, vec3 n, vec3 n_abs, float scale, vec3 px, vec3 py, out vec3 out_n, out vec3 out_hra) {
	vec3 w = pow(n_abs, vec3(triplanar_sharpness));
	w /= max(dot(w, vec3(1.0)), 0.0001);
	vec3 alb = textureGrad(rock_cliff_albedo, p.zy * scale, px.zy * scale, py.zy * scale).rgb * w.x + textureGrad(rock_cliff_albedo, p.xz * scale, px.xz * scale, py.xz * scale).rgb * w.y + textureGrad(rock_cliff_albedo, p.xy * scale, px.xy * scale, py.xy * scale).rgb * w.z;
	bool side_x = n_abs.x >= n_abs.y && n_abs.x >= n_abs.z;
	bool side_y = !side_x && n_abs.y >= n_abs.z;
	vec2 uv_n = side_x ? p.zy : (side_y ? p.xz : p.xy);
	vec4 dn = side_x ? vec4(px.zy, py.zy) : (side_y ? vec4(px.xz, py.xz) : vec4(px.xy, py.xy));
	dn *= scale;
	out_n = textureGrad(rock_cliff_normal, uv_n * scale, dn.xy, dn.zw).rgb;
	out_hra = textureGrad(rock_cliff_hra, uv_n * scale, dn.xy, dn.zw).rgb;
	if (!side_y) {
		// 옆면은 그림을 zy나 xy로 입힌다. 요철을 땅과 같은 접선 축으로 옮겨야 빛 방향이 맞는다
		vec2 bump = out_n.xy * 2.0 - 1.0;
		vec3 tilt = (side_x ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)) * bump.x - vec3(0.0, 1.0, 0.0) * bump.y;
		vec3 along_x = normalize(vec3(1.0, 0.0, 0.0) - n * n.x + vec3(0.0, 0.0, 0.0001));
		out_n.xy = vec2(dot(tilt, along_x), dot(tilt, cross(n, along_x))) * 0.5 + 0.5;
	}
	return alb;
}
float triplanar_sample(vec3 p, vec3 n_abs, float scale) {
	vec3 w = pow(n_abs, vec3(triplanar_sharpness));
	w /= max(dot(w, vec3(1.0)), 0.0001);
	return texture(noise_tex, p.zy * scale).r * w.x + texture(noise_tex, p.xz * scale).r * w.y + texture(noise_tex, p.xy * scale).r * w.z;
}
void fragment() {
	if (v_custom_a < 0.999 && (CAMERA_VISIBLE_LAYERS & (1u << 19u)) == 0u) discard;
	vec4 macro_s = texture(noise_tex, v_world_pos.xz * noise_scale_macro);
	vec3 n = normalize(v_world_normal);
	vec3 n_abs = abs(n);
	float slope = 1.0 - abs(n.y);
	float moisture = clamp(UV2.x, 0.0, 1.0);
	vec4 bw = COLOR;
	if (use_photo) {
		float wetness = clamp(moisture * 0.7 + macro_s.a * 0.3, 0.0, 1.0);
		float forest = clamp(v_extra_w.x, 0.0, 1.0);
		float w[7];
		w[0] = bw.r * (1.0 - 0.75 * forest);
		w[1] = bw.g + 0.30 * forest * bw.r + wetness * 0.2;
		w[2] = 0.45 * forest * bw.r;
		w[3] = bw.b;
		w[4] = v_extra_w.y + wetness * 0.6 * (1.0 - 0.8 * forest);
		w[5] = v_extra_w.z + slope * 0.5;
		w[6] = bw.a + smoothstep(cliff_slope_start, cliff_slope_end, slope) + smoothstep(ridge_rock_height * 0.7, ridge_rock_height, v_world_pos.y) * 0.5;
		// 바위 말고는 그림을 위에서 내리찍어 입히므로 벼랑에서는 세로로 늘어난 줄이 된다. 벼랑에는 바위만 남긴다
		float cliff = smoothstep(0.30, 0.52, slope);
		for (int i = 0; i < 6; i++) w[i] *= 1.0 - 0.94 * cliff;
		float wsum = max(w[0] + w[1] + w[2] + w[3] + w[4] + w[5] + w[6], 0.0001);
		for (int i = 0; i < 7; i++) w[i] /= wsum;
		int top_idx[3] = int[3](-1, -1, -1);
		float top_w[3] = float[3](0.0, 0.0, 0.0);
		bool used[7];
		for (int i = 0; i < 7; i++) used[i] = false;
		for (int k = 0; k < 3; k++) {
			int best = -1;
			float bestw = 0.0;
			for (int i = 0; i < 7; i++) {
				if (used[i]) continue;
				if (w[i] > bestw) { bestw = w[i]; best = i; }
			}
			if (best < 0) break;
			used[best] = true;
			top_idx[k] = best;
			top_w[k] = bestw;
		}
		// 셋만 섞으므로 넷째와 비슷해진 층은 0으로 줄인다. 안 그러면 셋째 층이 바뀌는 선(4m 격자를 따라 각진 선)에서 색이 뚝 끊긴다
		float w4th = 0.0;
		for (int i = 0; i < 7; i++) if (!used[i]) w4th = max(w4th, w[i]);
		float rate_a = photo_uv_scale * 2.0;
		// 둘째 겹은 8m 남짓으로 넓히고 37도 돌려 되풀이가 겹쳐 보이지 않게 한다
		float rate_b = photo_uv_scale_b * 1.35;
		vec2 uv1 = v_world_pos.xz * rate_a;
		vec2 uv2 = mat2(vec2(0.7986, 0.6018), vec2(-0.6018, 0.7986)) * v_world_pos.xz * rate_b;
		// 층마다 다른 분기 안에서 읽으므로 미분은 여기서 한 번 구해 넘긴다
		vec3 pos_dx = dFdx(v_world_pos);
		vec3 pos_dy = dFdy(v_world_pos);
		vec4 d1 = vec4(dFdx(uv1), dFdy(uv1));
		vec4 d2 = vec4(dFdx(uv2), dFdy(uv2));
		float mix_f = 0.12 + 0.38 * macro_s.g;
		vec3 acc = color_grass;
		vec3 acc_n = vec3(0.5, 0.5, 1.0);
		float acc_w = 0.0;
		for (int s = 0; s < 3; s++) {
			int li = top_idx[s];
			float wv = top_w[s];
			if (li < 0 || wv < 0.02) { continue; }
			vec3 fa = vec3(0.0);
			vec3 fn = vec3(0.5, 0.5, 1.0);
			vec3 fhra = vec3(0.0);
			if (li == 6 && slope > cliff_slope_start) {
				fa = sample_rock_triplanar(v_world_pos, n, n_abs, triplanar_scale * 2.0, pos_dx, pos_dy, fn, fhra);
			} else if (li == 0) {
				fa = sample_layer(ground_grass_albedo, ground_grass_normal, ground_grass_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			} else if (li == 1) {
				fa = sample_layer(ground_soil_albedo, ground_soil_normal, ground_soil_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			} else if (li == 2) {
				fa = sample_layer(ground_leaflitter_albedo, ground_leaflitter_normal, ground_leaflitter_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			} else if (li == 3) {
				fa = sample_layer(ground_sand_albedo, ground_sand_normal, ground_sand_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			} else if (li == 4) {
				fa = sample_layer(ground_mud_albedo, ground_mud_normal, ground_mud_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			} else if (li == 5) {
				fa = sample_layer(ground_gravel_albedo, ground_gravel_normal, ground_gravel_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			} else {
				fa = sample_layer(rock_cliff_albedo, rock_cliff_normal, rock_cliff_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			}
			// 높이가 높은 층이 이기게: 경계가 흐린 섞임이 아니라 덩어리진다
			float tw = exp2(height_mix_k * log2(wv + fhra.r)) * wv * (smoothstep(0.0, 0.10, wv - w4th) + 0.001);
			float bf = tw / max(acc_w + tw, 0.000001);
			acc = mix(acc, fa, bf);
			acc_n = mix(acc_n, fn, bf);
			acc_w += tw;
		}
		if (cliff > 0.0) {
			// 바위 그림은 2m마다 되풀이되어 멀리서는 한 가지 색이 된다. 비스듬한 지층과 세로 틈을 크게 넣는다
			float along = v_world_pos.x * n_abs.z + v_world_pos.z * n_abs.x;
			float high = v_world_pos.y + along * 0.12 + 1.6 * vnoise(vec2(along * 0.07, v_world_pos.y * 0.10));
			float band = vnoise(vec2(high * 0.55, along * 0.03)) * 0.6 + vnoise(vec2(high * 1.7, along * 0.10 + 9.0)) * 0.4;
			float split = vnoise(vec2(along * 0.42 + 3.0, v_world_pos.y * 0.06));
			acc *= mix(1.0, (0.62 + 0.70 * band) * (0.74 + 0.26 * smoothstep(0.16, 0.34, split)), cliff);
		}
		// 풀이 그려지지 않는 먼 곳의 풀밭 땅은 풀잎 색에 잇는다
		float far_f = smoothstep(35.0, 75.0, distance(CAMERA_POSITION_WORLD.xz, v_world_pos.xz));
		if (far_f > 0.0) {
			// 멀리서는 풀, 덤불, 자갈이 그려지지 않는다. 그 자리를 무더기만 한 얼룩과 그늘로 대신한다
			vec2 fp = v_world_pos.xz;
			float px = max(length(pos_dx.xz), length(pos_dy.xz));
			float tuft = mix(0.5, vnoise(fp * 0.85), 1.0 - smoothstep(0.4, 1.2, px));
			float bush = mix(0.5, vnoise(fp * 0.27 + 11.0), 1.0 - smoothstep(1.5, 4.0, px));
			float wide = vnoise(fp * 0.045 + 5.0);
			float tone = tuft * 0.5 + bush * 0.5;
			// 푸른 풀밭 사이에 마른 풀 자리가 있다
			vec3 tint = mix(far_grass_tint * vec3(0.68, 0.92, 0.80), far_grass_tint, smoothstep(0.45, 0.72, wide * 0.6 + bush * 0.4));
			acc = mix(acc, acc * tint * (0.62 + 0.76 * tone), far_f * clamp(w[0] * 1.6, 0.0, 1.0));
			// 산등성이의 자갈과 바위 땅: 히스와 마른 풀이 덮은 자리. 바닷가 자갈과 벼랑은 뺀다
			float heath = clamp((w[1] + w[3] + w[5] + w[6]) * 1.4, 0.0, 1.0) * smoothstep(6.0, 14.0, v_world_pos.y) * (1.0 - smoothstep(0.22, 0.42, slope));
			vec3 low_plants = mix(vec3(0.105, 0.120, 0.045), vec3(0.330, 0.245, 0.105), smoothstep(0.32, 0.68, wide * 0.45 + tuft * 0.55));
			// 무더기(4m)가 모여 넓은 자리(22m)를 이룬다. 높이 오를수록 성겨진다
			float cover = bush * 0.45 + wide * 0.30 + tuft * 0.25 - 0.10 * smoothstep(40.0, 90.0, v_world_pos.y);
			acc = mix(acc, low_plants * (0.55 + 0.90 * tuft), far_f * heath * smoothstep(0.30, 0.47, cover) * 0.92);
		}
		float wet = clamp(moisture * 0.6 + (slope < cliff_slope_start ? step(0.7, macro_s.a) * 0.4 : 0.0), 0.0, 1.0);
		ALBEDO = acc * (0.85 + 0.3 * macro_s.g) * (1.0 - wet * 0.35) * (1.0 - wetness_darken * (0.25 + 0.20 * (1.0 - slope))) * 0.80;
		NORMAL_MAP = mix(vec3(0.5, 0.5, 1.0), acc_n, normal_strength);
		NORMAL_MAP_DEPTH = normal_strength;
		ROUGHNESS = roughness_base + (roughness_wet - roughness_base) * (wet * 0.7 + wetness_darken * slope * macro_s.b * 0.375);
		AO = 1.0 - 0.15 * wet;
		// 마른 땅이 하늘을 거울처럼 되비추면 어스름의 분홍 하늘과 푸른 둘레 빛이 겹쳐 보라색 판이 된다
		SPECULAR = 0.25;
		// 갯벌: 물 높이 가까운 평평한 땅에 물결 자국, 고인 물, 게 구멍을 군데군데 둔다
		vec2 wp = v_world_pos.xz;
		// 그림 읽기 수를 늘리지 않으려고 무늬는 계산한 값 잡음으로 만든다
		vec3 n_patch = vec3(vnoise(wp * 0.11), vnoise(wp * 0.19 + 7.3), vnoise(wp * 0.13 + 19.1));
		vec2 n_pool = vec2(vnoise(wp * 0.38 + 31.7), vnoise(wp * 1.3 + 3.9));
		float flat_low = (1.0 - smoothstep(0.7, 1.5, v_world_pos.y)) * smoothstep(-0.5, -0.1, v_world_pos.y) * (1.0 - smoothstep(0.05, 0.16, slope)) * (1.0 - smoothstep(0.08, 0.40, forest)) * (1.0 - smoothstep(0.25, 0.60, w[0] + w[2]));  // 숲 바닥과 풀밭에는 펄 물결을 깔지 않는다
		// 낮고 평평한 맨흙(풀, 낙엽, 모래가 아닌 곳)은 젖은 회갈색 펄: 붉은 기를 빼고 조금 어둡게, 하늘빛이 살짝 비치게
		float high_bank = (1.0 - smoothstep(4.0, 6.0, v_world_pos.y)) * (1.0 - smoothstep(0.05, 0.40, forest)) * smoothstep(0.02, 0.15, v_extra_w.y);
		float muddy = max(1.0 - smoothstep(1.3, 2.8, v_world_pos.y), high_bank) * (1.0 - smoothstep(0.30, 0.55, slope)) * (1.0 - smoothstep(0.55, 0.85, w[0] + w[2] + w[3]));
		vec3 mud_grey = vec3(dot(ALBEDO, vec3(0.3, 0.59, 0.11))) * vec3(1.52, 1.44, 1.26);  // 앞의 어둡게 하기가 겹쳐 검은 판이 되지 않게
		// 물이끼가 낀 자리와 마른 자리가 섞여 펄이 한 가지 색이 아니다
		float algae = smoothstep(0.50, 0.70, n_patch.b * 0.65 + n_pool.y * 0.35);
		mud_grey *= mix(vec3(0.88 + 0.24 * n_patch.g), vec3(0.80, 0.94, 0.68), algae * 0.75);
		ALBEDO += (mud_grey - ALBEDO) * 0.72 * muddy;
		// 숲 바닥 흙과 낙엽의 붉은 기를 조금 낮춘다
		ALBEDO.r -= max(ALBEDO.r - ALBEDO.g, 0.0) * 0.32;
		ROUGHNESS *= 1.0 - 0.25 * muddy;
		SPECULAR = mix(SPECULAR, 0.36, muddy);
		if (flat_low > 0.01) {
			float cam_d = distance(CAMERA_POSITION_WORLD, v_world_pos);
			float phase = dot(wp, vec2(0.94, 0.34)) * 13.0 + n_patch.g * 14.0 + n_pool.y * 2.0;
			float crest = sin(phase);  // 마루는 말라 밝고 골은 젖어 어둡다
			float ripple_a = flat_low * smoothstep(0.42, 0.66, n_patch.r) * (1.0 - smoothstep(25.0, 55.0, cam_d));
			NORMAL_MAP.xy += vec2(-0.94, 0.34) * cos(phase) * 0.13 * ripple_a;
			ALBEDO *= 1.0 + crest * 0.13 * ripple_a;
			ROUGHNESS *= 1.0 - 0.22 * ripple_a * (0.5 - 0.5 * crest);
			float pool_n = n_pool.x * 0.75 + n_pool.y * 0.25;
			float rim = flat_low * smoothstep(0.60, 0.82, pool_n);
			float pool = flat_low * smoothstep(0.73, 0.88, pool_n);
			ALBEDO *= (1.0 - 0.20 * rim) * (1.0 - 0.16 * pool);
			ROUGHNESS *= (1.0 - 0.3 * rim) * (1.0 - 0.45 * pool);
			SPECULAR = mix(SPECULAR, 0.28, pool);
			NORMAL_MAP = mix(NORMAL_MAP, vec3(0.5, 0.5, 1.0), pool);
			vec2 hole_p = wp * 2.3;
			vec2 hole_i = floor(hole_p);
			float h1 = fract(sin(dot(hole_i, vec2(127.1, 311.7))) * 43758.5453);
			float h2 = fract(sin(dot(hole_i, vec2(269.5, 183.3))) * 43758.5453);
			float hd = length(fract(hole_p) - (vec2(0.25) + 0.5 * vec2(h2, fract(h1 * 17.0))));
			float cluster = step(0.80, h1) * smoothstep(0.50, 0.62, n_patch.b) * flat_low * (1.0 - pool) * (1.0 - smoothstep(12.0, 25.0, cam_d));
			ALBEDO *= 1.0 - 0.65 * cluster * (1.0 - smoothstep(0.07, 0.10, hd));
			ALBEDO *= 1.0 + 0.22 * cluster * smoothstep(0.09, 0.12, hd) * (1.0 - smoothstep(0.15, 0.20, hd));  // 파낸 흙 둔덕
		}
	} else {
		vec4 detail_s = texture(noise_tex, v_world_pos.xz * noise_scale_detail);
		float sharp = max(height_blend_sharpness, 0.01);
		vec3 acc = color_grass * (0.8 + 0.4 * detail_s.r);
		float prev_h = detail_s.r;
		float bf = clamp((detail_s.g - prev_h) * 0.5 / sharp + 0.5, 0.0, 1.0);
		acc = mix(acc, color_dirt * (0.8 + 0.4 * detail_s.g), bf);
		prev_h = detail_s.g;
		bf = clamp((detail_s.b - prev_h) * 0.5 / sharp + 0.5, 0.0, 1.0);
		acc = mix(acc, color_sand * (0.8 + 0.4 * detail_s.b), bf);
		prev_h = detail_s.b;
		bf = clamp((detail_s.a - prev_h) * 0.5 / sharp + 0.5, 0.0, 1.0);
		acc = mix(acc, color_rock * (0.8 + 0.4 * detail_s.a), bf);
		float rock_override = max(smoothstep(cliff_slope_start, cliff_slope_end, slope), smoothstep(ridge_rock_height * 0.7, ridge_rock_height, v_world_pos.y) * 0.5);
		float rock_tri = macro_s.b;
		if (rock_override > 0.02 || bw.a > 0.05) {
			rock_tri = triplanar_sample(v_world_pos, n_abs, triplanar_scale);
			acc = mix(acc, color_rock * (0.7 + 0.6 * rock_tri), clamp(rock_override + bw.a * 0.5, 0.0, 1.0));
		}
		float wet = clamp(moisture * 0.6 + (slope < cliff_slope_start ? step(0.75, macro_s.a) * 0.4 : 0.0), 0.0, 1.0);
		ALBEDO = acc * (1.0 - wet * 0.35) * (1.0 - wetness_darken * (0.25 + 0.20 * (1.0 - slope))) * 0.80;
		NORMAL_MAP = texture(normal_tex, v_world_pos.xz * noise_scale_detail).rgb;
		NORMAL_MAP_DEPTH = normal_strength;
		ROUGHNESS = roughness_base + (roughness_wet - roughness_base) * (wet * 0.7 + wetness_darken * slope * detail_s.b * 0.375);
		AO = 1.0 - 0.2 * detail_s.b * wet;
	}
	vec2 cloud_p = (v_world_pos.xz - vec2(1.4, 0.55) * TIME) / 60.0;
	float cloud = smoothstep(0.45, 0.72, vnoise(cloud_p));
	ALBEDO *= 1.0 - cloud_shadow_strength * cloud;
	// 어스름: 분홍 하늘 되비침을 줄이고 흙색 빛을 얹는다
	SPECULAR *= 1.0 - 0.6 * dusk;
	EMISSION = (ALBEDO * vec3(1.20, 0.92, 0.60) + vec3(0.020, 0.014, 0.008)) * dusk;
}

