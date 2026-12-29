shader_type spatial;
render_mode cull_back;
#include "res://shaders/common.gdshaderinc"
// 수피, 통나무, 그루터기 단면, 열매. UV 를 쓰는 불투명 물체. 밑동과 윗면에 이끼.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, hint_default_white;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color = vec3(1.0);
uniform float roughness = 0.9;
uniform float moss_base = 0.0;   // 땅에서 이 높이까지 이끼
uniform float moss_top = 0.0;    // 위를 보는 면의 이끼
uniform float rings = 0.0;       // 나이테

varying vec3 v_wpos;
varying vec3 v_wn;
varying float v_ly;

void vertex() {
	v_inst = INSTANCE_CUSTOM;
	vec3 origin = MODEL_MATRIX[3].xyz;
	v_dist = distance(origin.xz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz.xz);
	v_ly = VERTEX.y;
	if (v_dist < lod_in - lod_fade || v_dist > lod_out + lod_fade) {
		VERTEX = vec3(0.0);
	} else {
		vec3 w = wind_offset(origin, VERTEX.y, COLOR.r, 0.0, COLOR.b + v_inst.r, TIME);
		float s2 = dot(MODEL_MATRIX[0].xyz, MODEL_MATRIX[0].xyz);
		if (COLOR.g > 0.5) {   // 뿌리: 흙에 0.15m 묻는다
			w.y -= 0.15;
		}
		VERTEX += (vec4(w, 0.0) * MODEL_MATRIX).xyz / s2;
	}
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	float dd = v_dist + (hash12(FRAGCOORD.xy) - 0.5) * lod_fade;
	if (dd < lod_in || dd >= lod_out) discard;
	vec3 col = texture(albedo_tex, UV).rgb * tint * mix(0.85, 1.12, v_inst.g);
	if (rings > 0.0) {
		float r = length(UV - 0.5) * 2.0;
		col = tint * (0.8 + 0.25 * sin(r * 46.0 + sin(UV.x * 17.0) * 2.0)) * mix(1.0, 0.5, smoothstep(0.82, 0.95, r));
	}
	float n = texture(moss_tex, v_wpos.xz * 0.9 + v_wpos.y * 0.63).g * 4.0;
	float m = moss_top * smoothstep(0.35, 0.9, v_wn.y) + moss_base * (1.0 - smoothstep(0.1, 0.9, v_ly)) * (0.6 - 0.4 * v_wn.z);
	m = smoothstep(0.45, 0.75, m * (0.5 + n));
	col = mix(col, texture(moss_tex, v_wpos.xz * 2.3 + v_wpos.y).rgb, m);
	float soil = 1.0 - smoothstep(0.0, 0.22, v_ly);          // 밑동이 젖고 어둡게 땅에 이어진다
	col *= 1.0 - 0.35 * soil * step(0.001, moss_base);
	ALBEDO = col * mix(1.0, COLOR.a, 0.8);
	ROUGHNESS = roughness;
	SPECULAR = 0.2;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = 1.0;
}
