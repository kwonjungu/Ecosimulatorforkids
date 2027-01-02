# file: render/water_mist.gd
extends MultiMeshInstance3D
# 새벽 물안개(01-02): 늪과 호수의 물낯에 낮게 깔린 안개 판. 멀리 있는 물에 서고, 다가가면 옅어진다.
# 가까이(64m 안)의 입체 안개는 render/volumetrics.gd 가 따로 그린다

const REACH_M := 440.0  # 이보다 먼 물에는 놓지 않는다
const MOVE_M := 60.0    # 이만큼 걸으면 다시 놓는다
const MOST := 150       # 판 수 한도
const SHADER_CODE := """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, world_vertex_coords;
uniform sampler2D puffs : filter_linear_mipmap, repeat_enable;
uniform vec3 tint : source_color;
uniform float strength;
uniform float reach;
uniform vec2 drift;
uniform sampler2D depth_map : hint_depth_texture, filter_nearest;
varying flat vec4 v_own;
varying flat float v_away;
void vertex() {
	v_own = INSTANCE_CUSTOM;
	vec3 at = MODEL_MATRIX[3].xyz;
	at.xz += drift * sin(TIME * 0.05 + v_own.r * 6.28) * 6.0;
	vec3 to = CAMERA_POSITION_WORLD - at;
	v_away = length(to.xz);
	vec3 right = normalize(vec3(to.z, 0.0, -to.x) + vec3(0.0001, 0.0, 0.0));
	VERTEX = at + right * (UV.x - 0.5) * length(MODEL_MATRIX[0].xyz) + vec3(0.0, (1.0 - UV.y) * length(MODEL_MATRIX[1].xyz), 0.0);
	NORMAL = vec3(0.0, 1.0, 0.0);
}
void fragment() {
	float up = 1.0 - UV.y;
	float body = smoothstep(0.0, 0.38, UV.x) * smoothstep(0.0, 0.38, 1.0 - UV.x) * smoothstep(0.0, 0.12, up) * pow(1.0 - up, 1.5);
	vec2 at = vec2(UV.x * 0.55 + v_own.r * 7.0 + TIME * 0.0035, up * 0.16 + v_own.g * 5.0);
	float puff = texture(puffs, at).r * 0.65 + texture(puffs, at * 2.3 + vec2(0.31 - TIME * 0.002, 0.17)).r * 0.35;
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, textureLod(depth_map, SCREEN_UV, 0.0).r, 1.0);
	float gap = max(VERTEX.z - behind.z / behind.w, 0.0);
	ALBEDO = tint;
	ALPHA = clamp(strength * (0.55 + 0.45 * v_own.b) * body * smoothstep(0.18, 0.62, puff) * smoothstep(0.0, 5.0, gap) * smoothstep(16.0, 75.0, v_away) * (1.0 - smoothstep(reach - 110.0, reach, v_away)), 0.0, 1.0);
}
"""

static var _shader: Shader = null
static var _puffs: ImageTexture = null
var _from := Vector2.INF
var _ways_id: int = 0

## 05:30~07:30 이 짙고 09:20 이면 걷힌다
static func hour_share(minute: float) -> float:
	return smoothstep(250.0, 330.0, minute) * (1.0 - smoothstep(450.0, 560.0, minute))

## 바람이 불면 흩어지고 비가 오면 거의 없다
static func sky_share(weather: Dictionary) -> float:
	var wind: float = float(weather.get("wind_mps", 1.0))
	var still: float = 1.0 - 0.85 * smoothstep(2.5, 7.0, wind)
	return still * float({"CLEAR": 1.0, "FOG": 1.0, "CLOUDY": 0.8, "RAIN": 0.3, "GUST": 0.0}.get(String(weather.get("kind", "CLEAR")), 0.7))

