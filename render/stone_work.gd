extends RefCounted
# 돌다리의 돌: 크기가 다른 돌, 틈, 깎인 모서리, 이끼, 발길에 닳은 가운데. 겉 치수는 판 하나였을 때와 같다.

const BEVEL := 0.03
const GAP := 0.018

const SHADER := """
shader_type spatial;
render_mode cull_back;
uniform sampler2D stone : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D stone_n : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 at;
varying vec3 face;
varying float height;

void vertex() {
	at = VERTEX;
	face = NORMAL;
	height = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
}

void fragment() {
	// UV: 면 위의 자리(m). UV2: (돌마다의 값, 윗면 가장자리까지의 m). 색: 그늘
	float seed = UV2.x;
	vec2 uv = UV / 1.4 + vec2(seed * 7.0, seed * 13.0);
	vec4 t = texture(stone, uv);
	float blot = texture(stone, at.xz * 0.23 + seed).r;
	vec3 col = mix(vec3(0.115, 0.115, 0.105), vec3(0.20, 0.185, 0.155), fract(seed * 5.7)) * (0.75 + 0.55 * fract(seed * 11.3));
	col *= t.rgb * 2.2;
	// 지의류 얼룩
	col = mix(col, vec3(0.30, 0.31, 0.24), smoothstep(0.55, 0.72, texture(stone, at.xz * 0.9 + at.y).r + (blot - 0.4) * 0.5) * 0.45);
	// 발길: 가운데가 옅고 매끈하다
	float worn = exp(-pow(at.x / 0.75, 2.0)) * step(0.7, face.y) * clamp(0.4 + blot, 0.0, 1.0);
	col = mix(col, col * vec3(1.35, 1.28, 1.15), worn * 0.7);
	// 이끼: 가장자리, 틈, 그늘진 옆면, 물 가까이. 가운데 길에는 없다
	float edge = 1.0 - smoothstep(0.01, 0.13, UV2.y);
	float damp = 1.0 - smoothstep(0.7, 2.2, height);
	float side = 1.0 - step(0.7, face.y);
	float moss = smoothstep(0.72, 1.0, blot + edge * 0.2 + side * damp * 0.18 + smoothstep(1.0, 1.75, abs(at.x)) * 0.1 + (t.r - 0.45) * 0.9) * (1.0 - worn);
	col = mix(col, vec3(0.06, 0.075, 0.03) * (0.6 + 1.6 * t.r), moss * 0.8);
	float wet = (1.0 - smoothstep(0.35, 0.7, height)) * side;
	col *= mix(1.0, 0.5, wet);
	ALBEDO = col * COLOR.rgb;
	ROUGHNESS = mix(mix(0.92, 0.7, worn), 0.4, wet);
	SPECULAR = 0.2;
	NORMAL_MAP = texture(stone_n, uv).rgb;
	NORMAL_MAP_DEPTH = 1.6 * (1.0 - worn * 0.6);
}
"""

static var _looked := false
static var _material: ShaderMaterial = null


## 시험과 사진용: 밖에서 읽은 그림을 쓴다. null 이면 다시 res://를 본다
static func set_source(stone: Texture2D, stone_n: Texture2D) -> void:
	_material = _make(stone, stone_n) if stone != null else null
	_looked = stone != null


static func _make(stone: Texture2D, stone_n: Texture2D) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("stone", stone)
	mat.set_shader_parameter("stone_n", stone_n)
	return mat


## 돌 그림이 없으면 null (옛 모양 그대로)
static func material() -> ShaderMaterial:
	if not _looked:
		_looked = true
		var Deck := preload("res://render/deck_wood.gd")
		var stone: Texture2D = Deck._map("stone", false)
		if stone != null:
			_material = _make(stone, Deck._map("stone_n", true))
	return _material


static func _rand(a: float, b: float) -> float:
	return fposmod(sin(a * 12.9898 + b * 78.233) * 43758.5453, 1.0)


