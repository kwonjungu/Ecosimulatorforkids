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
// 완만한 바위 바닥(위에서 입히는 것)은 결 없는 화강암. rock_cliff 는 가로 지층이라 위에서 입히면 비탈 전체가 빗질한 듯 보인다
uniform sampler2D rock_flat_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_flat_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_flat_hra : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
// 산의 자갈 길: 마사토와 모난 돌 조각(한 장이 2m). 냇가와 바닷가의 둥근 자갈은 ground_gravel 그대로
uniform sampler2D ground_grus_albedo : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_grus_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ground_grus_hra : hint_default_white, repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec3 v_extra_w;
varying float v_custom_a;
varying float v_paddy;  // 논 몫(render/terrain_mesh.gd)
varying float v_region;  // 섬이 아닌 동네의 땅이면 1: 산길의 바위와 산등성이 마른 풀을 쓰지 않는다(m80)
uniform vec3 far_paddy = vec3(0.39, 0.265, 0.055);  // 익은 벼 이삭의 빛깔
varying vec3 v_mtn;  // 산허리: 자갈 길 몫, 얇은 흙 몫, 산허리인 몫(render/terrain_mesh.gd mountain_zone)
void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_extra_w = vec3(CUSTOM0.x, CUSTOM0.y, CUSTOM0.z);
	v_mtn = CUSTOM1.xyz;
	v_paddy = clamp((0.72 - CUSTOM1.a) * 5.0, 0.0, 1.0) * step(0.25, CUSTOM1.a);
	v_region = step(0.25, CUSTOM1.a) * step(CUSTOM1.a, 0.9);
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

// 먼 비탈의 마른 풀 무더기. 땅에 칠한 얼룩은 비스듬히 보면 눌려서 모래 언덕 줄무늬가 된다.
// 무더기의 높이를 따라 눈길을 되짚어, 앞에 선 무더기가 뒤를 가리게 한다. 돌려주는 것: x 덮음, y 무더기 안의 높이(0 밑동, 1 끝), z 무더기마다의 빛깔
// p 땅 자리, to_eye 눈 쪽 수평 방향, rise 그쪽으로 1m 갈 때 눈길이 땅에서 뜨는 높이, thick 이 둘레의 우거짐 0~1
vec3 far_tufts(vec2 p, vec2 to_eye, float rise, float thick) {
	float reach = min(0.75 / max(rise, 0.06), 6.0);
	// 앞 단계의 거리, 무더기 높이, 눈길과의 틈, 빛깔. 단계 값을 그대로 밝기로 쓰면 마주 보는 비탈에 여섯 층 등고선이 그려진다(m66)
	vec4 back = vec4(reach, 0.0, -reach * rise, 0.5);
	for (int i = 5; i >= 0; i--) {
		float t = reach * (float(i) + 0.15) / 5.15;
		vec2 q = p + to_eye * t;
		vec4 g = textureLod(noise_tex, q * 0.071, 0.0);  // 0.9m 와 1.8m 무더기. 값 잡음을 여러 번 셈하면 느리다
		float clump = g.b;
		float high = smoothstep(0.80 - 0.62 * thick, 1.02 - 0.50 * thick, clump) * (0.38 + 0.40 * clump);
		float gap = high - t * rise;
		if (gap > 0.0) {
			float k = clamp(gap / max(gap - back.z, 0.0001), 0.0, 1.0);  // 두 단계 사이에서 눈길이 무더기에 닿는 곳
			float top = mix(high, back.y, k);
			return vec3(smoothstep(0.01, 0.09, top), clamp(top / 0.62, 0.0, 1.0), mix(g.r, back.w, k));
		}
		back = vec4(t, high, gap, g.r);
	}
	return vec3(0.0);
}

// d1, d2는 uv1, uv2의 화면 미분 (xy = dFdx, zw = dFdy)
vec3 sample_layer(sampler2D alb_t, sampler2D nrm_t, sampler2D hra_t, vec2 uv1, vec2 uv2, vec4 d1, vec4 d2, float mix_f, out vec3 out_n, out vec3 out_hra) {
	vec3 alb = mix(textureGrad(alb_t, uv1, d1.xy, d1.zw).rgb, textureGrad(alb_t, uv2, d2.xy, d2.zw).rgb, mix_f);
	out_n = textureGrad(nrm_t, uv1, d1.xy, d1.zw).rgb;
	out_hra = textureGrad(hra_t, uv1, d1.xy, d1.zw).rgb;
	return alb;
}

