shader_type sky;

uniform sampler2D sky_tex_a : source_color, filter_linear, hint_default_black;
uniform sampler2D sky_tex_b : source_color, filter_linear, hint_default_black;
uniform sampler2D sky_tex_overcast : source_color, filter_linear, hint_default_black;
uniform float blend : hint_range(0.0, 1.0) = 0.0;
uniform float overcast_blend : hint_range(0.0, 1.0) = 0.0;
uniform float use_textures : hint_range(0.0, 1.0) = 0.0;
uniform vec3 sun_direction = vec3(0.0, 0.94, 0.33);
uniform float sun_intensity : hint_range(0.0, 20.0) = 1.0;
uniform vec3 sun_disk_color : source_color = vec3(1.0, 0.95, 0.85);
uniform float sun_disk_size : hint_range(0.005, 0.1) = 0.010;
uniform float exposure : hint_range(0.1, 4.0) = 1.0;
uniform vec3 fallback_top_a : source_color = vec3(0.18, 0.45, 0.82);
uniform vec3 fallback_horizon_a : source_color = vec3(0.68, 0.80, 0.94);
uniform vec3 fallback_top_b : source_color = vec3(0.18, 0.45, 0.82);
uniform vec3 fallback_horizon_b : source_color = vec3(0.68, 0.80, 0.94);
uniform sampler2D cloud_noise_tex : repeat_enable, filter_linear_mipmap, hint_default_black;
uniform float time_sec = 0.0;
uniform vec2 wind_dir = vec2(1.0, 0.25);
uniform float wind_strength : hint_range(0.0, 1.5) = 0.25;
uniform vec3 moon_direction = vec3(0.0, -0.94, -0.33);
uniform float moon_intensity : hint_range(0.0, 5.0) = 0.0;
uniform vec3 moon_disk_color : source_color = vec3(0.76, 0.84, 0.98);
uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.48;

float hash3(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}
uniform float minute_of_day = 0.0;
uniform vec2 cloud_offset = vec2(0.0, 0.0);

vec3 gradient_color(vec3 base, float height, float alignment, float elevation, float cover, float detail, float haze) {
	return base + (1.0 - smoothstep(0.2, 0.75, haze)) * (1.0 - smoothstep(0.28, 0.48, elevation)) * smoothstep(-0.32, -0.25, elevation) * (vec3(1.00, 0.18, 0.04) * (1.0 - smoothstep(0.10, 0.55, height)) * smoothstep(-0.12, 0.02, elevation) * (1.0 - smoothstep(0.10, 0.40, elevation)) * (1.0 - haze * 0.25) + vec3(2.00, 0.55, 0.10) * pow(max(alignment, 0.0), 2.5) * (1.0 - smoothstep(0.08, 0.40, height)) * smoothstep(-0.12, 0.02, elevation) * (1.0 - smoothstep(0.10, 0.40, elevation)) + vec3(0.03, 0.28, 1.05) * smoothstep(0.30, 0.85, height) * smoothstep(-0.24, -0.06, elevation) + vec3(0.02, 0.10, 0.95) * smoothstep(-0.28, -0.18, elevation) * (1.0 - smoothstep(-0.12, 0.02, elevation)) * (1.0 - smoothstep(0.08, 0.45, height)) + vec3(0.95, 0.36, 0.09) * cover * (1.0 - 0.65 * detail) * (1.0 - smoothstep(0.12, 0.65, height)) * smoothstep(-0.12, 0.02, elevation) * (1.0 - smoothstep(0.10, 0.40, elevation)) * (1.0 - haze));
}

// 해가 진 뒤: 노을빛은 지평선 위 좁은 띠에만 남고 위는 짙은 파랑이다. 해가 떠 있으면 그대로다
vec3 dusk_blue(vec3 base, float height, float elevation, float cover, float haze) {
	return mix(base, mix(vec3(0.075, 0.17, 0.55), vec3(0.010, 0.040, 0.28), smoothstep(0.15, 0.80, height)) * mix(0.12, 1.0, smoothstep(-0.30, -0.06, elevation)), (1.0 - smoothstep(-0.055, 0.02, elevation)) * smoothstep(0.025, 0.24, height) * (1.0 - 0.45 * cover) * (1.0 - smoothstep(0.2, 0.75, haze)) * 0.92);
}

