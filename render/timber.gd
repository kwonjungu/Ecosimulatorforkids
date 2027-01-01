extends RefCounted
# 선착장·습지 데크·전망대의 둥근 기둥(껍질 벗긴 통나무), 널과 같은 나무의 난간·의자, 꼬인 밧줄. 겉 치수는 그대로다.

const DeckWood := preload("res://render/deck_wood.gd")
const SIDES := 12

const LOG_SHADER := """
shader_type spatial;
render_mode cull_back;
uniform sampler2D wood : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D wood_n : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
varying float height;

void vertex() {
	height = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	// 옆면 UV: 둘레(m), 길이(m). 마구리 UV: 원판 안 -1..1. UV2: (마구리인가, 기둥마다의 값)
	float seed = UV2.y;
	bool cap = UV2.x > 0.5;
	vec3 col;
	float rough = 0.85;
	if (cap) {
		float r = length(UV);
		float n = texture(wood, UV * 0.11 + seed).r;
		float ring = smoothstep(0.2, 0.9, 0.5 + 0.5 * sin((r + (n - 0.3) * 0.22) * 38.0));
		col = mix(vec3(0.27, 0.19, 0.11), vec3(0.11, 0.072, 0.042), ring);
		float a = atan(UV.y, UV.x);
		float check = 1.0 - smoothstep(0.015, 0.05, abs(sin((a + seed * 6.0) * 1.5)) * r);
		col *= 1.0 - check * smoothstep(0.1, 0.5, r) * 0.75;
		col = mix(col, vec3(0.12, 0.095, 0.07), smoothstep(0.8, 1.0, r));
		NORMAL_MAP = vec3(0.5, 0.5, 1.0);
	} else {
		float u = UV.x;
		float v = UV.y;
		vec2 at = vec2(v / 1.1 + seed * 7.0, u / 0.9 + seed * 3.0);
		vec4 t = texture(wood, at);
		float blot = texture(wood, vec2(u * 1.7 + seed, v * 0.35 + seed * 5.0)).r;
		col = mix(vec3(0.19, 0.135, 0.085), vec3(0.22, 0.20, 0.17), clamp(blot * 1.8 - 0.25 + fract(seed * 5.3) * 0.4, 0.0, 1.0));
		col *= t.rgb * 2.0 * (0.8 + 0.4 * fract(seed * 11.0));
		// 세로 갈라짐: 길고 구불한 틈 몇 줄
		for (int k = 0; k < 4; k++) {
			float fk = float(k);
			float at_u = hash(vec2(seed * 31.0, fk)) * 0.75;
			float wob = (texture(wood, vec2(v * 0.6 + fk * 0.31 + seed, fk * 0.17)).r - 0.3) * 0.045;
			float run = smoothstep(0.35, 0.65, texture(wood, vec2(v * 0.27 + fk * 0.53 + seed * 2.0, 0.5)).r + hash(vec2(fk, seed)) * 0.5);
			float line = 1.0 - smoothstep(0.001, 0.0065, abs(u - at_u - wob));
			col *= 1.0 - line * run * 0.72;
		}
		// 옹이
		vec2 cell = vec2(floor(u / 0.26), floor(v / 0.55));
		vec2 mid = (cell + vec2(0.25) + 0.5 * vec2(hash(cell + seed), hash(cell.yx + seed * 3.0))) * vec2(0.26, 0.55);
		float d = length((vec2(u, v) - mid) * vec2(1.0, 0.55));
		if (hash(cell + seed * 9.0) > 0.45) {
			col = mix(col, vec3(0.055, 0.034, 0.02), 1.0 - smoothstep(0.012, 0.024, d));
			col *= 1.0 - (1.0 - smoothstep(0.003, 0.008, abs(d - 0.034))) * 0.35;
		}
		NORMAL_MAP = texture(wood_n, at).rgb;
		NORMAL_MAP_DEPTH = 1.1;
		// 물에 잠기는 쪽: 젖은 띠, 이끼, 따개비 (밀물 0.86m)
		float blotch = (blot - 0.3) * 0.5;
		float wet = 1.0 - smoothstep(0.85, 1.1, height + blotch * 0.4);
		col *= mix(1.0, 0.45, wet);
		rough = mix(rough, 0.35, wet);
		float moss = (1.0 - smoothstep(0.75, 1.15, height + blotch)) * smoothstep(0.2, 0.55, texture(wood, vec2(u * 2.3, v * 1.9) + seed).r + 0.12);
		col = mix(col, vec3(0.035, 0.065, 0.016) * (0.7 + t.r), moss * 0.85);
		vec2 bc = floor(vec2(u, v) / 0.035);
		float bd = length(vec2(u, v) - (bc + 0.3 + 0.4 * vec2(hash(bc), hash(bc.yx + 7.0))) * 0.035);
		float barn = step(0.55, hash(bc + seed)) * (1.0 - smoothstep(0.008, 0.013, bd)) * (1.0 - smoothstep(0.55, 0.75, height + blotch));
		col = mix(col, vec3(0.34, 0.33, 0.28) * smoothstep(0.001, 0.006, bd), barn);
		rough = mix(rough, 0.95, max(moss, barn));
	}
	ALBEDO = col;
	ROUGHNESS = clamp(rough, 0.05, 1.0);
	SPECULAR = 0.2;
}
"""

