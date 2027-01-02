# file: render/far_forest.gd
# 6_t44: 낱개 나무가 사라지는 거리 밖의 숲. 숲 칸에 눈을 바라보는 나무 그림을 섬을 만들 때 한 번 깐다(01-01 밤: 초록 덩이를 진짜 나무를 구운 그림으로)
extends RefCounted

const RidgeForest := preload("res://render/ridge_forest.gd")
const CrownShader := preload("res://render/shaders/far_forest.gdshader")
const SPACING := 7.0
const TILE := 256.0
const HALF := 1024.0

## 나무 그림 한 장(forge/trees/far_atlas2.py, 하늘빛 그늘이 들어 있다). 가로 여덟 그루(소나무 넷, 참나무 넷), 세로 두 방향. 숲에 선 나무와 같은 모델을 구운 것이다
const Trees := preload("res://data/far_trees.res")
const WIDE: Array[float] = [0.688, 0.688, 0.706, 0.745, 0.688, 0.688, 0.891, 0.688, 0.869, 0.920, 0.997, 0.943, 0.828, 0.793, 0.806, 1.011]  # 너비 / 키. 그루마다 두 방향

## 눈을 바라보는 네모 판 하나. 발치가 원점, 키 1, 너비 1
static func tree_mesh() -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 0, 0), Vector3(0.5, 0, 0), Vector3(0.5, 1, 0), Vector3(-0.5, 1, 0)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 2, 1, 0, 3, 2])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3(-0.6, 0, -0.6), Vector3(1.2, 1, 1.2))  # 셰이더가 눈 쪽으로 돌리므로 어느 쪽으로든 너비만큼
	return mesh

static func material(grow_from: float, grow_to: float) -> ShaderMaterial:
	var made := ShaderMaterial.new()
	made.shader = CrownShader
	made.set_shader_parameter("trees", Trees)
	made.set_shader_parameter("grow_from", grow_from)
	made.set_shader_parameter("grow_to", grow_to)
	return made

## 한 그루를 묶음의 i 째에 세운다. pine 은 그 자리의 소나무 몫 0~1, dice 는 나무마다의 0~1
static func plant(mm: MultiMesh, i: int, foot: Vector3, tall: float, pine: float, dice: float) -> void:
	var kind: int = int(fposmod(dice * 37.0, 1.0) * 4.0) + (0 if fposmod(dice * 11.0, 1.0) < pine else 4)
	var side: int = int(fposmod(dice * 71.0, 1.0) * 2.0)
	var flip: float = 1.0 if fposmod(dice * 137.0, 1.0) < 0.5 else 0.0
	mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(tall * WIDE[kind * 2 + side], tall, tall * WIDE[kind * 2 + side])), foot))
	mm.set_instance_custom_data(i, Color(float(kind), float(side), flip, dice))

## world 는 biome_at, height_at 을 가진 것. 만든 갓의 수는 meta "count"
static func build(world: Object) -> Node3D:
	var root := Node3D.new()
	root.name = "FarForest"
	var mesh: ArrayMesh = tree_mesh()
	# 진짜 땅과 나무는 64m 칸으로 사방 네 칸, 곧 동서남북 256m까지만 깔린다(chunk_stream.gd). 그 전에 다 자라 있어야 빈 고리가 없다
	var paint: ShaderMaterial = material(222.0, 240.0)
	paint.set_shader_parameter("square", 1.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026 * 44
	var tiles: Dictionary = {}
	var steps: int = int(HALF * 2.0 / SPACING)
	for iz: int in steps:
		for ix: int in steps:
			var at := Vector2(ix * SPACING - HALF, iz * SPACING - HALF) + Vector2(rng.randf_range(-2.5, 2.5), rng.randf_range(-2.5, 2.5))
			var size: float = rng.randf_range(3.2, 5.6)
			var tone: float = rng.randf()
			if String(world.biome_at(at)) != "LOWLAND_FOREST":
				continue
			var key := Vector2i(floori(at.x / TILE), floori(at.y / TILE))
			if not tiles.has(key):
				tiles[key] = []
			(tiles[key] as Array).append([Vector3(at.x, float(world.height_at(at)) - 0.15, at.y), size, tone])
	var total := 0
	for key: Vector2i in tiles:
		var list: Array = tiles[key]
		var center := Vector3((key.x + 0.5) * TILE, 0.0, (key.y + 0.5) * TILE)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = list.size()
		for i: int in list.size():
			var pos: Vector3 = list[i][0] - center
			var size: float = list[i][1]
			plant(mm, i, pos, 8.0 + (size - 3.2) * 1.9, 0.45, float(list[i][2]))  # 키 8~12.5m
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.material_override = paint
		node.position = center
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(node)
		total += list.size()
	root.set_meta("count", total)
	var source: Dictionary = RidgeForest.crown_source(world)  # t78 산 위 숲
	if not source.is_empty():
		var ridge: Node3D = RidgeForest.new()
		ridge.setup(world, source)
		root.add_child(ridge)
	return root
