extends Node3D
# 오두막 처마의 빗물(t107): 비가 오면 처마 끝에서 방울이 떨어지고 지붕에 비 듣는 소리가 난다. 그친 뒤에는 10분 동안 방울만 뜸하게 듣는다

const Synth := preload("res://audio/synth.gd")
const HALF_X := 2.95   # structures.gd build_cabin 의 처마 끝
const EAVE_Y := 2.9
const HALF_Z := 2.5
const AFTER_SEC := 600.0

var _drops: Array[GPUParticles3D] = []
var _roof: AudioStreamPlayer3D
var _since := AFTER_SEC
var _sim: RefCounted
var _wait := 0.0

## 처마 한 줄에 한 번에 떠 있는 방울 수. 0 이면 끈다
static func drops(rain_mm_h: float, seconds_since: float) -> int:
	if rain_mm_h > 0.0:
		return clampi(int(20.0 + rain_mm_h * 6.0), 24, 80)
	if seconds_since >= AFTER_SEC:
		return 0
	return maxi(1, int(round(6.0 * (1.0 - seconds_since / AFTER_SEC))))

func _ready() -> void:
	_make()

func _make() -> void:
	if _roof != null:
		return
	var drop := QuadMesh.new()
	drop.size = Vector2(0.012, 0.07)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	mat.albedo_color = Color(0.78, 0.83, 0.88, 0.65)
	drop.material = mat
	for side: float in [-1.0, 1.0]:
		var fall := ParticleProcessMaterial.new()
		fall.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		fall.emission_box_extents = Vector3(0.015, 0.0, HALF_Z)
		fall.direction = Vector3.DOWN
		fall.spread = 0.0
		fall.initial_velocity_min = 0.0
		fall.initial_velocity_max = 0.3
		fall.gravity = Vector3(0.0, -9.8, 0.0)
		var p := GPUParticles3D.new()
		p.process_material = fall
		p.draw_pass_1 = drop
		p.lifetime = 0.76
		p.randomness = 1.0
		p.explosiveness = 0.0
		p.position = Vector3(side * HALF_X, EAVE_Y, 0.0)
		p.visibility_aabb = AABB(Vector3(-0.5, -3.5, -HALF_Z - 0.5), Vector3(1.0, 4.0, HALF_Z * 2.0 + 1.0))
		p.emitting = false
		add_child(p)
		_drops.append(p)
	_roof = AudioStreamPlayer3D.new()
	_roof.stream = Synth.make_rain_inside(107, 2.5)
	_roof.position = Vector3(0.0, 4.0, 0.0)
	_roof.unit_size = 3.0
	_roof.max_distance = 16.0
	add_child(_roof)

func _process(delta: float) -> void:
	_wait -= delta
	_since += delta
	if _wait > 0.0:
		return
	_wait = 0.5
	if _sim == null:
		var at: Node = get_parent()
		while at != null and not at.has_method("get_simulation"):
			at = at.get_parent()
		if at == null or at.get_simulation() == null:
			return
		_sim = at.get_simulation()
	var weather: Dictionary = _sim.get_weather()
	var rain := float(weather.get("rain_mm_h", 0.0))
	if rain > 0.0:
		_since = 0.0
	apply(rain, _since)

func apply(rain: float, since: float) -> void:
	_make()
	var count := drops(rain, since)
	for p in _drops:
		if count > 0 and p.amount != count:
			p.amount = count
		p.emitting = count > 0
	if rain > 0.0:
		_roof.volume_db = linear_to_db(clampf(0.25 + rain / 14.0, 0.25, 1.0))
		if not _roof.playing and _roof.is_inside_tree():
			_roof.play()
	else:
		_roof.stop()