// 해가 진 뒤의 맑은 지평선: 해 쪽(toward 1)만 살구색과 붉은 띠, 반대쪽은 짙은 푸른 띠(땅 그림자) 위에 옅은 분홍이 잠깐 있다가 푸른 밤이 된다.
// 해가 떠 있거나 흐리면 그대로다
vec3 dusk_warm(vec3 base, float height, float elevation, float toward, float cover, float haze) {
	vec3 sunny = mix(vec3(0.76, 0.37, 0.15), vec3(0.50, 0.33, 0.30), smoothstep(0.0, 0.13, height)) * mix(0.09, 1.0, smoothstep(-0.30, -0.04, elevation));
	float pink = smoothstep(0.015, 0.06, height) * (1.0 - smoothstep(0.09, 0.19, height)) * smoothstep(-0.11, -0.03, elevation);
	vec3 away = mix(vec3(0.10, 0.13, 0.22) * mix(0.25, 1.0, smoothstep(-0.30, -0.02, elevation)), vec3(0.38, 0.26, 0.31), pink);
	float set_in = (1.0 - smoothstep(-0.03, 0.02, elevation)) * (1.0 - smoothstep(0.2, 0.75, haze)) * (1.0 - 0.4 * cover);
	float sun_w = set_in * smoothstep(-0.45, -0.30, elevation) * (1.0 - smoothstep(0.08, 0.34, height)) * 0.85;
	float away_w = set_in * smoothstep(-0.70, -0.50, elevation) * (1.0 - smoothstep(0.10, 0.40, height)) * 0.92;
	return mix(base, mix(away, sunny, toward), mix(away_w, sun_w, toward));
}

vec2 sky_uv(vec3 dir) {
	float u = fract(atan(dir.z, dir.x) / 6.28318530718 + 1.0);
	float v = acos(clamp(dir.y, -1.0, 1.0)) / 3.14159265359;
	return vec2(u, v);
}

float cloud_layer(vec2 uv, vec2 offset, float scale) {
	vec2 p = uv * scale + offset;
	vec4 n = texture(cloud_noise_tex, p);
	return n.r * 0.6 + n.g * 0.4;
}

float star_field(vec3 dir) {
	float star_minutes = minute_of_day - 1440.0 * floor(minute_of_day / 1440.0);
	float star_cos = cos(star_minutes * 0.004363323129985824);
	float star_sin = sin(star_minutes * 0.004363323129985824);
	float star_dot = 0.8 * dir.y - 0.6 * dir.z;
	vec3 rotated_dir = vec3(dir.x * star_cos + (0.8 * dir.z + 0.6 * dir.y) * star_sin, dir.y * star_cos - 0.6 * dir.x * star_sin + 0.8 * star_dot * (1.0 - star_cos), dir.z * star_cos - 0.8 * dir.x * star_sin - 0.6 * star_dot * (1.0 - star_cos));
	vec3 scaled = rotated_dir * 90.0;
	vec3 cell = floor(scaled);
	float existence = hash3(cell);
	if (existence < 0.985) {
		return 0.0;
	}
	vec3 star_pos = vec3(
		0.28 + 0.44 * hash3(cell + vec3(1.7, 0.0, 0.0)),
		0.28 + 0.44 * hash3(cell + vec3(0.0, 2.3, 0.0)),
		0.28 + 0.44 * hash3(cell + vec3(0.0, 0.0, 3.1))
	);
	vec3 offset = fract(scaled) - star_pos;
	offset = abs(offset);  // 별은 반지름 0.28 안쪽에만 둔다. 반대편 거리로 감싸면 빈 이웃 칸에 잘린 조각이 생긴다
	float dist = length(offset);
	float falloff = exp(-dist * dist * 50.0);
	float radius_gate = 1.0 - smoothstep(0.10, 0.28, dist);
	float brightness = 0.4 + 0.6 * hash3(cell + vec3(4.1, 5.7, 6.3));
	return falloff * radius_gate * brightness;
}

