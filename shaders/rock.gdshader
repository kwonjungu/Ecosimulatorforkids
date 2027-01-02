shader_type spatial;
render_mode cull_back;
#include "res://shaders/common.gdshaderinc"
// 섬의 모든 바위와 돌. 결 없는 화강암을 세 방향에서 입힌다. 이끼는 위를 보는 면의 낮은 홈부터 차오른다. moss_all = 1 이면 이끼 방석.

uniform sampler2D albedo_tex : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D surf_tex : repeat_enable, filter_linear_mipmap_anisotropic;  // R,G = 그림 좌표의 기울기, B = 높이
uniform sampler2D moss_tex : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D moss_surf : repeat_enable, filter_linear_mipmap_anisotropic;
uniform float moss_all = 0.0;
uniform float scale = 0.8;
uniform float bump = 0.8;
// 바위마다 구운 그림(forge/rock_tex/crag.py): 물체 좌표의 면 방향 / R 그늘, G 닳은 모서리, B 홈
uniform sampler2D form_tex : hint_default_black, repeat_disable, filter_linear_mipmap_anisotropic;
uniform sampler2D wear_tex : hint_default_black, repeat_disable, filter_linear_mipmap_anisotropic;
uniform float baked = 0.0;
uniform float shade_rgb = 0.0;  // 1 이면 그늘이 꼭짓점 색 rgb 에 있다(블렌더 모델). 0 이면 알파에 있다

// t115: 땅이 닿는 높이(모델 좌표). render/scatter_view.gd 가 바위 묶음마다 적는다. 안 적힌 것은 물들이지 않는다
instance uniform float ground_y = -1000.0;

varying float v_foot;  // 땅에서 위로 m
varying vec3 v_wpos;
varying vec3 v_wn;
varying vec3 v_bx;
varying vec3 v_by;
varying vec3 v_bz;

void vertex() {
	v_inst = INSTANCE_CUSTOM;
	v_dist = distance(MODEL_MATRIX[3].xz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz.xz);
	if (v_dist < lod_in - lod_fade || v_dist > lod_out + lod_fade) VERTEX = vec3(0.0);
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_foot = ground_y < -999.0 ? 1000.0 : v_wpos.y - (MODEL_MATRIX * vec4(0.0, ground_y, 0.0, 1.0)).y;
	// 한쪽으로 늘인 돌도 면 방향이 맞게 배율의 제곱으로 나눈다
	mat3 m = mat3(MODEL_MATRIX);
	v_bx = m[0] / dot(m[0], m[0]);
	v_by = m[1] / dot(m[1], m[1]);
	v_bz = m[2] / dot(m[2], m[2]);
	v_wn = normalize(v_bx * NORMAL.x + v_by * NORMAL.y + v_bz * NORMAL.z);
}

vec3 tri(sampler2D s, vec3 p, vec3 w) {
	return texture(s, p.zy).rgb * w.x + texture(s, p.xz).rgb * w.y + texture(s, p.xy).rgb * w.z;
}