## center, size 상자를 cols(x) x courses(y) 개의 돌로 쌓는다. 윗줄의 윗면 높이는 상자와 같다(jitter 만큼만 낮다)
static func wall(surface: SurfaceTool, center: Vector3, size: Vector3, cols: int, courses: int, jitter: float = 0.012) -> void:
	var course_h: float = size.y / courses
	for row: int in courses:
		var key: float = center.z * 3.1 + center.x * 1.7 + float(row) * 5.3 + center.y
		var cuts: Array[float] = [-size.x * 0.5]
		for i: int in range(1, cols):
			cuts.append(-size.x * 0.5 + size.x * (float(i) + (_rand(key, float(i)) - 0.5) * 0.55) / cols)
		cuts.append(size.x * 0.5)
		for i: int in cols:
			var seed: float = _rand(key + 0.37, float(i) * 3.3)
			var drop: float = jitter * _rand(seed, 1.0)
			var width: float = cuts[i + 1] - cuts[i] - GAP
			var depth: float = size.z - GAP * _rand(seed, 2.0) * 2.0
			var high: float = course_h - GAP * 0.5 - drop
			var low: float = center.y - size.y * 0.5 + course_h * row
			stone(surface, Vector3(center.x + (cuts[i] + cuts[i + 1]) * 0.5, low + high * 0.5, center.z), Vector3(width, high, depth), seed)


## 모서리를 깎은 돌 하나. 귀퉁이가 조금씩 다르다
static func stone(surface: SurfaceTool, center: Vector3, size: Vector3, seed: float) -> void:
	var h: Vector3 = size * 0.5
	var bevel: float = minf(BEVEL, minf(h.x, h.z) * 0.4)
	var top: Array = []
	var rim: Array = []
	var foot: Array = []
	for i: int in 4:
		var sx: float = -1.0 if i == 0 or i == 3 else 1.0
		var sz: float = -1.0 if i < 2 else 1.0
		var nip: float = 1.0 + 1.6 * _rand(seed, float(i) + 3.0)
		top.append(Vector3(sx * (h.x - bevel * nip), h.y, sz * (h.z - bevel * nip)))
		rim.append(Vector3(sx * (h.x - bevel * (nip - 1.0) * 0.6), h.y - bevel, sz * (h.z - bevel * (nip - 1.0) * 0.6)))
		foot.append(Vector3(sx * (h.x - bevel * 0.5), -h.y, sz * (h.z - bevel * 0.5)))
	_quad(surface, center, seed, [top[0], top[1], top[2], top[3]], 1.0, size)
	_quad(surface, center, seed, [foot[3], foot[2], foot[1], foot[0]], 0.4, size)
	for i: int in 4:
		var j: int = (i + 1) % 4
		_quad(surface, center, seed, [rim[i], rim[j], top[j], top[i]], 0.85, size)
		_quad(surface, center, seed, [foot[i], foot[j], rim[j], rim[i]], 0.62, size)


## 네 꼭짓점(바깥에서 보아 시계 방향 = Godot 의 앞면)
static func _quad(surface: SurfaceTool, center: Vector3, seed: float, p: Array, shade: float, size: Vector3) -> void:
	var normal: Vector3 = ((p[2] as Vector3) - p[0]).cross((p[1] as Vector3) - p[0]).normalized()
	for i: int in [0, 1, 2, 0, 2, 3]:
		var at: Vector3 = p[i]
		var flat: bool = absf(normal.y) > 0.5
		surface.set_normal(normal)
		surface.set_color(Color(shade, shade, shade))
		surface.set_uv(Vector2(at.x, at.z) if flat else Vector2(at.x + at.z, at.y))
		surface.set_uv2(Vector2(seed, maxf(0.0, minf(size.x * 0.5 - absf(at.x), size.z * 0.5 - absf(at.z))) if flat else 0.2))
		surface.add_vertex(center + at)
