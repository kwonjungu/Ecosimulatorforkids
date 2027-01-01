# 물방울, 고리, 젖은 발자국. 생길 때 값만 적고 움직임은 셰이더가 시각(now)으로 계산한다.
extends Node3D

const DROPS := 800
const RINGS := 160
const PRINTS := 40
const SHEETS := 32
const WAVES := 12  # 물 셰이더가 흔드는 파문 수
const GRAVITY := 9.8

# 방울: 물방울은 렌즈라 아래쪽이 밝고 위쪽이 어둡다. 빠르면 날아가는 쪽으로 늘어나며 옅어진다
const DROP_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled;
uniform float now = 0.0;
uniform vec3 lum = vec3(1.0);
varying float alpha;
varying vec2 sky;
void vertex() {
	float age = now - INSTANCE_CUSTOM.w;
	vec3 v0 = INSTANCE_CUSTOM.xyz;
	vec3 p = MODEL_MATRIX[3].xyz + v0 * age + vec3(0.0, -4.9 * age * age, 0.0);
	vec3 vel = v0 + vec3(0.0, -9.8 * age, 0.0);
	float alive = step(0.0, age) * step(age, COLOR.z) * step(COLOR.y, p.y);
	vec3 dir = normalize(vel + vec3(0.0001));
	vec3 side = normalize(cross(dir, CAMERA_POSITION_WORLD - p) + vec3(0.0001));
	float real = COLOR.x * 0.62;
	// 한 화소보다 작은 방울은 한 화소로 두고 그만큼 옅게 한다(깜박이지 않는다)
	float pixel = 1.5 * distance(CAMERA_POSITION_WORLD, p) / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	float size = max(real, pixel);
	float stretch = min(1.0 + length(vel) * 0.22, 2.2);
	vec3 w = p + side * VERTEX.x * size * alive + dir * VERTEX.y * size * stretch * alive;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(w, 1.0);
	sky = vec2(side.y, dir.y);
	alpha = COLOR.a * clamp(real / size, 0.25, 1.0) / sqrt(stretch);
}
void fragment() {
	vec2 q = (UV - vec2(0.5)) * 2.0;
	float r = length(q);
	float below = smoothstep(-0.3, 0.8, dot(q, -sky));
	float spark = 1.0 - smoothstep(0.0, 0.3, length(q - sky * 0.4));
	ALBEDO = (mix(vec3(0.26, 0.37, 0.44), vec3(0.74, 0.83, 0.89), below) + vec3(0.3) * spark) * lum;
	ALPHA = alpha * clamp(mix(0.42, 0.95, below) + spark, 0.0, 1.0) * (1.0 - smoothstep(0.45, 1.0, r));
}
"""

# 물막과 물줄기: 솟았다가 구멍이 나며 갈라진다. COLOR = (처음 반지름, 끝 반지름, 물기둥이면 1, 알파), CUSTOM = (난 때, 목숨, 높이, 씨)
# 몸 앞의 물마루: 앞이 솟고 양옆으로 낮아지며 뒤로 벌어진다. UV.x = 왼끝에서 오른끝, UV.y = 마루를 가로지름
const BOW_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled;
uniform float now = 0.0;
uniform vec3 lum = vec3(1.0);
uniform float strength = 0.0;
varying float tip;
float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}
float noise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void vertex() {
	float s = UV.x * 2.0 - 1.0;
	float side = abs(s);
	// 뒤로 갈수록 넓게 벌어진다 (몸 앞이 +z)
	float x = sin(s * 1.5708) * 0.34 + sign(s) * side * side * 0.34;
	float z = 0.36 * cos(s * 1.5708) - side * side * 0.42;
	vec2 away = normalize(vec2(x, z + 0.12));
	// 그물 한 칸보다 잔 무늬로 흔들면 면이 깨진 유리처럼 각진다. 느리고 큰 흔들림만 모양에 넣는다
	float sway = noise(vec2(UV.x * 5.0 - now * 0.8, now * 1.6));
	float ridge = sin(3.14159 * pow(UV.y, 1.5));
	tip = strength * (1.0 - side) * (0.65 + 0.7 * sway);
	float across = (UV.y - 0.6) * (0.20 + 0.18 * side);  // 앞은 가파르고 뒤는 길게 눕는다
	VERTEX = vec3(x + away.x * across, ridge * ridge * 0.085 * tip + 0.006, z + away.y * across);
}
void fragment() {
	float side = abs(UV.x * 2.0 - 1.0);
	float ridge = sin(3.14159 * pow(UV.y, 1.5));
	float front = smoothstep(0.45, 0.8, UV.y);  // 앞면은 하늘을 비추고 뒷면은 물빛이 비친다
	float grain = noise(vec2(UV.x * 90.0 - now * 1.5, UV.y * 7.0 + now * 4.0)) * 0.55 + noise(vec2(UV.x * 34.0 + now, UV.y * 4.0 - now * 2.0)) * 0.45;
	float crest = smoothstep(0.72, 1.0, ridge);
	float foam = crest * smoothstep(0.50, 0.74, grain) * smoothstep(0.25, 0.9, tip);
	vec3 water = mix(vec3(0.13, 0.24, 0.32), vec3(0.46, 0.60, 0.70), front * ridge);
	ALBEDO = mix(water, vec3(0.78, 0.86, 0.91), foam) * lum;
	float fade = (1.0 - side) * (1.0 - side) * (1.0 + 2.0 * side);
	ALPHA = clamp(strength * fade * (0.34 * ridge * ridge + 0.6 * foam), 0.0, 1.0);
}
"""