const ROPE_SHADER := """
shader_type spatial;
render_mode cull_back;
uniform sampler2D wood : source_color, repeat_enable, filter_linear_mipmap;

void fragment() {
	// UV: 둘레 0..1, 길이(m). 세 가닥이 꼬여 돈다
	float s = fract(UV.x * 3.0 + UV.y / 0.11);
	float round_ = sin(s * 3.14159);
	float fibre = texture(wood, vec2(UV.x * 2.0 + UV.y * 3.0, UV.y * 17.0)).r;
	ALBEDO = vec3(0.40, 0.29, 0.14) * (0.25 + 0.85 * pow(round_, 0.6)) * (0.75 + 0.8 * fibre);
	ROUGHNESS = 0.95;
	SPECULAR = 0.1;
}
"""

static var _materials := {}


## 널 그림이 없으면 옛 모양 그대로 둔다
static func ready() -> bool:
	return DeckWood.material() != null


static func material(kind: String) -> ShaderMaterial:
	if kind == "sawn":
		return DeckWood.material()
	var wood: Variant = DeckWood.material().get_shader_parameter("wood")
	if not _materials.has(kind):
		var shader := Shader.new()
		shader.code = LOG_SHADER if kind == "log" else ROPE_SHADER
		var mat := ShaderMaterial.new()
		mat.shader = shader
		_materials[kind] = mat
	var made: ShaderMaterial = _materials[kind]
	made.set_shader_parameter("wood", wood)
	if kind == "log":
		made.set_shader_parameter("wood_n", DeckWood.material().get_shader_parameter("wood_n"))
	return made


static func _seed(at: Vector3) -> float:
	return fposmod(sin(at.x * 12.9898 + at.z * 78.233 + at.y * 3.7) * 43758.5453, 1.0)


static func _vertex(surface: SurfaceTool, p: Vector3, normal: Vector3, uv: Vector2, uv2: Vector2) -> void:
	surface.set_normal(normal)
	surface.set_color(Color.WHITE)
	surface.set_uv(uv)
	surface.set_uv2(uv2)
	surface.add_vertex(p)


