# file: render/rain_curtain.gd
extends Node3D
# 비 장막: 눈을 둘러싼 위아래 뾰족한 통 두세 겹에 구운 빗줄기 그림을 흘린다. 앞의 나무와 바위 뒤는 깊이 검사가 가린다

const RADII: Array = [3.0, 9.0, 24.0]
const REPEATS: Array = [10, 20, 32]  # 한 바퀴에 그림을 까는 수(정수라야 이음이 없다)
const TILE_H: Array = [2.4, 4.0, 7.0]  # 그림 한 장의 높이(m)
const OPACITY: Array = [0.38, 0.46, 0.56]
# 겹마다 옆모습 (반지름 비율, 높이 비율, 진하기). 가까운 겹의 아랫부분은 땅 위에 뜬다(내려다봐도 빈 원이 없게).
# 먼 겹은 아래로 갈수록 옅어 땅과 만나는 자리에 금이 안 생긴다
const PROFILES: Array = [
	[Vector3(0.02, -0.3, 0.0), Vector3(0.45, -0.27, 0.7), Vector3(1.0, -0.14, 1.0), Vector3(1.0, 0.9, 1.0), Vector3(0.5, 1.8, 0.6), Vector3(0.02, 2.8, 0.0)],
	[Vector3(0.02, -2.6, 0.0), Vector3(0.6, -1.2, 0.0), Vector3(1.0, -0.3, 0.0), Vector3(1.0, 0.02, 1.0), Vector3(1.0, 0.9, 1.0), Vector3(0.5, 1.8, 0.6), Vector3(0.02, 2.8, 0.0)],
	[Vector3(0.02, -2.6, 0.0), Vector3(0.6, -1.0, 0.0), Vector3(1.0, -0.16, 0.0), Vector3(1.0, -0.06, 0.35), Vector3(1.0, 0.1, 1.0), Vector3(1.0, 0.9, 1.0), Vector3(0.5, 1.8, 0.6), Vector3(0.02, 2.8, 0.0)],
]
const SOFT: Array = [0.8, 3.0, 6.0]  # 겹마다 땅과 만나는 데서 옅어지는 거리(m)
const DRIZZLE: Array = [0.14, 0.95, 1.0]  # 보슬비일 때 겹마다 진하기
const FALL_MPS := 8.5
const RAMP_SEC := 5.0  # 비가 시작되고 그치는 데 걸리는 시간

const SHADER_CODE := """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform sampler2D streaks : filter_linear_mipmap, repeat_enable;
uniform vec3 tint;
uniform vec3 haze_tint;
uniform float alpha;
uniform float extra;
uniform float haze;
uniform float stretch;
uniform float phase;
uniform float fine;  // 보슬비 무늬(G: 가늘고 짧은 줄기)를 섞는 몫
uniform float soft = 2.0;  // 뒤의 것(땅, 물, 나무)과 만나는 데서 옅어지는 거리(m)
uniform sampler2D depth_map : hint_depth_texture, filter_nearest;
void fragment() {
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, textureLod(depth_map, SCREEN_UV, 0.0).r, 1.0);
	float gap = max(VERTEX.z - behind.z / behind.w, 0.0);
	vec2 uv = vec2(UV.x, UV.y * stretch - phase);
	vec2 one = texture(streaks, uv).rg;
	vec2 two = texture(streaks, vec2(uv.x * 2.0 + 0.43, uv.y + 0.53)).rg;
	float a = mix(one.r, one.g, fine);
	float b = mix(two.r, two.g, fine);
	float drop = clamp(a + b * extra, 0.0, 1.0) * alpha * smoothstep(0.0, soft, gap);
	float mist = haze * smoothstep(0.0, soft * 3.0, gap);  // 먼 안개는 거리만큼 서서히 낀다
	float total = drop + mist * (1.0 - drop);
	ALBEDO = mix(haze_tint, tint, drop / max(total, 0.001));
	ALPHA = total * COLOR.a;
}
"""

static var _baked: ImageTexture = null
static var _shader: Shader = null

var intensity: float = 0.0
var goal: float = 0.0
var shelter: float = 0.0
var shelter_goal: float = 0.0
var light: float = 0.9
var wind := Vector2.ZERO
var layers: Array[MeshInstance3D] = []
var low: bool = false
var _rate: float = 0.2
var _phase: Array = [0.0, 0.33, 0.67]

func _init() -> void:
	name = "RainCurtain"
	process_priority = 100  # 카메라가 움직인 뒤에 따라간다
	visible = false
	if _baked == null:
		_baked = bake()
		_shader = Shader.new()
		_shader.code = SHADER_CODE
	for i in 3:
		var mat := ShaderMaterial.new()
		mat.shader = _shader
		mat.set_shader_parameter("streaks", _baked)
		mat.set_shader_parameter("soft", float(SOFT[i]))
		var layer := MeshInstance3D.new()
		layer.mesh = shell(PROFILES[i], float(RADII[i]), int(REPEATS[i]), float(TILE_H[i]))
		layer.material_override = mat
		layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		layer.sorting_offset = -float(RADII[i])
		add_child(layer)
		layers.append(layer)

