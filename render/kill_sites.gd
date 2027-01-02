# 사냥 자리를 보이게: 털, 깃, 비늘과 껍데기, 뒤엉킨 발자국. 피는 그리지 않는다. 종류마다 MultiMesh 하나
extends Node3D

const VIEW_M := 60.0
const PrintArt := preload("res://render/print_art.gd")
const FEATHERED := ["A08", "A10"]
const FURRED := ["A06", "A09"]
const TINT := {"A01": Color(0.85, 0.72, 0.3), "A02": Color(0.72, 0.68, 0.5), "A03": Color(0.66, 0.45, 0.32), "A04": Color(0.72, 0.78, 0.8),
	"A05": Color(0.42, 0.5, 0.2), "A06": Color(0.62, 0.48, 0.33), "A07": Color(0.4, 0.36, 0.2), "A08": Color(0.92, 0.91, 0.86),
	"A09": Color(0.45, 0.42, 0.4), "A10": Color(0.55, 0.48, 0.38)}

var _layers: Dictionary = {}
var _signature: String = ""


func _init() -> void:
	for name: String in ["fur", "feather", "bit", "print"]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = _print_plane() if name == "print" else _mesh(name)
		var node := MultiMeshInstance3D.new()
		node.name = "Kill_" + name
		node.multimesh = mm
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
		_layers[name] = mm


func refresh(source: RefCounted, cam_pos: Vector3, world: Variant, minute: int, weather: Dictionary) -> void:
	var near: Array = []
	var signature: String = ""
	for e: Dictionary in (source.events() if source != null and source.has_method("events") else []):
		if e.get("kind") != "kill" or float(e.get("freshness", 0.0)) <= 0.0:
			continue
		var at: Vector3 = e.get("position", Vector3.INF)
		if Vector2(at.x - cam_pos.x, at.z - cam_pos.z).length() > VIEW_M:
			continue
		near.append(e)
		signature += "%d/%d/%d;" % [e.get("minute", 0), e.get("cell", 0), int(float(e["freshness"]) * 10.0)]
	if signature == _signature:
		return
	_signature = signature
	var rows := {"fur": [], "feather": [], "bit": [], "print": []}
	for e: Dictionary in near:
		_site(rows, e, world, minute, weather)
	for name: String in rows:
		var mm: MultiMesh = _layers[name]
		mm.instance_count = rows[name].size()
		for i: int in rows[name].size():
			mm.set_instance_transform(i, rows[name][i][0])
			mm.set_instance_color(i, rows[name][i][1])


## 시간이 가고 비를 맞을수록 개수가 줄고 넓게 흩어지며 색이 바랜다
func _site(rows: Dictionary, e: Dictionary, world: Variant, minute: int, weather: Dictionary) -> void:
	var f: float = clampf(float(e.get("freshness", 1.0)), 0.0, 1.0)
	var species: String = str(e.get("species_id", ""))
	var layer: String = "feather" if species in FEATHERED else ("fur" if species in FURRED else "bit")
	var at: Vector3 = e.get("position", Vector3.ZERO)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([int(e.get("minute", 0)), int(e.get("cell", 0)), species])
	var spread: float = 1.0 + (1.0 - f) * 1.5
	var float_y: float = -INF  # 물낯 높이. 한 번에 60us 쯤 들어 자리마다 한 번만 묻는다
	if world != null and world.has_method("wade_water_at"):
		var water: Dictionary = world.wade_water_at(Vector2(at.x, at.z), minute, weather)
		if float(water.get("depth", 0.0)) > 0.0:
			float_y = float(water.get("surface_y", -INF))
	var tint: Color = (TINT.get(species, Color(0.5, 0.45, 0.35)) as Color).lerp(Color(0.45, 0.42, 0.36), (1.0 - f) * 0.6)
	var count: int = {"feather": 14, "fur": 22, "bit": 18}[layer]
	for i: int in count:
		var off := Vector2.from_angle(rng.randf() * TAU) * (pow(rng.randf(), 1.4) * 0.55 * spread)
		var turn: float = rng.randf() * TAU
		var size: float = rng.randf_range(0.7, 1.35)
		if i >= ceili(count * (0.25 + 0.75 * f)):
			continue
		var p := Vector2(at.x, at.z) + off
		rows[layer].append([Transform3D(Basis(Vector3.UP, turn).scaled(Vector3.ONE * size), Vector3(p.x, _ground(world, p, at.y, float_y) + 0.012, p.y)), tint.darkened(rng.randf() * 0.2)])
	if int(e.get("wash", 0)) > 0 and f < 0.35:
		return  # 발자국은 빗물에 씻겼다
	for i: int in 26:  # 맴돌며 뒤엉킨 발자국
		var angle: float = i * 0.62 + rng.randf() * 0.7
		var p := Vector2(at.x, at.z) + Vector2.from_angle(angle) * rng.randf_range(0.2, 0.9)
		var y: float = _ground(world, p, at.y, float_y)
		if world != null and y > float(world.height_at(p)) + 0.02:
			continue  # 물 위에는 발자국이 없다
		rows["print"].append([Transform3D(Basis(Vector3.UP, -angle - PI / 2 + rng.randf_range(-0.5, 0.5)).scaled(Vector3.ONE * 0.6), Vector3(p.x, y + 0.01, p.y)), Color(0.35, 0.27, 0.18, 0.9 * f)])


