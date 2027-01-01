# 물에서의 첨벙임, 물결, 젖음, 소리. 시간 간격이 아니라 발뼈가 물낯과 바닥에 닿는 때에 낸다.
extends RefCounted

const Water = preload("res://world/water.gd")
const WaterFx = preload("res://render/water_fx.gd")

const SOLE := 0.11  # 발 뼈에서 발바닥까지
const PLANT_H := 0.02
const LIFT_H := 0.05
const DRY_SEC := 90.0
const FEET: Array = ["foot1", "foot-1"]
const WET_SHADER := """
shader_type spatial;
render_mode cull_back, blend_mix, depth_draw_never, shadows_disabled;
uniform float base_y = 0.0;
uniform float line = 0.0;
uniform float wet = 0.0;
uniform float water_h = 0.0;
varying float h;
void vertex() {
	h = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y - base_y;
	// 법선으로 부풀리면 윤곽 밖과 맞닿은 곳에 어두운 테가 생긴다. 눈 쪽으로만 아주 조금 당긴다(화면 자리는 그대로)
	vec3 eye = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	VERTEX += normalize(eye - VERTEX) * 0.0006;
}
void fragment() {
	float m = 1.0 - smoothstep(line - 0.05, line + 0.03, h);
	ALBEDO = vec3(0.01);
	float sunk = 1.0 - smoothstep(water_h - 0.01, water_h + 0.04, h);
	ROUGHNESS = mix(0.52, 1.0, sunk);  // 젖은 천은 어두워질 뿐 쇠처럼 번쩍이지 않는다
	SPECULAR = mix(0.28, 0.0, sunk);
	ALPHA = 0.42 * wet * m;
}
"""

var fx: Node3D = null
var depth: float = 0.0  # 주인공 자리의 눈에 보이는 수심
var wet: float = 0.0
var wet_line: float = 0.0
var events: Array = []  # [시각, 종류, 발] 시험과 재기용. 마지막 64개
var _host: Object = null
var _skeleton: Skeleton3D = null
var _feet: Array = []
var _state: Array = [{}, {}]
var _overlay: ShaderMaterial = null
var _overlaid: bool = false
var _cells: Dictionary = {}
var _cells_at: float = -10.0
var _wake_wait: float = 0.0
var _drip_wait: float = 0.0
var _body_y: float = -INF
var _animals: Dictionary = {}
var _rng := RandomNumberGenerator.new()


## 화면의 물 메시와 같은 방식으로 구한 물낯 높이. 물이 없으면 -INF
static func drawn_surface(waterways: Dictionary, xz: Vector2, minute: int, weather: Dictionary, cache: Dictionary = {}) -> float:
	var n: int = int(waterways.get("size", 0))
	var cs: float = float(waterways.get("cell_size", 16.0))
	if n <= 0 or cs <= 0.0:
		return -INF
	var half: float = float(n) * cs * 0.5
	var gx: int = floori((xz.x + half) / cs)
	var gz: int = floori((xz.y + half) / cs)
	if gx < 0 or gz < 0 or gx >= n or gz >= n:
		return -INF
	var cid: int = gz * n + gx
	if (waterways.get("shape2_corners", {}) as Dictionary).has(cid):  # 섬 모양 2의 새 강 칸(16 m 물 몸이 없다)
		return float(Water.surface_at(xz, minute, weather, waterways)["y"])
	# 새 물도 칸마다 모서리 넷을 한 번만 잰다(Water.surface_at 과 같은 식). 마리마다 다시 재면 3배 느렸다
	if Water.unified and not cache.has(cid):
		var body: Dictionary = Water.cell_body(cid, waterways)
		var four := PackedFloat32Array()
		if not body.is_empty():
			for c: Array in [[gx, gz], [gx + 1, gz], [gx + 1, gz + 1], [gx, gz + 1]]:
				four.append(Water.corner_surface(c[0], c[1], minute, weather, waterways, body))
		cache[cid] = four
	if not cache.has(cid):
		var found: Dictionary = Water.water_at_cell(cid, minute, weather, waterways)
		if String(found.get("kind", "DRY")) == "DRY":
			found = Water.shore_water(cid, minute, weather, waterways)
		var corners := PackedFloat32Array()
		if not found.is_empty():
			var kind: String = String(found.get("kind", "DRY"))
			var surf: float = float(found.get("surface_y", 0.0))
			for c: Array in [[gx, gz], [gx + 1, gz], [gx + 1, gz + 1], [gx, gz + 1]]:
				corners.append(surf if kind == "OCEAN" or kind == "LAKE" else Water.corner_level(c[0], c[1], surf, minute, weather, waterways))
		cache[cid] = corners
	var y: PackedFloat32Array = cache[cid]
	if y.is_empty():
		return -INF
	var fxz := Vector2((xz.x + half) / cs - gx, (xz.y + half) / cs - gz)
	if fxz.y <= fxz.x:
		return y[0] + (y[1] - y[0]) * fxz.x + (y[2] - y[1]) * fxz.y
	return y[0] + (y[2] - y[3]) * fxz.x + (y[3] - y[0]) * fxz.y