## 가는 빗줄기를 흩은 그림 한 장. 위아래와 좌우가 이어진다. 씨가 같아 늘 같은 그림이다
static func bake() -> ImageTexture:
	var w := 256
	var h := 512
	var data := PackedByteArray()
	data.resize(w * h * 2)  # R: 비, G: 보슬비
	var rng := RandomNumberGenerator.new()
	rng.seed = 60101
	for n in 210:
		var cx: float = rng.randf() * w
		var top: int = rng.randi_range(0, h - 1)
		var length: int = rng.randi_range(36, 120)
		var half: float = rng.randf_range(0.9, 1.7)
		var strength: float = rng.randf_range(0.35, 1.0)
		for j in length:
			var t: float = float(j) / float(length)
			var along: float = minf(t / 0.55, 1.0) * clampf((1.0 - t) / 0.12, 0.0, 1.0)
			for x in range(int(floor(cx - half)), int(ceil(cx + half)) + 1):
				var a: float = clampf(1.0 - absf(float(x) + 0.5 - cx) / half, 0.0, 1.0) * along * strength
				var at: int = (posmod(top + j, h) * w + posmod(x, w)) * 2
				data[at] = maxi(data[at], int(a * 255.0))
	for n in 900:  # 보슬비: 한 칸 굵기의 짧은 점선
		var x: int = rng.randi_range(0, w - 1)
		var top: int = rng.randi_range(0, h - 1)
		var length: int = rng.randi_range(7, 16)
		var strength: float = rng.randf_range(0.4, 1.0)
		for j in length:
			var at: int = (posmod(top + j, h) * w + x) * 2 + 1
			data[at] = maxi(data[at], int(sin(PI * (float(j) + 0.5) / float(length)) * strength * 255.0))
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RG8, data)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

## 안에서 보는 통. 위아래 끝은 뾰족하게 모으고 옅게 사라지게 해 어디를 봐도 끝이 없다
static func shell(profile: Array, radius: float, repeat: int, tile_h: float) -> ArrayMesh:
	var segments := 48
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var index := PackedInt32Array()
	var along := 0.0  # 옆모습을 따라 잰 길이. 납작한 아랫면에서도 줄기 길이가 늘어지지 않는다
	var last: Vector3 = profile[0]
	for ring: Vector3 in profile:
		along += Vector2(ring.x - last.x, ring.y - last.y).length() * radius
		last = ring
		for s in segments + 1:
			var a: float = TAU * float(s % segments) / float(segments)
			var y: float = ring.y * radius
			verts.append(Vector3(cos(a) * ring.x * radius, y, sin(a) * ring.x * radius))
			uvs.append(Vector2(float(s) / float(segments) * float(repeat), -along / tile_h))
			colors.append(Color(1, 1, 1, ring.z))
	for r in profile.size() - 1:
		for s in segments:
			var p: int = r * (segments + 1) + s
			var q: int = p + segments + 1
			index.append_array(PackedInt32Array([p, q, p + 1, p + 1, q, q + 1]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## target: 비의 세기 0..1, covered: 가려진 정도(0 트임, 1 지붕 밑). snap이면 바로 맞춘다
func aim(target: float, wind_ms: Vector2, brightness: float, covered: float, snap: bool) -> void:
	var next: float = clampf(target, 0.0, 1.0)
	if not is_equal_approx(next, goal):
		goal = next
		_rate = maxf(absf(goal - intensity), 0.01) / RAMP_SEC
	wind = wind_ms.limit_length(4.0)
	light = clampf(brightness, 0.0, 1.0)
	shelter_goal = clampf(covered, 0.0, 1.0)
	if snap:
		intensity = goal
		shelter = shelter_goal

func step(delta: float, eye: Vector3) -> void:
	intensity = move_toward(intensity, goal, _rate * delta)
	shelter = move_toward(shelter, shelter_goal, delta * 1.5)
	visible = intensity > 0.001
	if not visible:
		return
	var fall := Vector3(wind.x, -FALL_MPS, wind.y).normalized()
	transform = Transform3D(Basis(Quaternion(Vector3.DOWN, fall)), eye)
	var k: float = intensity
	var shown: float = clampf(k / 0.12, 0.0, 1.0)
	var stretch: float = lerpf(1.3, 1.0, k)
	var speed: float = lerpf(0.55, 1.0, k) * FALL_MPS
	var mild: float = 1.0 - smoothstep(0.2, 0.4, k)  # 보슬비 몫
	var keep: Array = [1.0 - shelter, 1.0 - 0.75 * shelter, 1.0]
	var gloom: float = shelter if shelter_goal < 0.9 else 0.0  # 숲 안: 짙은 가지 앞의 줄기는 바깥보다 옅고 어둡게
	for i in 3:
		var layer: MeshInstance3D = layers[i]
		layer.visible = float(keep[i]) > 0.01 and not (low and i == 1)
		_phase[i] = fposmod(float(_phase[i]) + delta * speed / float(TILE_H[i]), 1.0)
		var mat := layer.material_override as ShaderMaterial
		mat.set_shader_parameter("tint", Vector3(0.66, 0.73, 0.83) * light * (1.0 - 0.6 * gloom))
		# 밤의 뿌연 막은 하늘보다 밝아 온 화면을 띄운다. 줄기(tint)는 그대로 두고 막만 가라앉힌다
		mat.set_shader_parameter("haze_tint", Vector3(0.36, 0.41, 0.49) * light * lerpf(0.35, 1.0, smoothstep(0.15, 0.6, light)))
		var solid: float = lerpf(lerpf(0.45, 1.0, k), float(DRIZZLE[i]), mild)  # 보슬비는 가까운 겹이 거의 안 보인다
		mat.set_shader_parameter("alpha", float(OPACITY[i]) * solid * shown * float(keep[i]) * (1.0 - 0.6 * gloom))
		mat.set_shader_parameter("fine", mild)
		mat.set_shader_parameter("extra", maxf(smoothstep(0.25, 0.85, k), mild))
		mat.set_shader_parameter("haze", (0.3 * smoothstep(0.15, 0.95, k) + 0.17 * mild * shown) if i == 2 else 0.0)  # 보슬비는 먼 데가 살짝 뿌옇다
		mat.set_shader_parameter("stretch", stretch)
		mat.set_shader_parameter("phase", float(_phase[i]))

func _process(delta: float) -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera != null:
		step(delta, camera.global_position)
