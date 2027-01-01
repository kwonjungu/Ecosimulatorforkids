extends RefCounted
# 선착장, 습지 데크, 전망대의 널: 널마다 다른 바램, 결, 갈라짐, 못, 닳은 가운데, 물 가까운 끝의 이끼.
# 치수와 충돌은 그대로이고 윗모서리만 8mm 깎는다. 그림은 집의 wood_plain 을 쓴다. 없으면 옛 모양 그대로다.

const BEVEL := 0.008
const SHADER := """
shader_type spatial;
render_mode cull_back;
uniform sampler2D wood : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D wood_n : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
varying float height;

void vertex() {
	height = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
}

void fragment() {
	// UV: 널 위의 자리(m, 길이 쪽과 너비 쪽). UV2: (길이, 널마다의 값). 색: 그늘 낀 옆면
	float u = UV.x;
	float v = UV.y;
	float len = UV2.x;
	float seed = UV2.y;
	vec2 at = vec2(u / 1.3 + seed * 7.0, v / 1.3 + seed * 13.0);
	vec4 t = texture(wood, at);
	float patch_ = texture(wood, vec2(u * 0.21 + seed * 3.0, v * 0.9 + seed * 5.0)).r;
	vec3 col = mix(vec3(0.19, 0.155, 0.115), vec3(0.20, 0.19, 0.17), fract(seed * 5.7)) * (0.72 + 0.6 * fract(seed * 11.3));
	col *= t.rgb * 2.0 * (0.75 + 0.55 * patch_);
	float rough = t.a;
	// 발길에 닳은 가운데: 옅고 매끈하다
	float worn = exp(-pow((u - len * 0.5) / max(len * 0.24, 0.3), 2.0)) * (0.5 + patch_);
	col = mix(col, col * vec3(1.45, 1.32, 1.12), clamp(worn * 0.75, 0.0, 1.0));
	rough = mix(rough, 0.62, clamp(worn, 0.0, 1.0));
	// 마구리 쪽의 검은 때와 갈라진 틈
	float end = min(u, len - u);
	col *= mix(0.55, 1.0, smoothstep(0.0, 0.09, end));
	float crack = (1.0 - smoothstep(0.0015, 0.005, abs(v - 0.045 - 0.09 * fract(seed * 3.1) + (patch_ - 0.5) * 0.03))) * (1.0 - smoothstep(0.1, 0.45, end));
	col *= 1.0 - crack * 0.7;
	// 못 두 개씩, 녹이 번진다
	vec2 n1 = vec2(end - 0.12, v - 0.045);
	vec2 n2 = vec2(end - 0.12, v - 0.135);
	float d = min(length(n1), length(n2));
	col = mix(col, col * vec3(0.75, 0.45, 0.3), (1.0 - smoothstep(0.008, 0.026, d)) * 0.8);
	float metal = 1.0 - smoothstep(0.006, 0.0085, d);
	col = mix(col, vec3(0.045, 0.035, 0.03), metal);
	// 이끼: 물에 가까울수록, 끝과 틈 가장자리에
	float low = 1.0 - smoothstep(0.9, 2.6, height);
	float edge = max(1.0 - smoothstep(0.02, 0.4, end), (1.0 - smoothstep(0.004, 0.03, min(v, 0.18 - v))) * 0.6);
	float moss = smoothstep(0.52, 0.8, edge * (0.35 + 0.65 * low) + (patch_ - 0.5) * 1.4 + (t.r - 0.5) * 0.6) * (0.25 + 0.75 * low);
	col = mix(col, vec3(0.045, 0.072, 0.018) * (0.7 + t.r), moss * 0.9);
	ALBEDO = col * COLOR.rgb;
	ROUGHNESS = clamp(mix(rough, 0.95, moss), 0.05, 1.0);
	METALLIC = metal * 0.4;
	SPECULAR = 0.2;
	NORMAL_MAP = texture(wood_n, at).rgb;
	NORMAL_MAP_DEPTH = 1.2 * (1.0 - clamp(worn, 0.0, 1.0) * 0.5);
}
"""

