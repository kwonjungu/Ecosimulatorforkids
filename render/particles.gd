# file: render/particles.gd
extends RefCounted

const KINDS := ["rain", "splash", "spray", "pollen", "falling_leaves", "firefly", "footstep", "grass_insects", "dust"]

# 바람 벡터(m/s)에 곱하는 종류별 비율. 가벼운 것은 많이, 무거운 물방울은 적게.
const WIND_WEIGHT := {"pollen": 0.3, "falling_leaves": 0.05, "dust": 0.15, "footstep": 0.1, "spray": 0.1, "grass_insects": 0.05, "firefly": 0.05, "splash": 0.05}
const MAX_ACTIVE_NODES := 24
const MAX_TOTAL_PARTICLES := 4000

var _parent: Node3D = null
var _ready: bool = false
var _max_active_nodes: int = MAX_ACTIVE_NODES
var _max_total_particles: int = MAX_TOTAL_PARTICLES
var _active: Dictionary = {}
var _pool: Dictionary = {}
var _next_handle: int = 1
var _shared_texture: ImageTexture = null
var _shared_material: StandardMaterial3D = null
var _surface_centers: Dictionary = {}
var _surface_points: Dictionary = {}
var _kind_base: Dictionary = {}
var _light_by_kind: Dictionary = {}
var _lean_on: bool = false  # 놀이(main_air)만 켠다
var _lean := Vector2.ZERO  # 빗줄기를 눕히는 바람(m/s)
## 발걸음용: 먼지와 물 튐 노드를 늘 보이게 두고 뿜기만 켜고 끈다. 껐다 켜며 다시 시작하면 그리기 스레드를 기다리고 미리 계산이 몰린다
var keep_visible: bool = false
const KEPT_KINDS := ["footstep", "splash"]

static func get_default_amount(kind: String) -> int:
	match kind:
		"rain":
			return 1000
		"splash":
			return 300
		"spray":
			return 220
		"pollen":
			return 120
		"falling_leaves":
			return 160
		"firefly":
			return 90
		"footstep":
			return 48
		"grass_insects":
			return 60
		"dust":
			return 60
	return 0

func setup(parent: Node3D, max_active_nodes: int = MAX_ACTIVE_NODES, max_total_particles: int = MAX_TOTAL_PARTICLES) -> void:
	var parent_changed: bool = not is_instance_valid(_parent) or not is_instance_valid(parent) or _parent != parent
	if not is_instance_valid(_parent):
		_active.clear()
		_pool.clear()
	if _ready:
		release_all()
	if parent_changed:
		_surface_centers.clear()
		_surface_points.clear()
		for k in _pool.keys():
			for pooled_node: GPUParticles3D in _pool[k]:
				if pooled_node != null and is_instance_valid(pooled_node):
					if pooled_node.get_parent() != null:
						pooled_node.get_parent().remove_child(pooled_node)
					pooled_node.free()
		_pool.clear()
	_parent = parent
	_max_active_nodes = maxi(0, max_active_nodes)
	_max_total_particles = maxi(0, max_total_particles)
	_ready = is_instance_valid(parent)
	_ensure_resources()

func _ensure_resources() -> void:
	if _shared_texture != null and _shared_material != null:
		return
	var img: Image = Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in range(32):
		for x in range(32):
			var dx: float = (float(x) + 0.5 - 16.0) / 16.0
			var dy: float = (float(y) + 0.5 - 16.0) / 16.0
			var d: float = sqrt(dx * dx + dy * dy)
			var a: float = clampf(1.0 - d, 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a * a))
	_shared_texture = ImageTexture.create_from_image(img)
	_shared_material = StandardMaterial3D.new()
	_shared_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shared_material.albedo_texture = _shared_texture
	_shared_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_shared_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

## 땅에 튄 빗방울: 밑동의 얇은 테와 바깥으로 솟는 짧은 물 줄기 일곱 가닥, 끝에 작은 방울
var _crown: ImageTexture = null

func _crown_texture() -> ImageTexture:
	if _crown != null:
		return _crown
	var img: Image = Image.create(64, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color(1.0, 1.0, 1.0, 0.0))
	var put := func(x: float, y: float, a: float) -> void:
		var px: int = int(x)
		var py: int = int(y)
		if px >= 0 and px < 64 and py >= 0 and py < 32 and a > img.get_pixel(px, py).a:
			img.set_pixel(px, py, Color(1.0, 1.0, 1.0, a))
	for i in 96:  # 밑동 테
		var t: float = TAU * float(i) / 96.0
		put.call(32.0 + cos(t) * 17.0, 27.0 + sin(t) * 3.5, 0.45)
	for k: Array in [[-1.25, 22.0], [-0.85, 17.0], [-0.42, 21.0], [0.05, 14.0], [0.5, 20.0], [0.9, 16.0], [1.3, 23.0]]:  # [세로에서 벌어진 각, 길이]
		var dir := Vector2(sin(k[0]), -cos(k[0]))
		var from := Vector2(32.0 + sin(k[0]) * 9.0, 27.0)
		for i in int(k[1]):
			var at: Vector2 = from + dir * float(i)
			put.call(at.x, at.y, 0.9 - 0.5 * float(i) / float(k[1]))
		var tip: Vector2 = from + dir * (float(k[1]) + 2.0)
		for o: Vector2 in [Vector2.ZERO, Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)]:
			put.call(tip.x + o.x, tip.y + o.y, 0.85)
	_crown = ImageTexture.create_from_image(img)
	return _crown