## a 에서 b 까지의 둥근 막대. caps 면 잘린 마구리를 막는다. from 은 길이 UV 의 시작(밧줄이 이어지게)
static func round_bar(surface: SurfaceTool, a: Vector3, b: Vector3, radius: float, caps: bool, from: float = 0.0) -> void:
	var axis: Vector3 = (b - a).normalized()
	var side: Vector3 = Vector3.RIGHT if absf(axis.y) > 0.9 else Vector3.UP
	var edge: Vector3 = axis.cross(side).normalized()
	var length: float = a.distance_to(b)
	var seed: float = _seed(Vector3(a.x, 0.0, a.z) if caps else Vector3.ZERO)
	var ring: Array[Vector3] = []
	for i: int in SIDES + 1:
		var out: Vector3 = edge.rotated(axis, TAU * float(i % SIDES) / SIDES)
		# 통나무는 반듯한 원이 아니다(반지름 안에서만 들어간다)
		ring.append(out * (1.0 - (0.07 * _seed(Vector3(float(i % SIDES), seed, 0.0)) if caps else 0.0)))
	for i: int in SIDES:
		var u0: float = TAU * radius * float(i) / SIDES if caps else float(i) / SIDES
		var u1: float = TAU * radius * float(i + 1) / SIDES if caps else float(i + 1) / SIDES
		var n0: Vector3 = ring[i].normalized()
		var n1: Vector3 = ring[i + 1].normalized()
		var quad: Array = [[a + ring[i] * radius, n0, Vector2(u0, from)], [a + ring[i + 1] * radius, n1, Vector2(u1, from)],
			[b + ring[i + 1] * radius, n1, Vector2(u1, from + length)], [b + ring[i] * radius, n0, Vector2(u0, from + length)]]
		for k: int in [0, 2, 1, 0, 3, 2]:
			_vertex(surface, quad[k][0], quad[k][1], quad[k][2], Vector2(0.0, seed))
		if not caps:
			continue
		for end: int in 2:
			var at: Vector3 = b if end == 1 else a
			var out: Vector3 = axis if end == 1 else -axis
			var j: int = i if end == 0 else i + 1
			var k2: int = i + 1 if end == 0 else i
			for entry: Array in [[at, Vector2.ZERO], [at + ring[j] * radius, Vector2.from_angle(TAU * float(j) / SIDES)], [at + ring[k2] * radius, Vector2.from_angle(TAU * float(k2) / SIDES)]]:
				_vertex(surface, entry[0], out, entry[1], Vector2(1.0, seed))


## 널과 같은 재질의 각목: 가장 긴 변이 나뭇결 방향. 겉 크기는 box 와 같다
## endless 면 널의 마구리 때와 못이 보이지 않는다(여러 토막으로 이어진 난간)
static func beam(surface: SurfaceTool, center: Vector3, size: Vector3, basis: Basis = Basis.IDENTITY, endless: bool = false) -> void:
	var axes: Array = [basis.x * size.x, basis.y * size.y, basis.z * size.z]
	var long: int = size.max_axis_index()
	var length: float = size[long]
	var seed: float = _seed(center)
	for i: int in 3:
		for sign_x: float in [-1.0, 1.0]:
			var u: Vector3 = axes[(i + 1) % 3] * sign_x
			var v: Vector3 = axes[(i + 2) % 3]
			var a: Vector3 = center + (axes[i] * sign_x - u - v) * 0.5
			var corners: Array = [a, a + u, a + u + v, a + v]
			var normal: Vector3 = u.cross(v).normalized()
			var shade: float = 1.0 if i == 1 and sign_x > 0.0 else 0.8
			for k: int in [0, 2, 1, 0, 3, 2]:
				var rel: Vector3 = (corners[k] as Vector3) - center
				var along: float = rel.dot((axes[long] as Vector3).normalized()) + length * 0.5
				var cross_axis: int = 3 - long - i if i != long else (long + 1) % 3
				var across: float = rel.dot((axes[cross_axis] as Vector3).normalized()) + size[cross_axis] * 0.5
				surface.set_normal(normal)
				surface.set_color(Color(shade, shade, shade))
				surface.set_uv(Vector2(along + (1.0 if endless else 0.0), 0.01 + pingpong(across, 0.16)))
				surface.set_uv2(Vector2(length + (2.0 if endless else 0.0), seed))
				surface.add_vertex(corners[k])


## 두 점을 잇는 각목(난간, 가새)
static func beam_between(surface: SurfaceTool, a: Vector3, b: Vector3, radius: float) -> void:
	var y: Vector3 = (b - a).normalized()
	var x: Vector3 = y.cross(Vector3.RIGHT if absf(y.x) < 0.9 else Vector3.UP).normalized()
	var side: float = radius * 1.8
	beam(surface, (a + b) * 0.5, Vector3(side, a.distance_to(b), side), Basis(x, y, x.cross(y)), true)
