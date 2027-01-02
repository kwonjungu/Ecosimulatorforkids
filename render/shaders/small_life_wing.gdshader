// 작은 생물의 날개와 다리(t59b). UV 구운 그림, UV2: 부위, 뿌리->끝. INSTANCE_CUSTOM: 동작, 진행도, 세기, 씨앗
shader_type spatial;
render_mode cull_disabled, depth_draw_never;  // 날개: 위 셰이더와 vertex 가 같다

uniform int form = 0;          // 0 새, 1 잠자리, 2 메뚜기
uniform vec3 wing_root;        // 왼날개 뿌리(x 는 왼쪽이 +)
uniform vec3 hip;              // 다리 뿌리
uniform float flap = 75.0;     // 새의 날갯짓 빠르기
uniform float head_bob = 0.0;  // 걸을 때 머리를 내미는 거리(멧비둘기)
uniform float tail_flick = 0.0;  // 꼬리 까딱임(까치)

varying flat int part;
uniform sampler2D albedo : source_color, filter_linear_mipmap;

vec3 rx(vec3 q, float a) { return vec3(q.x, q.y * cos(a) - q.z * sin(a), q.y * sin(a) + q.z * cos(a)); }
vec3 ry(vec3 q, float a) { return vec3(q.x * cos(a) + q.z * sin(a), q.y, -q.x * sin(a) + q.z * cos(a)); }
vec3 rz(vec3 q, float a) { return vec3(q.x * cos(a) - q.y * sin(a), q.x * sin(a) + q.y * cos(a), q.z); }

// 벌레와 청개구리(form 3~6): 3 걷는 벌레와 벌, 4 매달린 거미, 5 가만히 있는 것, 6 사마귀
void bug(inout vec3 v, inout vec3 n, int mode, float t, float phase, int piece, vec2 uv2) {
	bool air = mode == 3;
	if (mode == 5 && (piece == 3 || piece == 4)) {  // 여섯 다리를 셋씩 번갈아
		float side = sign(v.x) * sign(sin(v.z * 900.0) + 0.001);
		v.z += sin(t * TAU * 6.0 + (side > 0.0 ? 0.0 : PI)) * 0.0011 * uv2.y;
	}
	if (piece == 1 || piece == 2) {  // 날개: 날 때만 떨고, 앉으면 등 뒤로 접는다
		float s = piece == 1 ? 1.0 : -1.0;
		vec3 pivot = vec3(s * wing_root.x, wing_root.y, wing_root.z);
		vec3 q = v - pivot;
		q = air ? rz(q, s * sin(TIME * 230.0 + phase) * 0.9) : ry(q, s * 1.35);
		v = pivot + q;
	}
	if (form == 4) {  // 거미는 거미줄에 머리를 아래로 매달린다
		v = hip + rx(v - hip, PI * 0.5);
		n = rx(n, PI * 0.5);
	}
	if (form == 6 && piece == 5) {  // 사마귀가 천천히 고개를 돌린다
		float a = sin(TIME * 0.5 + phase) * 0.9;
		v = vec3(0.0, v.y, wing_root.z) + ry(v - vec3(0.0, v.y, wing_root.z), a);
		n = ry(n, a);
	}
}

