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
uniform float rain_soak = 0.0; // 비에 젖은 정도(render/rain_soak.gd)
uniform float gain = 1.0;        // 해가 진 뒤 잎과 함께 줄인다(main_sky.dim_leaves)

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
	if (!IN_SHADOW_PASS && hash12(FRAGCOORD.xy + vec2(41.0, 17.0)) > sight_keep(VERTEX, VIEW_MATRIX, INV_VIEW_MATRIX, 0.5, 1.4)) discard;
	vec3 col = texture(albedo_tex, UV).rgb * tint * mix(0.85, 1.12, v_inst.g);
	if (rings > 0.0) {
		if (UV.x > 4.5) {   // t111: 부러진 가지의 찢긴 속살. 결 방향 줄무늬
			float f = sin(UV.x * 263.0 + sin(UV.y * 9.0) * 1.5) * 0.5 + sin(UV.x * 97.0 + 1.3) * 0.3 + sin(UV.x * 41.0 + UV.y * 13.0) * 0.35;
			col = mix(vec3(0.055, 0.03, 0.016), vec3(0.24, 0.155, 0.08), clamp(0.5 + 0.65 * f, 0.0, 1.0));
			col *= mix(0.6, 1.15, UV.y);   // 밑은 그늘지고 가시 끝은 바랬다
		} else {   // 잘린 면: 그림 log_end(가로 세 칸, 칸 번호는 UV.x 의 정수 쪽)
			col = texture(albedo_tex, vec2(UV.x / 3.0, UV.y)).rgb * mix(0.9, 1.1, v_inst.g);
		}
	}
	float n = texture(moss_tex, v_wpos.xz * 0.9 + v_wpos.y * 0.63 * step(0.001, moss_base)).g * 5.4;
	float m = moss_top * smoothstep(0.35, 0.9, v_wn.y) + moss_base * (1.0 - smoothstep(0.1, 0.9, v_ly)) * (0.6 - 0.4 * v_wn.z);
	m = smoothstep(0.45, 0.75, m * (0.5 + n));
	col = mix(col, texture(moss_tex, v_wpos.xz * 1.3 + v_wpos.y * 0.8 * step(0.001, moss_base)).rgb, m);  // t102: 통나무 위 이끼는 내려찍어 읽는다(y 를 더하면 어깨에서 두 축이 겹쳐 줄무늬)
	float soil = 1.0 - smoothstep(0.12, 0.42, v_ly);         // 밑동 40cm 가 젖고 어둡게 땅에 이어진다(t94)
	col *= 1.0 - 0.32 * soil * step(0.001, moss_base);
	ALBEDO = col * mix(1.0, COLOR.a, 0.8) * gain * (1.0 - 0.25 * rain_soak);
	ROUGHNESS = roughness - 0.25 * rain_soak;
	SPECULAR = mix(0.2, 0.0, smoothstep(10.0, 50.0, v_dist));  // 먼 줄기가 해를 마주 보고 하얗게 뜨지 않게(m61)
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = 1.0;
}