## 안개 판의 자리 [x, 물낯, z, 너비, 높이, 난수 셋]. 호수 칸 둘에 하나꼴, 가까운 것부터
static func spots(ways: Dictionary, center: Vector2) -> Array:
	var out: Array = []
	var n: int = int(ways.get("size", 0))
	var cell: float = float(ways.get("cell_size", 16.0))
	var lake: PackedByteArray = ways.get("lake_mask", PackedByteArray())
	var level: PackedFloat32Array = ways.get("river_surface", PackedFloat32Array())
	if n <= 0 or lake.size() != n * n or level.size() != n * n:
		return out
	var half: float = n * cell * 0.5
	var low := Vector2i(((center - Vector2(REACH_M, REACH_M) + Vector2(half, half)) / cell).floor()).clampi(0, n - 1)
	var high := Vector2i(((center + Vector2(REACH_M, REACH_M) + Vector2(half, half)) / cell).ceil()).clampi(0, n - 1)
	for z: int in range(low.y, high.y + 1):
		for x: int in range(low.x, high.x + 1):
			var id: int = z * n + x
			if lake[id] != 1 or (x + z) % 2 != 0 or not is_finite(level[id]):
				continue
			var dice := RandomNumberGenerator.new()
			dice.seed = id * 7919 + 17
			var at := Vector2((x + 0.5) * cell - half, (z + 0.5) * cell - half) + Vector2(dice.randf() - 0.5, dice.randf() - 0.5) * cell
			var away: float = at.distance_to(center)
			if away < REACH_M:
				out.append([away, at.x, level[id], at.y, dice.randf_range(38.0, 76.0), dice.randf_range(2.6, 5.6), dice.randf(), dice.randf(), dice.randf()])
	out.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	if out.size() > MOST:  # 넓은 물에서는 고르게 솎는다
		var kept: Array = []
		for i: int in MOST:
			kept.append(out[int(float(i) * out.size() / MOST)])
		out = kept
	return out

static func _bake() -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.seed = 52
	noise.frequency = 0.02
	noise.fractal_octaves = 4
	var image: Image = noise.get_seamless_image(128, 128)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func _init() -> void:
	name = "WaterMist"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3(-2000, -50, -2000), Vector3(4000, 300, 4000))
	visible = false
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER_CODE
		_puffs = _bake()
	var paint := ShaderMaterial.new()
	paint.shader = _shader
	paint.render_priority = 3  # 물낯(1)과 물 위의 짐승(2)보다 나중에. 같으면 물이 안개를 덮는다
	paint.set_shader_parameter("puffs", _puffs)
	paint.set_shader_parameter("reach", REACH_M)
	material_override = paint

func lay(ways: Dictionary, center: Vector2) -> int:
	_from = center
	var rows: Array = spots(ways, center)
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.use_custom_data = true
	many.mesh = QuadMesh.new()
	many.instance_count = rows.size()
	var data := PackedFloat32Array()
	for r: Array in rows:
		data.append_array(PackedFloat32Array([r[4], 0, 0, r[1], 0, r[5], 0, r[2] - 0.15, 0, 0, 1, r[3], r[6], r[7], r[8], 0]))
	if not rows.is_empty():
		many.buffer = data
	multimesh = many
	return rows.size()

## main_air 가 부른다. 걸친 물안개의 세기를 돌려준다
static func follow(parent: Node, world: Object, env: Environment, at: Vector2, minute: float, weather: Dictionary) -> float:
	var power: float = hour_share(minute) * sky_share(weather)
	var node: MultiMeshInstance3D = parent.get_node_or_null("WaterMist") as MultiMeshInstance3D
	if power <= 0.01 or env == null or not world.has_method("get_world_data"):
		if node != null:
			node.visible = false
		return 0.0
	var data: Variant = world.call("get_world_data")
	var ways: Variant = (data as Dictionary).get("waterways") if data is Dictionary else null
	if not (ways is Dictionary):
		return 0.0
	if node == null:
		node = new()
		parent.add_child(node)
	if node._from.distance_to(at) > MOVE_M or not node._from.is_finite():
		node.lay(ways, at)
	node.visible = node.multimesh != null and node.multimesh.instance_count > 0
	var paint: ShaderMaterial = node.material_override
	paint.set_shader_parameter("strength", 1.1 * power)
	paint.set_shader_parameter("tint", env.fog_light_color.lerp(Color(0.95, 0.94, 0.92), 0.18 * smoothstep(300.0, 380.0, minute)))  # 해가 뜨면 둘레보다 조금 희다
	paint.set_shader_parameter("drift", Vector2(0.8, 0.5))
	return power
