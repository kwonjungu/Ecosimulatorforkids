shader_type spatial;
render_mode cull_back;
#include "res://shaders/common.gdshaderinc"
// 바위, 잔돌, 이끼 방석. 세 방향 투영. moss_all = 1 이면 이끼 방석.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic;
uniform float moss_all = 0.0;
uniform float scale = 0.7;
uniform vec3 tint : source_color = vec3(1.0);

varying vec3 v_wpos;
varying vec3 v_wn;

void vertex() {
	v_inst = INSTANCE_CUSTOM;
	v_dist = distance(MODEL_MATRIX[3].xz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz.xz);
	if (v_dist < lod_in - lod_fade || v_dist > lod_out + lod_fade) VERTEX = vec3(0.0);
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

vec3 tri(sampler2D s, vec3 p, vec3 w) {
	return texture(s, p.zy).rgb * w.x + texture(s, p.xz).rgb * w.y + texture(s, p.xy).rgb * w.z;
}

void fragment() {
	float dd = v_dist + (hash12(FRAGCOORD.xy) - 0.5) * lod_fade;
	if (dd < lod_in || dd >= lod_out) discard;
	vec3 w = pow(abs(v_wn), vec3(4.0));
	w /= w.x + w.y + w.z;
	vec3 moss = tri(moss_tex, v_wpos * 2.4, w) * mix(0.8, 1.2, texture(moss_tex, v_wpos.xz * 0.31).g * 2.5);
	vec3 col = moss;
	if (moss_all < 0.5) {
		vec3 rock = tri(albedo_tex, v_wpos * scale, w) * tint * mix(0.82, 1.12, v_inst.g);
		float n = tri(moss_tex, v_wpos * 0.55, w).g * 3.2;
		float m = smoothstep(0.62, 0.95, v_wn.y * 0.65 + n * 0.55);
		col = mix(rock, moss, m * 0.9);
	}
	ALBEDO = col * mix(1.0, COLOR.a, 0.7);
	ROUGHNESS = 0.93;
	SPECULAR = 0.18;
}
