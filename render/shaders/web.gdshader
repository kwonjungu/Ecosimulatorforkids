// 무당거미줄(t75): 1화소 선을 옅게. 해를 등지고 볼 때만 살짝 반짝이고, 아침 이슬이 맺히면 조금 더
shader_type spatial;
render_mode cull_disabled, depth_draw_never, specular_disabled;

uniform float dew = 0.0;

void fragment() {
	ALBEDO = vec3(0.55, 0.57, 0.6);
	ALPHA = (0.07 + 0.10 * dew) * mix(0.8, 1.6, step(0.95, COLOR.r));
}

void light() {
	float back = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 8.0);  // 해가 줄 너머에 있을 때
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION / PI * (0.35 + back * (4.0 + 3.0 * dew));
}