// 해를 등진 쪽이 어두운 달. 해 방향으로 빛을 받으므로 위상이 저절로 생긴다
vec4 moon_face(vec3 dir, float radius) {
	vec3 side = normalize(cross(moon_direction, vec3(0.0, 0.0, 1.0)));
	vec3 up = cross(side, moon_direction);
	vec2 q = vec2(dot(dir, side), dot(dir, up)) / radius;
	float r2 = dot(q, q);
	float edge = (1.0 - smoothstep(0.88, 1.04, r2)) * step(0.0, dot(dir, moon_direction));
	vec3 normal = side * q.x + up * q.y - moon_direction * sqrt(max(1.0 - r2, 0.0));
	float lit = smoothstep(-0.06, 0.22, dot(normal, sun_direction));
	float maria = textureLod(cloud_noise_tex, q * 0.19 + vec2(0.37, 0.61), 0.0).r;
	vec3 face = moon_disk_color * (0.62 + 0.50 * smoothstep(0.35, 0.70, maria));
	return vec4(face * mix(0.035, 1.0, lit), edge * mix(0.35, 1.0, lit));
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	vec2 tex_uv = sky_uv(dir);
	float t = clamp(dir.y * 0.5 + 0.5, 0.0, 1.0);
	float k = pow(t, 1.4);
	vec3 top = mix(fallback_top_a, fallback_top_b, blend);
	vec3 hor = mix(fallback_horizon_a, fallback_horizon_b, blend);
	vec3 col = mix(hor, top, k);
	// 흐린 하늘 사진과 회색은 낮 밝기라 해가 진 뒤에는 구름층(deck_col)만큼 어둡게 한다. 해가 떠 있으면 1.0이다
	// 흐림, 안개, 비의 구름층은 밤에 맑은 밤 하늘(선형 0.006)보다 어둡다. 0.14 그대로면 11배 밝다
	float night_dim = mix(mix(0.14, 0.008, smoothstep(0.0, 0.35, overcast_blend)), 1.0, smoothstep(-0.30, 0.0, sun_direction.y));
	if (use_textures > 0.5) {
		vec3 tex_col = mix(texture(sky_tex_a, tex_uv).rgb, texture(sky_tex_b, tex_uv).rgb, blend);
		tex_col = mix(tex_col, texture(sky_tex_overcast, tex_uv).rgb * night_dim, overcast_blend);
		col = tex_col;
	} else {
		col = mix(col, vec3(0.55, 0.57, 0.61) * night_dim, overcast_blend * 0.85);
	}
	// 구름은 머리 위의 평평한 층에 둔다: 천정에서 뭉치지 않고 지평선으로 갈수록 작아진다
	float up_y = max(dir.y, 0.0);
	vec2 uv = -dir.xz / (up_y + 0.16) * 0.12;
	vec2 wind_offset = cloud_offset;
	vec2 high_plane = -dir.xz / (up_y + 0.40);
	vec2 high_uv = vec2(high_plane.x * 0.87 - high_plane.y * 0.50, high_plane.x * 0.50 + high_plane.y * 0.87) * 0.34;
	// 낮은 뭉게구름: 넓은 무리 무늬(알파)와 덩이 무늬가 있고 없음을 정하고, 잔 덩이(puff)는 가장자리만 깎는다
	vec4 mass = texture(cloud_noise_tex, uv * 1.25 + wind_offset);
	vec2 puff_uv = uv * 5.0 + wind_offset * 1.35 + vec2(time_sec * 0.0021, -time_sec * 0.0013);
	vec4 fine = texture(cloud_noise_tex, puff_uv);  // t120: 남는 줄(r, g)을 잔결로 쓴다
	float puff = fine.b;
	float body = 0.5 + (mass.r * 0.6 + mass.g * 0.4 - 0.5) * 1.35 + (mass.a - 0.5) * 0.9;
	float edge_at = 0.80 - cloud_coverage * 0.60;
	float rim_band = 1.0 - smoothstep(edge_at + 0.08, edge_at + 0.24, body);
	float cloud = clamp(body + (puff - 0.62) * 0.34 * rim_band, 0.0, 1.0);
	// 해가 낮으면 가장자리를 더 풀어 오려 붙인 듯 보이지 않게 한다
	float low_sun = 1.0 - smoothstep(0.10, 0.36, sun_direction.y);
	float soft = mix(0.09, 0.17, smoothstep(0.30, 0.70, mass.g)) * (1.0 + low_sun * 0.9);
	float cover = smoothstep(edge_at + 0.05 - soft * 0.5, edge_at + 0.05 + soft * 0.5, cloud);
	cover *= smoothstep(0.015, 0.13, dir.y);
	// 해 쪽과 머리 위쪽으로 한 걸음 옆의 두께를 읽는다. 그쪽이 얇으면 밝은 윗면, 두꺼우면 어두운 밑면이다
	vec2 sun_plane = -sun_direction.xz / (max(sun_direction.y, 0.0) + 0.16) * 0.12;
	vec2 to_sun = sun_plane - uv;
	vec2 step_dir = to_sun / max(length(to_sun), 0.001) * 0.6 - uv / max(length(uv), 0.001) * 0.8;
	vec4 beside = texture(cloud_noise_tex, (uv + step_dir / max(length(step_dir), 0.001) * 0.022) * 1.25 + wind_offset);
	float toward = 0.5 + (beside.r * 0.6 + beside.g * 0.4 - 0.5) * 1.35 + (beside.a - 0.5) * 0.9;
	float core = smoothstep(edge_at + 0.08, edge_at + 0.34, cloud);
	float c2 = clamp(0.60 + (body - toward) * 5.5 + (puff - 0.6) * 0.45 - core * 0.34, 0.0, 1.0);
	// t120: 맑은 날의 뭉게구름. 흐린 날은 위의 값 그대로다(fair = 0). 그림은 더 읽지 않는다
	float fair = 1.0 - smoothstep(0.10, 0.45, overcast_blend);
	if (fair > 0.0) {
		float base = clamp((toward - body) * 7.0, 0.0, 1.0);  // 해·머리 위쪽이 더 두꺼우면 밑면
		float near_enough = smoothstep(0.04, 0.30, up_y);  // 먼 구름의 잔결은 지글거린다
		float lump = puff - 0.55;  // 둥근 알갱이: 꽃양배추 머리
		float grain = fine.r - fine.g;  // 더 잔 결
		float band = smoothstep(edge_at - 0.02, edge_at + 0.07, cloud) * (1.0 - smoothstep(edge_at + 0.12, edge_at + 0.32, cloud));  // 빈 하늘에 새 조각은 만들지 않는다
		float shaped = cloud + (lump * 0.24 + grain * 0.18) * near_enough * band * (1.0 - base * 0.8);
		float open_soft = mix(0.11, 0.26, base) * (1.0 + low_sun * 0.9);
		float shaped_cover = smoothstep(edge_at + 0.05 - open_soft * 0.5, edge_at + 0.05 + open_soft * 0.5, shaped);
		shaped_cover *= mix(0.55, 1.0, smoothstep(edge_at + 0.02, edge_at + 0.24, shaped));  // 끝은 얇아 비친다
		shaped_cover *= smoothstep(0.015, 0.16, dir.y);
		// 밝기는 끊기지 않는 기울기: 해 쪽 두께 차, 속 두께, 알갱이와 잔결, 밑면
		float tone = 0.68 + (body - toward) * 2.2 + (lump * 0.55 + grain * 0.75) * near_enough - core * 0.30 - base * 0.25;
		cover = mix(cover, shaped_cover, fair);
		c2 = mix(c2, clamp(tone, 0.0, 1.0), fair);
		core = mix(core, smoothstep(edge_at + 0.08, edge_at + 0.40, shaped), fair);
	}
	// 높은 새털구름: 결을 다른 무늬로 비틀어 줄무늬가 되풀이되지 않게 한다
	float warp = texture(cloud_noise_tex, high_uv * 0.55 + wind_offset * 0.6 + vec2(0.13, 0.71)).g;
	vec2 wisp_uv = vec2(high_uv.x * 0.60, high_uv.y * 3.4) + vec2(warp * 0.30, warp * 0.22);
	float wisp = cloud_layer(wisp_uv, wind_offset * 1.7 + vec2(time_sec * 0.0009, 0.17), 1.0);
	float cirrus = smoothstep(0.46, 0.86, wisp) * smoothstep(0.42, 0.72, warp) * smoothstep(0.03, 0.22, dir.y) * (1.0 - overcast_blend);
	float sun_dot = dot(dir, sun_direction);
	float sun_near = max(sun_dot, 0.0);
	float daylight = smoothstep(-0.15, 0.1, sun_direction.y);
	float golden = smoothstep(-0.19, -0.05, sun_direction.y) * (1.0 - smoothstep(0.10, 0.36, sun_direction.y)) * (1.0 - overcast_blend);
	vec3 behind = col;
	vec3 cirrus_col = mix(vec3(0.07, 0.09, 0.15), vec3(0.93, 0.95, 0.99), daylight);
	cirrus_col = mix(cirrus_col, mix(vec3(0.80, 0.30, 0.36), vec3(1.25, 0.55, 0.18), pow(sun_near, 3.0)), golden);
	col = mix(col, cirrus_col, cirrus * 0.42);
	if (dir.y > -0.05) {
		float cloud_night = 1.0 - smoothstep(-0.15, 0.1, sun_direction.y);
		vec3 cloud_col = mix(vec3(0.65, 0.68, 0.75), vec3(0.95, 0.95, 1.0), c2);
		cloud_col += vec3(1.0, 0.85, 0.6) * pow(max(dot(dir, sun_direction), 0.0), 8.0) * 0.3 * sun_intensity;
		vec3 night_col = mix(vec3(0.05, 0.07, 0.12), vec3(0.12, 0.15, 0.22), c2);
		cloud_col = mix(cloud_col, night_col, cloud_night);
		col = mix(col, cloud_col, cover * mix(0.65, 0.45, cloud_night) * (1.0 - overcast_blend * 0.2));
		col = mix(col, vec3(0.55, 0.57, 0.61), overcast_blend * cover * 0.5);
	}
	// 위 블록의 흐린 구름 회색도 밤에는 night_dim만큼만 남긴다. 낮에는 0이다
	col -= vec3(0.55, 0.57, 0.61) * (1.0 - night_dim) * overcast_blend * cover * 0.5;
	// 덮인 밤에는 뭉게구름의 밤빛(0.05~0.15)이 구름층 밑으로 비쳐 하늘을 띄운다. 그만큼 걷는다
	float murk = smoothstep(0.35, 0.7, overcast_blend) * (1.0 - daylight);
	col = mix(col, behind, murk);
	// 두꺼운 속은 뒤 하늘을 가린다. 밑면은 푸른 회색, 노을 때는 해 쪽이 주황, 반대쪽이 보랏빛
	float solid = cover * core * (1.0 - overcast_blend);
	vec3 shade_col = mix(vec3(0.045, 0.06, 0.10), vec3(0.40, 0.48, 0.64), daylight);
	shade_col = mix(shade_col, vec3(0.21, 0.10, 0.23), golden);
	vec3 lit_col = mix(vec3(0.11, 0.14, 0.21), vec3(1.00, 0.97, 0.93), daylight);
	lit_col = mix(lit_col, mix(vec3(0.80, 0.27, 0.26), vec3(1.35, 0.52, 0.12), pow(sun_near, 2.0)), golden);
	vec3 body_col = mix(shade_col, lit_col, c2);
	col = mix(col, body_col, clamp(cover * golden * 0.88 + solid * 0.62, 0.0, 1.0) * (1.0 - murk));
	col = mix(col, col * mix(vec3(0.74, 0.78, 0.86), vec3(0.72, 0.55, 0.72), golden), cover * (1.0 - c2) * max(daylight, golden) * (1.0 - overcast_blend));
	// AgX는 1.0을 회색으로 누르므로 낮의 햇빛 받은 쪽만 2배 남짓까지 올린다. 밑면과 노을, 밤은 그대로
	float sunlit_gain = 1.4;
	col *= 1.0 + sunlit_gain * cover * smoothstep(0.35, 0.90, c2) * daylight * (1.0 - golden) * min(1.0 - overcast_blend, 0.40 - overcast_blend / 7.0);  // t120: 흰 곳에도 속결이 남게. t123: 흐려질수록 밝아지지 않는다(0과 0.7 위는 그대로)
	// 해 둘레의 얇은 가장자리가 빛난다
	float rim = cover * (1.0 - core) * pow(sun_near, 14.0) * daylight * (1.0 - overcast_blend);
	col += mix(vec3(1.0, 0.93, 0.80), vec3(1.0, 0.55, 0.20), golden) * rim * 0.85;
	// 흐린 날: 하늘을 덮은 층에도 두께 차이가 있다
	float deck = texture(cloud_noise_tex, uv * 0.9 + wind_offset * 1.2 + vec2(0.57, 0.23)).g;
	float deck_tone = smoothstep(0.26, 0.74, deck * 0.55 + cloud * 0.45);
	vec3 deck_col = mix(vec3(0.40, 0.44, 0.52), vec3(0.76, 0.78, 0.82), deck_tone) * night_dim;
	col = mix(col, deck_col, smoothstep(0.4, 0.8, overcast_blend) * smoothstep(0.0, 0.16, dir.y) * 0.92);
	// 먼 구름은 지평선 공기에 묻힌다
	col = mix(col, behind, exp(-up_y * 11.0));
	float veil = max(cover * mix(0.80, 1.0, overcast_blend), cirrus * 0.35);
	col = gradient_color(col, dir.y, sun_dot, sun_direction.y, cover, c2, overcast_blend);
	col = dusk_blue(col, dir.y, sun_direction.y, veil, overcast_blend);
	float toward_sun = smoothstep(-0.2, 0.8, dot(normalize(dir.xz + vec2(0.00001, 0.0)), normalize(sun_direction.xz + vec2(0.00001, 0.0))));
	col = dusk_warm(col, dir.y, sun_direction.y, toward_sun, veil, overcast_blend);
	// 해: 또렷한 원반. 낮게 뜨면 주황빛이고 지평선 아래는 가려진다
	float sun_size = sun_disk_size;
	float disk = smoothstep(cos(sun_size + 0.0025), cos(sun_size - 0.0025), sun_dot);
	vec3 disk_col = mix(vec3(1.0, 0.34, 0.05), sun_disk_color, smoothstep(0.02, 0.35, sun_direction.y));
	float sun_seen = smoothstep(-0.05, 0.01, sun_direction.y) * smoothstep(-0.004, 0.004, dir.y) * (1.0 - veil * 0.92) * (1.0 - smoothstep(0.2, 0.75, overcast_blend) * 0.95);
	float limb = mix(0.72, 1.0, smoothstep(cos(sun_size), 1.0, sun_dot));
	col = mix(col, disk_col * limb * mix(10.0, 6.0, smoothstep(0.02, 0.4, sun_direction.y)), disk * sun_seen);
	col += disk_col * pow(sun_near, 900.0) * sun_seen * mix(0.25, 0.55, clamp(sun_intensity / 3.0, 0.0, 1.0));
	col += disk_col * pow(sun_near, 24.0) * sun_seen * 0.10;
	// 작아진 원반 바로 둘레의 눈부심
	col += disk_col * pow(sun_near, 3000.0) * sun_seen * mix(4.0, 1.6, smoothstep(0.02, 0.35, sun_direction.y));
	float moon_dot = dot(dir, moon_direction);
	float moon_seen = smoothstep(-0.004, 0.004, dir.y) * (1.0 - veil * 0.94) * (1.0 - smoothstep(0.2, 0.75, overcast_blend) * 0.95);
	// 삭의 달은 해와 같은 자리다. 어두운 원반이 해를 덮어 깎지 않게 해 곁에서는 지운다
	moon_seen *= smoothstep(0.01, 0.03, 1.0 - dot(sun_direction, moon_direction));
	vec4 moon = moon_face(dir, 0.014);
	// 별은 어두운 쪽까지 원반 전체(0.014)가 가린다. moon.a 는 어두운 쪽에서 0.35 라 별이 뚫었다
	float moon_edge = smoothstep(cos(0.0145), cos(0.0135), moon_dot);
	col = mix(col, moon.rgb, moon.a * moon_seen * mix(1.0, 0.55, daylight));
	col += moon_disk_color * (pow(max(moon_dot, 0.0), 900.0) * 0.10 + pow(max(moon_dot, 0.0), 40.0) * 0.035) * moon_intensity * moon_seen * (1.0 - moon.a);
	float night = clamp(-sun_direction.y * 1.6 + 0.35, 0.0, 1.0);
	if (night > 0.05 && dir.y > -0.1 && !AT_CUBEMAP_PASS) {
		float stars = star_field(dir);
		stars *= smoothstep(-0.004, 0.004, dir.y);  // 먼 바다가 비운 틈으로 수평선 아래 별이 비쳤다
		col += vec3(1.0, 1.0, 1.0) * stars * night * (1.0 - smoothstep(0.2, 0.7, overcast_blend)) * (1.0 - veil) * (1.0 - moon_edge) * 0.9;
	}
	COLOR = vec3(col * exposure);
}