func _is_valid_vec3(v: Vector3) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)

func _make_process_material(kind: String) -> ParticleProcessMaterial:
	var pm: ParticleProcessMaterial = ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 1.5
	pm.gravity = Vector3(0.0, -1.0, 0.0)
	match kind:
		"rain":
			pm.direction = Vector3(0.0, -1.0, 0.0)
			pm.spread = 1.5  # 기본 45도면 줄기가 사방으로 엇갈려 장막의 기울기를 안 따른다
			pm.initial_velocity_min = 8.0
			pm.initial_velocity_max = 12.0
			# 크기는 판(2cm x 62cm)에 곱한다. 1 언저리여야 빗줄기가 보인다
			pm.scale_min = 0.8
			pm.scale_max = 1.15
			pm.color = Color(0.84, 0.88, 0.94, 0.7)
			pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
			pm.emission_box_extents = Vector3(18.0, 0.5, 18.0)
		"splash":
			pm.direction = Vector3(0.0, 1.0, 0.0)
			pm.initial_velocity_min = 1.0
			pm.initial_velocity_max = 3.0
			pm.scale_min = 0.03
			pm.scale_max = 0.07
			pm.color = Color(0.9, 0.94, 0.98, 0.6)
		"spray":  # 파도가 부서질 때 솟았다 떨어지는 잔 물방울
			pm.direction = Vector3(0.25, 1.0, 0.0)
			pm.spread = 35.0
			pm.initial_velocity_min = 2.0
			pm.initial_velocity_max = 4.5
			pm.scale_min = 0.035
			pm.scale_max = 0.07
			pm.color = Color(0.95, 0.98, 1.0, 1.0)
			pm.gravity = Vector3(0.0, -9.8, 0.0)
			pm.emission_shape_scale = Vector3(1.0, 0.05, 1.0)  # 납작한 원반에서 솟는다
			pm.color_ramp = _burst_ramp()
		"pollen":
			pm.direction = Vector3(0.3, 0.1, 0.0)
			pm.initial_velocity_min = 0.2
			pm.initial_velocity_max = 0.6
			pm.scale_min = 0.008
			pm.scale_max = 0.016
			pm.color = Color(1.0, 0.93, 0.55, 0.75)
		"falling_leaves":
			pm.direction = Vector3(0.4, -1.0, 0.0)
			pm.initial_velocity_min = 0.5
			pm.initial_velocity_max = 1.2
			pm.scale_min = 0.06
			pm.scale_max = 0.11
			pm.color = Color(0.7, 0.45, 0.2, 0.95)
		"firefly":
			pm.direction = Vector3(0.0, 0.2, 0.0)
			pm.initial_velocity_min = 0.3
			pm.initial_velocity_max = 0.8
			pm.scale_min = 0.025
			pm.scale_max = 0.045
			pm.color = Color(1.0, 0.9, 0.4, 1.0)
			var grad: Gradient = Gradient.new()
			var ramp: GradientTexture1D = GradientTexture1D.new()
			ramp.use_hdr = true
			grad.set_offset(0, 0.0)
			grad.set_color(0, Color(0.32, 0.32, 0.32, 0.16))
			grad.set_offset(1, 1.0)
			grad.set_color(1, Color(0.32, 0.32, 0.32, 0.16))
			grad.add_point(0.25, Color(0.74, 0.74, 0.74, 0.37))
			grad.add_point(0.5, Color(2.0, 2.0, 2.0, 1.0))
			grad.add_point(0.75, Color(0.74, 0.74, 0.74, 0.37))
			ramp.gradient = grad
			pm.color_ramp = ramp
		"footstep":
			pm.direction = Vector3(1.0, 0.08, 0.0)
			pm.spread = 15.0
			pm.initial_velocity_min = 0.4
			pm.initial_velocity_max = 1.0
			pm.scale_min = 0.05
			pm.scale_max = 0.10
			pm.color = Color(0.86, 0.71, 0.46, 0.55)
			pm.gravity = Vector3(0.0, -0.18, 0.0)
			pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
			pm.emission_box_extents = Vector3(2.5, 0.3, 2.5)
		"grass_insects":
			pm.direction = Vector3(0.2, 0.3, 0.1)
			pm.initial_velocity_min = 0.4
			pm.initial_velocity_max = 1.1
			pm.scale_min = 0.85
			pm.scale_max = 1.15
			pm.color = Color(0.42, 0.55, 0.22, 0.85)
			pm.gravity = Vector3(0.0, -0.15, 0.0)
		"dust":
			pm.direction = Vector3(1.0, 0.08, 0.0)
			pm.spread = 15.0
			pm.initial_velocity_min = 0.4
			pm.initial_velocity_max = 1.0
			pm.scale_min = 0.05
			pm.scale_max = 0.10
			pm.color = Color(0.86, 0.71, 0.46, 0.55)
			pm.gravity = Vector3(0.0, -0.18, 0.0)
			pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
			pm.emission_box_extents = Vector3(2.5, 0.3, 2.5)
	return pm

