// 식생 셰이더가 함께 쓰는 바람, 거리 전환, 색 변화.
global uniform vec2 grove_wind_dir;
global uniform float grove_wind;
global uniform vec4 sight_to;   // 사람의 가슴(세계 자리), w 가 1 이면 켬. player/camera_zoom.gd 가 프레임마다 적는다

uniform float lod_in = 0.0;
uniform float lod_out = 10000.0;
uniform float lod_fade = 3.0;

varying flat vec4 v_inst;     // 색, 밝기, 젖음, 끝거리/100
varying flat float v_dist;

float hash12(vec2 p) {
	// 시간에 따라 어긋나게 해 TAA 가 거리 디더의 점무늬를 풀게 한다. 두 LOD 는 같은 값을 쓴다
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))) + fract(TIME * 41.37));
}

// 카메라 코앞의 잎과 가지는 성기게, 카메라와 사람 사이를 가로막은 것은 사람 둘레만 더 성기게 지운다. 남길 몫 0~1
float sight_keep(vec3 at, mat4 view_m, mat4 inv_view, float from_m, float to_m) {
	float keep = smoothstep(from_m, to_m, length(at));
	if (sight_to.w < 0.5) return keep;
	vec3 to = (view_m * vec4(sight_to.xyz, 1.0)).xyz;
	float reach = length(to);
	float along = dot(at, to) / max(reach, 0.01);
	if (along > reach - 0.6) return keep;
	float off = length(at - to / reach * along) / (0.15 + 0.95 * along / reach);
	float low = 1.0 - smoothstep(-0.75, -0.35, (inv_view * vec4(at, 1.0)).y - sight_to.y);   // 허리 아래의 풀은 그대로 둔다
	return min(keep, max(max(smoothstep(0.45, 1.0, off), low), 0.06));
}

// 줄기(높이), 가지(flex), 잎(flutter) 세 단계. 결과는 세계 좌표 이동량.
vec3 wind_offset(vec3 world_origin, float local_y, float flex, float flutter, float phase, float t) {
	vec2 d = normalize(grove_wind_dir + vec2(1e-4, 0.0));
	float wave = dot(world_origin.xz, d) * 0.11 - t * 1.1;
	float gust = 0.6 + 0.4 * sin(wave) * sin(wave * 0.37 + 1.7);
	float h = max(local_y, 0.0) / 13.0;
	float trunk = h * h * 0.16 * (gust + 0.35 * sin(t * 0.9 + world_origin.x));
	float branch = flex * flex * 0.055 * sin(t * 2.1 + phase * 6.283 + world_origin.z) * gust;
	float leaf = flutter * 0.012 * sin(t * 6.3 + phase * 31.0 + local_y * 7.0);
	vec3 off = vec3(d.x, 0.0, d.y) * (trunk + branch * 0.6) + vec3(0.0, branch * 0.5 + leaf, 0.0) + vec3(-d.y, 0.0, d.x) * leaf * 0.7;
	return off * grove_wind;
}