## 불러온 뒤: 앞 자리의 젖은 옷, 수면 높이, 발 상태와 물보라를 버린다. 물에 선 저장이면 다음 프레임에 다시 젖는다
func reset(host: Variant) -> void:
	wet = 0.0
	wet_line = 0.0
	depth = 0.0
	_state = [{}, {}]
	_cells.clear()
	_cells_at = -10.0
	_body_y = -INF
	_animals.clear()
	_wake_wait = 0.0
	_drip_wait = 0.0
	_drift_wait = 0.0
	if _overlaid and is_instance_valid(_skeleton):
		for mesh: Node in _skeleton.find_children("*", "MeshInstance3D", true, false):
			(mesh as MeshInstance3D).material_overlay = null
	_overlaid = false
	if is_instance_valid(fx):
		fx.clear()
	var player: Variant = host.get("_player")
	if player is Node:
		(player as Node).remove_meta("wade_depth")


func tick(host: Variant, delta: float) -> Dictionary:
	if not (host is Node3D) or delta <= 0.0:
		return {"ok": false}
	var player: Variant = host.get("_player")
	var world: Variant = host.get("_world")
	var sim: Variant = host.get("_sim")
	if not (player is CharacterBody3D) or not (world is Object) or not (world as Object).has_method("get_world_data") or not (sim is Object):
		return {"ok": false}
	var body := player as CharacterBody3D
	if not body.is_inside_tree() or not _find_skeleton(body):
		return {"ok": false}
	_host = host
	if fx == null or not is_instance_valid(fx) or fx.get_parent() != host:
		fx = WaterFx.new()
		(host as Node3D).add_child(fx)
		host.set_meta("water_fx", fx)
		if (world as Object).has_method("get_water_view"):
			var view: Variant = (world as Object).call("get_water_view")
			for kind: String in ["LAKE", "WETLAND", "RIVER", "OCEAN"]:
				fx.water_mats.append(view.get_material_for_kind(kind))
	var minute: int = int((sim as Object).call("get_total_minutes"))
	var weather_raw: Variant = (sim as Object).call("get_weather")
	var weather: Dictionary = weather_raw if weather_raw is Dictionary else {}
	var sun: Variant = host.get("_sun")
	var lum: float = clampf(0.18 + 0.62 * ((sun as DirectionalLight3D).light_energy if sun is DirectionalLight3D else 1.0), 0.18, 1.0)
	fx.advance(delta, lum)
	if fx.now - _cells_at > 2.0:  # 물때와 비로 수면이 바뀐다
		_cells.clear()
		_cells_at = fx.now
	var ways: Dictionary = (world as Object).call("get_world_data").get("waterways", {})
	var here := Vector2(body.global_position.x, body.global_position.z)
	var surface: float = drawn_surface(ways, here, minute, weather, _cells)
	var feet_y: float = body.global_position.y
	depth = maxf(0.0, surface - feet_y)
	var flow := Vector2.ZERO
	var cell_water: Variant = (world as Object).call("water_at", here, minute, weather)
	if cell_water is Dictionary:
		flow = (cell_water as Dictionary).get("flow", Vector2.ZERO)
		if flow.length() > 0.01:
			flow = flow.normalized() * 0.3
	var velocity := body.velocity
	var speed: float = Vector2(velocity.x, velocity.z).length()
	body.set_meta("wade_depth", depth)
	# 위에서 떨어져 물에 든다
	var fall: float = (_body_y - feet_y) / delta  # 헤엄이 시작되면 velocity.y 는 0 이라 자리로 잰다
	if _body_y >= surface and feet_y < surface and fall > 2.0 and fall < 30.0:
		fx.plunge(Vector3(here.x, surface, here.y), Vector3(velocity.x, -fall, velocity.z))
		_note("plunge", -1)
		_sound(1.0, 1.0)
	_body_y = feet_y
	if body.get("swimming") == true:
		_drift_wait -= delta
		if _drift_wait <= 0.0:
			_drift_wait = 0.5
			preload("res://scenes/main_water_edge.gd").drift(host, body, minute, weather)
		return _swim(delta, body, here, surface, speed, velocity, flow)
	var in_water := false
	var to_world: Transform3D = _skeleton.global_transform
	for side in 2:
		var ankle: Vector3 = to_world * _skeleton.get_bone_global_pose(_feet[side]).origin
		var sole: Vector3 = ankle - Vector3(0, SOLE, 0)
		var xz := Vector2(sole.x, sole.z)
		var water_y: float = drawn_surface(ways, xz, minute, weather, _cells)
		var under: bool = sole.y < water_y
		in_water = in_water or under
		var height: float = sole.y - feet_y
		var state: Dictionary = _state[side]
		var was_under: bool = state.get("under", under)
		var planted: bool = state.get("planted", true)
		var move: Vector3 = (ankle - (state.get("ankle", ankle) as Vector3)) / delta
		if move.length() > 12.0:
			move = Vector3.ZERO
			was_under = under
		var deep: float = water_y - feet_y
		var power: float = clampf((speed - 1.0) / 5.0, 0.0, 1.0)
		var on_water := Vector3(xz.x, water_y, xz.y)
		if under and not was_under and deep > 0.02:  # 발이 물낯을 뚫고 들어간다
			fx.crown(on_water, power, velocity)
			_spray(on_water, power, velocity)
			_note("enter", side)
			_sound(deep, power)
		elif was_under and not under and speed > 0.3:  # 발이 물에서 나온다
			fx.strand(on_water, velocity, power)
			_note("exit", side)
		if planted and height > LIFT_H:
			planted = false
			state["kick"] = true
		elif not planted and height < PLANT_H:
			planted = true
			if under and was_under and deep > 0.02:  # 깊어서 발이 늘 잠긴 채 디딘다
				_deep_step(on_water, deep, power, velocity, flow)
				_note("step", side)
				_sound(deep, power)
			elif not under and wet > 0.25 and speed > 0.2 and body.is_on_floor():
				var yaw: float = atan2(velocity.x, velocity.z)
				fx.footprint(Vector3(sole.x, maxf(sole.y, float((world as Object).call("height_at", xz))), sole.z), yaw, wet)
				_note("print", side)
		# 잠긴 채 앞으로 나가는 다리가 몸을 지나는 때에 물을 앞으로 찬다
		if state.get("kick", false) and not planted and speed > 0.8:
			var ahead := Vector2(velocity.x, velocity.z) / speed
			if (xz - here).dot(ahead) > 0.04:
				state["kick"] = false
				if under and deep > 0.15:
					var push: float = clampf((speed - 0.6) / 3.4, 0.0, 1.0) * clampf(1.5 - deep, 0.35, 1.0)
					fx.fan(on_water, ahead, push, speed)
					_note("kick", side)
		state["under"] = under
		state["planted"] = planted
		state["ankle"] = ankle
	_wake(delta, here, surface, speed, velocity, flow)
	_wetness(delta, feet_y, surface, in_water)
	_tick_animals(host, world, ways, minute, weather, here)
	var heading := Vector2(velocity.x, velocity.z).normalized()
	var strength: float = clampf((speed - 0.3) / 2.5, 0.0, 1.0) * smoothstep(0.08, 0.3, depth)
	fx.push_water(here, Vector4(here.x, here.y, heading.x, heading.y), strength)
	fx.bow(Vector3(here.x, surface, here.y), heading, strength * smoothstep(0.5, 0.8, depth))
	return {"ok": true, "depth": depth, "wet": wet}