// 같은 크기의 그림을 90도 돌려 놓은 둘째 자리와 얼룩 모양으로 갈라 쓴다. 겹쳐 섞으면 돌이 흐려지고, 한 장만 쓰면 같은 돌이 되풀이된다
// pick 은 2~5m 얼룩. 경계에서는 높은 돌이 이긴다
vec3 sample_layer_cut(sampler2D alb_t, sampler2D nrm_t, sampler2D hra_t, vec2 p, vec2 pdx, vec2 pdy, float s, float pick, out vec3 out_n, out vec3 out_hra) {
	vec2 ua = p * s;
	vec2 ub = vec2(-p.y, p.x) * s + vec2(0.37, 0.61);
	vec2 bx = vec2(-pdx.y, pdx.x) * s;
	vec2 by = vec2(-pdy.y, pdy.x) * s;
	vec3 ha = textureGrad(hra_t, ua, pdx * s, pdy * s).rgb;
	vec3 hb = textureGrad(hra_t, ub, bx, by).rgb;
	float m = smoothstep(0.40, 0.60, pick + (hb.r - ha.r) * 0.4);
	// 이긴 쪽만 읽는다. 둘 다 읽는 것은 바뀌는 좁은 띠뿐이다
	vec3 alb = vec3(0.0);
	out_n = vec3(0.0);
	out_hra = mix(ha, hb, m);
	if (m < 1.0) {
		alb += textureGrad(alb_t, ua, pdx * s, pdy * s).rgb * (1.0 - m);
		out_n += textureGrad(nrm_t, ua, pdx * s, pdy * s).rgb * (1.0 - m);
	}
	if (m > 0.0) {
		vec3 nb = textureGrad(nrm_t, ub, bx, by).rgb;
		nb.xy = vec2(1.0 - nb.y, nb.x);  // 그림과 함께 요철 방향도 돌린다
		alb += textureGrad(alb_t, ub, bx, by).rgb * m;
		out_n += nb * m;
	}
	return alb;
}