const SHEET_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled;
uniform float now = 0.0;
uniform vec3 lum = vec3(1.0);
varying float age01;
varying float fade;
varying float seed;
varying float squat;
float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}
float noise(vec2 p, float wrap) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float x0 = mod(i.x, wrap), x1 = mod(i.x + 1.0, wrap);
	return mix(mix(hash(vec2(x0, i.y)), hash(vec2(x1, i.y)), f.x), mix(hash(vec2(x0, i.y + 1.0)), hash(vec2(x1, i.y + 1.0)), f.x), f.y);
}
void vertex() {
	float age = now - INSTANCE_CUSTOM.x;
	float t = clamp(age / max(INSTANCE_CUSTOM.y, 0.01), 0.0, 1.0);
	float alive = step(0.0, age) * step(age, INSTANCE_CUSTOM.y);
	seed = INSTANCE_CUSTOM.w;
	age01 = t;
	fade = COLOR.a * (1.0 - t * t) * alive;
	float column = step(0.5, COLOR.z);
	squat = step(0.2, COLOR.z) * (1.0 - column);
	float fan = step(0.35, COLOR.z) * (1.0 - column);  // 앞(+z)으로 차는 부채꼴
	float rise = mix(sin(3.14159 * sqrt(t) * 0.92), 1.0 - 0.35 * t * t, column);
	float radius = mix(COLOR.x, COLOR.y, sqrt(t)) * (1.0 + mix(1.1 * UV.y * UV.y, -0.6 * sin(3.14159 * UV.y), column));
	float a = UV.x * 6.28318 + 0.16 * UV.y * sin(UV.x * 56.549 + seed);
	float ahead = 0.5 + 0.5 * sin(a);
	radius *= mix(1.0, mix(0.45, 1.3, ahead), fan);
	float tall_here = INSTANCE_CUSTOM.z * mix(1.0, mix(0.08, 1.15, ahead * ahead), fan);
	float moved = fan * (COLOR.z - 0.4) * 50.0 * age * exp(-1.6 * age);
	fade *= mix(1.0, smoothstep(0.15, 0.6, ahead), fan);
	VERTEX = vec3(cos(a) * radius, UV.y * tall_here * rise * mix(mix(1.35, 1.1, squat), 1.0, column), sin(a) * radius + moved) * alive;
}
void fragment() {
	// 둘레마다 높이가 다른 가닥: 끝으로 갈수록 가늘어지고 사이가 벌어진다
	float wob = noise(vec2(UV.x * 24.0, UV.y * 6.0 + seed), 24.0) - 0.5;
	float u = UV.x + wob * 0.04;
	float tall = 0.2 + 0.45 * noise(vec2(u * 13.0, seed), 13.0) + 0.55 * pow(noise(vec2(u * 46.0, seed + 5.0), 46.0), 2.0);
	tall = mix(tall, 0.75 + 0.3 * noise(vec2(u * 13.0, seed), 13.0), squat);
	float y = UV.y / tall;
	float body = 1.0 - smoothstep(0.75, 1.0, y);
	float lace = noise(vec2(u * 80.0, UV.y * 7.0 - age01 * 5.0 + seed), 80.0) * 0.6 + noise(vec2(u * 30.0, UV.y * 3.0 - age01 * 3.0), 30.0) * 0.4;
	float hole = smoothstep(-0.03, 0.08, lace - (age01 * 0.55 + y * 0.3 + 0.12));
	// 가닥은 곳곳에서 끊겨 구슬처럼 이어진다
	float thread = smoothstep(0.62, 0.9, noise(vec2(u * 64.0, UV.y * 2.0 - age01 * 2.0 + seed), 64.0)) * smoothstep(0.25, 0.6, noise(vec2(u * 64.0, UV.y * 11.0 - age01 * 9.0), 64.0));
	float foot = smoothstep(0.0, 0.22, UV.y);
	ALBEDO = mix(vec3(0.30, 0.42, 0.50), vec3(0.66, 0.77, 0.84), max(thread, lace * lace)) * lum;
	// 낮은 물막의 윗부분은 가닥 대신 방울로 끊어진다
	vec2 cell = vec2(u * 130.0, UV.y * 13.0 - age01 * 5.0);
	float grain = hash(floor(cell) * 1.7 + seed + 3.0);  // 칸마다 크기와 자리가 다르다
	vec2 off = vec2(grain - 0.5, hash(floor(cell) + seed + 9.0) - 0.5) * 0.4;
	float bead = 1.0 - smoothstep(0.10 + 0.14 * grain, 0.18 + 0.2 * grain, length(fract(cell) - 0.5 - off));
	bead *= step(0.45, hash(floor(cell) + seed));
	// 막이 꺾여 주저앉기 시작하면 구슬은 먼저 사라진다(떨어지는 것은 진짜 방울이 맡는다). 둘레도 고르게 두르지 않고 뭉치로 끊는다
	bead *= (1.0 - smoothstep(0.3, 0.62, age01)) * smoothstep(0.38, 0.62, noise(vec2(u * 9.0, seed + 2.0), 9.0));
	float tip = squat * smoothstep(0.35, 0.65, y);
	thread = mix(thread, bead * 1.9, tip);
	hole *= 1.0 - tip;
	ALPHA = fade * (1.0 + 0.8 * squat) * body * foot * (hole * (0.06 + 0.16 * smoothstep(0.55, 0.85, lace)) + 0.3 * thread);
}
"""

const RING_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, shadows_disabled;
uniform float now = 0.0;
uniform vec3 lum = vec3(1.0);
uniform vec3 tint = vec3(0.80, 0.88, 0.93);
varying float fade;
varying float fill;
varying vec2 seed;
void vertex() {
	seed = fract(INSTANCE_CUSTOM.zz * vec2(13.7, 7.3)) * 50.0;
	float age = now - INSTANCE_CUSTOM.z;
	float life = INSTANCE_CUSTOM.w;
	float t = clamp(age / max(life, 0.01), 0.0, 1.0);
	float alive = step(0.0, age) * step(age, life);
	float radius = mix(COLOR.x, COLOR.y, sqrt(t)) * alive;
	fill = COLOR.z;
	fade = COLOR.a * pow(1.0 - t, 1.5);
	VERTEX.xz *= radius;
	vec3 drift = vec3(INSTANCE_CUSTOM.x, 0.0, INSTANCE_CUSTOM.y) * age;
	VERTEX += (inverse(mat3(MODEL_MATRIX)) * drift);
}
float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}
float noise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void fragment() {
	vec2 q = (UV - vec2(0.5)) * 2.0;
	float n = noise(q * 4.0 + seed);
	float r = length(q) + (n - 0.5) * 0.09;
	float ring = smoothstep(0.74, 0.90, r) * (1.0 - smoothstep(0.90, 0.99, r)) * (0.35 + 0.65 * noise(q * 2.3 - seed));
	ring += 0.3 * smoothstep(0.46, 0.57, r) * (1.0 - smoothstep(0.57, 0.66, r)) * n;
	float foam = (1.0 - smoothstep(0.35, 1.0, r)) * smoothstep(0.45, 0.8, noise(q * 6.0 + seed * 3.0) * 0.6 + n * 0.4);
	float print = 1.0 - smoothstep(0.7, 1.0, r);
	float shape = fill < 0.5 ? ring : (fill < 1.5 ? foam : print);
	ALBEDO = tint * lum;
	ALPHA = fade * shape * (fill > 1.5 ? 1.0 : 0.75);
}
"""