var _drift_wait: float = 0.0

## 헤엄: 발 디딤 대신 손이 물낯을 드나들 때 물보라, 가슴 둘레의 고리. 물낯 높이와 물살은 controller 에 알려 준다
func _swim(delta: float, body: CharacterBody3D, here: Vector2, surface: float, speed: float, velocity: Vector3, flow: Vector2) -> Dictionary:
	if is_finite(surface):
		body.set("swim_surface", surface)
	body.set_meta("water_flow", flow)
	var to_world: Transform3D = _skeleton.global_transform
	for side in 2:
		var bone: int = _skeleton.find_bone(["hand1", "hand-1"][side])
		if bone < 0:
			continue
		var at: Vector3 = to_world * _skeleton.get_bone_global_pose(bone).origin
		var under: bool = at.y < surface
		if under and not bool(_state[side].get("hand_under", under)):
			var power: float = clampf(speed / 1.6, 0.1, 0.7)
			fx.crown(Vector3(at.x, surface, at.z), power * 0.5, velocity)
			_note("stroke", side)
			_sound(0.5, power)
		_state[side]["hand_under"] = under
	_wake(delta, here, surface, speed, velocity, flow)
	_wetness(delta, body.global_position.y, surface, true)
	wet_line = maxf(wet_line, 1.7)  # 나온 뒤에는 온몸이 젖어 있다가 마른다
	var heading := Vector2(velocity.x, velocity.z).normalized()
	var strength: float = clampf(speed / 1.5, 0.0, 1.0)
	fx.push_water(here, Vector4(here.x, here.y, heading.x, heading.y), strength)
	fx.bow(Vector3(here.x, surface, here.y), heading, strength)
	return {"ok": true, "depth": depth, "wet": wet}