func _make_node(kind: String) -> GPUParticles3D:
	_ensure_resources()
	var node: GPUParticles3D = GPUParticles3D.new()
	node.amount = get_default_amount(kind)
	node.lifetime = 2.0
	node.process_material = _make_process_material(kind)
	if kind == "rain":
		node.visibility_aabb = AABB(Vector3(-20.0, -26.0, -20.0), Vector3(40.0, 28.0, 40.0))
	if kind == "grass_insects":
		var shader_code: String = """
	shader_type spatial;
	render_mode blend_mix, cull_disabled, depth_draw_opaque, unshaded;
	float insect_wing(float time_sec, float phase, float freq_hz) {
		return sin(6.2831853 * freq_hz * (time_sec + phase));
	}
	void vertex() {
		if (UV.y > 0.5) {
			float iid = float(INSTANCE_ID);
			float phase = fract(iid * 0.6180339);
			float freq_hz = 8.0 + fract(iid * 0.7548777) * 6.0;
			float flap = insect_wing(TIME, phase, freq_hz);
			float ang = flap * 0.85 * sign(UV.x);
			float ca = cos(ang);
			float sa = sin(ang);
			vec2 rotated = vec2(VERTEX.x * ca - VERTEX.y * sa, VERTEX.x * sa + VERTEX.y * ca);
			VERTEX.x = rotated.x;
			VERTEX.y = rotated.y;
		}
	}
	void fragment() {
		ALBEDO = COLOR.rgb;
		ALPHA = COLOR.a;
	}
	"""
		var shader: Shader = Shader.new()
		shader.code = shader_code
		var shader_material: ShaderMaterial = ShaderMaterial.new()
		shader_material.shader = shader
		var insect_mesh: ArrayMesh = _make_grass_insect_mesh()
		insect_mesh.surface_set_material(0, shader_material)
		node.draw_pass_1 = insect_mesh
	else:
		var mesh: QuadMesh = QuadMesh.new()
		mesh.size = Vector2(1.0, 1.0)
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_texture = _shared_texture
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mat.billboard_keep_scale = true
		mat.vertex_color_use_as_albedo = true
		if kind == "rain":
			mesh.size = Vector2(0.0215, 0.68)
			# 코앞의 물방울은 흰 막대로 보인다. 눈앞 3m 안에서는 옅어진다
			mat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
			mat.distance_fade_min_distance = 0.8
			mat.distance_fade_max_distance = 3.5
			# 둥근 점 무늬의 가운데 띠만 늘인다. 통째로 늘이면 가운데 점만 남는다
			mat.uv1_scale = Vector3(0.6, 0.6, 1.0)
			mat.uv1_offset = Vector3(0.2, 0.2, 0.0)
			mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		if kind == "firefly":
			mat.emission_enabled = true
			mat.emission = Color(1.0, 0.9, 0.4)
			mat.emission_energy_multiplier = 2.0
			mat.albedo_color = Color(1.5, 1.5, 1.5, 1.0)
		node.randomness = 0.6
		node.preprocess = 2.0
		mesh.material = mat
		node.draw_pass_1 = mesh
		if kind == "spray":
			node.lifetime = 2.6
			node.explosiveness = 0.85  # 부서지는 때에 몰려 솟고 다음 파도까지 비어 있다
			node.add_child(_make_mist())
		if kind == "rain":
			node.lifetime = 1.1  # 8m 위에서 땅까지. 더 길면 대부분이 땅속에서 헛돈다
	if kind == "splash" and not keep_visible:  # 빗방울이 튀는 높이는 한 뼘. 발걸음 물 튐은 그대로
		node.lifetime = 0.12  # 눈 깜짝할 사이
		var pm := node.process_material as ParticleProcessMaterial
		pm.gravity = Vector3(0.0, -14.0, 0.0)
		pm.damping_min = 70.0  # 왕관은 날아오르지 않는다: 솟는 속도를 몇 cm 안에 죽인다
		pm.damping_max = 70.0
		var crown := node.draw_pass_1 as QuadMesh
		crown.size = Vector2(0.9, 0.45)  # 입자 크기 0.03~0.07 을 곱해 폭 3~6 cm, 높이 1~3 cm
		crown.center_offset = Vector3(0.0, 0.19, 0.0)  # 밑동이 땅에 닿는다
		(crown.material as StandardMaterial3D).albedo_texture = _crown_texture()
		(crown.material as StandardMaterial3D).billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y  # 내려다보면 납작하게 눌려 보인다
	if keep_visible and kind in KEPT_KINDS:
		node.preprocess = 0.0
		node.local_coords = true  # 구름이 지금처럼 발을 따라간다
	node.draw_order = GPUParticles3D.DRAW_ORDER_LIFETIME
	if kind != "rain" and _ready:
		_update_motion_visibility(node)
	return node

## 보슬비는 짧고 가늘고 옅게, 큰비는 길고 진하게
func _rain_weight(pm: ParticleProcessMaterial, intensity: float) -> void:
	var k: float = clampf(intensity, 0.0, 1.0)
	pm.scale_min = 0.8 * lerpf(0.55, 1.1, k)
	pm.scale_max = 1.15 * lerpf(0.55, 1.1, k)
	pm.color.a = lerpf(0.45, 0.75, k)

