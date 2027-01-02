extends RefCounted
# 배추흰나비와 호랑나비: 실제로 놓인 꽃에 앉아 꿀을 빨고, 빠르게 다가가면 날아오르고, 비바람에는 풀 밑에 앉아 쉰다
const GameData := preload("res://core/game_data.gd")

const WHITES := 5
const SWALLOWS := 3
const NEAR_M := 14.0   # 이보다 가까이에서는 새로 생기거나 사라지지 않는다
const FAR_M := 22.0
const LOST_M := 32.0

var _root: Node3D = null
var _nodes: Array = []
var _flies: Array = []
var _flowers: PackedVector3Array = PackedVector3Array()
var _covers: PackedVector3Array = PackedVector3Array()
var _heads: Dictionary = {}  # 꽃 모델마다 한 번만 읽은 꽃송이 자리
var _scan_in := 0.0
var _chase_in := 2.0
var _last_msec: int = -1
var _last_player := Vector3.INF
var _player_speed := 0.0
var _rng := RandomNumberGenerator.new()
static var _kits: Dictionary = {}

func _init() -> void:
	_rng.randomize()

func update(host: Variant, delta: float = -1.0) -> Dictionary:
	var dt := 0.0
	if is_finite(delta):
		if delta >= 0.0:
			dt = delta
		else:
			var now: int = Time.get_ticks_msec()
			if _last_msec >= 0:
				dt = float(now - _last_msec) / 1000.0
			_last_msec = now
	dt = clampf(dt, 0.0, 0.1)
	if host == null or not (host is Node3D):
		return {"ok": false}
	var player: Variant = host.get("_player")
	var world: Variant = host.get("_world")
	var sim: Variant = host.get("_sim")
	if not (player is Node3D) or not (world is Object) or not (sim is Object):
		return {"ok": false}
	if not world.has_method("biome_at") or not world.has_method("height_at"):
		return {"ok": false}
	if not sim.has_method("get_total_minutes") or not sim.has_method("get_weather"):
		return {"ok": false}
	var ppos: Vector3 = (player as Node3D).position
	var weather: Variant = sim.call("get_weather")
	var kind := ""
	var wind := 0.0
	if weather is Dictionary:
		kind = String(weather.get("kind", ""))
		wind = float(weather.get("wind_mps", 0.0))
	var tod: int = int(sim.call("get_total_minutes")) % 1440
	var calm: bool = tod >= 420 and tod < 1080 and (kind == "CLEAR" or kind == "CLOUDY") and wind < 7.0
	var active: bool = calm and String(world.call("biome_at", Vector2(ppos.x, ppos.z))) == "MEADOW"
	if not is_instance_valid(_root):
		_flies.clear()
		_nodes.clear()
		if not active:
			return {"ok": true, "count": 0, "alpha": 0.0, "active": false}
		_scan(host, ppos)
		_spawn(host, ppos, world)
	if dt > 0.0:
		var moved: float = 0.0 if _last_player == Vector3.INF else Vector2(ppos.x - _last_player.x, ppos.z - _last_player.z).length()
		_player_speed = lerpf(_player_speed, 0.0 if moved > 3.0 else moved / dt, 1.0 - exp(-dt * 8.0))
		_last_player = ppos
		_scan_in -= dt
		if _scan_in <= 0.0:
			_scan(host, ppos)
		_pair_up(dt, calm)
		for fly: Dictionary in _flies:
			_live(fly, dt, ppos, world, calm)
	if not calm and _all_far(ppos):
		_clear()
	return {"ok": true, "count": _flies.size(), "alpha": 1.0 if not _flies.is_empty() else 0.0, "active": active}

func _clear() -> void:
	if is_instance_valid(_root):
		_root.free()
	_root = null
	_flies.clear()
	_nodes.clear()

func _all_far(ppos: Vector3) -> bool:
	for fly: Dictionary in _flies:
		if Vector2(fly.pos.x - ppos.x, fly.pos.z - ppos.z).length() < NEAR_M:
			return false
	return true