func _ground(world: Variant, p: Vector2, fallback: float, float_y: float) -> float:
	return fallback if world == null else maxf(float(world.height_at(p)), float_y)  # 물 위에 떨어진 깃과 비늘은 뜬다


func _print_plane() -> PlaneMesh:
	var plane := PlaneMesh.new()
	plane.size = PrintArt.TRACE_CM * 0.01
	plane.material = PrintArt.material("scuffle")
	return plane


func _mesh(kind: String) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tri := func(a: Vector3, b: Vector3, c: Vector3, shade: float) -> void:
		for v: Vector3 in [a, b, c]:
			st.set_color(Color(shade, shade, shade))
			st.set_normal(Vector3.UP)
			st.add_vertex(v)
	if kind == "fur":  # 한쪽으로 쏠려 휜 가는 털 다발
		for i: int in 40:
			var root := Vector3(sin(i * 7.3) * 0.006, 0.0, cos(i * 4.1) * 0.006)
			var d := Vector3(1.0, 0.0, sin(i * 2.9) * 0.55).normalized()
			var side := d.cross(Vector3.UP) * 0.0017
			var long: float = 0.028 + 0.028 * absf(sin(i * 1.7))
			var mid := root + d * long * 0.55 + Vector3(0, 0.004 + 0.012 * absf(sin(i * 3.3)), 0)
			var tip := root + d.rotated(Vector3.UP, sin(i * 5.1) * 0.5) * long + Vector3(0, 0.003 + 0.01 * absf(cos(i * 2.2)), 0)
			var shade: float = 0.65 + 0.35 * absf(sin(i * 0.9))
			tri.call(root + side, root - side, mid, shade * 0.8)
			tri.call(mid + side * 0.6, mid - side * 0.6, tip, shade)
	elif kind == "feather":  # 길이 8cm: 가운데 깃대, 비스듬한 깃가지, 군데군데 벌어진 틈, 어두운 끝
		for i: int in 13:
			var x0: float = -0.026 + i * 0.0045
			var width: float = 0.011 * sin(PI * (i + 1.5) / 15.5)
			var shade: float = (0.92 if i % 2 == 0 else 0.8) * (0.55 if i > 10 else 1.0)
			for s: float in [-1.0, 1.0]:
				if i == 4 and s > 0.0 or i == 8 and s < 0.0:
					continue
				var a0 := Vector3(x0, 0.004 + i * 0.00035, 0)
				var a1 := Vector3(x0 + 0.0046, 0.004 + (i + 1) * 0.00035, 0)
				var out := Vector3(0.008, -0.002, width * s)
				tri.call(a0, a1, a0 + out, shade)
				tri.call(a1, a1 + out * 0.96, a0 + out, shade * 0.93)
		tri.call(Vector3(-0.042, 0.004, -0.0012), Vector3(-0.042, 0.004, 0.0012), Vector3(0.036, 0.01, 0), 0.5)
	elif kind == "bit":  # 비늘, 껍데기, 날개 조각
		for i: int in 3:
			var c := Vector3(cos(i * 2.1) * 0.022, 0.002 + i * 0.002, sin(i * 2.1) * 0.022)
			for k: int in 5:
				tri.call(c, c + Vector3(cos(k * 1.256) * 0.011, 0.0, sin(k * 1.256) * 0.008), c + Vector3(cos((k + 1) * 1.256) * 0.011, 0.0, sin((k + 1) * 1.256) * 0.008), 0.85 + 0.15 * (k % 2))
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 1.0
	st.set_material(mat)
	return st.commit()
