extends RefCounted
# 블렌더로 만든 야영지(res://assets/house/camp_*.glb, forge/house/camp.py)를 build_camp 의 뿌리에 입힌다.
# 옛 면은 지우지 않고 감춘다(시험과 다른 코드가 이름으로 찾는다). 모델이 없으면 아무것도 하지 않는다.

const Structures := preload("res://world/structures.gd")
const DIR := "res://assets/house/"
const FAR_M := 32.0
const INSIDE_M := 20.0  # 천막 안의 깔개와 짐은 가까이에서만
const MAPS := ["camp_canvas", "camp_bark", "wood_plain", "stone"]
const EXTRA := ["camp_ground", "camp_flame"]  # 바닥 Decal 과 불 그림. 없으면 그 부분만 옛 모양이다
const LAYER := 1 << 11  # 야영지 모델은 바닥 Decal 이 칠하지 않는다
const SHADER := """
shader_type spatial;
render_mode cull_back;
uniform sampler2D tex_cloth : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D tex_cloth_n : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D tex_bark : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D tex_bark_n : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D tex_wood : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D tex_wood_n : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D tex_stone : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D tex_stone_n : hint_normal, repeat_enable, filter_linear_mipmap;
uniform float tent = 0.0;   // 천막 천에만 1: 바람에 부풀고 젖고 안의 등불이 비친다
uniform float lamp = 0.0;   // 0 낮, 1 밤
uniform float gust = 0.0;   // 바람 세기 0..1.5
uniform float phase = 0.0;  // 흐른 시간. 창이 열리면 멈춘다
uniform float wet = 0.0;
varying vec3 at;

void vertex() {
	at = VERTEX;
	if (tent > 0.5 && COLOR.a > 0.95) {
		// 마룻대(y 1.5)와 밑단, 말뚝(z 0.65 m 마다)은 움직이지 않는다
		float high = sin(3.14159 * clamp(VERTEX.y / 1.48, 0.0, 1.0));
		bool front = VERTEX.z > 1.24;
		float peg = front ? 1.0 : 0.35 + 0.65 * abs(sin(3.14159 * (VERTEX.z + 1.3) / 0.65));
		float swell = sin(phase * 2.3 + VERTEX.z * 2.1 + sign(VERTEX.x) * 1.7) * 0.6 + sin(phase * 3.9 - VERTEX.y * 4.0) * 0.4;
		vec3 out_dir = front ? vec3(0.0, 0.0, 1.0) : normalize(vec3(sign(VERTEX.x) * 0.72, 0.69, 0.0));
		VERTEX += out_dir * high * peg * gust * swell * 0.034;
	}
}

void fragment() {
	// 색의 a 가 재질 종류: 천 1, 쪼갠 나무 .9, 껍질 .8, 돌 .7, 재 .6, 쇠 .45, 숯 .25
	float kind = COLOR.a;
	vec4 t;
	vec3 nm;
	float depth = 1.0;
	float spec = 0.2;
	float metal = 0.0;
	if (kind > 0.95) {
		t = texture(tex_cloth, UV);
		nm = texture(tex_cloth_n, UV).rgb;
		spec = 0.1;
	} else if (kind > 0.85) {
		t = texture(tex_wood, UV);
		nm = texture(tex_wood_n, UV).rgb;
	} else if (kind > 0.75) {
		t = texture(tex_bark, UV);
		nm = texture(tex_bark_n, UV).rgb;
		depth = 1.2;
	} else {
		t = texture(tex_stone, UV);
		nm = texture(tex_stone_n, UV).rgb;
		if (kind < 0.52 && kind > 0.35) {
			metal = 0.55;
			t.a = 0.55;
			depth = 0.35;
		}
	}
	vec3 col = COLOR.rgb * t.rgb * 2.0;
	if (kind < 0.35) {
		// 숯: 갈라진 틈에 옅은 불씨
		float ember = smoothstep(0.52, 0.7, texture(tex_stone, UV * 2.3).r);
		float breathe = texture(tex_stone, UV * 0.7 + vec2(phase * 0.05, phase * 0.033)).r;
		EMISSION = mix(vec3(0.6, 0.04, 0.004), vec3(1.0, 0.3, 0.03), ember) * (0.25 + ember * 2.4) * smoothstep(0.3, 0.75, breathe);
	}
	float soak = (tent > 0.5 && kind > 0.95) ? wet : 0.0;
	ALBEDO = col * mix(1.0, 0.6, soak);
	ROUGHNESS = clamp(t.a - 0.35 * soak, 0.05, 1.0);
	if (tent > 0.5 && kind > 0.95) {
		// 천의 빛 비침: 안의 등불에서 가까운 자리가 은은하게 밝다
		vec3 d = at - vec3(0.65, 0.5, -0.76);
		EMISSION = col * vec3(1.0, 0.55, 0.2) * lamp * 2.4 * exp(-dot(d, d) * 0.9);
	} else if (kind < 0.52 && kind > 0.35 && COLOR.r > 0.2) {
		EMISSION = vec3(1.0, 0.6, 0.22) * lamp * 6.0;  // 등불 유리
	}
	METALLIC = metal;
	SPECULAR = spec;
	NORMAL_MAP = nm;
	NORMAL_MAP_DEPTH = depth;
}
"""