## 무릎, 허리 깊이의 디딤: 다리가 물낯을 밀며 가른다
func _deep_step(at: Vector3, deep: float, power: float, velocity: Vector3, flow: Vector2) -> void:
	fx.ring_at(at, 0.12, 0.6 + 0.4 * power, 1.3, 0.55, flow)
	var forward := Vector3(velocity.x, 0.0, velocity.z)
	var count: int = int((4.0 + 26.0 * power) * clampf(1.3 - deep, 0.3, 1.0))
	for i in count:
		var v: Vector3 = forward * _rng.randf_range(0.2, 0.6) + Vector3(_rng.randf_range(-0.6, 0.6), 0.0, _rng.randf_range(-0.6, 0.6))
		v.y = _rng.randf_range(0.6, 1.4) + 1.3 * power
		fx.drop(at + Vector3(_rng.randf_range(-0.1, 0.1), 0.0, _rng.randf_range(-0.1, 0.1)), v, _rng.randf_range(0.007, 0.017), at.y, i % 4 == 0)
	fx.ring_at(at, 0.1, 0.25 + 0.2 * power, 0.5, 0.45 + 0.4 * power, flow, 0.0, 1.0)
	_spray(at, power, velocity)


# 뛰는 발이 닿으면 앞과 양옆으로 크게 튄다. 걷기(power 0.45 아래)에는 더하지 않는다
func _spray(at: Vector3, power: float, velocity: Vector3) -> void:
	if power < 0.45:
		return
	var forward := Vector3(velocity.x, 0.0, velocity.z).normalized()
	var aside := Vector3(-forward.z, 0.0, forward.x)
	for i in int(34.0 * power):
		var s: float = 1.0 if i % 2 == 0 else -1.0
		var v: Vector3 = forward * _rng.randf_range(0.6, 2.6) + aside * s * _rng.randf_range(0.5, 1.7)
		v.y = _rng.randf_range(1.0, 2.6) * power
		fx.drop(at + forward * 0.08 + aside * s * 0.07, v, _rng.randf_range(0.01, 0.024), at.y, i % 5 == 0)


