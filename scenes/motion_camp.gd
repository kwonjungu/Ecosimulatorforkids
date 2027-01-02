# file: scenes/motion_camp.gd
extends RefCounted

const CampModel := preload("res://render/camp_model.gd")
const CampFire := preload("res://render/camp_fire.gd")
const FIRE_BASE_POS: Vector3 = Vector3(0.0, 0.0, 2.6)
const FIRE_CENTER_LOCAL: Vector3 = Vector3(0.0, 0.2, 2.6)
const FLAME_COUNT: int = 5
const SMOKE_COUNT: int = 8
const FLAME_OFFSETS: Array[Vector3] = [Vector3(0.0, 0.10, 0.0), Vector3(0.10, 0.10, 0.06), Vector3(-0.09, 0.10, 0.07), Vector3(0.06, 0.10, -0.09), Vector3(-0.06, 0.10, -0.05)]
const FLAME_BASES: Array[float] = [0.44, 0.52, 0.60, 0.50, 0.38]
const FLAME_FREQS: Array[float] = [7.0, 11.0, 16.0, 23.0, 31.0]
const FLAME_PHASES: Array[float] = [0.0, 1.3, 2.6, 4.0, 5.1]
const FLAME_WIDTHS: Array[float] = [1.00, 0.85, 1.15, 0.90, 0.75]
const SMOKE_JITTERS: Array[Vector2] = [Vector2(0.0, 0.0), Vector2(0.05, 0.03), Vector2(-0.04, 0.05), Vector2(0.03, -0.04), Vector2(-0.05, -0.02), Vector2(0.02, 0.06), Vector2(-0.03, -0.05), Vector2(0.04, -0.03)]
const RAIN_FULL_MM_H: float = 8.0
const RAIN_RECOVER_SEC: float = 20.0
const RAIN_MAX_DIM: float = 0.4
const RAIN_SMOKE_GROW: float = 0.18
const RAIN_SMOKE_RISE: float = 0.1
const RAIN_SMOKE_FADE: float = 0.1

var _flames: Node = null  # 한 번 찾은 야영지 불꽃. 장면 전체를 매 프레임 뒤지면 1ms가 든다
var _fire_light: Light3D = null  # 한 번 찾은 모닥불 빛. 비에 맞춰 세기만 바꾼다