## 둘레의 꽃송이와 숨을 풀 자리. 2초에 한 번, 이미 놓은 자료에서 읽는다(화면 되읽기 없음)
func _scan(host: Node, ppos: Vector3) -> void:
	_scan_in = 2.0
	_flowers = PackedVector3Array()
	_covers = PackedVector3Array()
	var view: Variant = host.get_meta("scatter_view") if host.has_meta("scatter_view") else null
	var assets: Variant = host.get_meta("scatter_assets") if host.has_meta("scatter_assets") else null
	if not (view is Object) or not (assets is Dictionary):
		return
	var groups: Variant = view.get("_groups")
	if not (groups is Dictionary):
		return
	var here := Vector2(ppos.x, ppos.z)
	for g: Dictionary in groups.values():
		var kind: String = g["kind"]
		var flower: bool = kind.begins_with("flower")
		if not flower and not (kind.begins_with("fern") or kind.begins_with("bush") or kind.begins_with("shrub")):
			continue
		if (g["center"] as Vector2).distance_to(here) > 34.0:
			continue
		for item: Dictionary in g["items"]:
			var x: Transform3D = item["xform"]
			if Vector2(x.origin.x, x.origin.z).distance_to(here) > 22.0:
				continue
			if not flower:
				if _covers.size() < 120:
					_covers.append(x.origin + Vector3(0.0, 0.08, 0.0))
				continue
			var heads: PackedVector3Array = _heads_of(assets, kind, int(g["variant"]))
			if not heads.is_empty() and _flowers.size() < 300:
				_flowers.append(x * heads[_rng.randi_range(0, heads.size() - 1)])

func _heads_of(assets: Dictionary, kind: String, variant: int) -> PackedVector3Array:
	var key := "%s/%d" % [kind, variant]
	if _heads.has(key):
		return _heads[key]
	var out := PackedVector3Array()
	var list: Variant = assets.get(kind)
	if list is Array and variant < (list as Array).size():
		var mesh: Mesh = list[variant]["lods"][0]
		var verts := PackedVector3Array()
		for s in mesh.get_surface_count():
			verts.append_array(mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX])
		var top := 0.0
		for v: Vector3 in verts:
			top = maxf(top, v.y)
		var step: int = maxi(1, verts.size() / 400)
		for i in range(0, verts.size(), step):
			if verts[i].y >= top * 0.78:
				out.append(verts[i])
	_heads[key] = out
	return out

## 눈에 안 띄는 곳: 14~22 m, 되도록 카메라 뒤
func _out_of_sight(host: Node, ppos: Vector3, world: Variant) -> Vector3:
	var cam: Camera3D = host.get_viewport().get_camera_3d() if host.is_inside_tree() else null
	var back := Vector2.ZERO
	if cam != null:
		var f: Vector3 = cam.global_transform.basis.z
		back = Vector2(f.x, f.z).normalized()
	var angle: float = _rng.randf_range(0.0, TAU) if back == Vector2.ZERO else back.angle() + _rng.randf_range(-1.3, 1.3)
	var xz := Vector2(ppos.x, ppos.z) + Vector2.from_angle(angle) * _rng.randf_range(NEAR_M + 1.0, FAR_M)
	return Vector3(xz.x, float(world.call("height_at", xz)) + _rng.randf_range(0.4, 1.0), xz.y)

func _spawn(host: Node, ppos: Vector3, world: Variant) -> void:
	_root = Node3D.new()
	_root.name = "Butterflies"
	host.add_child(_root)
	for i in WHITES + SWALLOWS:
		var species: String = "white" if i < WHITES else "swallow"
		var sex: String = "f" if species == "white" and i % 2 == 1 else "m"
		var node := _make(species, sex)
		node.name = "Butterfly%d" % i
		_root.add_child(node)
		var big: bool = species == "swallow"
		var pos: Vector3 = _out_of_sight(host, ppos, world)
		# 처음에는 몇 마리를 가까운 꽃에 이미 앉혀 둔다(섬에 들어선 순간에만)
		var state := "fly"
		if i % 2 == 0 and not _flowers.is_empty():
			var at: Vector3 = _flowers[_rng.randi_range(0, _flowers.size() - 1)]
			if Vector2(at.x - ppos.x, at.z - ppos.z).length() > 6.0:
				pos = at
				state = "perch"
		node.position = pos
		var fly := {"node": node, "species": species, "big": big, "state": state, "pos": pos, "vel": Vector3.ZERO, "target": pos, "t": _rng.randf_range(2.0, 6.0),
			"phase": _rng.randf_range(0.0, TAU), "freq": _rng.randf_range(4.2, 5.6) if big else _rng.randf_range(8.5, 11.5),
			"speed": _rng.randf_range(1.5, 2.1) if big else _rng.randf_range(0.8, 1.3), "jit": Vector3.ZERO, "jit_t": 0.0, "glide": 0.0, "glide_in": _rng.randf_range(0.8, 2.5),
			"flower": state == "perch", "angle": 0.4, "spin": 0.0, "center": Vector3.ZERO}
		node.rotation.y = _rng.randf_range(0.0, TAU)
		_flies.append(fly)
		_nodes.append(node)