void vertex() {
	part = int(UV2.x + 0.5);
	int mode = int(INSTANCE_CUSTOM.x + 0.5);
	float phase = INSTANCE_CUSTOM.w * TAU;
	bool air = mode == 3 || mode == 4;
	if (form >= 3) {
		vec3 v = VERTEX;
		vec3 nn = NORMAL;
		bug(v, nn, mode, INSTANCE_CUSTOM.y, phase, part, UV2);
		VERTEX = v;
		NORMAL = nn;
	} else
	if (part == 1 || part == 2) {  // 편 날개
		float s = part == 1 ? 1.0 : -1.0;
		vec3 pivot = vec3(s * wing_root.x, wing_root.y, wing_root.z);
		vec3 q = VERTEX - pivot;
		vec3 n = NORMAL;
		if (form == 1) {  // 잠자리: 늘 좌우로 곧게 편다
			float a = air ? s * sin(TIME * 190.0 + phase + VERTEX.z * 600.0) * 0.4 : -s * 0.08;
			q = rz(q, a); n = rz(n, a);
		} else if (air) {
			float a = form == 0 ? s * sin(TIME * flap + phase) * 1.0 : s * (0.2 + 0.5 * sin(TIME * 120.0 + phase));
			q = rz(q, a); n = rz(n, a);
		} else {  // 참새, 메뚜기는 앉으면 편 날개를 감춘다
			q = vec3(0.0);
		}
		VERTEX = pivot + q;
		NORMAL = n;
	} else if (part == 7 && form == 0 && air) {  // 날 때는 접은 날개를 몸속으로
		VERTEX = mix(VERTEX, vec3(0.0, wing_root.y - 0.01, VERTEX.z * 0.5), 0.9);
	} else if (part == 3 && air && form == 0) {
		VERTEX.y = mix(VERTEX.y, hip.y, UV2.y * 0.6);
	} else if (part == 4 && air) {  // 뒷다리를 뒤로 뻗는다
		vec3 h = vec3(sign(VERTEX.x) * hip.x, hip.y, hip.z);
		VERTEX = h + rx(VERTEX - h, 0.5 * step(0.1, UV2.y));
	}
	if (form == 0) {
		float t = INSTANCE_CUSTOM.y;
		float body_y = wing_root.y;
		if (mode == 5) {  // 걷기: 두 다리를 번갈아, 머리는 한 박자씩
			if (part == 3) {
				float side = VERTEX.x > 0.0 ? 0.0 : PI;
				VERTEX.z += sin(t * TAU * 2.0 + side) * hip.y * 0.28 * UV2.y;
				VERTEX.y += max(0.0, cos(t * TAU * 2.0 + side)) * hip.y * 0.12 * UV2.y;
			} else if (VERTEX.z > wing_root.y * 0.28 && VERTEX.y > body_y * 0.85) {
				VERTEX.z += head_bob * sin(t * TAU * 4.0);
			}
		}
		if (tail_flick > 0.0 && part == 0 && !air && VERTEX.z < -body_y * 0.45) {  // 가끔 꼬리를 치켜든다
			vec3 root = vec3(0.0, body_y * 0.9, -body_y * 0.45);
			float up = tail_flick * max(0.0, sin(TIME * 7.0 + phase)) * step(0.55, sin(TIME * 1.3 + phase * 2.0));
			VERTEX = root + rx(VERTEX - root, up);
		}
		if (mode == 6) {  // 자맥질: 머리를 물속에 넣고 꽁지를 든다
			vec3 mid = vec3(0.0, body_y * 0.8, 0.0);
			float a = 1.45 * smoothstep(0.0, 0.18, t) * (1.0 - smoothstep(0.82, 1.0, t));
			VERTEX = mid + rx(VERTEX - mid, a);
			NORMAL = rx(NORMAL, a);
		}
		if (mode == 7 && part == 3 && VERTEX.x > 0.0) {  // 한 발로 바닥을 휘젓는다
			VERTEX.x += sin(TIME * 22.0 + phase) * hip.y * 0.07 * UV2.y;
			VERTEX.z += (0.16 + cos(TIME * 22.0 + phase) * 0.07) * hip.y * UV2.y;
		}
	}
	if (form == 0 && mode == 2 && part != 3) {  // 쪼기
		float a = abs(sin(INSTANCE_CUSTOM.y * TAU)) * 0.8;
		VERTEX = hip + rx(VERTEX - hip, a);
		NORMAL = rx(NORMAL, a);
	}
}

void fragment() {  // 잠자리 날개: 맥을 그린 투명 카드
	vec4 c = texture(albedo, UV);
	ALBEDO = c.rgb;
	ALPHA = c.a;
	ROUGHNESS = 0.3;
	if (form == 1) {  // 잠자리: 막은 거의 비치고 날개맥만 짙다. 끝에 붉은 점
		float vein = 1.0 - smoothstep(0.08, 0.28, dot(c.rgb, vec3(0.3, 0.6, 0.1)));
		float dot_ = step(0.82, UV2.y) * step(UV2.y, 0.93);
		ALBEDO = mix(c.rgb, vec3(0.45, 0.04, 0.03), dot_);
		ALPHA = max(mix(0.15, 0.45, vein), dot_ * 0.8) * step(0.02, c.a);
		ROUGHNESS = 0.15;
	}
}