## 뒤로 벌어지는 물결 자국과 몸 둘레의 거품
func _wake(delta: float, here: Vector2, surface: float, speed: float, velocity: Vector3, flow: Vector2) -> void:
	_wake_wait -= delta
	if depth < 0.06 or _wake_wait > 0.0:
		return
	var at := Vector3(here.x, surface, here.y)
	if speed < 0.3:
		_wake_wait = 0.7  # 서 있어도 흐름을 따라 작은 고리가 떠간다
		var chest: bool = depth > 0.7  # 가슴 깊이에서는 몸통 바깥으로 보이게 크고 진하게
		fx.ring_at(at, 0.24 if chest else 0.15, 0.7 if chest else 0.5, 1.6, 0.5 if chest else 0.25, flow)
		return
	_wake_wait = 0.07
	var forward := Vector2(velocity.x, velocity.z).normalized()
	if depth > 0.5 and speed > 1.2:  # 깊은 물: 물마루 끝에서 방울이 튄다
		var front: Vector2 = here + forward * 0.34
		var head := Vector3(front.x, surface, front.y)
		fx.ring_at(head, 0.12, 0.3, 0.5, 0.8, forward * 0.6, 0.0, 1.0)
		for s: float in [-1.0, 1.0]:
			var out := Vector2(-forward.y, forward.x) * s
			fx.drop(head, Vector3(out.x * 0.7 + forward.x * 0.3, _rng.randf_range(0.5, 1.1), out.y * 0.7 + forward.y * 0.3), _rng.randf_range(0.004, 0.011), surface, false, 0.8)
	var side := Vector2(-forward.y, forward.x)
	var strength: float = clampf(speed / 4.0, 0.3, 1.0)
	for s: float in [-1.0, 1.0]:
		var p: Vector2 = here + side * s * 0.2
		var drift: Vector2 = side * s * 0.55 * strength + flow
		fx.ring_at(Vector3(p.x, surface, p.y), 0.05, 0.2 + 0.1 * strength, 1.5, 0.5 * strength, drift, 0.0, 1.0)
	fx.ring_at(at, 0.2, 0.34, 0.35, 0.6 * strength, flow, 0.0, 1.0)


func _wetness(delta: float, feet_y: float, surface: float, in_water: bool) -> void:
	if depth > 0.03 or in_water:
		var line: float = maxf(depth, 0.16)
		if wet < 0.05:
			wet_line = 0.0
		wet_line = maxf(wet_line, line + 0.05)
		wet = 1.0
	else:
		wet = maxf(0.0, wet - delta / DRY_SEC)
		_drip_wait -= delta
		if wet > 0.55 and _drip_wait <= 0.0:
			_drip_wait = lerpf(0.5, 0.06, (wet - 0.55) / 0.45)
			var at: Vector3 = _host.get("_player").global_position
			fx.drip(at + Vector3(_rng.randf_range(-0.2, 0.2), _rng.randf_range(0.15, maxf(0.2, minf(wet_line, 0.9))), _rng.randf_range(-0.2, 0.2)), at.y, false)
	var show: bool = wet > 0.02
	if show:
		_overlay.set_shader_parameter("base_y", feet_y)
		_overlay.set_shader_parameter("water_h", depth)
		_overlay.set_shader_parameter("line", wet_line)
		_overlay.set_shader_parameter("wet", clampf(wet * 1.4, 0.0, 1.0))
	if show != _overlaid:
		_overlaid = show
		for mesh: Node in _skeleton.find_children("*", "MeshInstance3D", true, false):
			(mesh as MeshInstance3D).material_overlay = _overlay if show else null