func tick(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Object) or not is_instance_valid(host) or not (host is Node): return {"ok": false}
	if not is_finite(delta) or delta < 0.0: return {"ok": false}
	var host_node: Node = host as Node
	# 야영지의 정적 불꽃(Flames)·장작(FireLogs)을 찾아 움직이는 것으로 바꾼다
	var fire_glow: Node = null
	var static_logs: Node3D = null
	var known: bool = is_instance_valid(_flames) and host_node.is_ancestor_of(_flames)
	for flames: Node in ([_flames] if known else host_node.find_children("Flames", "MeshInstance3D", true, false)):
		var camp: Node3D = flames.get_parent() as Node3D
		if camp == null or camp.get_meta("structure_type", "") != "camp": continue
		static_logs = camp.get_node_or_null("FireLogs") as MeshInstance3D
		if static_logs != null:
			fire_glow = flames
			break
	if fire_glow == null: return {"ok": false}
	_flames = fire_glow
	var parent_node: Node = fire_glow.get_parent()
	var player_value: Variant = host_node.get("_player")
	if player_value == null or not (player_value is Object) or not is_instance_valid(player_value) or not (player_value is Node3D):
		return {"ok": false}
	var camp_root: Node3D = parent_node as Node3D
	var fire_pos: Vector3 = camp_root.global_transform * FIRE_CENTER_LOCAL
	var active: bool = (player_value as Node3D).global_position.distance_to(fire_pos) <= 40.0
	var motion: Node3D = _ensure_motion(camp_root, fire_glow)
	if static_logs != null:
		static_logs.visible = false
	_fade_worn(camp_root)
	var elapsed: float = _read_elapsed(host_node)
	if active:
		elapsed = minf(elapsed + delta, 3600.0)
		host_node.set_meta("camp_motion_elapsed", elapsed)
	var wind_vec: Vector3 = _read_wind(host_node)
	var inv_basis: Basis = Basis.IDENTITY if is_zero_approx(camp_root.global_transform.basis.determinant()) else camp_root.global_transform.basis.inverse()
	var rain_mm_h: float = _read_rain_mm_h(host_node)
	var rain_target: float = clampf(rain_mm_h / RAIN_FULL_MM_H, 0.0, 1.0)
	var rain_amount: float = _read_rain_amount(host_node)
	if rain_target > rain_amount:
		rain_amount = rain_target
	elif rain_target < rain_amount:
		rain_amount = move_toward(rain_amount, rain_target, delta / RAIN_RECOVER_SEC)
	host_node.set_meta("camp_motion_rain", rain_amount)
	var flame_scale: float = 1.0 - RAIN_MAX_DIM * rain_amount
	var smoke_scale: float = 1.0 + RAIN_SMOKE_GROW * rain_amount
	var smoke_rise: float = 1.0 + RAIN_SMOKE_RISE * rain_amount
	var smoke_fade: float = 1.0 - RAIN_SMOKE_FADE * rain_amount
	for i: int in FLAME_COUNT:
		var flame: Node3D = motion.get_node("Flame%d" % i) as Node3D
		var width: float = FLAME_WIDTHS[i]
		flame.position = FLAME_OFFSETS[i]
		flame.scale = Vector3(width * flame_scale, FLAME_BASES[i] * (0.82 + 0.28 * sin(elapsed * FLAME_FREQS[i] + FLAME_PHASES[i])) * flame_scale, width * flame_scale)
	var smoke_top_m: float = -INF
	for i: int in SMOKE_COUNT:
		var smoke: Node3D = motion.get_node("Smoke%d" % i) as Node3D
		var a: float = fposmod(elapsed / 3.2 + float(i) / float(SMOKE_COUNT), 1.0)
		var h: float = (0.35 + 2.45 * a) * smoke_rise
		var lean: Vector3 = wind_vec * (0.18 * h * h)
		if lean.length() > 1.6:
			lean = lean.normalized() * 1.6
		var local_lean: Vector3 = inv_basis * lean
		var jitter: Vector2 = SMOKE_JITTERS[i]
		if active or smoke.position == Vector3.ZERO:
			smoke.position = Vector3(local_lean.x + jitter.x, h, local_lean.z + jitter.y)
		smoke.scale = Vector3.ONE * lerpf(0.55, 1.9, a) * smoke_scale
		(smoke as GeometryInstance3D).transparency = maxf(clampf(1.0 - a / 0.1, 0.0, 1.0), clampf((a - 0.55) / 0.45, 0.0, 1.0)) * smoke_fade
		smoke_top_m = maxf(smoke_top_m, smoke.global_position.y - fire_pos.y)
	var dark: float = _read_dark(host_node)
	# 밤에는 불빛이 일렁이며 둘레를 비춘다(낮에는 햇빛에 묻히므로 그대로)
	var flicker: float = 1.0 + dark * (0.10 * sin(elapsed * 7.3) + 0.07 * sin(elapsed * 12.9 + 1.3) + 0.05 * sin(elapsed * 23.0))
	_apply_fire_light(camp_root, flame_scale * flicker)
	CampModel.set_weather(camp_root, dark, wind_vec.length(), elapsed, rain_amount)
	return {"ok": true, "active": active, "elapsed": elapsed, "flames": FLAME_COUNT, "smoke_top_m": smoke_top_m}

## world_builder 가 나중에 까는 민무늬 흙 원판(WornGround)은 바닥 Decal 이 있으면 Decal 이 사라지는 거리부터만 보인다
func _fade_worn(camp_root: Node3D) -> void:
	var worn := camp_root.get_node_or_null("WornGround") as GeometryInstance3D
	if worn != null and camp_root.has_node("CampModel/CampGround"):
		worn.visibility_range_begin = 65.0