## 종류마다 재질을 처음 만들 때 셰이더를 짓느라 9~135ms 멈춘다. 불러오는 동안 미리 만든다.
## 같은 모양의 재질이 하나라도 살아 있으면 다시 짓지 않으므로, 부른 쪽이 돌려받은 것을 쥐고 있어야 한다
func warm() -> Array:
	var kept: Array = []
	for kind: String in KINDS:
		var node: GPUParticles3D = _make_node(kind)
		for part: Node in [node] + node.get_children():
			if part is GPUParticles3D:
				kept.append((part as GPUParticles3D).process_material)
				kept.append((part as GPUParticles3D).draw_pass_1)
		var spots: ParticleProcessMaterial = _make_process_material(kind)  # 땅에서 잰 자리로 뿜을 때는 다른 셰이더를 쓴다
		spots.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_POINTS
		node.process_material = spots
		kept.append(spots)
		node.free()
	var others: Array = [preload("res://scenes/motion_frog.gd").drop_parts()]  # 개구리가 물에 뛰어들 때
	for kind: String in ["bush", ""]:
		others.append(preload("res://render/touch_react.gd").leaf_parts(kind))
	for parts: Array in others:
		kept.append_array(parts)
	return kept

## 앞 3분의 1에서만 보이고 사라진다
func _burst_ramp() -> GradientTexture1D:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.3, 0.45, 1.0])
	grad.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.7), Color(1, 1, 1, 0), Color(1, 1, 1, 0)])
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	return ramp

## 빗줄기를 비 장막(rain_curtain)과 같은 기울기로 눕힌다. 판의 세로가 떨어지는 쪽을 따른다
func set_rain_lean(wind_ms: Vector2) -> void:
	_lean_on = true
	_lean = wind_ms.limit_length(4.0)
	for info: Dictionary in _active.values():
		var node: GPUParticles3D = info.get("node", null)
		if info.get("kind", "") == "rain" and node != null and is_instance_valid(node):
			_lean_node(node)

func _lean_node(node: GPUParticles3D) -> void:
	node.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
	var mat := (node.draw_pass_1 as QuadMesh).material as StandardMaterial3D
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var pm := node.process_material as ParticleProcessMaterial
	var base: ParticleProcessMaterial = _kind_base["rain"]
	var wind := Vector3(_lean.x, 0.0, _lean.y)
	pm.direction = (Vector3.DOWN * (base.initial_velocity_min + base.initial_velocity_max) * 0.5 + wind).normalized()
	pm.initial_velocity_min = (Vector3.DOWN * base.initial_velocity_min + wind).length()
	pm.initial_velocity_max = (Vector3.DOWN * base.initial_velocity_max + wind).length()

## 빛을 받지 않는 물방울이 어두울 때 혼자 하얗게 뜨지 않게 밝기를 맞춘다. 종류마다 마지막 밝기를 기억해 새로 뿜을 때도 물려준다
func set_light(kind: String, amount: float) -> void:
	var k: float = clampf(amount, 0.0, 1.0)
	_light_by_kind[kind] = k
	for info: Dictionary in _active.values():
		var node: GPUParticles3D = info.get("node", null)
		if info.get("kind", "") != kind or node == null or not is_instance_valid(node):
			continue
		_tint(node, k)

func _tint(node: GPUParticles3D, k: float) -> void:
	for part: Variant in [node, node.get_node_or_null("Mist")]:
		if part != null:
			((part as GPUParticles3D).draw_pass_1 as QuadMesh).material.albedo_color = Color(k, k, k, 1.0)

## 물방울과 함께 옅게 번지는 물안개
func _make_mist() -> GPUParticles3D:
	var mist := GPUParticles3D.new()
	mist.name = "Mist"
	mist.amount = 14
	mist.lifetime = 2.6
	mist.explosiveness = 0.85
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(1.4, 0.1, 1.4)
	pm.direction = Vector3(0.3, 1.0, 0.0)
	pm.initial_velocity_min = 0.5
	pm.initial_velocity_max = 1.4
	pm.gravity = Vector3(0.0, -0.8, 0.0)
	pm.scale_min = 0.5
	pm.scale_max = 0.9
	pm.color = Color(0.92, 0.95, 0.98, 0.28)
	pm.color_ramp = _burst_ramp()
	mist.process_material = pm
	var mesh := QuadMesh.new()
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_texture = _shared_texture
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material = mat
	mist.draw_pass_1 = mesh
	mist.visibility_aabb = AABB(Vector3(-4, -2, -4), Vector3(8, 6, 8))
	return mist

func _surface_average(kind: String) -> Vector3:
	if not _surface_points.has(kind):
		return Vector3.INF
	var pts: PackedVector3Array = _surface_points[kind]
	if pts.is_empty():
		return Vector3.INF
	var avg: Vector3 = Vector3.ZERO
	for p in pts:
		avg += p
	return avg / float(pts.size())

func _update_motion_visibility(node: GPUParticles3D) -> void:
	var extent: Vector3 = Vector3(1.5, 1.5, 1.5)
	var margin: float = 0.0
	if node.process_material is ParticleProcessMaterial:
		var pm: ParticleProcessMaterial = node.process_material
		if pm.emission_shape == ParticleProcessMaterial.EMISSION_SHAPE_BOX:
			extent = pm.emission_box_extents
		elif pm.emission_shape == ParticleProcessMaterial.EMISSION_SHAPE_SPHERE:
			var radius: float = maxf(pm.emission_sphere_radius, 0.0)
			extent = Vector3(radius, radius, radius)
		margin = maxf(0.0, maxf(pm.initial_velocity_min, pm.initial_velocity_max)) * maxf(0.0, node.lifetime)
	var reach: Vector3 = Vector3(margin, margin, margin)
	var low: Vector3 = -extent - reach
	var high: Vector3 = extent + reach
	node.visibility_aabb = AABB(low, high - low)