## 가까운 동물이 물을 밟을 때도 작게 튄다
func _tick_animals(host: Object, world: Variant, ways: Dictionary, minute: int, weather: Dictionary, here: Vector2) -> void:
	if not host.has_meta("animal_views"):
		return
	var views: Variant = host.get_meta("animal_views")
	if not (views is Dictionary):
		return
	for key: Variant in (views as Dictionary):
		var node: Variant = (views as Dictionary)[key]
		if not (node is Node3D) or not is_instance_valid(node) or not (node as Node3D).visible:
			continue
		var pos: Vector3 = (node as Node3D).position
		var xz := Vector2(pos.x, pos.z)
		if xz.distance_squared_to(here) > 625.0:
			continue
		var last: Vector2 = _animals.get(key, xz)
		if not _animals.has(key) or xz.distance_to(last) > 2.0:
			_animals[key] = xz
			continue
		if xz.distance_to(last) < 0.45:
			continue
		_animals[key] = xz
		var water_y: float = drawn_surface(ways, xz, minute, weather, _cells)
		var ground: float = float((world as Object).call("height_at", xz))
		if water_y - ground < 0.03 or pos.y > water_y + 0.3 or pos.y - ground > 0.15:  # 바닥에서 뜬 것은 헤엄치는 것이다. 물고기 떼가 물낯 밑을 지날 때마다 방울이 튀던 것
			continue
		var at := Vector3(xz.x, water_y, xz.y)
		fx.ring_at(at, 0.06, 0.35, 0.9, 0.4)
		for i in 5:
			var v := Vector3(_rng.randf_range(-0.5, 0.5), _rng.randf_range(0.7, 1.3), _rng.randf_range(-0.5, 0.5))
			fx.drop(at, v, 0.008, water_y, i == 0)


func _find_skeleton(body: CharacterBody3D) -> bool:
	if _skeleton != null and is_instance_valid(_skeleton) and _skeleton.is_visible_in_tree():
		return true
	for found: Node in body.find_children("*", "Skeleton3D", true, false):
		var skeleton := found as Skeleton3D
		var ids: Array = [skeleton.find_bone(FEET[0]), skeleton.find_bone(FEET[1])]
		if skeleton.is_visible_in_tree() and not ids.has(-1):
			_skeleton = skeleton
			_feet = ids
			_state = [{}, {}]
			_overlaid = false
			if _overlay == null:
				var shader := Shader.new()
				shader.code = WET_SHADER
				_overlay = ShaderMaterial.new()
				_overlay.shader = shader
				_overlay.render_priority = -1  # 물보다 먼저 그린다. 뒤에 그리면 물속 천 주름이 물 위에 검은 선으로 덧그려진다
			return true
	return false


func _note(kind: String, side: int) -> void:
	events.append([fx.now, kind, side])
	if events.size() > 64:
		events.pop_front()


func _sound(deep: float, power: float) -> void:
	# 사람에게 들리는 물소리를 동물도 듣는다(ecology/senses.gd). 걸음 사이가 비지 않게 0.6초 남긴다
	var sim: Variant = _host.get("_sim")
	var ears: Variant = (sim as Object).get("_squirrel") if sim is Object else null
	if ears is Dictionary:
		(ears as Dictionary)["splash"] = 0.6
	if not _host.has_meta("sound"):
		return
	var sound: Variant = _host.get_meta("sound")
	if sound is Object and (sound as Object).has_method("play_wade"):
		(sound as Object).call("play_wade", deep, power)