func _ensure_motion(camp_root: Node3D, fire_glow: Node) -> Node3D:
	var existing: Node = camp_root.get_node_or_null("CampMotion")
	if _has_valid_motion(existing):
		if fire_glow is Node3D: (fire_glow as Node3D).visible = false
		return existing as Node3D
	if existing != null and is_instance_valid(existing):
		camp_root.remove_child(existing)
		existing.free()
	var motion: Node3D = Node3D.new()
	motion.name = "CampMotion"
	motion.position = FIRE_BASE_POS
	_add_mesh_node(motion, "CampLogs", _build_logs_mesh(), true)
	# 구운 야영지 모델이 있으면 일렁임 그림을 흘리는 불과 불티를 쓴다
	var modeled: bool = camp_root.has_node("CampModel")
	var burn: Texture2D = CampModel.flame_texture() if modeled else null
	var flame_mesh: ArrayMesh = _build_flame_mesh() if burn == null else CampFire.flame_mesh(burn)
	for i: int in FLAME_COUNT:
		_add_mesh_node(motion, "Flame%d" % i, flame_mesh, false)
	var smoke_mesh: QuadMesh = _build_smoke_mesh()
	for i: int in SMOKE_COUNT:
		_add_mesh_node(motion, "Smoke%d" % i, smoke_mesh, false)
	camp_root.add_child(motion)
	# 구운 야영지 모델에는 그을린 장작이 들어 있다. 민무늬 장작은 모델이 사라지는 거리부터만 보인다
	if modeled:
		(motion.get_node("CampLogs") as GeometryInstance3D).visibility_range_begin = 32.0
		var ring := camp_root.get_node_or_null("CampModel/FireRing") as Node3D
		motion.position.y = ring.position.y if ring != null else 0.0  # 돋운 화덕 위에서 탄다
		if burn != null:
			var sparks: MeshInstance3D = CampFire.sparks()
			sparks.position = motion.position
			var stale: Node = camp_root.get_node_or_null("CampSparks")
			if stale != null:
				camp_root.remove_child(stale)
				stale.free()
			camp_root.add_child(sparks)
	if fire_glow is Node3D: (fire_glow as Node3D).visible = false
	return motion

func _add_mesh_node(parent: Node3D, node_name: String, mesh: Mesh, cast_shadow: bool) -> void:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	if not cast_shadow: mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)

