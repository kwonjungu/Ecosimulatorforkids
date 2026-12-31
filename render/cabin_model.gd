extends RefCounted
# 블렌더로 구운 오두막(res://assets/house)을 build_cabin 의 뿌리에 입힌다. 노드 이름과 자리는 그대로다.
# 모델이 없으면 아무것도 하지 않고, 코드로 지은 집이 그대로 남는다.

const DIR := "res://assets/house/"
const FAR_M := 32.0
const SHADER := """
shader_type spatial;
render_mode cull_back;
uniform int mode = 0; // 0 나무·돌·천·쇠·하늘빛, 1 지붕널
uniform sampler2D tex_a : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D normal_tex : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D tex_b : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D tex_b_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D noise_tex : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D tex_c : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D tex_c_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;
varying vec3 at;
varying vec3 face;

void vertex() {
	at = VERTEX;
	face = NORMAL;
}

void fragment() {
	float kind = COLOR.a;
	bool shingles = mode == 1;
	bool wooden = !shingles && kind > 0.85;
	bool stony = !shingles && kind > 0.72 && kind <= 0.85;
	vec4 t;
	vec3 nm;
	if (shingles || kind > 0.95) {
		t = texture(tex_a, UV);
		nm = texture(normal_tex, UV).rgb;
	} else if (wooden) {
		t = texture(tex_b, UV);
		nm = texture(tex_b_n, UV).rgb;
	} else {
		t = texture(tex_c, UV);
		nm = texture(tex_c_n, UV).rgb;
	}
	vec3 col = COLOR.rgb * t.rgb * 2.0;
	float rough = t.a;
	float depth = 1.0;
	SPECULAR = 0.2;
	float n1 = texture(noise_tex, vec2(at.x + at.z, at.y) * 0.23).r - 0.5;
	float n2 = texture(noise_tex, vec2(at.x - at.z, at.y * 0.6) * 0.71).r - 0.5;
	bool indoors = abs(at.x) < 2.37 && abs(at.z) < 1.97 && at.y > 0.55 && at.y < 4.8;
	if (!shingles && !wooden && !stony) {
		if (kind < 0.37) {
			// 창으로 드는 하늘빛: 아래는 풀빛, 지평선은 희고 위는 푸르다
			float h = clamp(-UV.y, 0.0, 1.0);
			vec3 sky = mix(vec3(0.09, 0.13, 0.06), vec3(0.62, 0.68, 0.72), smoothstep(0.28, 0.4, h));
			sky = mix(sky, COLOR.rgb, smoothstep(0.45, 1.0, h));
			col = vec3(0.0);
			EMISSION = sky * mix(0.75, 0.02, night_factor);
			depth = 0.0;
		} else if (kind < 0.58) {
			col = COLOR.rgb * (0.9 + n2 * 0.5);
			METALLIC = 0.55;
			rough = 0.55;
			depth = 0.0;
		} else {
			col = COLOR.rgb * (0.95 + n2 * 0.35 + n1 * 0.2);
			rough = 0.95;
			depth = 0.25;
		}
	}
	if (!indoors && (shingles || wooden || stony)) {
		float low = 1.0 - smoothstep(-0.1, 0.55, at.y - 0.55 + n1 * 0.9 + n2 * 0.35);
		float north = smoothstep(0.3, 0.8, -face.z);
		if (wooden) {
			// 볕 든 앞과 옆은 바래고, 처마와 창턱 밑으로 비 자국
			float sun = smoothstep(0.3, 0.8, max(face.z, face.x));
			float grey = dot(col, vec3(0.33));
			col = mix(col, vec3(grey) * 1.12, sun * clamp(0.3 + n1 * 0.9, 0.0, 0.55));
			float streak = texture(noise_tex, vec2((at.x + at.z) * 1.9, at.y * 0.09)).r - 0.5;
			col *= 1.0 - clamp(streak * 1.1, 0.0, 0.28) * (1.0 - abs(face.y));
			col *= 1.0 - north * 0.12;
		}
		if (shingles) {
			// 이끼: 북쪽 끝과 처마 가까이, 널 틈에
			float gap = 1.0 - smoothstep(0.12, 0.45, t.r);
			float where_ = smoothstep(0.6, -2.4, at.z) * 0.65 + (1.0 - smoothstep(3.1, 3.9, at.y)) * 0.35;
			float moss = clamp((where_ + n1 * 1.6 + n2 * 0.8 - 0.55) * 1.6 + gap * where_ * 0.9, 0.0, 1.0);
			col = mix(col, vec3(0.045, 0.072, 0.018) * (0.8 + t.r), moss * 0.85);
		} else {
			col = mix(col, vec3(0.055, 0.038, 0.022), low * 0.6);
			float moss = low * smoothstep(-0.05, 0.14, n1 + n2 * 0.6) * mix(0.3, 1.0, north);
			col = mix(col, vec3(0.045, 0.078, 0.02), moss * 0.8);
		}
	}
	ALBEDO = col;
	ROUGHNESS = clamp(rough, 0.05, 1.0);
	NORMAL_MAP = nm;
	NORMAL_MAP_DEPTH = depth;
}
"""

static var _near: Node = null
static var _far: Node = null
static var _looked := false
static var _maps := {}
static var _materials := {}


