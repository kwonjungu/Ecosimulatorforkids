# 우포 둑길(t118): 길 덮개(4m 칸)에서 가운데선을 뽑아 바퀴 자국 두 줄(각 0.5m, 사이 1.2m)을 땅에 얹는다.
# 가운데와 둘레는 땅의 풀 그대로다. 발밑 판정(render/step_ground.gd)도 같은 가운데선을 쓴다
extends RefCounted

const Region := preload("res://world/region.gd")
const TRACK := 0.85      # 가운데선에서 자국 가운데까지
const HALF := 0.27       # 자국 반폭(가장자리는 풀린다)
const SOFT := 0.16
const STEP := 1.0
const TILE := 64.0
const LIFT := 0.035
const SEEN_M := 230.0
const SOIL := Color(0.47, 0.38, 0.27)   # 다져진 마른 흙(sRGB)
const SAND_MEAN := Color(0.815, 0.689, 0.528)

static var _chains: Array = []      # PackedVector2Array 들
static var _bins: Dictionary = {}   # 8m 칸 -> [[a, b], ...]
static var _for := 0

static func ready() -> bool:
	return _for == Region._shape and _for != 0

static func lines() -> Array:
	_load()
	return _chains

## 가운데선까지의 거리. 4m 넘게 떨어지면 INF
static func dist(p: Vector2) -> float:
	_load()
	var best := INF
	for seg: Array in _bins.get(Vector2i(floori(p.x / 8.0), floori(p.y / 8.0)), []):
		best = minf(best, Geometry2D.get_closest_point_to_segment(p, seg[0], seg[1]).distance_to(p))
	return best

static func on_track(p: Vector2) -> bool:
	return absf(dist(p) - TRACK) <= HALF + SOFT * 0.5

static func _load() -> void:
	if _for == Region._shape:
		return
	_for = Region._shape
	_chains = []
	_bins = {}
	var cells := {}
	var cover: PackedByteArray = Region._cover
	for i: int in cover.size():
		if cover[i] == Region.PATH:
			cells[Vector2i(i % Region.V, i / Region.V)] = true
	_thin(cells)
	var links := {}
	for c: Vector2i in cells:
		links[c] = []
		for d: Vector2i in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(-1, -1), Vector2i(1, -1)]:
			if cells.has(c + d) and (d.x == 0 or d.y == 0 or not (cells.has(c + Vector2i(d.x, 0)) or cells.has(c + Vector2i(0, d.y)))):
				links[c].append(c + d)
	var at := {}
	for c: Vector2i in cells:
		at[c] = Vector2(c) * 4.0 - Vector2(1024.0, 1024.0)
	# 계단꼴을 편다: 이웃 쪽으로 반씩 세 번(끝점은 그대로)
	for turn: int in 3:
		var next := at.duplicate()
		for c: Vector2i in cells:
			if links[c].size() == 2:
				next[c] = (at[c] as Vector2).lerp(((at[links[c][0]] as Vector2) + (at[links[c][1]] as Vector2)) * 0.5, 0.6)
		at = next
	var done := {}
	var starts: Array = cells.keys().filter(func(c: Vector2i) -> bool: return links[c].size() != 2)
	starts.append_array(cells.keys())  # 남는 것은 고리
	for c: Vector2i in starts:
		for n: Vector2i in links[c]:
			if done.has([c, n]):
				continue
			var chain := PackedVector2Array([at[c]])
			var prev := c
			var cur := n
			while true:
				done[[prev, cur]] = true
				done[[cur, prev]] = true
				chain.append(at[cur])
				if links[cur].size() != 2:
					break
				var go: Vector2i = links[cur][0] if links[cur][0] != prev else links[cur][1]
				if done.has([cur, go]):
					break
				prev = cur
				cur = go
			_chains.append(chain)
	for chain: PackedVector2Array in _chains:
		for i: int in chain.size() - 1:
			var a := chain[i]
			var b := chain[i + 1]
			for x: int in range(floori((minf(a.x, b.x) - 4.0) / 8.0), floori((maxf(a.x, b.x) + 4.0) / 8.0) + 1):
				for z: int in range(floori((minf(a.y, b.y) - 4.0) / 8.0), floori((maxf(a.y, b.y) + 4.0) / 8.0) + 1):
					var key := Vector2i(x, z)
					if not _bins.has(key):
						_bins[key] = []
					_bins[key].append([a, b])

