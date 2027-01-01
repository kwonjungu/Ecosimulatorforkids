extends RefCounted
# 블렌더로 구운 오두막(res://assets/house)을 build_cabin 의 뿌리에 입힌다. 노드 이름과 자리는 그대로다.
# 모델이 없으면 아무것도 하지 않고, 코드로 지은 집이 그대로 남는다.

const DIR := "res://assets/house/"
const FAR_M := 32.0
const ROOM_LAYER := 1 << 10  # 난로와 등잔 빛은 오두막만 비춘다(벽 너머 땅에 새지 않게)
const INSIDE_M := 20.0  # 안의 살림은 가까이에서만 그린다(14m는 열린 문 앞 15m에서 나타나는 것이 보였다)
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
uniform float hearth_live = 0.0;
varying vec3 at;
varying vec3 face;
const vec3 CANDLE = vec3(0.64, 1.6, -1.72); // 책상 촛불(forge/house/cabin.py)
const vec3 HEARTH = vec3(1.45, 0.85, -0.8); // 난로 불 앞(forge/house/inside1.py)
const vec3 PORCH = vec3(0.0, 1.8, 2.6); // 문 앞 불(structures.gd WindowLight)

// 둘레 빛은 벽이 막아 주지 않는다. 낮에 방 안에 드는 몫: 문과 창 가까이, 그쪽을 보는 면이 밝다
float opening(vec3 p, vec3 n, vec3 o) {
	vec3 to = o - p;
	float d2 = dot(to, to);
	return (max(dot(n, to * inversesqrt(d2 + 0.0001)), 0.0) * 0.8 + 0.2) / (1.0 + d2 * 0.9);
}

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
		if (kind < 0.17 && hearth_live > 0.5 && at.x > 1.5 && at.y < 0.93 && abs(at.z + 0.8) < 0.24) {
			discard; // 난로의 굳은 불꽃 모양은 일렁이는 불꽃 판으로 바꾼다
		} else if (kind < 0.17) {
			// 촛불: 낮에는 작은 불꽃, 밤에는 환하게
			col = vec3(0.0);
			EMISSION = vec3(1.0, 0.56, 0.17) * mix(0.5, 3.2, night_factor);
			depth = 0.0;
		} else if (kind < 0.37) {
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
	float sky_in = 0.0;
	if (indoors) {
		sky_in = opening(at, face, vec3(0.0, 1.5, 2.0)) * 1.6 + (opening(at, face, vec3(-1.45, 1.8, 2.0)) + opening(at, face, vec3(1.45, 1.8, 2.0))
			+ opening(at, face, vec3(0.0, 1.8, -2.0)) + opening(at, face, vec3(-2.4, 1.8, 0.0))) * 0.8;
	}
	// 나무: 밤의 푸른 둘레빛에 주황 등이 더해지면 살색으로 보인다. 파랑을 덜고 초록을 보태 누런 나무로 둔다
	float tint = night_factor * (indoors ? 0.3 : 1.0); // 안은 밤의 둘레빛을 덜었으니 덜 고친다
	if (wooden) col *= mix(vec3(1.0, 1.02, 0.91), vec3(0.98, 1.11, 0.68), tint);
	else if (!shingles && kind > 0.17) col *= mix(vec3(1.0), vec3(0.99, 1.05, 0.78), tint); // 돌과 천도 같은 까닭
	ALBEDO = col;
	// 새 빛을 더하지 않고, 촛불 둘레의 벽과 살림이 스스로 조금 밝아 빛이 어디서 오는지 보인다
	if (indoors && night_factor > 0.0 && kind > 0.17) {
		vec3 to = CANDLE - at;
		float d2 = dot(to, to);
		float lit = max(dot(face, to * inversesqrt(d2 + 0.0001)), 0.0) * 0.75 + 0.25;
		EMISSION = col * vec3(1.0, 0.58, 0.2) * night_factor * lit * 2.4 / (1.0 + d2 * 2.0);
	}
	// 난로 불빛: 낮에도 옅게, 어두워질수록 둘레가 주황으로 밝다. 빛을 새로 놓지 않는다
	if (indoors && kind > 0.17) {
		vec3 to = HEARTH - at;
		float d2 = dot(to, to);
		float lit = max(dot(face, to * inversesqrt(d2 + 0.0001)), 0.0) * 0.8 + 0.2;
		EMISSION += col * vec3(1.0, 0.45, 0.13) * mix(0.35, 2.2, night_factor) * lit / (1.0 + d2 * mix(2.2, 1.7, night_factor));
	}
	// 방 안: 둘레 빛(AO)을 낮에는 문과 창에서 멀수록, 밤에는 온통 덜어 난로와 등잔 둘레만 밝게 남긴다
	AO = 1.0;
	if (indoors && kind > 0.17) {
		AO = mix(clamp(0.35 + sky_in * 0.8, 0.0, 1.0), 0.14, night_factor);
		EMISSION += col * vec3(0.75, 0.82, 0.9) * sky_in * 0.12 * (1.0 - night_factor);
		SPECULAR *= mix(1.0, 0.2, night_factor);
	}
	// 문 앞 불은 벽을 뚫고 안을 비추므로 이 집의 면에는 닿지 않게 하고, 바깥 면에만 여기서 칠한다
	if (!indoors && at.z > 1.9 && night_factor > 0.0 && (shingles || kind > 0.17)) {
		vec3 to = PORCH - at;
		float d2 = dot(to, to);
		float lit = max(dot(face, to * inversesqrt(d2 + 0.0001)), 0.0);
		EMISSION += col * vec3(1.0, 0.43, 0.13) * night_factor * lit * 1.3 / (1.0 + d2 * 0.45);
	}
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
	for kind: String in ["solid", "shingle", "night_pane"]:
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
		if far or label in ["WindowFrames", "WindowPanes", "DoorHandle", "Foundation", "Inside"]:
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if far:
			node.visibility_range_begin = FAR_M
			node.visibility_range_begin_margin = 2.0
		else:
			node.visibility_range_end = INSIDE_M if label == "Inside" else FAR_M
			node.visibility_range_end_margin = 2.0
			node.layers = ROOM_LAYER  # 카메라와 해는 모든 층을 본다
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
		[Vector3(2.04, 0.96, 1.6), Vector3(0.48, 0.72, 0.48)],  # 안의 나무통
	]:
		var shape := BoxShape3D.new()
		shape.size = solid[1]
		var collision := CollisionShape3D.new()
		collision.shape = shape
		collision.position = solid[0]
		body.add_child(collision)


