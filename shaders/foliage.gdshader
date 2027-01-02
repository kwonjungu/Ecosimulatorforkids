shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;
#include "res://shaders/common.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 tint : source_color = vec3(1.0);
uniform float gain = 1.0;
uniform float translucency = 0.22;
uniform float ao_strength = 0.85;
uniform float cut = 0.4;
uniform sampler2D tread_tex : filter_linear, repeat_enable, hint_default_black;  // 밟힌 풀(render/tread.gd)
uniform float tread_on = 0.0;
varying float v_press;
uniform float lie_flat = 0.0;    // 1 = 물낯에 누운 잎(마름 따위): 비스듬히 보인다고 지우지 않는다(t118)
uniform float far_widen = 0.0;   // 멀어질수록 남은 포기를 키워 덮임을 지킨다

void vertex() {
	v_press = 0.0;
	v_inst = INSTANCE_CUSTOM;
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 cam = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	v_dist = distance(origin.xz, cam.xz);
	// a가 0이면 개체별 끝거리가 없다(custom 값을 끈 MultiMesh: 물가, 풀과 꽃). 없으면 멀리서가 아니라 어디서도 안 보인다
	float far = v_inst.a > 0.0 ? min(lod_out, v_inst.a * 100.0) : lod_out;
	if (v_dist < lod_in - lod_fade || v_dist > far + lod_fade) {
		VERTEX = vec3(0.0);
	} else {
		VERTEX *= 1.0 + far_widen * smoothstep(8.0, 40.0, v_dist);
		vec3 w = wind_offset(origin, VERTEX.y, COLOR.r, COLOR.g, COLOR.b + v_inst.r, TIME);
		float s2 = dot(MODEL_MATRIX[0].xyz, MODEL_MATRIX[0].xyz);
		if (tread_on > 0.5 && v_dist < 37.0) {
			vec2 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
			vec3 mark = textureLod(tread_tex, at / 72.0, 0.0).rgb;
			v_press = mark.r * (1.0 - smoothstep(27.0, 34.0, distance(at, cam.xz)));
			w = w * (1.0 - v_press) + vec3(mark.g - 0.5, 0.0, mark.b - 0.5) * 1.1 * v_press * max(VERTEX.y, 0.0) * sqrt(s2);
			VERTEX.y *= 1.0 - 0.86 * v_press;
		}
		VERTEX += (vec4(w, 0.0) * MODEL_MATRIX).xyz / s2;
	}
}

void fragment() {
	vec3 flat_n = cross(dFdx(VERTEX), dFdy(VERTEX));  // 판의 진짜 방향(부드럽게 만든 NORMAL 이 아니다)
	float h = hash12(FRAGCOORD.xy);
	float dd = v_dist + (h - 0.5) * lod_fade;
	float far = v_inst.a > 0.0 ? min(lod_out, v_inst.a * 100.0) : lod_out;
	if (dd < lod_in || dd >= far) discard;
	// 카메라 코앞의 잎은 가까울수록 성기게 지워 화면을 가리지 않게 한다(그림자에는 그대로)
	if (!IN_SHADOW_PASS && hash12(FRAGCOORD.xy + vec2(41.0, 17.0)) > sight_keep(VERTEX, VIEW_MATRIX, INV_VIEW_MATRIX, 0.8, 2.3)) discard;
	// 잎 판을 옆에서 비스듬히 보면 잎이 눌려 초록 창처럼 솟는다. 멀리서는 누운 판을 성기게 지운다(그림자에는 그대로, m70)
	if (!IN_SHADOW_PASS && v_dist > 7.0 && lie_flat < 0.5) {
		float facing = abs(dot(flat_n, normalize(VERTEX))) / max(length(flat_n), 1.0e-12);
		if (hash12(FRAGCOORD.yx + vec2(7.0, 29.0)) > mix(1.0, smoothstep(0.10, 0.34, facing), smoothstep(7.0, 14.0, v_dist))) discard;
	}
	vec4 t = texture(albedo_tex, UV);
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = cut;
	// 개체별: 따뜻한 쪽과 찬 쪽, 밝기
	vec3 var_c = mix(vec3(1.09, 1.01, 0.82), vec3(0.88, 0.98, 1.06), v_inst.r) * mix(0.86, 1.13, v_inst.g);
	vec3 col = t.rgb * tint * var_c * gain;
	col *= mix(1.0, COLOR.a, ao_strength) * (1.0 + 0.28 * v_press);  // 누운 잎은 하늘을 더 받아 조금 밝다
	ALBEDO = col;
	ROUGHNESS = 0.72;
	// 가려진 안쪽 잎은 하늘을 되비치지 않는다. 먼 잎 판은 해를 마주 보면 판째 하얗게 떠서, 잎 방향이 제각각인 진짜 숲처럼 윤기를 없앤다(m61)
	SPECULAR = mix(0.22, 0.0, smoothstep(6.0, 36.0, v_dist)) * COLOR.a * COLOR.a;
	AO = mix(1.0, COLOR.a, 0.6);
	BACKLIGHT = col * translucency * vec3(1.15, 1.25, 0.65);
	if (!FRONT_FACING) NORMAL = -NORMAL;   // 부드러운 노멀은 양면에서 같은 쪽을 본다
}