## 두 칸 너비의 길을 한 칸으로 깎는다(Zhang-Suen)
static func _thin(cells: Dictionary) -> void:
	var ring: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, -1), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1)]
	var again := true
	while again:
		again = false
		for half: int in 2:
			var drop: Array[Vector2i] = []
			for c: Vector2i in cells:
				var p: Array[int] = []
				for d: Vector2i in ring:
					p.append(1 if cells.has(c + d) else 0)
				var count := 0
				var turns := 0
				for k: int in 8:
					count += p[k]
					turns += 1 if p[k] == 0 and p[(k + 1) % 8] == 1 else 0
				if count < 2 or count > 6 or turns != 1:
					continue
				if half == 0 and p[0] * p[2] * p[4] == 0 and p[2] * p[4] * p[6] == 0:
					drop.append(c)
				elif half == 1 and p[0] * p[2] * p[6] == 0 and p[0] * p[4] * p[6] == 0:
					drop.append(c)
			for c: Vector2i in drop:
				cells.erase(c)
			again = again or not drop.is_empty()

## 그려지는 땅(4m 세모, 대각선은 (x+1,z)-(x,z+1))의 높이
static func height(p: Vector2) -> float:
	var gx: float = clampf((p.x + 1024.0) / 4.0, 0.0, Region.V - 1.001)
	var gz: float = clampf((p.y + 1024.0) / 4.0, 0.0, Region.V - 1.001)
	var x := int(gx)
	var z := int(gz)
	var fx := gx - x
	var fz := gz - z
	if fx + fz <= 1.0:
		var a: float = Region._vertex(x, z)
		return a + (Region._vertex(x + 1, z) - a) * fx + (Region._vertex(x, z + 1) - a) * fz
	var d: float = Region._vertex(x + 1, z + 1)
	return d + (Region._vertex(x, z + 1) - d) * (1.0 - fx) + (Region._vertex(x + 1, z) - d) * (1.0 - fz)