## 배추흰나비 둘이 서로 빙빙 돌며 올라간다
func _pair_up(dt: float, calm: bool) -> void:
	_chase_in -= dt
	if _chase_in > 0.0 or not calm:
		return
	_chase_in = 2.0
	for a: Dictionary in _flies:
		for b: Dictionary in _flies:
			if is_same(a, b) or a.big or b.big or a.state != "fly" or b.state != "fly" or a.pos.distance_to(b.pos) > 3.0 or _rng.randf() > 0.25:
				continue
			var mid: Vector3 = (a.pos + b.pos) * 0.5
			var side := 0.0
			for fly: Dictionary in [a, b]:
				fly.state = "chase"
				fly.t = 4.0
				fly.center = mid
				fly.spin = side
				side += PI
			return

func _pick(fly: Dictionary, ppos: Vector3, world: Variant) -> void:
	fly.t = _rng.randf_range(1.5, 4.0)
	fly.flower = false
	if _rng.randf() < 0.65 and not _flowers.is_empty():
		for i in 6:
			var at: Vector3 = _flowers[_rng.randi_range(0, _flowers.size() - 1)]
			if at.distance_to(fly.pos) < 9.0 and at.distance_to(fly.target) > 0.3 and not _taken(at):
				fly.target = at
				fly.flower = true
				fly.t = 12.0
				return
	var xz := Vector2(fly.pos.x, fly.pos.z) + Vector2.from_angle(_rng.randf_range(0.0, TAU)) * _rng.randf_range(1.0, 4.0)
	var home := Vector2(ppos.x, ppos.z)
	if xz.distance_to(home) > 18.0:  # 너무 멀어지면 이쪽으로 돌아 날아온다(끌려오지 않는다)
		xz = xz.lerp(home, 0.25)
	var high: float = _rng.randf_range(0.7, 1.8) if fly.big else _rng.randf_range(0.25, 0.9)
	fly.target = Vector3(xz.x, float(world.call("height_at", xz)) + high, xz.y)

func _taken(at: Vector3) -> bool:
	for other: Dictionary in _flies:
		if other.flower and (other.target as Vector3).distance_to(at) < 0.25:
			return true
	return false

func _shelter(fly: Dictionary, world: Variant) -> void:
	fly.state = "shelter"
	fly.flower = false
	var best := Vector3.INF
	for at: Vector3 in _covers:
		if best == Vector3.INF or at.distance_squared_to(fly.pos) < best.distance_squared_to(fly.pos):
			best = at
	if best == Vector3.INF or best.distance_to(fly.pos) > 8.0:
		best = Vector3(fly.pos.x, float(world.call("height_at", Vector2(fly.pos.x, fly.pos.z))) + 0.07, fly.pos.z)
	fly.target = best + Vector3(_rng.randf_range(-0.12, 0.12), 0.0, _rng.randf_range(-0.12, 0.12))

## 빠를수록 멀리서 알아챈다. 살금살금(초속 1.7 m 아래)은 35 cm 까지 둔다
func _startled(pos: Vector3, ppos: Vector3) -> bool:
	var d: float = Vector2(pos.x - ppos.x, pos.z - ppos.z).length()
	return d < (3.0 if _player_speed > 2.4 else (1.6 if _player_speed > 1.7 else 0.35))