void fragment() {
	float dd = v_dist + (hash12(FRAGCOORD.xy) - 0.5) * lod_fade;
	if (dd < lod_in || dd >= lod_out) discard;
	vec3 n = normalize(v_wn);
	// 꼭짓점 사이에서 매끈하게 이은 방향만 쓰면 홈 둘레에서 그림이 털처럼 늘어진다. 실제 면의 방향을 함께 본다
	vec3 face = normalize(cross(dFdx(v_wpos), dFdy(v_wpos)));
	vec3 w = pow(mix(abs(n), abs(face), 0.7), vec3(4.0));
	w /= w.x + w.y + w.z;
	vec3 wear = vec3(1.0, 0.0, 0.0);
	if (baked > 0.5) {
		vec3 f = texture(form_tex, UV).rgb * 2.0 - 1.0;
		n = normalize(v_bx * f.x + v_by * f.y + v_bz * f.z);
		wear = texture(wear_tex, UV).rgb;
	}
	vec3 p = v_wpos * scale;
	vec3 sx = texture(surf_tex, p.zy).rgb;
	vec3 sy = texture(surf_tex, p.xz).rgb;
	vec3 sz = texture(surf_tex, p.xy).rgb;
	// 높은 쪽이 이기게 섞어 모서리에서 그림 둘이 비쳐 겹치지 않게 한다
	w = max(w + (vec3(sx.b, sy.b, sz.b) - 0.5) * 0.5 * min(w * 5.0, vec3(1.0)) - 0.12, vec3(0.0));
	w /= max(w.x + w.y + w.z, 0.001);
	float h = dot(w, vec3(sx.b, sy.b, sz.b));
	vec3 tilt = vec3(0.0, sx.g, sx.r) * w.x + vec3(sy.r, 0.0, sy.g) * w.y + vec3(sz.r, sz.g, 0.0) * w.z;
	tilt = tilt * 2.0 - vec3(w.y + w.z, w.x + w.z, w.x + w.y);
	vec3 col = tri(albedo_tex, p, w) * vec3(1.06, 1.09, 1.14);
	// 2m마다 되풀이되는 그림 위에 7m, 20m짜리 얼룩: 비바람에 바랜 자리와 쇳물 든 자리
	vec2 flat_uv = abs(n.y) > 0.6 ? v_wpos.xz : vec2(v_wpos.x + v_wpos.z, v_wpos.y);
	float wide = textureLod(surf_tex, flat_uv * 0.061 + 0.37, 3.0).b;
	float stain = texture(surf_tex, flat_uv * 0.143 + 0.11).b;
	col *= mix(0.92, 1.24, wide);
	col *= mix(vec3(1.0), vec3(1.08, 0.96, 0.82), smoothstep(0.52, 0.78, stain) * 0.6);
	// 가파른 면을 타고 내린 빗물 자국
	float run = textureLod(surf_tex, vec2((v_wpos.x - v_wpos.z) * 0.13, v_wpos.y * 0.012), 4.0).b;
	col *= 1.0 - 0.20 * smoothstep(0.50, 0.66, run) * (1.0 - smoothstep(0.35, 0.75, abs(n.y)));
	// 닳은 모서리는 바래고, 홈에는 흙이 낀다
	col *= 1.0 + 0.42 * wear.g;
	col = mix(col, col * vec3(0.50, 0.44, 0.36), wear.b * 0.85);
	float rough = mix(0.96, 0.80, h);
	// 물가의 짠 바위와 마른 산등성이에는 이끼가 적다
	float damp = smoothstep(1.5, 5.0, v_wpos.y) * (1.0 - 0.9 * smoothstep(20.0, 42.0, v_wpos.y));
	float cover = smoothstep(0.35, 0.95, n.y) * 0.62 + (stain - 0.5) * 0.9 + (wide - 0.5) * 0.9 - (1.0 - damp) * 0.42 + wear.b * 0.30;
	float foot = 1.0 - smoothstep(0.0, 0.12, v_foot + (h - 0.5) * 0.09 + (stain - 0.5) * 0.07);  // t115 밑동
	cover += foot * damp * (1.0 - smoothstep(0.2, 0.7, n.y)) * smoothstep(0.35, 0.65, wide) * 0.55;  // 아래쪽 그늘의 이끼
	float m = max(moss_all, smoothstep(0.40, 0.56, cover + (0.5 - h) * 0.42));
	if (m > 0.01) {
		vec3 q = v_wpos * 0.9;
		vec3 ms = tri(moss_surf, q, w);
		vec3 moss = tri(moss_tex, q, w) * mix(0.72, 1.22, wide) * mix(0.72, 1.12, ms.b);
		// 가장자리에서는 도드라진 이끼 포기만 남는다
		m = max(moss_all, smoothstep(0.0, 0.35, m * 1.35 - (1.0 - ms.b)));
		vec3 mt = vec3(ms.r, 0.5, ms.g) * 2.0 - 1.0;
		tilt = mix(tilt, mt, m);
		col = mix(col * mix(1.0, 0.72, smoothstep(0.0, 0.5, m)), moss, m);
		rough = mix(rough, 1.0, m);
	}
	// 흙이 얇게 올라붙는다
	col = mix(col, vec3(0.085, 0.060, 0.038) * mix(0.7, 1.35, h), foot * 0.8);
	rough = mix(rough, 1.0, foot);
	vec3 shade = mix(vec3(mix(1.0, COLOR.a, 0.7)), mix(vec3(1.0), COLOR.rgb, 0.8), shade_rgb);
	shade = mix(shade, vec3(mix(1.0, wear.r, 0.85)), baked);
	ALBEDO = col * shade * mix(0.90, 1.08, v_inst.g);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(n + tilt * bump * mix(1.0, 0.55, baked)), 0.0)).xyz);
	ROUGHNESS = rough;
	SPECULAR = 0.25;
}