vec3 sample_rock_triplanar(vec3 p, vec3 n, vec3 n_abs, float scale, vec3 px, vec3 py, out vec3 out_n, out vec3 out_hra) {
	vec3 w = pow(n_abs, vec3(triplanar_sharpness));
	w /= max(dot(w, vec3(1.0)), 0.0001);
	vec3 alb = textureGrad(rock_cliff_albedo, p.zy * scale, px.zy * scale, py.zy * scale).rgb * w.x + textureGrad(rock_flat_albedo, p.xz * scale, px.xz * scale, py.xz * scale).rgb * w.y + textureGrad(rock_cliff_albedo, p.xy * scale, px.xy * scale, py.xy * scale).rgb * w.z;
	bool side_x = n_abs.x >= n_abs.y && n_abs.x >= n_abs.z;
	bool side_y = !side_x && n_abs.y >= n_abs.z;
	vec2 uv_n = side_x ? p.zy : (side_y ? p.xz : p.xy);
	vec4 dn = side_x ? vec4(px.zy, py.zy) : (side_y ? vec4(px.xz, py.xz) : vec4(px.xy, py.xy));
	dn *= scale;
	if (side_y) {
		out_n = textureGrad(rock_flat_normal, uv_n * scale, dn.xy, dn.zw).rgb;
		out_hra = textureGrad(rock_flat_hra, uv_n * scale, dn.xy, dn.zw).rgb;
	} else {
		out_n = textureGrad(rock_cliff_normal, uv_n * scale, dn.xy, dn.zw).rgb;
		out_hra = textureGrad(rock_cliff_hra, uv_n * scale, dn.xy, dn.zw).rgb;
	}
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
	// 섬 모양 2: UV2.y = -1 - 안쪽 몫(world/woods2.gd). 물때가 안 닿는 낮은 땅은 펄로 칠하지 않는다. 섬 1에서는 셋 다 지금 값
	float inland = clamp(-UV2.y - 1.0, 0.0, 1.0);
	float forest_v = v_extra_w.x;
	if (UV2.y < -0.75) {
		// 먼 조각은 꼭짓점이 8~16 m 라 숲 바닥과 펄의 경계가 계단이 된다. 섞이는 띠에서만 6~20 m 얼룩으로 흔든다
		float blot = vnoise(v_world_pos.xz * 0.055 + 41.0) * 0.65 + vnoise(v_world_pos.xz * 0.17 + 7.0) * 0.35 - 0.5;
		forest_v = clamp(forest_v + blot * 0.8 * min(min(forest_v, 1.0 - forest_v) * 5.0, 1.0), 0.0, 1.0);  // 숲 몫은 문턱 없이 부드럽게
		inland = smoothstep(0.30, 0.70, inland + blot * 2.2 * min(min(inland, 1.0 - inland) * 5.0, 1.0));
	}
	vec4 bw = COLOR;
	if (use_photo) {
		float wetness = clamp(moisture * 0.7 + macro_s.a * 0.3, 0.0, 1.0);
		// 섬 1에서는 inland 가 0. 아래 식들은 셈 시험이 그대로 읽으므로 inland 몫은 따로 곱한다
		wetness *= 1.0 - 0.8 * inland;
		float forest = clamp(forest_v, 0.0, 1.0);
		float w[7];
		w[0] = bw.r * (1.0 - 0.75 * forest);
		w[1] = bw.g + 0.30 * forest * bw.r + wetness * 0.2;
		w[2] = 0.45 * forest * bw.r;
		// 10월 숲 바닥은 낙엽과 솔잎이 덮는다. 숲 안의 맨흙 몫을 낙엽으로 넘긴다(둘의 합은 같아 발밑 판정은 그대로다). 흙은 몇 m 얼룩으로만 드러난다
		float leaf_cover = mix(0.62, 0.92, smoothstep(0.30, 0.65, macro_s.r)) * smoothstep(0.05, 0.50, forest);
		w[2] += w[1] * leaf_cover;
		w[1] *= 1.0 - leaf_cover;
		w[3] = bw.b;
		w[4] = v_extra_w.y + wetness * 0.6 * (1.0 - 0.8 * forest);
		w[4] *= 1.0 - inland;
		w[5] = v_extra_w.z + slope * 0.5;
		w[6] = bw.a + smoothstep(cliff_slope_start, cliff_slope_end, slope) + smoothstep(ridge_rock_height * 0.7, ridge_rock_height, v_world_pos.y) * 0.5;
		// 바위 말고는 그림을 위에서 내리찍어 입히므로 벼랑에서는 세로로 늘어난 줄이 된다. 벼랑에는 바위만 남긴다
		float cliff = smoothstep(0.30, 0.52, slope);
		for (int i = 0; i < 6; i++) w[i] *= 1.0 - 0.94 * cliff;
		// 꼭짓점이 4m 간격이라 모래·펄과 풀밭의 경계가 곧은 선과 뾰족한 모서리가 된다. 경계에서만 몫을 1~3m 얼룩으로 흔든다
		float wsum = max(w[0] + w[1] + w[2] + w[3] + w[4] + w[5] + w[6], 0.0001);
		// 눈에 보이는 선은 모래 몫 0.7 안팎(그 아래는 펄색이 덮는다)이라 0.2~0.9 사이를 흔든다. 모래만 있는 곳은 그대로다
		// 미분은 분기 밖에서 한 번 구한다(분기 안에서 구하면 정해지지 않은 동작이다)
		vec3 pos_dx = dFdx(v_world_pos);
		vec3 pos_dy = dFdy(v_world_pos);
		float share_sand = w[3] / wsum;
		float share_mud = w[4] / wsum;
		float edge_sand = smoothstep(0.08, 0.30, share_sand) * (1.0 - smoothstep(0.86, 0.97, share_sand));
		float edge_mud = smoothstep(0.08, 0.30, share_mud) * (1.0 - smoothstep(0.80, 0.95, share_mud));
		// 펄 땅(섬 모양 2)에 조금 섞인 모래까지 얼룩으로 키우면 흰 점이 뜬다. 모래가 적은 펄에서는 흔들지 않고 모래도 줄인다
		float silt = (1.0 - step(-0.75, UV2.y)) * (1.0 - inland) * smoothstep(0.12, 0.28, v_extra_w.y) * (1.0 - smoothstep(0.22, 0.38, share_sand));
		edge_sand *= 1.0 - silt;
		w[3] *= 1.0 - 0.75 * silt;
		// 낙엽 흙의 가장자리: 4m 꼭짓점 사이를 그대로 두면 곧은 변이 선다. 섞이는 띠에서만 아래 잔 얼룩(fine)으로 2~4m 흩는다
		float edge_leaf = min(min(forest, 1.0 - forest) * 5.0, 1.0) * smoothstep(0.0, 0.05, bw.r);
		vec3 fine = vec3(0.5);
		if (max(edge_sand, edge_mud) > 0.01 || edge_leaf > 0.01 || v_mtn.z > 0.0) {  // 산허리의 잔굴곡도 이 한 번의 읽기를 함께 쓴다
			vec2 ep = v_world_pos.xz;
			// 값 잡음을 셈하면 낮 프레임이 13fps 깎였다. 큰 얼룩은 이미 읽은 macro_s, 잔 얼룩은 잡음 그림을 한 번 더 읽는다
			vec2 eq = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80)) * ep * 0.23;
			fine = textureGrad(noise_tex, eq, mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80)) * pos_dx.xz * 0.23, mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80)) * pos_dy.xz * 0.23).rgb;
		}
		if (max(edge_sand, edge_mud) > 0.01 || edge_leaf > 0.01) {
			float fine_j = fine.g;
			float jitter = macro_s.r * 0.35 + fine.g * 0.35 + fine.b * 0.30 - 0.5;
			w[3] = max(w[3] + jitter * 0.85 * edge_sand * wsum, 0.0);
			w[4] = max(w[4] + (0.5 - fine_j) * 0.45 * edge_mud * wsum, 0.0);
			// 얼룩 모양은 그대로 두고 문턱으로 가르지 않는다: 풀, 낙엽, 자갈의 몫이 숲 몫을 따라 3m 넘는 폭에서 부드럽게 바뀌고, 얼룩은 몫을 조금 밀 뿐이다
			float leaf_blot = (fine.r * 0.6 + macro_s.b * 0.4 - 0.5) * 0.35;
			float spread = clamp(forest + leaf_blot * 1.8 * edge_leaf, 0.0, 1.0);
			float moved = (spread - forest) * edge_leaf * (1.0 - 0.94 * cliff);
			w[0] = max(w[0] - 0.75 * moved * bw.r, 0.0);
			w[1] = max(w[1] + 0.30 * moved * bw.r, 0.0);
			w[2] = max(w[2] + 0.45 * moved * bw.r, 0.0);
			w[4] = max(w[4] - 0.48 * moved * wetness * (1.0 - inland), 0.0);
			wsum = max(w[0] + w[1] + w[2] + w[3] + w[4] + w[5] + w[6], 0.0001);
		}
		for (int i = 0; i < 7; i++) w[i] /= wsum;
		// 숲 가장자리의 풀: 밝은 연두가 갈색 낙엽 옆에 그대로 서면 오려 붙인 얼룩이 된다(숲 몫만큼 둘레 풀색으로 가라앉힌다)
		float shade_grass = smoothstep(0.0, 0.45, forest) * clamp(w[0] * 1.6, 0.0, 1.0);
		// 산허리는 드러난 바위, 골을 따라 흘러내린 자갈 길, 오목한 곳의 얇은 흙과 마른 풀 셋으로 갈린다
		float mtn = v_mtn.z * (1.0 - cliff) * (1.0 - smoothstep(0.0, 0.6, forest)) * (1.0 - v_region);  // t118: 동네 둑길은 자갈이 아니라 world/levee_path.gd 의 흙 자국
		// 몫이 반반인 넓은 띠는 한 가지 갈색이 된다. 가운데를 모아 셋이 또렷이 갈리게(꼭짓점 사이에서 2~3m 에 걸쳐 바뀐다)
		// 경계가 물감 얼룩처럼 둥글지 않게 0.5~3m 잔굴곡으로 깬다
		float ragged = (fine.g - 0.5) * 0.9 + (fine.b - 0.5) * 0.5;
		float path_g = max(smoothstep(0.30, 0.64, v_mtn.x + ragged), v_region);  // 동네의 평평한 흙길에는 화강암이 비치지 않는다
		float path_s = smoothstep(0.30, 0.64, v_mtn.y + ragged) * (1.0 - path_g);
		float path_r = max(1.0 - path_g - path_s, 0.0);
		if (mtn > 0.0) {
			for (int i = 0; i < 7; i++) w[i] *= 1.0 - mtn;
			// 바위 그림에 이미 흙 주머니와 마른 풀이 있다. 흙 자리는 그 위에 얇게 덮는다
			w[0] += mtn * path_s * 0.10;
			w[1] += mtn * path_s * 0.40;
			w[6] += mtn * path_s * 0.50;
			w[5] += mtn * path_g;
			w[6] += mtn * path_r;
		}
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
		vec4 d1 = vec4(dFdx(uv1), dFdy(uv1));
		vec4 d2 = vec4(dFdx(uv2), dFdy(uv2));
		float mix_f = 0.12 + 0.38 * macro_s.g;
		// 바위와 산의 자갈을 갈라 쓰는 2~5m 얼룩
		float pick = macro_s.r;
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
			// 바위 그림을 입히는 법(위에서, 세 방향)은 비탈 띠에서 섞는다. 띠 안에서만 두 번 읽는다
			float rock_side = smoothstep(cliff_slope_start - 0.06, cliff_slope_start + 0.06, slope);
			if (li == 6 && rock_side > 0.0) {
				fa = sample_rock_triplanar(v_world_pos, n, n_abs, triplanar_scale * 2.0, pos_dx, pos_dy, fn, fhra);
				if (rock_side < 1.0) {
					vec3 top_n = vec3(0.5, 0.5, 1.0);
					vec3 top_hra = vec3(0.0);
					vec3 top_a = sample_layer_cut(rock_flat_albedo, rock_flat_normal, rock_flat_hra, v_world_pos.xz, pos_dx.xz, pos_dy.xz, 0.36, pick, top_n, top_hra);
					fa = mix(top_a, fa, rock_side);
					fn = mix(top_n, fn, rock_side);
					fhra = mix(top_hra, fhra, rock_side);
				}
			} else if (li == 0) {
				fa = sample_layer(ground_grass_albedo, ground_grass_normal, ground_grass_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			} else if (li == 1) {
				fa = sample_layer(ground_soil_albedo, ground_soil_normal, ground_soil_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			} else if (li == 2) {
				// 8m 로 넓힌 둘째 겹을 섞으면 60cm 잎이 겹쳐 보도블록처럼 보인다. 같은 크기를 돌려 놓고 얼룩으로 갈라 쓴다(m70)
				// 읽는 자리도 조금 구부려 2m 되풀이를 감춘다
				vec2 bend = macro_s.gb - 0.5;
				fa = sample_layer_cut(ground_leaflitter_albedo, ground_leaflitter_normal, ground_leaflitter_hra, v_world_pos.xz + bend * 0.20, pos_dx.xz, pos_dy.xz, rate_a, pick, fn, fhra);
			} else if (li == 3) {
				fa = sample_layer(ground_sand_albedo, ground_sand_normal, ground_sand_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			} else if (li == 4) {
				fa = sample_layer(ground_mud_albedo, ground_mud_normal, ground_mud_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
			} else if (li == 5) {
				// 산허리에서는 마사토 길 그림을 갈라 쓴다. 띠에서는 냇돌 자갈과 섞어 뚝 끊기지 않게
				// 물가에서 떨어진 높은 땅에는 둥근 냇돌이 없다. 완만한 산꼭대기도 마사토로(m70)
				float grit = max(mtn, smoothstep(7.0, 12.0, v_world_pos.y));
				if (grit < 1.0) {
					fa = sample_layer(ground_gravel_albedo, ground_gravel_normal, ground_gravel_hra, uv1, uv2, d1, d2, mix_f, fn, fhra);
				}
				if (grit > 0.0) {
					vec3 grus_n = vec3(0.5, 0.5, 1.0);
					vec3 grus_hra = vec3(0.0);
					vec3 grus_a = sample_layer_cut(ground_grus_albedo, ground_grus_normal, ground_grus_hra, v_world_pos.xz, pos_dx.xz, pos_dy.xz, 0.5, pick, grus_n, grus_hra);
					fa = mix(fa, grus_a, grit);
					fn = mix(fn, grus_n, grit);
					fhra = mix(fhra, grus_hra, grit);
				}
			} else {
				fa = sample_layer_cut(rock_flat_albedo, rock_flat_normal, rock_flat_hra, v_world_pos.xz, pos_dx.xz, pos_dy.xz, 0.36, pick, fn, fhra);
			}
			// 높이가 높은 층이 이기게: 경계가 흐린 섞임이 아니라 덩어리진다
			float tw = exp2(mix(mix(height_mix_k, min(height_mix_k, 3.0), edge_leaf), 4.0, mtn) * log2(wv + fhra.r)) * wv * (smoothstep(0.0, 0.10, wv - w4th) + 0.001);
			float bf = tw / max(acc_w + tw, 1.0e-30);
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
		acc *= mix(vec3(1.0), vec3(0.74, 0.66, 0.78), shade_grass);
		// 숲 바닥의 맨흙은 흙 그림(평균 53,37,28)이 그늘과 겹쳐 검은 얼룩이 된다: 밝기를 15% 올린다(t94)
		acc *= 1.0 + 0.15 * clamp(w[1] * 3.0, 0.0, 1.0) * smoothstep(0.0, 0.45, forest);
		// 멀리서도 셋이 갈리게: 바위는 둘레의 화강암과 같은 회색, 자갈은 밝게, 흙과 풀은 짚빛으로
		acc *= mix(vec3(1.0), vec3(0.95, 0.91, 0.86) * path_r + vec3(1.12, 1.07, 0.98) * path_g + vec3(0.98, 0.86, 0.66) * path_s, mtn);
		// 풀이 그려지지 않는 먼 곳의 풀밭 땅은 풀잎 색에 잇는다
		float far_f = smoothstep(35.0, 75.0, distance(CAMERA_POSITION_WORLD.xz, v_world_pos.xz));
		if (far_f > 0.0) {
			// 멀리서는 풀, 덤불, 자갈이 그려지지 않는다. 그 자리를 무더기만 한 얼룩과 그늘로 대신한다
			vec2 fp = v_world_pos.xz;
			float px = max(length(pos_dx.xz), length(pos_dy.xz));
			// 화면에서 사라진 무늬는 셈하지 않는다
			float tuft = 0.5;
			if (px < 1.2) tuft = mix(0.5, vnoise(fp * 0.85), 1.0 - smoothstep(0.4, 1.2, px));
			float bush = 0.5;
			if (px < 4.0) bush = mix(0.5, vnoise(fp * 0.27 + 11.0), 1.0 - smoothstep(1.5, 4.0, px));
			float wide = vnoise(fp * 0.045 + 5.0);
			float tone = tuft * 0.5 + bush * 0.5;
			// 푸른 풀밭 사이에 마른 풀 자리가 있다
			vec3 tint = mix(far_grass_tint * vec3(0.68, 0.92, 0.80), far_grass_tint, smoothstep(0.45, 0.72, wide * 0.6 + bush * 0.4));
			acc = mix(acc, acc * tint * (0.62 + 0.76 * tone), far_f * clamp(w[0] * 1.6, 0.0, 1.0));
			// 벼 조각은 110m 에서 끊긴다: 그 밖의 논은 이삭 빛깔로 잇는다(u10)
			acc = mix(acc, far_paddy * (0.86 + 0.14 * tone + 0.14 * bush), v_paddy * smoothstep(75.0, 105.0, distance(CAMERA_POSITION_WORLD.xz, v_world_pos.xz)));
			// 숲 속: 떨기나무와 고사리는 120m 밖에서 그려지지 않는다. 밝은 맨흙 대신 갓 그늘이 진 바닥과 키 낮은 덤불 빛깔로 잇는다
			float deep = smoothstep(55.0, 130.0, distance(CAMERA_POSITION_WORLD.xz, v_world_pos.xz)) * smoothstep(0.30, 0.80, forest) * (1.0 - cliff);
			float low_green = smoothstep(0.38, 0.62, bush * 0.65 + tuft * 0.35);
			acc = mix(acc, mix(acc * 0.46, vec3(0.056, 0.072, 0.026) * (0.70 + 0.60 * tuft), low_green * 0.85), deep);
			// 산등성이의 자갈과 바위 땅: 히스와 마른 풀이 덮은 자리. 바닷가 자갈과 벼랑, 숲 바닥(낙엽), 산허리의 자갈 길은 뺀다
			float heath = clamp((w[1] + w[3] + w[5] + w[6]) * 1.4, 0.0, 1.0) * smoothstep(6.0, 14.0, v_world_pos.y) * (1.0 - smoothstep(0.22, 0.42, slope)) * (1.0 - smoothstep(0.15, 0.45, forest)) * (1.0 - smoothstep(0.25, 0.60, mtn * path_g)) * (1.0 - v_region);
			// 무더기(4m)가 모여 넓은 자리(22m)를 이룬다. 높이 오를수록 성겨진다
			float cover = bush * 0.45 + wide * 0.30 + tuft * 0.25 - 0.10 * smoothstep(40.0, 90.0, v_world_pos.y);
			float thick = smoothstep(0.26, 0.56, cover);
			vec3 straw = mix(vec3(0.150, 0.150, 0.060), vec3(0.330, 0.245, 0.105), smoothstep(0.32, 0.68, wide * 0.55 + bush * 0.45));
			if (far_f * heath > 0.02) {
				vec3 eye = CAMERA_POSITION_WORLD - v_world_pos;
				float up = dot(eye, n);
				vec3 flat_eye = eye - n * up;
				float run = max(length(flat_eye), 0.01);
				// 가로 한 점이 무더기보다 커지면 낱낱을 셈하지 않고 평균 빛깔로 잇는다
				float fine_f = 1.0 - smoothstep(0.35, 0.95, min(length(pos_dx), length(pos_dy)));
				vec3 hit = vec3(thick, 0.55, 0.5);
				if (fine_f > 0.0) hit = mix(hit, far_tufts(fp, flat_eye.xz / run, up / run, thick), fine_f);
				// 잎 결: 짧은 마른 잎 낱낱(17 x 43 cm). 사인 물결의 위상에 무더기 빛깔을 더하면 위상이 굽어 비탈에 등고선이 그려진다(m92)
				float leaf_f = 1.0 - smoothstep(0.08, 0.22, min(length(pos_dx), length(pos_dy)));
				float strand = 0.5;
				if (leaf_f > 0.0) strand = mix(0.5, vnoise(vec2(dot(fp, vec2(0.83, 0.56)) * 5.9, dot(fp, vec2(-0.56, 0.83)) * 2.3 + v_world_pos.y * 1.1)), leaf_f);
				vec3 blade = straw * mix(0.42, 1.18, hit.y) * mix(0.80, 1.20, hit.z) * (0.62 + 0.76 * strand);
				acc = mix(acc * (1.0 - 0.22 * thick * far_f * heath), blade, far_f * heath * hit.x * 0.95);
			}
		}
		float wet = clamp(moisture * 0.6 + (slope < cliff_slope_start ? smoothstep(0.55, 0.67, macro_s.a) * 0.4 * min(wetness_darken * 3.0, 1.0) : 0.0), 0.0, 1.0) * (1.0 - 0.7 * inland);
		ALBEDO = acc * (0.85 + 0.3 * macro_s.g) * (1.0 - wet * 0.35) * (1.0 - wetness_darken * (0.25 + 0.20 * (1.0 - slope))) * 0.80;
		NORMAL_MAP = acc_n;
		NORMAL_MAP_DEPTH = normal_strength;
		wet = clamp(moisture * 0.6, 0.0, 1.0) * (1.0 - 0.7 * inland);  // 얼룩은 광을 내지 않는다(둥근 매끈 반점이 된다)
		ROUGHNESS = roughness_base + (roughness_wet - roughness_base) * (wet * 0.7 + wetness_darken * slope * macro_s.b * 0.375);
		ROUGHNESS *= 1.0 - 0.18 * v_mtn.z * smoothstep(0.22, 0.72, v_mtn.x);  // 밟혀 다져진 자갈길은 조금 반들하다
		AO = 1.0 - 0.15 * wet;
		// 마른 땅이 하늘을 거울처럼 되비추면 어스름의 분홍 하늘과 푸른 둘레 빛이 겹쳐 보라색 판이 된다
		SPECULAR = 0.25;
		// 갯벌: 물 높이 가까운 평평한 땅에 물결 자국, 고인 물, 게 구멍을 군데군데 둔다
		vec2 wp = v_world_pos.xz;
		float flat_low = (1.0 - smoothstep(0.7, 1.5, v_world_pos.y)) * smoothstep(-0.5, -0.1, v_world_pos.y) * (1.0 - smoothstep(0.05, 0.16, slope)) * (1.0 - smoothstep(0.08, 0.40, forest)) * (1.0 - smoothstep(0.25, 0.60, w[0] + w[2]));  // 숲 바닥과 풀밭에는 펄 물결을 깔지 않는다
		flat_low *= 1.0 - inland;
		// 낮고 평평한 맨흙(풀, 낙엽, 모래가 아닌 곳)은 젖은 회갈색 펄: 붉은 기를 빼고 조금 어둡게, 하늘빛이 살짝 비치게
		float high_bank = (1.0 - smoothstep(4.0, 6.0, v_world_pos.y)) * (1.0 - smoothstep(0.05, 0.40, forest)) * smoothstep(0.02, 0.15, v_extra_w.y);
		float muddy = max(1.0 - smoothstep(1.3, 2.8, v_world_pos.y), high_bank) * (1.0 - smoothstep(0.30, 0.55, slope)) * (1.0 - smoothstep(0.55, 0.85, w[0] + w[2] + w[3])) * (1.0 - inland) * (1.0 - smoothstep(0.08, 0.40, forest));
		// 그림 읽기 수를 늘리지 않으려고 무늬는 계산한 값 잡음으로 만든다. 젖은 땅에서만 쓰므로 거기서만 셈한다
		// (muddy 와 flat_low 가 없는 곳에서는 아래 셈에 이 값이 남지 않아 0 이어도 그림이 같다)
		vec3 n_patch = vec3(0.0);
		vec2 n_pool = vec2(0.0);
		if (muddy > 0.0 || flat_low > 0.01) {
			n_patch = vec3(0.0, vnoise(wp * 0.19 + 7.3), vnoise(wp * 0.13 + 19.1));
			n_pool.y = vnoise(wp * 1.3 + 3.9);
			if (flat_low > 0.01) {
				n_patch.r = vnoise(wp * 0.11);
				n_pool.x = vnoise(wp * 0.38 + 31.7);
			}
		}
		vec3 mud_grey = vec3(dot(ALBEDO, vec3(0.3, 0.59, 0.11))) * vec3(1.52, 1.44, 1.26);  // 앞의 어둡게 하기가 겹쳐 검은 판이 되지 않게
		// 물이끼가 낀 자리와 마른 자리가 섞여 펄이 한 가지 색이 아니다
		float algae = smoothstep(0.50, 0.70, n_patch.b * 0.65 + n_pool.y * 0.35);
		mud_grey *= mix(vec3(0.88 + 0.24 * n_patch.g), vec3(0.80, 0.94, 0.68), algae * 0.75);
		ALBEDO += (mud_grey - ALBEDO) * 0.72 * muddy;
		// 숲 바닥 흙과 낙엽의 붉은 기를 조금 낮춘다
		ALBEDO.r -= max(ALBEDO.r - ALBEDO.g, 0.0) * 0.32;
		// 숲 바닥: 검은 부엽토, 마른 낙엽 더미, 이끼가 몇 m씩 섞인다
		float litter = max(clamp(w[2] * 5.0, 0.0, 1.0), smoothstep(0.10, 0.50, forest));
		litter *= 1.0 - smoothstep(28.0, 42.0, distance(CAMERA_POSITION_WORLD.xz, v_world_pos.xz));
		if (litter > 0.02) {
			vec2 lq = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80)) * v_world_pos.xz * 0.19;
			vec2 near_t = textureGrad(noise_tex, lq, pos_dx.xz * 0.19, pos_dy.xz * 0.19).rg;
			vec3 tone = mix(vec3(1.0), vec3(0.76, 0.70, 0.62), smoothstep(0.52, 0.74, macro_s.r * 0.7 + near_t.r * 0.3));
			// 낙엽 그림에는 잎마다 제 빛깔이 있다. 낙엽이 덮은 자리에 이끼 초록과 마른 주황을 곱하면 물감 얼룩이 된다(m70)
			float leafy = clamp(w[2] * 2.0, 0.0, 1.0);
			tone = mix(tone, vec3(1.38, 1.12, 0.78), smoothstep(0.60, 0.80, near_t.g * 0.6 + near_t.r * 0.4) * (1.0 - 0.65 * leafy));
			tone = mix(tone, vec3(0.70, 1.08, 0.52), smoothstep(0.60, 0.80, macro_s.a * 1.03 + near_t.r * 0.3) * (1.0 - 0.80 * leafy));
			ALBEDO *= mix(vec3(1.0), tone, litter);
		}
		ROUGHNESS *= 1.0 - 0.25 * muddy;
		SPECULAR = mix(SPECULAR, 0.36, muddy);
		if (flat_low > 0.01) {
			float cam_d = distance(CAMERA_POSITION_WORLD, v_world_pos);
			float phase = dot(wp, vec2(0.94, 0.34)) * 13.0 + n_patch.g * 14.0 + n_pool.y * 2.0 + n_patch.r * 40.0;  // 큰 얼룩 값이 간격과 방향을 자리마다 바꾼다
			float crest = sin(phase);  // 마루는 말라 밝고 골은 젖어 어둡다
			float ripple_a = flat_low * smoothstep(0.42, 0.66, n_patch.r) * (1.0 - smoothstep(25.0, 55.0, cam_d))
				* (1.0 - smoothstep(0.12, 0.45, v_world_pos.y));  // 물가 2~3 m(물 위 0.45 m 아래)에만, 위로 갈수록 사라진다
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
		float wet = clamp(moisture * 0.6 + (slope < cliff_slope_start ? smoothstep(0.55, 0.67, macro_s.a) * 0.4 * min(wetness_darken * 3.0, 1.0) : 0.0), 0.0, 1.0);
		ALBEDO = acc * (1.0 - wet * 0.35) * (1.0 - wetness_darken * (0.25 + 0.20 * (1.0 - slope))) * 0.80;
		NORMAL_MAP = texture(normal_tex, v_world_pos.xz * noise_scale_detail).rgb;
		NORMAL_MAP_DEPTH = normal_strength;
		wet = clamp(moisture * 0.6, 0.0, 1.0);  // 얼룩은 광을 내지 않는다(둥근 매끈 반점이 된다)
		ROUGHNESS = roughness_base + (roughness_wet - roughness_base) * (wet * 0.7 + wetness_darken * slope * detail_s.b * 0.375);
		ROUGHNESS *= 1.0 - 0.18 * v_mtn.z * smoothstep(0.22, 0.72, v_mtn.x);  // 밟혀 다져진 자갈길은 조금 반들하다
		AO = 1.0 - 0.2 * detail_s.b * wet;
	}
	vec2 cloud_p = (v_world_pos.xz - vec2(1.4, 0.55) * TIME) / 60.0;
	float cloud = smoothstep(0.45, 0.72, vnoise(cloud_p));
	ALBEDO *= 1.0 - cloud_shadow_strength * cloud;
	// 어스름: 분홍 하늘 되비침을 줄이고 흙색 빛을 얹는다
	SPECULAR *= 1.0 - 0.6 * dusk;
	EMISSION = (ALBEDO * vec3(1.20, 0.92, 0.60) + vec3(0.020, 0.014, 0.008)) * dusk * 0.5;
}