func _live(fly: Dictionary, dt: float, ppos: Vector3, world: Variant, calm: bool) -> void:
	var node: Node3D = fly.node
	var pos: Vector3 = fly.pos
	if Vector2(pos.x - ppos.x, pos.z - ppos.z).length() > LOST_M and calm:
		pos = _out_of_sight(node.get_parent().get_parent(), ppos, world)
		fly.state = "fly"
		fly.t = 0.0
		fly.pos = pos
	if not calm and fly.state != "shelter":
		_shelter(fly, world)
	elif calm and fly.state == "shelter":
		fly.state = "fly"
		fly.t = 0.0
	if calm and fly.state != "flee" and _startled(pos, ppos):
		var away := Vector2(pos.x - ppos.x, pos.z - ppos.z).normalized()
		if away == Vector2.ZERO:
			away = Vector2.RIGHT
		var xz := Vector2(pos.x, pos.z) + away.rotated(_rng.randf_range(-0.6, 0.6)) * 6.0
		fly.state = "flee"
		fly.flower = false
		fly.t = 2.2
		fly.target = Vector3(xz.x, float(world.call("height_at", xz)) + _rng.randf_range(1.2, 2.0), xz.y)
	fly.t -= dt
	var still := false
	match String(fly.state):
		"perch":
			still = true
			if fly.t <= 0.0:
				fly.state = "fly"
				_pick(fly, ppos, world)
		"chase":
			fly.spin += dt * 7.0
			fly.center += Vector3(0.0, dt * (0.35 if fly.t > 1.5 else -0.4), 0.0)
			var goal: Vector3 = fly.center + Vector3(cos(fly.spin), 0.25 * sin(fly.spin * 1.7), sin(fly.spin)) * 0.22
			fly.vel = (goal - pos) * 6.0
			pos += fly.vel * dt
			if fly.t <= 0.0:
				fly.state = "fly"
				_pick(fly, ppos, world)
		_:
			var to: Vector3 = fly.target - pos
			if fly.state == "fly" and (fly.t <= 0.0 or (not fly.flower and to.length() < 0.25)):
				_pick(fly, ppos, world)
				to = fly.target - pos
			if fly.state == "flee" and fly.t <= 0.0:
				fly.state = "fly"
				_pick(fly, ppos, world)
				to = fly.target - pos
			var landing: bool = fly.flower or fly.state == "shelter"
			if landing and to.length() < 0.04:
				pos = fly.target
				fly.vel = Vector3.ZERO
				still = true
				if fly.state == "fly":
					fly.state = "perch"
					fly.t = _rng.randf_range(3.0, 9.0)
			else:
				var speed: float = fly.speed * (2.3 if fly.state == "flee" else 1.0)
				if landing:
					speed *= clampf(to.length() / 0.8, 0.12, 1.0)
				fly.jit_t -= dt
				if fly.jit_t <= 0.0:  # 배추흰나비는 방향을 자주 바꾼다
					fly.jit_t = _rng.randf_range(0.5, 1.2) if fly.big else _rng.randf_range(0.18, 0.55)
					var wild: float = 0.25 if fly.big else 0.9
					fly.jit = Vector3(_rng.randf_range(-wild, wild), _rng.randf_range(-wild, wild) * 0.7, _rng.randf_range(-wild, wild))
				var want: Vector3 = to.normalized() * speed + (fly.jit as Vector3) * clampf(to.length() - 0.3, 0.0, 1.0)
				fly.vel = (fly.vel as Vector3).lerp(want, 1.0 - exp(-dt * (6.0 if landing and to.length() < 0.8 else 3.5)))
				pos += fly.vel * dt
				if not (landing and to.length() < 0.8):
					pos.y = maxf(pos.y, float(world.call("height_at", Vector2(pos.x, pos.z))) + 0.15)
	fly.pos = pos
	_pose(fly, node, dt, still)

func _pose(fly: Dictionary, node: Node3D, dt: float, still: bool) -> void:
	var angle: float
	var bob := 0.0
	var lag := 0.0
	if still:
		fly.phase += dt * 1.9
		# 앉아서: 날개를 세워 접었다가 천천히 편다. 쉬는 중에는 접은 채
		angle = 1.5 if fly.state == "shelter" else lerpf(0.12, 1.5, clampf(0.75 + 0.7 * sin(fly.phase), 0.0, 1.0))
	else:
		var glide := false
		if fly.big:
			fly.glide_in -= dt
			if fly.glide_in <= 0.0:
				fly.glide = _rng.randf_range(0.3, 0.7)
				fly.glide_in = _rng.randf_range(1.2, 2.8)
			fly.glide -= dt
			glide = fly.glide > 0.0 and fly.state != "flee"
		if glide:
			angle = 0.28
		else:
			fly.phase += dt * TAU * fly.freq * (1.25 if fly.state == "flee" else 1.0)
			angle = (0.25 + 0.85 * sin(fly.phase)) if fly.big else (0.2 + 1.15 * sin(fly.phase))
			bob = -cos(fly.phase) * (0.022 if fly.big else 0.016)
			lag = -0.15 * cos(fly.phase)
		var v: Vector3 = fly.vel
		if v.x * v.x + v.z * v.z > 0.01:
			node.rotation.y = lerp_angle(node.rotation.y, atan2(v.x, v.z), 1.0 - exp(-dt * 10.0))
	fly.angle = angle
	node.position = (fly.pos as Vector3) + Vector3(0.0, bob + (0.007 * (1.45 if fly.big else 0.85) if still else 0.0), 0.0)  # 앉으면 발이 닿게
	var wing_l: Node3D = node.get_child(1)
	var wing_r: Node3D = node.get_child(2)
	wing_r.rotation.z = angle
	wing_l.rotation.z = -angle
	(wing_r.get_child(1) as Node3D).rotation.z = lag
	(wing_l.get_child(1) as Node3D).rotation.z = -lag