func _has_valid_motion(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or not (node is Node3D) or node.get_child_count() != 14:
		return false
	var logs_node: MeshInstance3D = node.get_node_or_null("CampLogs") as MeshInstance3D
	if logs_node == null or not (logs_node.mesh is ArrayMesh):
		return false
	var flame_mesh: Mesh = null
	for i: int in FLAME_COUNT:
		var flame: MeshInstance3D = node.get_node_or_null("Flame%d" % i) as MeshInstance3D
		if flame == null or not (flame.mesh is ArrayMesh) or flame.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			return false
		if flame_mesh != null and flame.mesh != flame_mesh:
			return false
		flame_mesh = flame.mesh
	var smoke_mesh: Mesh = null
	for i: int in SMOKE_COUNT:
		var smoke: MeshInstance3D = node.get_node_or_null("Smoke%d" % i) as MeshInstance3D
		if smoke == null or not (smoke.mesh is QuadMesh) or smoke.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			return false
		if smoke_mesh != null and smoke.mesh != smoke_mesh:
			return false
		smoke_mesh = smoke.mesh
	return true

func _read_elapsed(host_node: Node) -> float:
	if not host_node.has_meta("camp_motion_elapsed"): return 0.0
	var raw: Variant = host_node.get_meta("camp_motion_elapsed")
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT: return 0.0
	var val: float = float(raw)
	return val if is_finite(val) and val >= 0.0 else 0.0

## 0 낮, 1 밤. 해질 무렵 18:00~19:00, 새벽 05:00~06:30 에 바뀐다
func _read_dark(host_node: Node) -> float:
	var sim: Variant = host_node.get("_sim")
	if sim == null or not (sim is Object) or not (sim as Object).has_method("get_total_minutes"):
		return 0.0
	var m := float(int((sim as Object).call("get_total_minutes")) % 1440)
	if m >= 1140.0 or m <= 300.0:
		return 1.0
	if m > 1080.0:
		return (m - 1080.0) / 60.0
	return clampf((390.0 - m) / 90.0, 0.0, 1.0)


func _read_wind(host_node: Node) -> Vector3:
	if not host_node.has_meta("wind_now"): return Vector3.ZERO
	var wind_value: Variant = host_node.get_meta("wind_now")
	if not (wind_value is Dictionary): return Vector3.ZERO
	var wind: Dictionary = wind_value as Dictionary
	var dir_value: Variant = wind.get("dir", null)
	if not (dir_value is Vector2): return Vector3.ZERO
	var raw_dir: Vector2 = dir_value as Vector2
	var dir_len: float = raw_dir.length()
	if not is_finite(raw_dir.x) or not is_finite(raw_dir.y) or not is_finite(dir_len) or dir_len <= 0.0:
		return Vector3.ZERO
	var dir: Vector2 = raw_dir / dir_len
	var strength: float = 0.0
	var strength_value: Variant = wind.get("strength", null)
	if (typeof(strength_value) == TYPE_INT or typeof(strength_value) == TYPE_FLOAT) and is_finite(float(strength_value)):
		strength = clampf(float(strength_value), 0.0, 1.5)
	else:
		var speed_value: Variant = wind.get("speed_mps", null)
		if (typeof(speed_value) == TYPE_INT or typeof(speed_value) == TYPE_FLOAT) and is_finite(float(speed_value)):
			strength = clampf(float(speed_value) / 10.0, 0.0, 1.5)
	return Vector3(dir.x, 0.0, dir.y) * strength


func _read_rain_mm_h(host_node: Node) -> float:
	var sim: Variant = host_node.get("_sim")
	if sim == null or not (sim is Object) or not is_instance_valid(sim) or not (sim as Object).has_method("get_weather"):
		return 0.0
	var raw: Variant = (sim as Object).call("get_weather")
	if not (raw is Dictionary):
		return 0.0
	var value: Variant = (raw as Dictionary).get("rain_mm_h", null)
	if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
		return 0.0
	var rain: float = float(value)
	return rain if is_finite(rain) and rain > 0.0 else 0.0


func _read_rain_amount(host_node: Node) -> float:
	if not host_node.has_meta("camp_motion_rain"):
		return 0.0
	var raw: Variant = host_node.get_meta("camp_motion_rain")
	if typeof(raw) != TYPE_FLOAT and typeof(raw) != TYPE_INT:
		return 0.0
	var val: float = float(raw)
	return clampf(val, 0.0, 1.0) if is_finite(val) else 0.0


func _apply_fire_light(camp_root: Node3D, factor: float) -> void:
	if _fire_light == null or not is_instance_valid(_fire_light) or not camp_root.is_ancestor_of(_fire_light):
		_fire_light = camp_root.get_node_or_null("FireLight") as Light3D
	if _fire_light == null or not is_instance_valid(_fire_light):
		return
	var light: Light3D = _fire_light
	var current: float = light.light_energy
	var base: float = current
	if light.has_meta("camp_motion_light_base") and light.has_meta("camp_motion_light_written"):
		var written: float = float(light.get_meta("camp_motion_light_written"))
		if is_equal_approx(current, written):
			base = float(light.get_meta("camp_motion_light_base"))
	var energy: float = base * factor
	light.light_energy = energy
	light.set_meta("camp_motion_light_base", base)
	light.set_meta("camp_motion_light_written", energy)


func _add_pole(st: SurfaceTool, a: Vector3, b: Vector3, radius: float, segs: int) -> void:
	var axis: Vector3 = (b - a).normalized()
	var side: Vector3 = Vector3.RIGHT if absf(axis.y) > 0.9 else Vector3.UP
	var edge: Vector3 = axis.cross(side).normalized() * radius
	var ring: Array[Vector3] = []
	for i: int in segs:
		ring.append(edge)
		edge = edge.rotated(axis, TAU / float(segs))
	for i: int in segs:
		var next_i: int = (i + 1) % segs
		var p0: Vector3 = a + ring[i]
		var p1: Vector3 = a + ring[next_i]
		var p2: Vector3 = b + ring[next_i]
		var p3: Vector3 = b + ring[i]
		st.set_normal((p1 - p0).cross(p3 - p0).normalized())
		for v: Vector3 in [p0, p2, p1, p0, p3, p2]:
			st.add_vertex(v)
	for k: int in 2:
		var end_pos: Vector3 = b if k == 1 else a
		var out_n: Vector3 = axis if k == 1 else -axis
		for i: int in segs:
			var next_i: int = (i + 1) % segs
			var c0: Vector3 = end_pos + ring[i]
			var c1: Vector3 = end_pos + ring[next_i]
			st.set_normal(out_n)
			st.add_vertex(end_pos)
			st.add_vertex(c0 if k == 0 else c1)
			st.add_vertex(c1 if k == 0 else c0)

func _build_logs_mesh() -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_pole(st, Vector3(-0.30, 0.05, -0.02), Vector3(0.30, 0.11, 0.02), 0.048, 10)
	_add_pole(st, Vector3(0.02, 0.05, -0.30), Vector3(-0.02, 0.11, 0.30), 0.048, 10)
	_add_pole(st, Vector3(-0.21, 0.13, -0.21), Vector3(0.21, 0.08, 0.21), 0.048, 10)
	_add_pole(st, Vector3(0.21, 0.13, -0.21), Vector3(-0.21, 0.08, 0.21), 0.048, 10)
	st.index()
	var mesh: ArrayMesh = st.commit()
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.22, 0.13, 0.08, 1.0)
	mat.roughness = 0.92
	mat.emission_enabled = true
	mat.emission = Color(0.45, 0.12, 0.02, 1.0)
	mat.emission_energy_multiplier = 0.15
	mesh.surface_set_material(0, mat)
	return mesh