func _apply_surface_to_node(node: GPUParticles3D, kind: String) -> void:
	if node == null or not is_instance_valid(node):
		return
	if not _surface_points.has(kind):
		return
	var pts: PackedVector3Array = _surface_points[kind]
	if pts.is_empty():
		return
	var avg: Vector3 = Vector3.ZERO
	for p in pts:
		avg += p
	avg /= float(pts.size())
	var lo: Vector3 = pts[0]
	var hi: Vector3 = pts[0]
	for p in pts:
		lo.x = minf(lo.x, p.x)
		lo.y = minf(lo.y, p.y)
		lo.z = minf(lo.z, p.z)
		hi.x = maxf(hi.x, p.x)
		hi.y = maxf(hi.y, p.y)
		hi.z = maxf(hi.z, p.z)
	var travel: float = 0.0
	if node.process_material is ParticleProcessMaterial:
		var pm: ParticleProcessMaterial = node.process_material
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_POINTS
		var img: Image = Image.create(pts.size(), 1, false, Image.FORMAT_RGBF)
		for i in range(pts.size()):
			var off: Vector3 = pts[i] - avg
			img.set_pixel(i, 0, Color(off.x, off.y, off.z))
		pm.emission_point_texture = ImageTexture.create_from_image(img)
		pm.emission_point_count = pts.size()
		travel = maxf(0.0, maxf(pm.initial_velocity_min, pm.initial_velocity_max)) * maxf(0.0, node.lifetime)
	var reach: Vector3 = Vector3(travel, travel, travel)
	var low: Vector3 = lo - avg - reach
	var high: Vector3 = hi - avg + reach
	node.visibility_aabb = AABB(low, high - low)
	node.position = avg

## 다른 자리를 불러온 뒤 옛 자리의 표면 점으로 뿌리지 않는다
func clear_surface() -> void:
	_surface_centers.clear()
	_surface_points.clear()

func spawn(kind: String, pos: Vector3, intensity: float = 1.0, wind_dir: Vector2 = Vector2.RIGHT, wind_strength: float = 0.0) -> int:
	if not is_instance_valid(_parent):
		_active.clear()
		_pool.clear()
		_surface_centers.clear()
		_surface_points.clear()
		_ready = false
		_parent = null
		return -1
	if not _ready:
		return -1
	if not KINDS.has(kind):
		return -1
	if not _is_valid_vec3(pos) or not is_finite(intensity) or intensity <= 0.0:
		return -1
	var eff_int: float = clampf(intensity, 0.0, 1.0)
	var amount: int = get_default_amount(kind)
	if _active.size() >= _max_active_nodes:
		return -1
	if get_total_emitting_particles() + int(round(float(amount) * eff_int)) > _max_total_particles:
		return -1
	var node: GPUParticles3D = null
	if _pool.has(kind) and not _pool[kind].is_empty():
		node = _pool[kind].pop_back()
	else:
		node = _make_node(kind)
		_parent.add_child(node)
	if kind == "splash":  # 새로 켠 방출기는 기본 상자에서 뿜는다: 같은 칸이어도 자리를 다시 입힌다
		_surface_centers.erase(kind)
	if node.amount != amount:
		node.amount = amount
	node.amount_ratio = eff_int
	node.emitting = true
	node.visible = true
	node.remove_meta("stopping")
	if _light_by_kind.has(kind):
		_tint(node, _light_by_kind[kind])
	if node.process_material is ParticleProcessMaterial:
		_apply_kind_motion(node.process_material, kind, wind_dir, wind_strength)
		if kind == "rain":
			_rain_weight(node.process_material, eff_int)
			if _lean_on:
				_lean_node(node)
	node.position = pos
	var has_surface_points: bool = false
	if _surface_points.has(kind):
		var kind_points: PackedVector3Array = _surface_points[kind]
		has_surface_points = not kind_points.is_empty()
	if has_surface_points:
		_apply_surface_to_node(node, kind)
	elif kind != "rain":
		_update_motion_visibility(node)
	if not (keep_visible and kind in KEPT_KINDS):
		node.restart()
	if kind == "spray":
		var mist: GPUParticles3D = node.get_node_or_null("Mist")
		if mist != null:
			mist.amount_ratio = eff_int
			mist.emitting = true
			mist.restart()
	var handle: int = _next_handle
	_next_handle += 1
	_active[handle] = {"node": node, "kind": kind, "intensity": eff_int}
	return handle

