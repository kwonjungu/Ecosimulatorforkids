shader_type spatial;
// 동네(우포 등) 지도 밖의 먼 땅. 걸어갈 수 없고 멀리서만 본다: 들은 논 배미와 두렁, 언덕은 나무 머리 얼룩, 이어지는 물은 물
// COLOR.r = 숲의 몫, COLOR.g = 자리마다의 밝기(0.5가 보통), COLOR.b = 물
uniform float water_y = 9.5;
uniform vec2 parcel = vec2(100.0, 32.0);  // 논 한 배미(m)
varying vec3 v_at;
varying float v_up;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

float lumps(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	v_at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_up = NORMAL.y;
}

void fragment() {
	vec2 at = v_at.xz;
	float px = max(length(dFdx(at)), length(dFdy(at)));  // 화면 한 점이 덮는 길이(m)
	float stand = lumps(at * 0.033 + 17.0);
	float wide = lumps(at * 0.006 + 5.0);
	// 숲: 나무 머리(8m)는 가까울 때만, 숲 덩이(30m)는 멀리까지. 빛깔은 먼 나무 그림(far_trees.res)의 평균에 맞춘다
	float crown = mix(0.5, lumps(at * 0.125), 1.0 - smoothstep(4.0, 12.0, px));
	float tone = crown * 0.5 + stand * 0.5;
	vec3 wood = mix(vec3(0.020, 0.028, 0.009), vec3(0.066, 0.078, 0.022), smoothstep(0.22, 0.78, tone)) * (0.85 + 0.30 * wide);
	// 가까이서는 나무 사이로 숲 바닥(마른 잎과 그늘)이 보인다
	wood = mix(wood, vec3(0.030, 0.027, 0.013) * (0.7 + 0.6 * tone), 1.0 - smoothstep(0.8, 3.0, px));
	// 들: 비스듬히 놓인 논 배미. 익은 정도가 배미마다 다르고, 열에 하나쯤은 벤 논이다
	vec2 q = mat2(vec2(0.94, 0.34), vec2(-0.34, 0.94)) * at / parcel;
	vec2 cell = floor(q);
	float pick = hash(cell + 3.0);
	vec3 rice = mix(vec3(0.215, 0.190, 0.062), vec3(0.335, 0.235, 0.078), smoothstep(0.1, 0.8, pick));
	rice = mix(rice, vec3(0.205, 0.165, 0.100), step(0.88, pick));
	float sharp = 1.0 - smoothstep(6.0, 26.0, px);
	vec3 field = mix(vec3(0.270, 0.208, 0.074), rice, sharp);
	// 두렁과 농로: 화면 한 점보다 가늘면 그만큼 옅게
	vec2 edge = min(fract(q), 1.0 - fract(q)) * parcel;
	float bank = max((1.0 - smoothstep(0.8, 0.8 + max(px, 0.5), edge.y)) * min(1.6 / max(px, 1.6), 1.0), (1.0 - smoothstep(2.0, 2.0 + max(px, 0.5), edge.x)) * min(4.0 / max(px, 4.0), 1.0));
	field = mix(field, vec3(0.085, 0.100, 0.034), bank * 0.75);
	field *= 0.88 + 0.24 * wide;
	// 논은 물을 대야 하니 평평한 곳에만 있다. 나무 없는 산자락은 마른 풀과 덤불이다
	float tilt = sqrt(max(1.0 - v_up * v_up, 0.0)) / max(v_up, 0.05);
	float scrub = mix(0.5, lumps(at * 0.16 + 3.0), 1.0 - smoothstep(3.0, 9.0, px)) * 0.5 + stand * 0.5;
	vec3 foot = mix(vec3(0.046, 0.058, 0.018), vec3(0.128, 0.126, 0.046), smoothstep(0.25, 0.75, scrub));
	field = mix(field, foot, smoothstep(0.02, 0.06, tilt));
	vec3 land = mix(field, wood, smoothstep(0.25, 0.60, COLOR.r + (stand - 0.5) * 0.35)) * (0.90 + 0.20 * COLOR.g);
	// 물은 물낯 높이에서만: 꼭짓점 사이가 멀어 빛깔만 섞으면 물이 비탈을 타고 오른다
	float water = smoothstep(0.02, 0.10, COLOR.b) * (1.0 - smoothstep(0.05, 0.30, v_at.y - water_y));
	ALBEDO = mix(land, vec3(0.020, 0.028, 0.030), water);
	ROUGHNESS = mix(1.0, 0.12, water);
	SPECULAR = 0.5 * water;
}