static var use_new := true
static var _looked := false
static var _material: ShaderMaterial = null


static func _map(label: String, normal: bool) -> Texture2D:
	var data: Object = preload("res://core/game_data.gd")
	if not data.has_method("_asset"):
		return null
	var texture: Resource = data.call("_asset", "res://assets/house/" + label + ".png") as Resource
	if not (texture is Texture2D):
		return null
	var image: Image = (texture as Texture2D).get_image()
	if image.is_compressed():
		image.decompress()
	if not image.has_mipmaps():
		image.generate_mipmaps(normal)
	return ImageTexture.create_from_image(image)


## 시험과 사진용: 밖에서 읽은 그림을 쓴다. null 이면 다시 res://를 본다
static func set_source(wood: Texture2D, wood_n: Texture2D) -> void:
	_material = _make(wood, wood_n) if wood != null else null
	_looked = wood != null


static func _make(wood: Texture2D, wood_n: Texture2D) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("wood", wood)
	mat.set_shader_parameter("wood_n", wood_n)
	return mat


## 그림이 없거나 껐으면 null
static func material() -> ShaderMaterial:
	if not use_new:
		return null
	if not _looked:
		_looked = true
		var wood: Texture2D = _map("wood_plain", false)
		if wood != null:
			_material = _make(wood, _map("wood_plain_n", true))
	return _material


## center, size(x 가 널 길이) 의 널 한 장. 겉 크기는 box 와 같다
static func plank(surface: SurfaceTool, center: Vector3, size: Vector3) -> void:
	var h: Vector3 = size * 0.5
	var seed: float = fposmod(sin(center.z * 12.9898 + center.y * 78.233) * 43758.5453, 1.0)
	var top: Array = [Vector3(-h.x + BEVEL, h.y, -h.z + BEVEL), Vector3(h.x - BEVEL, h.y, -h.z + BEVEL), Vector3(h.x - BEVEL, h.y, h.z - BEVEL), Vector3(-h.x + BEVEL, h.y, h.z - BEVEL)]
	var rim: Array = [Vector3(-h.x, h.y - BEVEL, -h.z), Vector3(h.x, h.y - BEVEL, -h.z), Vector3(h.x, h.y - BEVEL, h.z), Vector3(-h.x, h.y - BEVEL, h.z)]
	var foot: Array = [Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z)]
	_quad(surface, center, size, seed, [top[0], top[1], top[2], top[3]], 1.0)
	_quad(surface, center, size, seed, [foot[3], foot[2], foot[1], foot[0]], 0.45)
	for i: int in 4:
		var j: int = (i + 1) % 4
		_quad(surface, center, size, seed, [rim[i], rim[j], top[j], top[i]], 0.8)
		_quad(surface, center, size, seed, [foot[i], foot[j], rim[j], rim[i]], 0.55)


## 네 꼭짓점(바깥에서 보아 시계 방향 = Godot 의 앞면)
static func _quad(surface: SurfaceTool, center: Vector3, size: Vector3, seed: float, p: Array, shade: float) -> void:
	var normal: Vector3 = ((p[2] as Vector3) - p[0]).cross((p[1] as Vector3) - p[0]).normalized()
	surface.set_normal(normal)
	surface.set_color(Color(shade, shade, shade))
	for i: int in [0, 1, 2, 0, 2, 3]:
		var at: Vector3 = p[i]
		var v: float = at.z + size.z * 0.5
		if absf(normal.y) < 0.5:
			v = at.y + size.y * 0.5 if absf(normal.z) > absf(normal.x) else at.z + size.z * 0.5
		surface.set_uv(Vector2(at.x + size.x * 0.5 if absf(normal.x) < 0.9 else at.y + 0.2, v))
		surface.set_uv2(Vector2(size.x, seed))
		surface.add_vertex(center + at)