func _build_flame_mesh() -> ArrayMesh:
	var segs: int = 10
	var heights: Array[float] = [0.00, 0.06, 0.18, 0.32, 0.50, 0.68, 0.84, 1.00]
	var radii: Array[float] = [0.00, 0.085, 0.125, 0.130, 0.105, 0.068, 0.032, 0.00]
	var tones: Array[Color] = [Color(1.0, 0.95, 0.65, 1.0), Color(1.0, 0.88, 0.40, 1.0), Color(1.0, 0.70, 0.16, 1.0), Color(1.0, 0.54, 0.09, 1.0), Color(0.98, 0.38, 0.06, 1.0), Color(0.90, 0.22, 0.04, 1.0), Color(0.75, 0.12, 0.03, 0.85), Color(0.55, 0.06, 0.02, 0.55)]
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r_i: int in heights.size() - 1:
		for s_i: int in segs:
			var a0: float = TAU * float(s_i) / float(segs)
			var a1: float = TAU * float(s_i + 1) / float(segs)
			var p0: Vector3 = Vector3(cos(a0) * radii[r_i], heights[r_i], sin(a0) * radii[r_i])
			var p1: Vector3 = Vector3(cos(a1) * radii[r_i], heights[r_i], sin(a1) * radii[r_i])
			var p2: Vector3 = Vector3(cos(a1) * radii[r_i + 1], heights[r_i + 1], sin(a1) * radii[r_i + 1])
			var p3: Vector3 = Vector3(cos(a0) * radii[r_i + 1], heights[r_i + 1], sin(a0) * radii[r_i + 1])
			if r_i == 0:
				st.set_color(tones[0]); st.add_vertex(p0); st.set_color(tones[1]); st.add_vertex(p2); st.set_color(tones[1]); st.add_vertex(p3)
			elif r_i == heights.size() - 2:
				st.set_color(tones[r_i]); st.add_vertex(p0); st.set_color(tones[r_i]); st.add_vertex(p1); st.set_color(tones[r_i + 1]); st.add_vertex(p3)
			else:
				st.set_color(tones[r_i]); st.add_vertex(p0); st.set_color(tones[r_i]); st.add_vertex(p1); st.set_color(tones[r_i + 1]); st.add_vertex(p2)
				st.set_color(tones[r_i]); st.add_vertex(p0); st.set_color(tones[r_i + 1]); st.add_vertex(p2); st.set_color(tones[r_i + 1]); st.add_vertex(p3)
	st.generate_normals()
	st.index()
	var mesh: ArrayMesh = st.commit()
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(1.0, 1.0, 1.0, 0.92)
	mesh.surface_set_material(0, mat)
	return mesh

func _build_smoke_mesh() -> QuadMesh:
	var size_px: int = 64
	var img: Image = Image.create_empty(size_px, size_px, false, Image.FORMAT_RGBA8)
	for py: int in size_px:
		for px: int in size_px:
			var dx: float = (float(px) + 0.5) / float(size_px) - 0.5
			var dy: float = (float(py) + 0.5) / float(size_px) - 0.5
			var edge: float = clampf(1.0 - sqrt(dx * dx + dy * dy) * 2.0, 0.0, 1.0)
			img.set_pixel(px, py, Color(1.0, 1.0, 1.0, edge * edge * (3.0 - 2.0 * edge)))
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.albedo_color = Color(0.62, 0.62, 0.65, 0.52)
	mat.albedo_texture = ImageTexture.create_from_image(img)
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(0.42, 0.42); quad.material = mat
	return quad