## points: 땅에서 잰 자리로 뿜는 중이면 뿜는 모양은 두고 방향과 빠르기만 바꾼다
func _apply_kind_motion(pm: ParticleProcessMaterial, kind: String, wind_dir: Vector2, wind_strength: float, reset_emission: bool = true) -> void:
	if not _kind_base.has(kind):
		_kind_base[kind] = _make_process_material(kind)
	var base: ParticleProcessMaterial = _kind_base[kind]
	pm.direction = base.direction
	pm.initial_velocity_min = base.initial_velocity_min
	pm.initial_velocity_max = base.initial_velocity_max
	if reset_emission:
		pm.emission_shape = base.emission_shape
		pm.emission_sphere_radius = base.emission_sphere_radius
		pm.emission_box_extents = base.emission_box_extents
		pm.emission_point_count = base.emission_point_count
		pm.emission_point_texture = null
	if (kind == "rain" and reset_emission) or not is_finite(wind_strength) or wind_strength <= 0.0 or not wind_dir.is_finite() or wind_dir.is_zero_approx():
		return
	var wd: Vector2 = wind_dir.normalized()
	var wind: Vector3 = Vector3(wd.x, 0.0, wd.y) * (minf(wind_strength, 10.0) * 10.0 * float(WIND_WEIGHT.get(kind, 0.1 if kind == "rain" else 0.0)))
	var own: Vector3 = base.direction.normalized()
	var mid: Vector3 = own * (base.initial_velocity_min + base.initial_velocity_max) * 0.5 + wind
	if mid.is_zero_approx():
		return
	pm.direction = mid.normalized()
	var speed_min: float = (own * base.initial_velocity_min + wind).length()
	var speed_max: float = (own * base.initial_velocity_max + wind).length()
	pm.initial_velocity_min = minf(speed_min, speed_max)
	pm.initial_velocity_max = maxf(speed_min, speed_max)

func set_effect(kind: String, pos: Vector3, intensity: float, wind_dir: Vector2 = Vector2.RIGHT, wind_strength: float = 0.0) -> int:
	if not KINDS.has(kind):
		return -1
	var enabled: bool = is_finite(intensity) and intensity > 0.0
	if enabled and not _is_valid_vec3(pos):
		return -1
	for h: int in _active.keys():
		var info: Dictionary = _active[h]
		if info.get("kind", "") == kind:
			release(h)
	if not enabled:
		return -1
	return spawn(kind, pos, intensity, wind_dir, wind_strength)

## 다시 시작하지 않고 자리와 세기만 바꾼다. 이미 떠 있는 입자는 제자리에 남는다
func move(handle: int, pos: Vector3, intensity: float, wind_dir: Vector2 = Vector2.RIGHT, wind_strength: float = 0.0) -> bool:
	if not _active.has(handle) or not _is_valid_vec3(pos) or not is_finite(intensity) or intensity <= 0.0:
		return false
	var info: Dictionary = _active[handle]
	var node: GPUParticles3D = info.get("node", null)
	if node == null or not is_instance_valid(node):
		return false
	var kind: String = info.get("kind", "")
	info["intensity"] = clampf(intensity, 0.0, 1.0)
	node.amount_ratio = info["intensity"]
	# 땅에 붙는 종류의 자리와 뿜는 점은 hug_surface가 맡는다
	var attached: bool = _surface_points.has(kind) and not (_surface_points[kind] as PackedVector3Array).is_empty()
	if not attached:
		node.position = pos
	if node.process_material is ParticleProcessMaterial:
		var pm: ParticleProcessMaterial = node.process_material
		var was: float = pm.initial_velocity_max
		_apply_kind_motion(pm, kind, wind_dir, wind_strength, false)
		if kind == "rain":
			_rain_weight(pm, info["intensity"])
			if _lean_on:
				_lean_node(node)
		if attached and pm.initial_velocity_max != was:  # 날아가는 거리만큼 보이는 상자도 늘리고 줄인다
			node.visibility_aabb = node.visibility_aabb.grow((pm.initial_velocity_max - was) * node.lifetime)
		elif not attached:
			if kind == "rain":
				var reach: float = pm.initial_velocity_max * node.lifetime
				var extent: Vector3 = pm.emission_box_extents + Vector3.ONE * reach
				node.visibility_aabb = AABB(-extent - Vector3.UP * 2.0, extent * 2.0 + Vector3.UP * 2.0)
			else:
				_update_motion_visibility(node)
	if kind == "spray":
		var mist: GPUParticles3D = node.get_node_or_null("Mist")
		if mist != null:
			mist.amount_ratio = info["intensity"]
	return true

func release(handle: int) -> bool:
	if not _active.has(handle):
		return false
	var info: Dictionary = _active[handle]
	var node: GPUParticles3D = info.get("node", null)
	var kind: String = info.get("kind", "")
	_active.erase(handle)
	if node != null and is_instance_valid(node):
		if kind == "spray":
			var mist: GPUParticles3D = node.get_node_or_null("Mist")
			if mist != null:
				mist.emitting = false
		if keep_visible and kind in KEPT_KINDS:
			# 걸음마다 놓고 바로 다시 뿜는다. 그 사이에 껐다 켜면 방출이 처음부터라 구름이 발밑에만 남는다
			node.set_meta("stopping", true)
			_stop_later.call_deferred(node)
		else:
			node.emitting = false
			node.amount_ratio = 0.0
			node.visible = false
		if not _pool.has(kind):
			_pool[kind] = []
		_pool[kind].append(node)
	return true

func _stop_later(node: Variant) -> void:
	if is_instance_valid(node) and node.has_meta("stopping"):
		node.remove_meta("stopping")
		node.emitting = false

func release_all() -> void:
	for h in _active.keys():
		release(int(h))

func get_active_count() -> int:
	return _active.size()