## 에셋 읽기는 game_data 에 맡긴다. 그 함수가 없는 대역(시험) 앞에서도 해석 오류가 나지 않게 call 로 부른다
static func _asset(path: String) -> Resource:
	var data: Object = preload("res://core/game_data.gd")
	return data.call("_asset", path) as Resource if data.has_method("_asset") else null


static func _scene(path: String) -> Node:
	var packed: Resource = _asset(path)
	return (packed as PackedScene).instantiate() if packed is PackedScene else null


static func _map(name: String, normal: bool) -> Texture2D:
	var texture: Resource = _asset(DIR + name + ".png")
	if not (texture is Texture2D):
		return null
	var image: Image = (texture as Texture2D).get_image()
	if image.is_compressed():
		image.decompress()
	if not image.has_mipmaps():
		image.generate_mipmaps(normal)
	return ImageTexture.create_from_image(image)


## 시험과 사진용: 밖에서 읽은 모델과 그림을 쓴다. 모두 null/빈 사전이면 다시 res://를 본다
static func set_source(near: Node, far: Node, maps: Dictionary) -> void:
	_near = near
	_far = far
	_maps = maps.duplicate()
	_materials.clear()
	_looked = near != null


static func available() -> bool:
	if not _looked:
		_looked = true
		_near = _scene(DIR + "cabin_near.glb")
		_far = _scene(DIR + "cabin_far.glb")
		for name: String in ["wood_siding", "wood_plain", "shingle", "stone"]:
			_maps[name] = _map(name, false)
			_maps[name + "_n"] = _map(name + "_n", true)
	return _near != null and _far != null


static func _material(kind: String) -> ShaderMaterial:
	if _materials.has(kind):
		return _materials[kind]
	var shader: Shader = _materials.get("shader")
	if shader == null:
		shader = Shader.new()
		shader.code = SHADER
		_materials["shader"] = shader
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("mode", 1 if kind == "shingle" else 0)
	var first: String = "shingle" if kind == "shingle" else "wood_siding"
	for pair: Array in [["tex_a", first], ["normal_tex", first + "_n"], ["tex_b", "wood_plain"], ["tex_b_n", "wood_plain_n"], ["tex_c", "stone"], ["tex_c_n", "stone_n"], ["noise_tex", "stone"]]:
		mat.set_shader_parameter(pair[0], _maps.get(pair[1]))
	_materials[kind] = mat
	return mat


static func set_night(factor: float) -> void:
	for kind: String in ["solid", "shingle"]:
		if _materials.has(kind):
			(_materials[kind] as ShaderMaterial).set_shader_parameter("night_factor", factor)


static func _adopt(root: Node3D, source: Node, glass: ShaderMaterial, far: bool) -> void:
	var copy: Node = source.duplicate()
	for found: Node in copy.find_children("*", "MeshInstance3D", true, false):
		var node := found as MeshInstance3D
		var label: String = str(node.name)
		node.owner = null
		node.get_parent().remove_child(node)
		var was: Material = node.mesh.surface_get_material(0)
		var kind: String = str(was.resource_name) if was != null else "solid"
		node.material_override = glass if kind == "glass" else _material("shingle" if kind == "shingle" else "solid")
		# 그림자는 벽, 지붕, 기둥, 굴뚝, 살림만: 작은 테두리와 돌은 그늘 지도를 늘리기만 한다
		if far or label in ["WindowFrames", "WindowPanes", "DoorHandle", "Foundation"]:
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if far:
			node.visibility_range_begin = FAR_M
			node.visibility_range_begin_margin = 2.0
		else:
			node.visibility_range_end = FAR_M
			node.visibility_range_end_margin = 2.0
		node.name = label
		root.add_child(node)
	copy.free()


## 가구, 기둥, 빗물통, 장작은 따로 둔 몸에 막는다(벽 충돌 WallCollision 은 그대로)
static func _furniture(root: Node3D) -> void:
	var body := StaticBody3D.new()
	body.name = "FurnitureCollision"
	root.add_child(body)
	for solid: Array in [
		[Vector3(-1.9, 0.87, -0.92), Vector3(0.8, 0.54, 1.96)],
		[Vector3(1.05, 0.98, -1.66), Vector3(1.15, 0.76, 0.52)],
		[Vector3(-1.08, 1.3, 3.0), Vector3(0.16, 3.0, 0.16)],
		[Vector3(1.08, 1.3, 3.0), Vector3(0.16, 3.0, 0.16)],
		[Vector3(2.56, 0.35, -2.46), Vector3(0.48, 1.2, 0.48)],
		[Vector3(2.66, 0.62, 0.7), Vector3(0.34, 1.3, 1.78)],
	]:
		var shape := BoxShape3D.new()
		shape.size = solid[1]
		var collision := CollisionShape3D.new()
		collision.shape = shape
		collision.position = solid[0]
		body.add_child(collision)


## 코드로 지은 면들을 구운 모델로 바꾼다. glass 는 창에 쓰는 공용 발광 재질(종류 5)
static func dress(root: Node3D, glass: ShaderMaterial) -> bool:
	if not available():
		return false
	for child: Node in root.get_children():
		if child is MeshInstance3D:
			root.remove_child(child)
			child.free()
	_adopt(root, _near, glass, false)
	_adopt(root, _far, glass, true)
	_furniture(root)
	glass.set_shader_parameter("sky_reflect", 1.0)
	return true