var now: float = 0.0
var drops: MultiMesh
var rings: MultiMesh
var prints: MultiMesh
var _mats: Array = []
var _drop_at := 0
var _ring_at := 0
var _print_at := 0
var _rng := RandomNumberGenerator.new()
var spawned_drops := 0
var spawned_rings := 0
var spawned_prints := 0
var sheets: MultiMesh
var _bow: MeshInstance3D
var water_mats: Array = []  # 물 재질. 파문과 물살을 여기에 넘긴다
var waves := PackedVector4Array()  # (x, z, 시작 때, 닿는 반지름)
var _wave_at := 0
var _waves_new := true
var _sheet_at := 0


func _init() -> void:
	name = "WaterFx"
	_rng.seed = 7
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	var flat := PlaneMesh.new()
	flat.size = Vector2(2.0, 2.0)
	drops = _pool(quad, DROPS, DROP_SHADER, 2)
	rings = _pool(flat, RINGS, RING_SHADER, 1)
	prints = _pool(flat, PRINTS, RING_SHADER, 0)
	(_mats[2] as ShaderMaterial).set_shader_parameter("tint", Vector3(0.025, 0.02, 0.015))
	sheets = _pool(_tube(), SHEETS, SHEET_SHADER, 1)
	_bow = MeshInstance3D.new()
	_bow.mesh = _grid(64, 12)
	var shader := Shader.new()
	shader.code = BOW_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.render_priority = 1
	_mats.append(mat)
	_bow.material_override = mat
	_bow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bow.custom_aabb = AABB(Vector3(-1, -0.2, -1), Vector3(2, 0.6, 2))
	_bow.visible = false
	add_child(_bow)
	waves.resize(WAVES)
	waves.fill(Vector4(0, 0, -100, 0))