static func build(parent: Node3D, textures: Dictionary) -> Node3D:
	var old: Node = parent.get_node_or_null("LeveePath")
	if old != null:
		old.free()
	var root := Node3D.new()
	root.name = "LeveePath"
	parent.add_child(root)
	var ruts := {}   # 칸 -> [verts, colors, indices]
	var bits := {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 118
	for chain: PackedVector2Array in lines():
		var pts := _resample(chain)
		for i: int in pts.size() - 1:
			var key := Vector2i(floori(pts[i].x / TILE), floori(pts[i].y / TILE))
			if not ruts.has(key):
				ruts[key] = [[], [], []]   # 꼭짓점, 빛깔, 번호(Packed 는 Array 에서 꺼내면 베껴져 덧붙지 않는다)
				bits[key] = [[], [], []]
			for side: float in [-1.0, 1.0]:
				_strip(ruts[key], pts, i, side)
				# 자국에 떨어진 낙엽과 잔돌 조금
				for k: int in 2:
					if rng.randf() < 0.55:
						_fleck(bits[key], pts[i].lerp(pts[i + 1], rng.randf()), _normal(pts, i) * side * (TRACK + rng.randf_range(-0.3, 0.3)), rng)
	var soil := StandardMaterial3D.new()
	soil.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	soil.vertex_color_use_as_albedo = true
	soil.cull_mode = BaseMaterial3D.CULL_DISABLED
	soil.roughness = 1.0
	soil.metallic_specular = 0.08
	soil.vertex_color_is_srgb = true
	# 흙 그림(ground_soil)은 숲 바닥이라 낙엽처럼 보인다. 고운 모래 그림의 알갱이만 빌려 평균을 1 로 되돌리고 빛깔은 꼭짓점이 정한다
	if textures.get("ground_sand_albedo", null) is Texture2D:
		soil.albedo_texture = textures["ground_sand_albedo"]
		soil.albedo_color = Color(1.0 / SAND_MEAN.r, 1.0 / SAND_MEAN.g, 1.0 / SAND_MEAN.b)
		soil.uv1_triplanar = true
		soil.uv1_world_triplanar = true
		soil.uv1_scale = Vector3(0.95, 0.95, 0.95)
	var plain := StandardMaterial3D.new()
	plain.vertex_color_use_as_albedo = true
	plain.vertex_color_is_srgb = true
	plain.cull_mode = BaseMaterial3D.CULL_DISABLED
	plain.roughness = 1.0
	plain.metallic_specular = 0.08
	for key: Vector2i in ruts:
		for set_: Array in [[ruts[key], soil, SEEN_M], [bits[key], plain, 60.0]]:
			var data: Array = set_[0]
			if (data[2] as Array).is_empty():
				continue
			var normals := PackedVector3Array()
			normals.resize((data[0] as Array).size())
			normals.fill(Vector3.UP)
			# 보이는 거리는 마디의 자리에서 재므로 꼭짓점을 칸 가운데 기준으로 옮긴다
			var center := Vector3((key.x + 0.5) * TILE, 0.0, (key.y + 0.5) * TILE)
			var local := PackedVector3Array(data[0])
			for i: int in local.size():
				local[i] -= center
			var arrays: Array = []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = local
			arrays[Mesh.ARRAY_NORMAL] = normals
			arrays[Mesh.ARRAY_COLOR] = PackedColorArray(data[1])
			arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(data[2])
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			var node := MeshInstance3D.new()
			node.mesh = mesh
			node.position = center
			node.material_override = set_[1]
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.visibility_range_end = float(set_[2]) + TILE
			root.add_child(node)
	return root

static func _resample(chain: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array([chain[0]])
	for i: int in chain.size() - 1:
		var n: int = maxi(1, roundi(chain[i].distance_to(chain[i + 1]) / STEP))
		for k: int in range(1, n + 1):
			out.append(chain[i].lerp(chain[i + 1], float(k) / n))
	return out

static func _normal(pts: PackedVector2Array, i: int) -> Vector2:
	var d := pts[mini(i + 2, pts.size() - 1)] - pts[maxi(i - 2, 0)]
	return Vector2(-d.y, d.x).normalized()

## 자국 한 줄의 한 마디: 가로로 네 점(밖은 투명)
static func _strip(data: Array, pts: PackedVector2Array, i: int, side: float) -> void:
	var base: int = (data[0] as Array).size()
	for row: int in [i, i + 1]:
		var across := _normal(pts, row) * side
		var p := pts[row]
		var wave: float = 0.05 * sin(p.x * 1.7 + p.y * 0.9 + side) + 0.04 * sin(p.y * 2.9 - p.x * 0.6)
		var shade: float = 1.0 + 0.16 * sin(p.x * 0.53 + side * 2.0) * sin(p.y * 0.71) + 0.08 * sin((p.x + p.y) * 2.3)
		var k := 0
		for off: float in [-HALF - SOFT, -HALF * 0.6, HALF * 0.6, HALF + SOFT]:
			var q: Vector2 = p + across * (TRACK + off + wave)
			data[0].append(Vector3(q.x, height(q) + LIFT, q.y))
			var alpha: float = 0.0 if k == 0 or k == 3 else clampf(0.9 + 0.1 * sin(p.x * 3.1 + p.y * 2.3 + off * 9.0), 0.0, 1.0)
			data[1].append(Color(SOIL.r * shade, SOIL.g * shade, SOIL.b * shade, alpha))
			k += 1
	for k: int in 3:
		var a := base + k
		_face(data, a, a + 4, a + 5)
		_face(data, a, a + 5, a + 1)

static func _fleck(data: Array, center: Vector2, shift: Vector2, rng: RandomNumberGenerator) -> void:
	var p := center + shift
	var stone := rng.randf() < 0.35
	var long: float = rng.randf_range(0.012, 0.028) if stone else rng.randf_range(0.025, 0.05)
	var turn := rng.randf() * TAU
	var a := Vector2.from_angle(turn) * long
	var b := Vector2.from_angle(turn + PI * 0.5) * long * (0.8 if stone else 0.5)
	var color: Color = Color(0.36, 0.34, 0.30) if stone else [Color(0.34, 0.20, 0.08), Color(0.46, 0.32, 0.09), Color(0.24, 0.15, 0.07)][rng.randi() % 3]
	var base: int = (data[0] as Array).size()
	var lift: float = LIFT + (0.012 if stone else 0.006)
	for c: Vector2 in [a, b, -a, -b]:
		var q := p + c
		data[0].append(Vector3(q.x, height(q) + lift + rng.randf() * 0.004, q.y))
		data[1].append(color)
	_face(data, base, base + 1, base + 2)
	_face(data, base, base + 2, base + 3)

## 위에서 볼 때 앞면(시계 방향)이 되게. 뒷면이면 엔진이 법선을 뒤집어 까맣게 나온다
static func _face(data: Array, a: int, b: int, c: int) -> void:
	var v: Array = data[0]
	var up: bool = (v[b] - v[a]).cross(v[c] - v[a]).y > 0.0
	data[2].append_array([a, c, b] if up else [a, b, c])