# ---- 모양 ----

static func _art(path: String) -> Resource:  # 시험의 흉내 game_data 에는 _asset 이 없다
	var data: Script = GameData
	for m: Dictionary in data.get_script_method_list():
		if m["name"] == "_asset":
			return data.call("_asset", path)
	return null

static func _kit(species: String, sex: String) -> Dictionary:
	var name: String = "swallow" if species == "swallow" else "white_" + sex
	if _kits.has(name):
		return _kits[name]
	var big: bool = species == "swallow"
	var mat := StandardMaterial3D.new()
	mat.roughness = 0.85
	var picture: Resource = _art("res://assets/butterfly/%s.png" % name)
	if picture is Texture2D:
		var img: Image = (picture as Texture2D).get_image()
		if img.is_compressed():
			img.decompress()
		img.generate_mipmaps()
		mat.albedo_texture = ImageTexture.create_from_image(img)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		mat.alpha_scissor_threshold = 0.4
		mat.texture_repeat = false
		mat.backlight_enabled = true  # 얇아서 해를 등지면 조금 비친다
		mat.backlight = Color(0.35, 0.33, 0.25)
	else:
		mat.albedo_color = Color(0.9, 0.84, 0.52) if big else Color(0.93, 0.93, 0.9)
	var length: float = 0.047 if big else 0.026  # 날개 한 장(편 길이의 절반 조금 못 미침)
	var kit := {"mat": mat, "body": _body_mesh(1.45 if big else 0.85, Color(0.80, 0.74, 0.55) if big else Color(0.55, 0.56, 0.54))}
	for side: int in [-1, 1]:
		kit["fore%d" % side] = _wing_mesh(side, length, 0.6, 0.0)
		kit["hind%d" % side] = _wing_mesh(side, length * (1.0 if big else 0.95), 0.2, 0.5)
	_kits[name] = kit
	return kit

## 날개 한 장: 윗면(위 줄 그림)과 아랫면(아래 줄 그림), 끝으로 갈수록 살짝 휜다. hinge = 날개 뿌리의 v, u0 = 그림에서 이 날개 칸의 왼쪽
static func _wing_mesh(side: int, length: float, hinge: float, u0: float) -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var corners: Array = [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]
	const CUTS := 4
	for face: int in 2:
		for cell: int in CUTS:
			for tri: int in 2:
				var p: Array = []
				var t: Array = []
				for k: int in 3:
					var c: Vector2 = corners[tri * 3 + k]
					var u: float = (float(cell) + c.x) / CUTS
					p.append(Vector3(float(side) * (0.0015 + u * length), (0.0003 if face == 0 else -0.0003) + u * u * length * 0.12, (hinge - c.y) * length))
					t.append(Vector2(u0 + u * 0.5, face * 0.5 + c.y * 0.5))
				# 위에서 보아 시계 방향이 앞면
				var area: float = (p[1].x - p[0].x) * (p[2].z - p[0].z) - (p[2].x - p[0].x) * (p[1].z - p[0].z)
				if (area > 0.0) != (face == 0):
					p = [p[0], p[2], p[1]]
					t = [t[0], t[2], t[1]]
				for k: int in 3:
					verts.append(p[k])
					uvs.append(t[k])
					norms.append(Vector3.UP if face == 0 else Vector3.DOWN)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## 배, 가슴, 머리(마디)와 끝이 도톰한 더듬이