## 불러온 뒤: 떠 있던 방울, 고리, 물막, 발자국, 파문을 지운다
func clear() -> void:
	for pool: MultiMesh in [drops, rings, sheets, prints]:
		for i in pool.instance_count:
			pool.set_instance_color(i, Color(0, 0, 0, 0))
			pool.set_instance_custom_data(i, Color(0, 0, -100.0, 0))
	waves.fill(Vector4(0, 0, -100, 0))
	_waves_new = true


func bow(at: Vector3, heading: Vector2, strength: float) -> void:
	_bow.visible = strength > 0.02 and heading.length_squared() > 0.5
	if _bow.visible:
		_bow.position = at
		_bow.rotation.y = atan2(heading.x, heading.y)
		(_bow.material_override as ShaderMaterial).set_shader_parameter("strength", strength)


func _tube() -> ArrayMesh:
	return _grid(72, 5)


func _grid(cols: int, rows: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()
	for j in rows:
		for i in cols + 1:
			verts.append(Vector3.ZERO)
			uvs.append(Vector2(float(i) / cols, float(j) / (rows - 1)))
	for j in rows - 1:
		for i in cols:
			var k: int = j * (cols + 1) + i
			index.append_array([k, k + 1, k + cols + 1, k + 1, k + cols + 2, k + cols + 1])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func sheet(at: Vector3, r0: float, r1: float, height: float, life: float, column: bool = false, alpha: float = 0.9, low: bool = false) -> void:
	sheets.set_instance_transform(_sheet_at, Transform3D(Basis.IDENTITY, at))
	sheets.set_instance_color(_sheet_at, Color(r0, r1, 1.0 if column else (0.3 if low else 0.0), alpha))
	sheets.set_instance_custom_data(_sheet_at, Color(now, life, height, _rng.randf() * 37.0))
	_sheet_at = (_sheet_at + 1) % SHEETS


## 물 셰이더에 파문 시각과 발 둘레 물살을 넘긴다. wake = (x, z, 방향 x, 방향 z), strength 0~1
func push_water(here: Vector2, wake: Vector4, strength: float) -> void:
	for mat: ShaderMaterial in water_mats:
		mat.set_shader_parameter("ripple_now", now)
		mat.set_shader_parameter("ripple_near", Vector3(here.x, here.y, 9.0))
		mat.set_shader_parameter("wake", wake)
		mat.set_shader_parameter("wake_strength", strength)
		if _waves_new:
			mat.set_shader_parameter("ripples", waves)
	_waves_new = false


func _pool(mesh: Mesh, count: int, code: String, priority: int) -> MultiMesh:
	var shader := Shader.new()
	shader.code = code
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.render_priority = priority
	_mats.append(mat)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = count
	for i in count:
		mm.set_instance_transform(i, Transform3D.IDENTITY)
		mm.set_instance_color(i, Color(0, 0, 0, 0))
		mm.set_instance_custom_data(i, Color(0, 0, -100.0, 0))
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.custom_aabb = AABB(Vector3(-2000, -100, -2000), Vector3(4000, 400, 4000))
	add_child(node)
	return mm


## 물이 받는 빛. lum은 해가 준 밝기(해가 없으면 0.18)다. 해가 지면 땅과 똑같이 둘레 빛과 지평선 빛을 받는다
func lit(lum: float) -> Vector3:
	var world: World3D = get_world_3d() if is_inside_tree() else null
	var env: Environment = world.environment if world != null else null
	if env == null or env.ambient_light_source != Environment.AMBIENT_SOURCE_COLOR:
		return Vector3.ONE * lum
	var sky: Color = env.fog_light_color if env.fog_enabled else Color.WHITE
	var bright: float = maxf(sky.get_luminance(), 0.05)
	var round_light: Color = env.ambient_light_color * env.ambient_light_energy * 0.4
	var out := Vector3.ZERO
	for i in 3:
		var hue: float = lerpf(1.0, clampf(sky[i] / bright, 0.6, 1.6), 0.5)
		out[i] = minf(maxf(lum - 0.18, 0.0) + round_light[i] * hue, 1.0)
	return out


func advance(delta: float, lum: float) -> void:
	var light: Vector3 = lit(lum)
	now += delta
	for mat: ShaderMaterial in _mats:
		mat.set_shader_parameter("now", now)
		mat.set_shader_parameter("lum", light)


## 방울 하나. floor_y 아래로 내려가면 사라지고, ring이면 떨어진 자리에 작은 고리를 남긴다
func drop(at: Vector3, velocity: Vector3, size: float, floor_y: float, ring: bool = false, alpha: float = 0.75) -> void:
	var disc: float = velocity.y * velocity.y + 2.0 * GRAVITY * maxf(0.0, at.y - floor_y)
	var fall: float = (velocity.y + sqrt(disc)) / GRAVITY
	drops.set_instance_transform(_drop_at, Transform3D(Basis.IDENTITY, at))
	drops.set_instance_color(_drop_at, Color(size, floor_y, fall + 0.02, alpha))
	drops.set_instance_custom_data(_drop_at, Color(velocity.x, velocity.y, velocity.z, now))
	_drop_at = (_drop_at + 1) % DROPS
	spawned_drops += 1
	if ring:
		var land := Vector3(at.x + velocity.x * fall, floor_y, at.z + velocity.z * fall)
		ring_at(land, 0.02, 0.11, 0.6, 0.45, Vector2.ZERO, fall)


## 물낯의 고리. fill 0은 고리, 1은 거품
func ring_at(at: Vector3, r0: float, r1: float, life: float, alpha: float, drift: Vector2 = Vector2.ZERO, wait: float = 0.0, fill: float = 0.0, tilt: Basis = Basis.IDENTITY) -> void:
	var shown: float = alpha
	if fill < 0.5 and r1 >= 0.25:  # 큰 고리는 흰 선 대신 물낯의 기울기로 보인다
		waves[_wave_at] = Vector4(at.x, at.z, now + wait, r1)
		_wave_at = (_wave_at + 1) % WAVES
		_waves_new = true
		shown = alpha * 0.07
	elif fill < 0.5:
		shown = alpha * 0.14
	elif fill < 1.5:
		shown = alpha * 0.22
	rings.set_instance_transform(_ring_at, Transform3D(tilt, at + Vector3(0, 0.012, 0)))
	rings.set_instance_color(_ring_at, Color(r0, r1, fill, shown))
	rings.set_instance_custom_data(_ring_at, Color(drift.x, drift.y, now + wait, life))
	_ring_at = (_ring_at + 1) % RINGS
	spawned_rings += 1


## 마른 땅의 젖은 발자국
func footprint(at: Vector3, yaw: float, wet: float) -> void:
	var basis := Basis(Vector3.UP, yaw).scaled_local(Vector3(0.075, 1.0, 0.145))
	prints.set_instance_transform(_print_at, Transform3D(basis, at + Vector3(0, 0.02, 0)))
	prints.set_instance_color(_print_at, Color(1.0, 1.0, 2.0, 0.75 * wet))
	prints.set_instance_custom_data(_print_at, Color(0, 0, now, 30.0))
	_print_at = (_print_at + 1) % PRINTS
	spawned_prints += 1


func _around(spread: float) -> Vector3:
	var a: float = _rng.randf() * TAU
	return Vector3(cos(a), 0.0, sin(a)) * spread * _rng.randf_range(0.5, 1.0)


## 작은 것이 많고 큰 것은 드물다
func _size(small: float, big: float) -> float:
	var r: float = _rng.randf()
	return lerpf(small, big, r * r * r)


## 한 갈래 물줄기: 같은 쪽으로 빠르기만 다른 방울 넷. 날면서 벌어져 줄기가 끊기는 것처럼 보인다
func _jet(from: Vector3, v: Vector3, width: float, floor_y: float, ring: bool) -> void:
	for k in 4:
		var f: float = 1.0 - 0.06 * k + _rng.randf_range(-0.035, 0.035)
		drop(from + _around(0.012), v * f + _around(0.07), width * (1.0 - 0.17 * k), floor_y, ring and k == 0, 0.85)


## 발이 물을 친 쪽: 나아가는 중이면 앞과 옆으로 몰리고(뒤로는 거의 없다), 서 있으면 아무 쪽이나
func _kicked(carry: Vector3) -> Vector3:
	var a: float = _rng.randf() * TAU
	if Vector2(carry.x, carry.z).length() > 0.5:
		a = atan2(carry.z, carry.x) + _rng.randfn(0.0, 0.8)
	return Vector3(cos(a), 0.0, sin(a))


## 디딜 때 얇은 막이 솟았다가 줄기와 방울로 갈라진다. power 0~1
func crown(at: Vector3, power: float, carry: Vector3) -> void:
	sheet(at, 0.08, 0.26 + 0.26 * power, 0.055 + 0.1 * power, 0.3 + 0.14 * power, false, 0.9, true)
	var jets: int = int(6 + 8 * power)
	for i in jets:
		var out: Vector3 = _kicked(carry)
		var v: Vector3 = out * _rng.randf_range(0.2, 1.1) * (1.0 + 1.1 * power) + carry * 0.3
		v.y = _rng.randf_range(0.4, 1.9) * (0.8 + 1.2 * power)
		_jet(at + out * _rng.randf_range(0.03, 0.16) + Vector3(0, 0.03, 0), v, _size(0.005, 0.015), at.y, i % 2 == 0)
	for i in int(10 + 24 * power):
		var out: Vector3 = _kicked(carry) * _rng.randf_range(0.3, 1.0)
		var v: Vector3 = out * _rng.randf_range(0.4, 1.7) * (1.0 + power) + carry * 0.35
		v.y = _rng.randf_range(0.3, 2.3) * (0.8 + 1.2 * power)
		drop(at + out * 0.1, v, _size(0.003, 0.016), at.y, i % 3 == 0)
	ring_at(at, 0.08, 0.45 + 0.5 * power, 1.0 + 0.6 * power, 0.55)
	ring_at(at, 0.06, 0.16 + 0.22 * power, 0.45, 0.8, Vector2.ZERO, 0.0, 1.0)


## 물속에서 다리를 앞으로 차면 정강이 앞의 물이 낮은 부채꼴로 밀려 솟는다. push 0~1
func fan(at: Vector3, forward: Vector2, push: float, speed: float) -> void:
	var turn := Basis(Vector3.UP, atan2(forward.x, forward.y))
	sheets.set_instance_transform(_sheet_at, Transform3D(turn, at))
	sheets.set_instance_color(_sheet_at, Color(0.07, 0.2 + 0.22 * push, 0.4 + 0.02 * clampf(speed * 0.45, 0.0, 4.0), 0.55 + 0.4 * push))
	sheets.set_instance_custom_data(_sheet_at, Color(now, 0.3 + 0.16 * push, 0.05 + 0.13 * push, _rng.randf() * 37.0))
	_sheet_at = (_sheet_at + 1) % SHEETS
	var ahead := Vector3(forward.x, 0.0, forward.y)
	var side := Vector3(-forward.y, 0.0, forward.x)
	for i in int(4 + 9 * push):  # 끝에서 끊어지는 줄기
		var out: Vector3 = (ahead + side * _rng.randf_range(-0.9, 0.9)).normalized()
		var v: Vector3 = out * speed * _rng.randf_range(0.35, 0.75)
		v.y = _rng.randf_range(0.5, 1.2) * (0.7 + 1.1 * push)
		_jet(at + out * 0.09 + Vector3(0, 0.02, 0), v, _size(0.006, 0.013), at.y, i % 3 == 0)
	for i in int(8 + 26 * push):
		var out: Vector3 = (ahead + side * _rng.randf_range(-1.3, 1.3)).normalized()
		var v: Vector3 = out * speed * _rng.randf_range(0.25, 0.9)
		v.y = _rng.randf_range(0.4, 1.7) * (0.6 + 1.0 * push)
		drop(at + out * _rng.randf_range(0.05, 0.16), v, _size(0.004, 0.014), at.y, i % 6 == 0)


## 발을 뺄 때 발뒤꿈치가 물기둥을 끌어 올리고, 끊어지며 떨어진다
func strand(at: Vector3, carry: Vector3, power: float) -> void:
	var forward := Vector3(carry.x, 0.0, carry.z)
	sheet(at, 0.03, 0.012, 0.1 + 0.14 * power, 0.26 + 0.08 * power, true)
	for i in int(5 + 7 * power):
		var k: float = _rng.randf()
		var v: Vector3 = forward * (0.4 + 0.6 * k) + _around(0.16)
		v.y = 0.4 + 1.0 * k + 0.6 * power
		_jet(at + _around(0.035) + Vector3(0, 0.03 + 0.1 * k, 0), v, _size(0.004, 0.01), at.y, i % 3 == 0)
	ring_at(at, 0.05, 0.3, 0.8, 0.4)


## 뛰어들 때의 큰 첨벙임
func plunge(at: Vector3, carry: Vector3) -> void:
	sheet(at, 0.2, 0.55, 0.5, 0.6)
	sheet(at, 0.12, 0.3, 0.35, 0.45)
	for i in 20:
		var out: Vector3 = _around(1.0)
		var v: Vector3 = out * _rng.randf_range(0.6, 1.8) + carry * 0.4
		v.y = _rng.randf_range(1.6, 4.0)
		_jet(at + out * 0.25, v, _size(0.01, 0.024), at.y, i % 2 == 0)
	for i in 70:
		var out: Vector3 = _around(1.0)
		var v: Vector3 = out * _rng.randf_range(0.6, 2.4) + carry * 0.4
		v.y = _rng.randf_range(1.0, 4.2)
		drop(at + out * 0.2, v, _size(0.004, 0.028), at.y, i % 6 == 0, 0.85)
	for i in 3:
		ring_at(at, 0.2, 1.1 + 0.6 * i, 1.6 + 0.3 * i, 0.6, Vector2.ZERO, 0.12 * i)
	ring_at(at, 0.25, 0.8, 1.1, 0.95, Vector2.ZERO, 0.0, 1.0)


## 젖은 옷에서 떨어지는 방울
func drip(at: Vector3, floor_y: float, on_water: bool) -> void:
	drop(at, _around(0.1), 0.008, floor_y, on_water, 0.65)