func get_pool_count() -> int:
	var total: int = 0
	for k in _pool.keys():
		total += _pool[k].size()
	return total

func get_total_emitting_particles() -> int:
	var total: int = 0
	for h in _active.keys():
		var info: Dictionary = _active[h]
		var node: GPUParticles3D = info.get("node", null)
		if node != null and is_instance_valid(node) and node.emitting:
			total += int(round(float(node.amount) * node.amount_ratio))
	return total

func get_node_count() -> int:
	return _active.size() + get_pool_count()

func get_active_info(handle: int) -> Dictionary:
	if not _active.has(handle):
		return {}
	var info: Dictionary = _active[handle]
	var node: GPUParticles3D = info.get("node", null)
	if node == null or not is_instance_valid(node):
		return {}
	return {
		"kind": info.get("kind", ""),
		"position": node.position,
		"amount": node.amount,
		"amount_ratio": node.amount_ratio,
		"intensity": info.get("intensity", 0.0),
		"emitting": node.emitting,
		"visible": node.visible,
	}

func hug_surface(kind: String, center: Vector2, sampler: Callable, force: bool = false) -> void:
	if not KINDS.has(kind) or not sampler.is_valid():
		return
	if not is_finite(center.x) or not is_finite(center.y):
		return
	var snapped: Vector2 = Vector2(round(center.x / 2.0) * 2.0, round(center.y / 2.0) * 2.0)
	var same_cell: bool = _surface_centers.get(kind, Vector2(1.0e30, 1.0e30)) == snapped
	if same_cell and not force and kind != "firefly":
		return
	_surface_centers[kind] = snapped
	var result: Variant = sampler.call(snapped, 90)
	var points: PackedVector3Array = PackedVector3Array()
	if result is Vector3:
		var p: Vector3 = result
		if _is_valid_vec3(p):
			points.append(p)
	elif result is PackedVector3Array:
		points = (result as PackedVector3Array).duplicate()
	elif result is Array:
		for v in result:
			if v is Vector3:
				var q: Vector3 = v
				if _is_valid_vec3(q):
					points.append(q)
	if same_cell and not force and _surface_points.get(kind) == points:
		return
	_surface_points[kind] = points
	for info: Dictionary in _active.values():
		if info.get("kind", "") != kind:
			continue
		var node: GPUParticles3D = info.get("node", null)
		if not is_instance_valid(node):
			continue
		if not points.is_empty():
			_apply_surface_to_node(node, kind)
		elif node.process_material is ParticleProcessMaterial:
			var pm: ParticleProcessMaterial = node.process_material
			var base: ParticleProcessMaterial = _kind_base[kind]
			pm.emission_shape = base.emission_shape
			pm.emission_point_texture = null
			pm.emission_point_count = base.emission_point_count
			node.emitting = false
			node.visible = false
		if not points.is_empty() and not node.visible:
			node.visible = true
			node.emitting = true

func get_surface_points(kind: String) -> PackedVector3Array:
	if not _surface_points.has(kind):
		return PackedVector3Array()
	return (_surface_points[kind] as PackedVector3Array).duplicate()

func dispose() -> void:
	for h in _active.keys():
		var info: Dictionary = _active[h]
		var node: GPUParticles3D = info.get("node", null)
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.free()
	_active.clear()
	for k in _pool.keys():
		for node in _pool[k]:
			if node != null and is_instance_valid(node):
				if node.get_parent() != null:
					node.get_parent().remove_child(node)
				node.free()
	_pool.clear()
	_surface_centers.clear()
	_surface_points.clear()
	_ready = false
	_parent = null

func _make_grass_insect_mesh() -> ArrayMesh:
	var sections: Array[Vector4] = [
		Vector4(-0.0055, 0.0004, 0.0011, 0.0004),
		Vector4(-0.0035, 0.0013, 0.0011, 0.0010),
		Vector4(-0.0010, 0.0017, 0.0011, 0.0012),
		Vector4(0.0015, 0.0015, 0.0011, 0.0011),
		Vector4(0.0040, 0.0010, 0.0011, 0.0008),
		Vector4(0.0055, 0.0003, 0.0011, 0.0003),
	]
	var body_color: Color = Color(0.22, 0.24, 0.09, 1.0)
	var body_uv: Vector2 = Vector2(0.0, 0.0)
	var wing_color: Color = Color(0.95, 0.97, 0.90, 0.35)
	var tri_vertices: Array[Vector3] = []
	var tri_colors: Array[Color] = []
	var tri_uvs: Array[Vector2] = []
	for i: int in range(sections.size() - 1):
		var a_sec: Vector4 = sections[i]
		var b_sec: Vector4 = sections[i + 1]
		var a_verts: Array[Vector3] = [
			Vector3(0.0, a_sec.z + a_sec.w, a_sec.x),
			Vector3(a_sec.y, a_sec.z, a_sec.x),
			Vector3(0.0, a_sec.z - a_sec.w, a_sec.x),
			Vector3(-a_sec.y, a_sec.z, a_sec.x),
		]
		var b_verts: Array[Vector3] = [
			Vector3(0.0, b_sec.z + b_sec.w, b_sec.x),
			Vector3(b_sec.y, b_sec.z, b_sec.x),
			Vector3(0.0, b_sec.z - b_sec.w, b_sec.x),
			Vector3(-b_sec.y, b_sec.z, b_sec.x),
		]
		for k: int in range(4):
			var next: int = (k + 1) % 4
			tri_vertices.append(a_verts[k])
			tri_vertices.append(b_verts[k])
			tri_vertices.append(b_verts[next])
			tri_colors.append(body_color)
			tri_colors.append(body_color)
			tri_colors.append(body_color)
			tri_uvs.append(body_uv)
			tri_uvs.append(body_uv)
			tri_uvs.append(body_uv)
			tri_vertices.append(a_verts[k])
			tri_vertices.append(b_verts[next])
			tri_vertices.append(a_verts[next])
			tri_colors.append(body_color)
			tri_colors.append(body_color)
			tri_colors.append(body_color)
			tri_uvs.append(body_uv)
			tri_uvs.append(body_uv)
			tri_uvs.append(body_uv)
	var front_sec: Vector4 = sections[0]
	var front_verts: Array[Vector3] = [
		Vector3(0.0, front_sec.z + front_sec.w, front_sec.x),
		Vector3(front_sec.y, front_sec.z, front_sec.x),
		Vector3(0.0, front_sec.z - front_sec.w, front_sec.x),
		Vector3(-front_sec.y, front_sec.z, front_sec.x),
	]
	var front_center: Vector3 = Vector3(0.0, 0.0011, front_sec.x)
	for k: int in range(4):
		var next: int = (k + 1) % 4
		tri_vertices.append(front_center)
		tri_vertices.append(front_verts[next])
		tri_vertices.append(front_verts[k])
		tri_colors.append(body_color)
		tri_colors.append(body_color)
		tri_colors.append(body_color)
		tri_uvs.append(body_uv)
		tri_uvs.append(body_uv)
		tri_uvs.append(body_uv)
	var back_sec: Vector4 = sections[sections.size() - 1]
	var back_verts: Array[Vector3] = [
		Vector3(0.0, back_sec.z + back_sec.w, back_sec.x),
		Vector3(back_sec.y, back_sec.z, back_sec.x),
		Vector3(0.0, back_sec.z - back_sec.w, back_sec.x),
		Vector3(-back_sec.y, back_sec.z, back_sec.x),
	]
	var back_center: Vector3 = Vector3(0.0, 0.0011, back_sec.x)
	for k: int in range(4):
		var next: int = (k + 1) % 4
		tri_vertices.append(back_center)
		tri_vertices.append(back_verts[k])
		tri_vertices.append(back_verts[next])
		tri_colors.append(body_color)
		tri_colors.append(body_color)
		tri_colors.append(body_color)
		tri_uvs.append(body_uv)
		tri_uvs.append(body_uv)
		tri_uvs.append(body_uv)
	for side_f: float in [-1.0, 1.0]:
		var wing_uv: Vector2 = Vector2(side_f, 1.0)
		var r0l: Vector3 = Vector3(0.0007 * side_f, 0.0019, -0.0014)
		var r0t: Vector3 = Vector3(0.0007 * side_f, 0.0019, 0.0018)
		var r1l: Vector3 = Vector3(0.0048 * side_f, 0.0018, -0.0020)
		var r1t: Vector3 = Vector3(0.0048 * side_f, 0.0018, 0.0034)
		var r2l: Vector3 = Vector3(0.0088 * side_f, 0.0017, -0.0006)
		var r2t: Vector3 = Vector3(0.0088 * side_f, 0.0017, 0.0030)
		var tip: Vector3 = Vector3(0.0108 * side_f, 0.0017, 0.0012)
		var wing_tris: Array[Array] = [
			[r0l, r0t, r1t],
			[r0l, r1t, r1l],
			[r1l, r1t, r2t],
			[r1l, r2t, r2l],
			[r2l, r2t, tip],
		]
		for wing_tri: Array in wing_tris:
			for vertex_value: Variant in wing_tri:
				tri_vertices.append(vertex_value)
				tri_colors.append(wing_color)
				tri_uvs.append(wing_uv)
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var uvs: PackedVector2Array = PackedVector2Array()
	for tri_index: int in range(0, tri_vertices.size(), 3):
		var a: Vector3 = tri_vertices[tri_index]
		var b: Vector3 = tri_vertices[tri_index + 1]
		var c: Vector3 = tri_vertices[tri_index + 2]
		var normal: Vector3 = (b - a).cross(c - a)
		if normal.length() < 0.0000001:
			normal = Vector3(0.0, 1.0, 0.0)
		else:
			normal = normal.normalized()
		vertices.append(a)
		vertices.append(b)
		vertices.append(c)
		normals.append(normal)
		normals.append(normal)
		normals.append(normal)
		colors.append(tri_colors[tri_index])
		colors.append(tri_colors[tri_index + 1])
		colors.append(tri_colors[tri_index + 2])
		uvs.append(tri_uvs[tri_index])
		uvs.append(tri_uvs[tri_index + 1])
		uvs.append(tri_uvs[tri_index + 2])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func get_firefly_brightness(index: int, time_sec: float) -> float:
	if index < 0 or not is_finite(time_sec) or time_sec < 0.0:
		return 0.0
	var phase: float = fposmod(float(index) * 0.61803398875, 1.0)
	var wave: float = 0.5 - 0.5 * cos(TAU * (time_sec / 2.0 + phase))
	return 0.16 + 0.84 * wave * wave