## 그림자 없는 작은 빛 둘: 난로 불과 윗선반 등잔. 늘 켜 둔다(불은 낮에도 탄다)
static func _lamps(root: Node3D) -> void:
	for lamp: Array in [["HearthLight", Vector3(1.35, 1.05, -0.8), Color("ff8a3a"), 0.9, 3.6], ["LampLight", Vector3(-1.02, 2.3, -1.62), Color("ffb45e"), 0.35, 2.4]]:
		var light := OmniLight3D.new()
		light.name = lamp[0]
		light.position = lamp[1]
		light.light_color = lamp[2]
		light.light_energy = lamp[3]
		light.omni_range = lamp[4]
		light.light_cull_mask = ROOM_LAYER
		light.distance_fade_enabled = true
		light.distance_fade_begin = 16.0
		light.distance_fade_length = 4.0
		root.add_child(light)


## 난로 불: 야영지 모닥불과 같은 불꽃 판. 불꽃 그림이 없으면 모델의 굳은 모양을 둔다
static func _hearth_fire(root: Node3D) -> void:
	var Camp := preload("res://render/camp_model.gd")
	Camp.available()
	var burn: Texture2D = Camp.flame_texture()
	if burn == null:
		return
	var mesh: ArrayMesh = preload("res://render/camp_fire.gd").flame_mesh(burn)
	var lit: ShaderMaterial = mesh.surface_get_material(0)  # 방 안에서는 덜 밝게 해야 하얗게 날지 않는다
	var dim := Shader.new()
	dim.code = lit.shader.code.replace("col * (1.0 + 0.9 *", "col * (0.7 + 0.5 *")
	lit.shader = dim
	var fire := Node3D.new()
	fire.name = "HearthFire"
	root.add_child(fire)
	for flame: Array in [[Vector3(1.60, 0.65, -0.80), 0.85, 0.34], [Vector3(1.60, 0.65, -0.96), 0.60, 0.30], [Vector3(1.59, 0.65, -0.65), 0.55, 0.27], [Vector3(1.74, 0.66, -0.80), 0.90, 0.42]]:
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.position = flame[0]
		node.scale = Vector3(flame[1], flame[2], flame[1])
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.visibility_range_end = INSIDE_M
		fire.add_child(node)
	_material("solid").set_shader_parameter("hearth_live", 1.0)


## 방 안에서 보는 창밖. 유리는 바깥을 보는 한 면이라 안에서는 바깥이 그대로 비쳐 밤에도 낮처럼 보였다.
## 유리 자리에 안쪽을 보는 판을 두어 밤에는 바깥에 푸른 어둠(별빛, 달빛)을 곱한다. 낮에는 1을 곱해 그대로다
const NIGHT_PANE := """
shader_type spatial;
render_mode unshaded, blend_mul, cull_back, depth_draw_never, fog_disabled, shadows_disabled;
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	ALBEDO = mix(vec3(1.0), vec3(0.07, 0.11, 0.22), night_factor);
}
"""


static func _night_panes(root: Node3D) -> void:
	if not _materials.has("night_pane"):
		var shader := Shader.new()
		shader.code = NIGHT_PANE
		var mat := ShaderMaterial.new()
		mat.shader = shader
		_materials["night_pane"] = mat
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.76, 0.76)
	var panes := Node3D.new()
	panes.name = "NightPanes"
	root.add_child(panes)
	# 창 자리는 forge/house/cabin.py OPENINGS. 살창(안쪽 -0.016)보다 바깥, 유리(0.018) 안쪽
	for at: Array in [[Vector3(-1.45, 1.8, 2.01), PI], [Vector3(1.45, 1.8, 2.01), PI], [Vector3(0.0, 1.8, -2.01), 0.0], [Vector3(-2.41, 1.8, 0.0), PI * 0.5]]:
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.material_override = _materials["night_pane"]
		node.position = at[0]
		node.rotation.y = at[1]
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.visibility_range_end = INSIDE_M
		panes.add_child(node)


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
	_lamps(root)
	_hearth_fire(root)
	_night_panes(root)
	var porch := root.get_node_or_null("WindowLight") as OmniLight3D
	if porch != null:  # 그림자가 없어 벽 너머 방을 밝혔다
		porch.light_cull_mask = 0xFFFFF & ~ROOM_LAYER
	glass.set_shader_parameter("sky_reflect", 1.0)
	glass.set_shader_parameter("cabin_window", 1.0)
	return true