static var use_new := true  # false 면 옛 모양이 그대로 나온다(사진 비교와 되돌리기)
static var _near: Node = null
static var _far: Node = null
static var _looked := false
static var _maps := {}
static var _material_cache: ShaderMaterial = null


static func _asset(path: String) -> Resource:
	var data: Object = preload("res://core/game_data.gd")
	return data.call("_asset", path) as Resource if data.has_method("_asset") else null


static func _scene(path: String) -> Node:
	var packed: Resource = _asset(path)
	return (packed as PackedScene).instantiate() if packed is PackedScene else null


static func _map(label: String, normal: bool) -> Texture2D:
	var texture: Resource = _asset(DIR + label + ".png")
	if not (texture is Texture2D):
		return null
	var image: Image = (texture as Texture2D).get_image()
	if image.is_compressed():
		image.decompress()
	if not image.has_mipmaps():
		image.generate_mipmaps(normal)
	return ImageTexture.create_from_image(image)


## 불 그림(없으면 null)
static func flame_texture() -> Texture2D:
	return _maps.get("camp_flame") as Texture2D


## 시험과 사진용: 밖에서 읽은 모델과 그림을 쓴다. 모두 null/빈 사전이면 다시 res://를 본다
static func set_source(near: Node, far: Node, maps: Dictionary) -> void:
	_near = near
	_far = far
	_maps = maps.duplicate()
	_material_cache = null
	_looked = near != null


static func available() -> bool:
	if not _looked:
		_looked = true
		_near = _scene(DIR + "camp_near.glb")
		_far = _scene(DIR + "camp_far.glb")
		for label: String in MAPS + EXTRA:
			_maps[label] = _map(label, false)
			_maps[label + "_n"] = _map(label + "_n", true)
	return _near != null and _far != null


## 때와 날씨. motion_camp 가 한 프레임에 한 번 부른다
static func set_weather(camp: Node3D, lamp: float, gust: float, phase: float, wet: float) -> void:
	var holder: Node = camp.get_node_or_null("CampModel")
	if holder == null:
		return
	var tent := holder.get_node_or_null("Tent") as GeometryInstance3D
	for node: Node in holder.get_children():
		var mesh := node as GeometryInstance3D
		if mesh == null or not (mesh.material_override is ShaderMaterial):
			continue
		var mat := mesh.material_override as ShaderMaterial
		if (mesh == tent or str(mesh.name) == "Inside") and not mat.has_meta("own"):
			mat = mat.duplicate() as ShaderMaterial
			mat.set_meta("own", true)
			mat.set_shader_parameter("tent", 1.0 if mesh == tent else 0.0)
			mesh.material_override = mat
		mat.set_shader_parameter("phase", phase)  # 잉걸불 숨쉬기도 창이 열리면 멈춘다
		if mat.has_meta("own"):
			mat.set_shader_parameter("lamp", lamp)
			mat.set_shader_parameter("gust", gust)
			mat.set_shader_parameter("wet", wet)
	var light := holder.get_node_or_null("LanternLight") as OmniLight3D
	if light == null:
		light = OmniLight3D.new()
		light.name = "LanternLight"
		light.position = Vector3(0.65, 0.58, -0.76)
		light.light_color = Color(1.0, 0.66, 0.34)
		light.omni_range = 3.6
		light.shadow_enabled = false
		light.distance_fade_enabled = true
		light.distance_fade_begin = 45.0
		holder.add_child(light)
	light.light_energy = 2.6 * lamp
	light.visible = lamp > 0.01