static func _body_mesh(size: float, fur: Color) -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var dark := Color(0.10, 0.08, 0.06)
	var rings: Array = [Vector2(-0.016, 0.0003), Vector2(-0.011, 0.0019), Vector2(-0.004, 0.0016), Vector2(-0.001, 0.0008), Vector2(0.002, 0.0025), Vector2(0.006, 0.0022), Vector2(0.008, 0.0009), Vector2(0.010, 0.0018), Vector2(0.012, 0.0003)]
	for i: int in rings.size() - 1:
		var a: Vector2 = rings[i] * size
		var b: Vector2 = rings[i + 1] * size
		for k: int in 6:
			var d0 := Vector3(cos(TAU * k / 6.0), sin(TAU * k / 6.0), 0.0)
			var d1 := Vector3(cos(TAU * (k + 1) / 6.0), sin(TAU * (k + 1) / 6.0), 0.0)
			var p0: Vector3 = d0 * a.y + Vector3(0.0, 0.0, a.x)
			var p1: Vector3 = d1 * a.y + Vector3(0.0, 0.0, a.x)
			var p2: Vector3 = d1 * b.y + Vector3(0.0, 0.0, b.x)
			var p3: Vector3 = d0 * b.y + Vector3(0.0, 0.0, b.x)
			verts.append_array(PackedVector3Array([p0, p1, p2, p0, p2, p3]))
			norms.append_array(PackedVector3Array([d0, d1, d1, d0, d1, d0]))
			var tint: Color = dark if d0.y + d1.y > 0.8 else fur  # 등은 검고 옆과 배는 털빛
			for n: int in 6:
				cols.append(tint)
	for side: float in [-1.0, 1.0]:
		var root := Vector3(side * 0.001, 0.0012, 0.011) * size
		var tip := Vector3(side * 0.007, 0.0055, 0.022) * size
		var w := Vector3(0.00025, 0.0, 0.0) * size
		var knob := 0.0009 * size
		verts.append_array(PackedVector3Array([root - w, root + w, tip, tip + Vector3(-knob * 0.6, 0.0, 0.0), tip + Vector3(knob * 0.6, 0.0, 0.0), tip + Vector3(side * knob * 0.4, knob, knob * 1.8)]))
		for n: int in 6:
			norms.append(Vector3.UP)
			cols.append(dark if n < 3 else Color(0.5, 0.45, 0.35))
		# 겹눈 하나와 다리 셋
		var eye := Vector3(side * 0.0017, 0.0004, 0.0102) * size
		var r := 0.0009 * size
		verts.append_array(PackedVector3Array([eye + Vector3(0, r, 0), eye + Vector3(side * r, 0, r), eye + Vector3(side * r, 0, -r), eye + Vector3(0, -r, 0), eye + Vector3(side * r, 0, -r), eye + Vector3(side * r, 0, r)]))
		for n: int in 6:
			norms.append(Vector3(side, 0.0, 0.0))
			cols.append(Color(0.02, 0.02, 0.02))
		for leg: int in 3:
			var z: float = (0.007 - 0.003 * leg) * size
			var hip := Vector3(side * 0.0012 * size, -0.0012 * size, z)
			var knee := Vector3(side * 0.0052 * size, -0.0025 * size, z + (0.002 - 0.002 * leg) * size)
			var foot := Vector3(side * 0.0062 * size, -0.0072 * size, z + (0.003 - 0.003 * leg) * size)
			var t := Vector3(0.0, 0.0, 0.00028 * size)
			verts.append_array(PackedVector3Array([hip - t, hip + t, knee, knee - t, knee + t, foot]))
			for n: int in 6:
				norms.append(Vector3(side, 0.5, 0.0).normalized())
				cols.append(dark)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, mat)
	return mesh

func _make(species: String, sex: String) -> Node3D:
	var kit: Dictionary = _kit(species, sex)
	var node := Node3D.new()
	node.set_meta("species", species)
	node.set_meta("sex", sex)
	var body := _part(kit.body, null)
	body.name = "Body"
	node.add_child(body)
	for side: int in [-1, 1]:
		var wing := Node3D.new()
		wing.name = "WingL" if side < 0 else "WingR"
		node.add_child(wing)
		for part: String in ["fore", "hind"]:
			var mi := _part(kit["%s%d" % [part, side]], kit.mat)
			mi.name = part.capitalize()
			wing.add_child(mi)
	return node

static func _part(mesh: Mesh, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.visibility_range_end = 45.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi
