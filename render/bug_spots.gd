extends RefCounted
## 작은 벌레와 청개구리가 붙을 자리(t75): 식물 묶음을 훑을 때 함께 모아 종마다 Rust 에 건넨다. 무당거미의 거미줄도 여기서 그린다

const IDS: Array[String] = ["spider", "bee", "ladybird", "ant", "snail", "mantis", "cricket", "treefrog"]

var spots := {}
var _webs: MultiMeshInstance3D = null
var _web_mat: ShaderMaterial = null

func begin() -> void:
	for id: String in IDS:
		spots[id] = PackedVector3Array()

## 묶음 종류에서 쓸 것이 있나
static func wants(kind: String) -> bool:
	return kind.begins_with("flower") or kind.begins_with("rock") or kind == "boulder" or kind.begins_with("shrub") \
		or kind.begins_with("grass_tall") or kind.begins_with("grass_seed") or kind == "herb" or kind == "fern" \
		or kind.begins_with("tree") or kind == "wind_pine"

var _heads: Dictionary = {}

## 메시에서 눈에 보이는 가장 높은 점(꽃송이, 잎 끝, 돌 꼭대기). 그림 판의 투명한 모서리는 허공이다.
## 높은 삼각형부터 보고 더 높아질 수 없으면 그만둔다. 메시마다 한 번만
func head(mesh: Mesh) -> Vector3:
	if mesh.has_meta("baked_head"):  # show/boot_bake.gd 가 이 함수로 재 둔 값(t113)
		return mesh.get_meta("baked_head")
	var key: int = mesh.get_instance_id()
	if _heads.has(key):
		return _heads[key]
	var best := Vector3(0.0, -INF, 0.0)
	for s: int in mesh.get_surface_count():
		var arrays: Array = mesh.surface_get_arrays(s)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var image: Image = _cutout(mesh.surface_get_material(s))
		var uvs: Variant = arrays[Mesh.ARRAY_TEX_UV]
		if image == null or not (uvs is PackedVector2Array) or (uvs as PackedVector2Array).size() != points.size():
			for v: Vector3 in points:
				if v.y > best.y:
					best = v
			continue
		var index: Variant = arrays[Mesh.ARRAY_INDEX]
		var order: PackedInt32Array = index if index is PackedInt32Array and not (index as PackedInt32Array).is_empty() else PackedInt32Array(range(points.size()))
		var tris: Array = []
		for t: int in range(0, order.size() - 2, 3):
			tris.append([maxf(points[order[t]].y, maxf(points[order[t + 1]].y, points[order[t + 2]].y)), t])
		tris.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
		var size := Vector2(image.get_size())
		for tri: Array in tris:
			if float(tri[0]) <= best.y:
				break
			var a: int = order[tri[1]]
			var b: int = order[tri[1] + 1]
			var c: int = order[tri[1] + 2]
			for i: int in 9:
				for j: int in 9 - i:
					var u := i / 8.0
					var v := j / 8.0
					var at: Vector3 = points[a] * (1.0 - u - v) + points[b] * u + points[c] * v
					if at.y <= best.y:
						continue
					var uv: Vector2 = (uvs as PackedVector2Array)[a] * (1.0 - u - v) + (uvs as PackedVector2Array)[b] * u + (uvs as PackedVector2Array)[c] * v
					var px := Vector2i(Vector2(fposmod(uv.x, 1.0), fposmod(uv.y, 1.0)) * size).clamp(Vector2i.ZERO, Vector2i(size) - Vector2i.ONE)
					if image.get_pixelv(px).a > 0.5:
						best = at
	_heads[key] = best if best.y > -INF else Vector3.ZERO
	return _heads[key]

var _images: Dictionary = {}

## 잘라내기 그림(알파)이 있는 재질이면 그 그림
func _cutout(material: Material) -> Image:
	if not material is ShaderMaterial:
		return null
	var texture: Variant = (material as ShaderMaterial).get_shader_parameter("albedo_tex")
	if not texture is Texture2D:
		return null
	var id: int = (texture as Texture2D).get_instance_id()
	if not _images.has(id):
		var image: Image = (texture as Texture2D).get_image()
		if image != null and image.is_compressed() and image.decompress() != OK:
			image = null
		_images[id] = image
	return _images[id]

## 포기 하나: xf 는 자리, at 은 그 메시의 가장 높은 점, reach 는 메시의 옆 반지름
func add(kind: String, xf: Transform3D, at: Vector3, reach := 0.0) -> void:
	var base := xf.origin
	var tip := xf * at
	var tall := tip.y - base.y
	var pick := int(absf(base.x * 13.7 + base.z * 7.1) * 10.0)  # 같은 자리는 늘 같은 몫
	var side := Vector3(cos(pick), 0.0, sin(pick))
	if kind.begins_with("flower"):
		_put("bee", tip)
	elif kind.begins_with("tree") or kind == "wind_pine":
		_put("ant", base + side * 0.35)
	elif kind.begins_with("rock") or kind == "boulder":
		_put("cricket", base + side * maxf(reach * xf.basis.get_scale().x + 0.05, 0.2))  # 돌 밑 둘레(돌 속이 아니게)
		if pick % 3 == 0:
			_put("snail", tip - Vector3(0.0, 0.02, 0.0))
	elif kind.begins_with("shrub"):
		if pick % 5 == 0 and tall > 0.6:
			_put("spider", base + Vector3(side.x * 0.35, tall * 0.75, side.z * 0.35))  # 가지 사이
		if pick % 3 == 1:
			_put("treefrog", tip - Vector3(0.0, 0.03, 0.0))  # 잎 위
		if pick % 4 == 2:
			_put("snail", base + side * 0.2)
	elif tall > 0.15:
		_put("ladybird", tip)
		# 사마귀는 억새·그령처럼 키 큰 풀 포기에만(잔디밭에서는 떠 보인다)
		if (kind.begins_with("grass_tall") or kind.begins_with("grass_seed")) and tall > 0.5 and pick % 3 == 0:
			_put("mantis", tip - Vector3(0.0, 0.015, 0.0))

func _put(id: String, p: Vector3) -> void:
	var list: PackedVector3Array = spots[id]
	if list.size() < 400:
		list.append(p)
		spots[id] = list  # 묶음 배열은 값이라 다시 넣어야 남는다

## 다 훑었다: 처마(지붕 가장자리 아래)도 거미 자리로
func end(core: Object, at: Vector3, roofs: PackedVector3Array) -> void:
	for i in range(0, roofs.size(), 5):
		_put("spider", roofs[i] - Vector3(0.0, 0.45, 0.0))
	if core.has_method("set_seats"):
		for id: String in IDS:
			core.call("set_seats", at, id, spots[id])

## 거미마다 거미줄 한 장. 아침(6~9시)에는 이슬이 맺혀 반짝인다
func webs(under: Node3D, buf: PackedFloat32Array, minute: int) -> void:
	if _webs == null:
		_web_mat = ShaderMaterial.new()
		_web_mat.shader = preload("res://render/shaders/web.gdshader")
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = web_mesh()
		mm.instance_count = buf.size() / 16
		_webs = MultiMeshInstance3D.new()
		_webs.name = "Webs"
		_webs.multimesh = mm
		_webs.material_override = _web_mat
		_webs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		under.add_child(_webs)
	for i in range(mini(buf.size() / 16, _webs.multimesh.instance_count)):
		var o := i * 16
		var on := 1.0 if buf[o + 5] > 0.5 else 0.0
		_webs.multimesh.set_instance_transform(i, Transform3D(Basis(Vector3.UP, atan2(buf[o + 2], buf[o])).scaled(Vector3.ONE * on), Vector3(buf[o + 3], buf[o + 7], buf[o + 11])))
	var hour := posmod(minute, 1440) / 60.0
	var dew := 1.0 if hour >= 5.5 and hour < 9.0 else 0.0
	_web_mat.set_shader_parameter("dew", dew)

## 지름 44 cm: 세로살 14 개와 돌돌 감긴 씨실. 색의 알파 큰 점이 이슬 자리
static func web_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var rng := RandomNumberGenerator.new()
	rng.seed = 75
	var spokes: Array[Vector3] = []
	for i in 14:
		var a := TAU * i / 14.0 + rng.randf_range(-0.12, 0.12)
		spokes.append(Vector3(cos(a), sin(a), 0.0) * rng.randf_range(0.18, 0.24))
		verts.append_array([Vector3.ZERO, spokes[i]])
		colors.append_array([Color(0.9, 0.92, 0.95), Color(0.9, 0.92, 0.95)])
	for ring in range(1, 22):  # 씨실은 촘촘하게
		var r := ring / 22.0
		for i in 14:
			var a := spokes[i] * r
			var b := spokes[(i + 1) % 14] * r
			var mid := (a + b) * 0.46  # 살 사이에서 안쪽으로 살짝 처진다
			var bright := Color(1.0, 1.0, 1.0) if (ring + i) % 3 == 0 else Color(0.82, 0.84, 0.88, 0.8)
			verts.append_array([a, mid, mid, b])
			colors.append_array([bright, Color(1.0, 1.0, 1.0), Color(1.0, 1.0, 1.0), bright])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	return mesh