static func _material() -> ShaderMaterial:
	if _material_cache == null:
		var shader := Shader.new()
		shader.code = SHADER
		_material_cache = ShaderMaterial.new()
		_material_cache.shader = shader
		for pair: Array in [["tex_cloth", "camp_canvas"], ["tex_bark", "camp_bark"], ["tex_wood", "wood_plain"], ["tex_stone", "stone"]]:
			_material_cache.set_shader_parameter(pair[0], _maps.get(pair[1]))
			_material_cache.set_shader_parameter(pair[0] + "_n", _maps.get(str(pair[1]) + "_n"))
	return _material_cache


static func _adopt(holder: Node3D, source: Node, far: bool) -> void:
	var copy: Node = source.duplicate()
	for found: Node in copy.find_children("*", "MeshInstance3D", true, false):
		var node := found as MeshInstance3D
		var label: String = str(node.name)
		node.owner = null
		node.get_parent().remove_child(node)
		node.material_override = _material()
		node.layers = LAYER
		# 그림자: 천막, 걸상, 화덕 돌, 솥걸이만
		if far or label == "Inside":
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if far:
			node.visibility_range_begin = FAR_M
			node.visibility_range_begin_margin = 2.0
		else:
			node.visibility_range_end = INSIDE_M if label == "Inside" else FAR_M
			node.visibility_range_end_margin = 2.0
		node.name = label
		holder.add_child(node)
	copy.free()


## 옛 면(천막, 의자, 돌, CampGear 의 도구)을 감추거나 다시 보인다. 불꽃과 빛은 손대지 않는다
static func _show_old(camp: Node3D, on: bool) -> void:
	for label: String in ["Tent", "Benches", "FireRing"]:
		var node := camp.get_node_or_null(label) as Node3D
		if node != null:
			node.visible = on
	var gear: Node = camp.get_node_or_null("CampGear")
	if gear != null:
		(gear as Node3D).visible = on


## 야영지 원점보다 땅이 돋은 곳(불 자리, 천막 앞)에서 화덕과 깔개가 묻히지 않게 그만큼 올린다
static func _settle(camp: Node3D, holder: Node3D) -> void:
	var ground: Array = Structures._ground
	if ground.is_empty():
		return
	for pair: Array in [["FireRing", Vector3(0.0, 0.0, 2.6), 0.14], ["Inside", Vector3(0.6, 0.0, 0.7), 0.09]]:
		var node := holder.get_node_or_null(str(pair[0])) as Node3D
		if node == null:
			continue
		var at: Vector3 = camp.transform * (pair[1] as Vector3)
		node.position.y = clampf(Structures._drawn_y(ground[0], Vector2(at.x, at.z)) - camp.position.y, 0.0, float(pair[2]))


## 다져진 흙, 솔잎과 잔가지, 재, 닳은 길. 땅 모양을 따라 위에서 비춰 칠하고 가장자리는 숲 바닥에 섞인다
static func _ground(holder: Node3D) -> void:
	if not (_maps.get("camp_ground") is Texture2D):
		return
	var decal := Decal.new()
	decal.name = "CampGround"
	decal.size = Vector3(12.0, 0.9, 12.0)
	decal.position = Vector3(0.0, 0.05, 1.1)
	decal.texture_albedo = _maps["camp_ground"]
	decal.texture_normal = _maps.get("camp_ground_n")
	decal.cull_mask = 1
	decal.normal_fade = 0.55
	decal.upper_fade = 0.2
	decal.lower_fade = 0.2
	decal.distance_fade_enabled = true
	decal.distance_fade_begin = 60.0
	decal.distance_fade_length = 15.0
	holder.add_child(decal)


static func dress(camp: Node3D) -> bool:
	if camp == null:
		return false
	var before: Node = camp.get_node_or_null("CampModel")
	if before != null:
		camp.remove_child(before)
		before.free()
	if not use_new or not available():
		_show_old(camp, true)
		return false
	_show_old(camp, false)
	var holder := Node3D.new()
	holder.name = "CampModel"
	camp.add_child(holder)
	_adopt(holder, _near, false)
	_adopt(holder, _far, true)
	_settle(camp, holder)
	_ground(holder)
	return true
