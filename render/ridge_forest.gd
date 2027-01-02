# file: render/ridge_forest.gd
# t78 산 위 숲. 자리는 Rust(BionPlace.summit)가 정하고, 가까운 나무와 먼 갓이 같은 목록을 읽는다.
# 16 m 칸마다 MultiMesh 를 두어 눈 둘레 NEAR_M 안만 만들고, 그 밖은 갓(far_forest 셰이더)이 잇는다. DLL 이 없으면 아무것도 안 한다.
extends Node3D

const MeshSwap := preload("res://render/mesh_swap.gd")
const Grid := preload("res://core/grid.gd")
const Altar := preload("res://render/altar.gd")
const TILE := 16.0
const NEAR_M := 96.0
const DROP_M := 130.0
const LOD0_M := 7.0
const LOD1_M := 18.0  # t90: 7·18 m 로 줄여 비탈도 세모 600만 아래
const CROWN_BIN := 4.5
const KINDS: Array[String] = ["tree_conifer", "tree_broad", "wind_pine", "hornbeam", "tree_broad", "sorbus", "styrax"]  # Rust 의 갈래 번호 차례(t90), 5 팥배, 6 때죽(t85)
const CARDS: Array[int] = [3, 5, 6]  # t112: 소사·팥배·때죽은 먼 갓 그림에 없어 소나무·참나무로 바뀌었다. 제 모델의 먼 판을 세운다
const CLUMPS: Dictionary = {"sumac": -1.0, "alder": -2.0}  # summit 의 bin 값으로 고르는 무리 나무
# tree_broad 변종: 0·2 상수리, 1·4 신갈, 3 굴참. 갈래 1 은 신갈, 4 는 나머지 참나무
const SHINGAL: Array[int] = [1, 4]
const OTHER_OAK: Array[int] = [0, 2, 3]
const CLEAR_M: Dictionary = {"settlement": 30.0, "dock": 12.0, "farmland": 25.0, "lookout": 12.0, "camp": 12.0, "wetland_view": 12.0}

var world: Object
var core: Object
var land: Dictionary = {}
var tiles: Dictionary = {}  # Vector2i -> Node3D(나무 없는 칸도 넣어 다시 묻지 않는다)
var trees_made := 0
var _filled := false
var _paths_seen := -1


static func crown_source(builder: Object) -> Dictionary:
	if not ClassDB.class_exists(&"BionPlace"):
		return {}
	var made: Object = ClassDB.instantiate(&"BionPlace")
	if not made.has_method("summit"):
		return {}
	var water: Variant = builder.get("_waterways")
	var data: Dictionary = builder.get_world_data() if builder.has_method("get_world_data") else {}
	var ids: Variant = (data.get("biomes", {}) as Dictionary).get("biome_ids")
	if not (water is Dictionary) or not (ids is PackedByteArray) or not ((water as Dictionary).get("heights") is PackedFloat32Array):
		return {}
	var side: int = int(round(sqrt(float((ids as PackedByteArray).size()))))
	var clears := PackedVector3Array()
	var marks: Variant = data.get("landmarks", {})
	var spots: Variant = (marks as Dictionary).get("landmarks", marks) if marks is Dictionary else {}
	for key: String in CLEAR_M:
		var cell: Variant = (spots as Dictionary).get(key) if spots is Dictionary else null
		if cell is Vector2i:
			var at: Vector2 = Grid.cell_center(cell)
			clears.append(Vector3(at.x, at.y, CLEAR_M[key]))
	if builder.has_method("height_at") and Altar.here(builder):  # t106: 제단이 숲에 파묻히지 않게
		clears.append(Vector3(Altar.SPOT.x, Altar.SPOT.y, Altar.CLEAR_M))
	return {"core": made, "land": {"heights": water["heights"], "size": int(water.get("size", 128)), "cell": float(water.get("cell_size", 16.0)),
		"species": true, "rowan": true, "styrax": true, "biomes": ids, "biome_size": side, "biome_cell": 2048.0 / float(side), "clears": clears, "paths": PackedVector2Array()}}


const CLUMP_CELL := 256.0  # t109: 무리 나무의 먼 판을 묶는 칸

var far_at: Dictionary = {}  # 16 m 칸 -> [[MultiMesh, 번호, 자리]] (t109)

var far_clumps: Array[MultiMeshInstance3D] = []

var species_spots: Array = []  # [x, z, 키, 반지름, 갈래] (t112)

var _far_made := false

var _far_hidden: Dictionary = {}

func setup(builder: Object, source: Dictionary) -> void:
	name = "RidgeForest"
	world = builder
	core = source["core"]
	land = source["land"]
	_add_crowns()


## 섬 전체의 먼 갓. 가까운 나무가 사라지는 곳에서 자라난다
func _add_crowns() -> void:
	var list: PackedFloat32Array = core.call("summit", Rect2(), CROWN_BIN, land)
	var far := preload("res://render/far_forest.gd")
	var material: ShaderMaterial = far.material(NEAR_M - 18.0, NEAR_M - 2.0)
	var mesh: ArrayMesh = far.tree_mesh()
	var parts: Dictionary = {}
	for i: int in range(0, list.size(), 5):
		var key := Vector2i(floori(list[i] / 256.0), floori(list[i + 1] / 256.0))
		if not parts.has(key):
			parts[key] = []
		(parts[key] as Array).append(i)
	var total := 0
	for key: Vector2i in parts:
		var at: Array = _take_species(list, parts[key], key)
		if at.is_empty():
			continue
		var center := Vector3((key.x + 0.5) * 256.0, 0.0, (key.y + 0.5) * 256.0)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = at.size()
		for k: int in at.size():
			var i: int = at[k]
			var ground: float = world.height_at(Vector2(list[i], list[i + 1]))
			far.plant(mm, k, Vector3(list[i], ground - 0.15, list[i + 1]) - center, list[i + 2], list[i + 4], fposmod(list[i] * 0.37 + list[i + 1] * 0.61, 1.0))
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.material_override = material
		node.position = center
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
		total += at.size()
	set_meta("crowns", total)


## t112: 먼 갓 가운데 첫 나무가 CARDS 갈래인 칸은 갓 그림 대신 species_spots 로 넘긴다(비율은 가까운 숲과 같다)
func _take_species(list: PackedFloat32Array, at: Array, key: Vector2i) -> Array:
	var free := land.duplicate()
	free["paths"] = PackedVector2Array()
	free["clears"] = PackedVector3Array()
	var trees: PackedFloat32Array = core.call("summit", Rect2(Vector2(key) * 256.0 - Vector2(8, 8), Vector2(272, 272)), 0.0, free)
	var first: Dictionary = {}  # 갓 칸 -> 갈래
	for i: int in range(0, trees.size(), 7):
		var bin := Vector2i(floori((trees[i] + 1024.0) / CROWN_BIN), floori((trees[i + 1] + 1024.0) / CROWN_BIN))
		if not first.has(bin):
			first[bin] = int(trees[i + 2])
	var left: Array = []
	for i: int in at:
		var kind: int = first.get(Vector2i(floori((list[i] + 1024.0) / CROWN_BIN), floori((list[i + 1] + 1024.0) / CROWN_BIN)), -1)
		if CARDS.has(kind):
			species_spots.append(PackedFloat32Array([list[i], list[i + 1], list[i + 2], list[i + 3], kind]))
		else:
			left.append(i)
	return left


# 길은 마을을 지은 뒤에 생긴다. 생기거나 바뀌면 칸을 다시 만든다
func _take_paths(main: Node) -> void:
	var roads: Array = []
	for key: String in ["homestead_paths", "landmark_trails_paths"]:
		var found: Variant = main.get_meta(key) if main.has_meta(key) else null
		if found is Dictionary:
			roads.append_array((found as Dictionary).values())
	if roads.size() == _paths_seen:
		return
	_paths_seen = roads.size()
	var ends := PackedVector2Array()
	for road: Variant in roads:
		if road is PackedVector2Array:
			for i: int in (road as PackedVector2Array).size() - 1:
				ends.append(road[i])
				ends.append(road[i + 1])
	land["paths"] = ends
	for tile: Node in tiles.values():
		if tile != null:
			tile.free()
	tiles.clear()
	_filled = false
	for node: Node in far_clumps:
		node.free()
	far_clumps.clear()
	far_at.clear()
	_far_hidden.clear()
	_far_made = false

func _process(_delta: float) -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	var main: Node = get_parent().get_parent()
	if camera == null or main == null or not main.has_meta("view_assets"):
		return
	_take_paths(main)
	update(Vector2(camera.global_position.x, camera.global_position.z), main.get_meta("view_assets"), 1 if _filled else 1000)
	_filled = true


## 눈 둘레 칸을 가까운 것부터 budget 개까지 짓고, 거리 단계를 맞춘다
func update(eye: Vector2, assets: Dictionary, budget: int) -> void:
	var middle := Vector2i((eye / TILE).floor())
	var reach: int = int(NEAR_M / TILE) + 1
	var missing: Array = []
	if not _far_made:
		_far_made = true
		_add_far_clumps(assets)
		_add_far_species(assets)
	for x: int in range(-reach, reach + 1):
		for z: int in range(-reach, reach + 1):
			var key := middle + Vector2i(x, z)
			var far: float = ((Vector2(key) + Vector2(0.5, 0.5)) * TILE).distance_to(eye)
			if far < NEAR_M and not tiles.has(key):
				missing.append([far, key])
	if not missing.is_empty():
		missing.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
		for i: int in mini(budget, missing.size()):
			tiles[missing[i][1]] = _build(missing[i][1], assets)
	for key: Vector2i in tiles.keys():
		var tile: Node3D = tiles[key]
		var far: float = ((Vector2(key) + Vector2(0.5, 0.5)) * TILE).distance_to(eye)
		if far > DROP_M:
			if tile != null:
				_show_far(key, true)
				trees_made -= int(tile.get_meta("trees"))
				tile.queue_free()
			tiles.erase(key)
		elif tile != null:
			tile.visible = far < NEAR_M
			_show_far(key, far >= NEAR_M)
			var lod: int = 0 if far < LOD0_M else (1 if far < LOD1_M else 2)
			if lod != int(tile.get_meta("lod")):
				tile.set_meta("lod", lod)
				for child: Node in tile.get_children():
					var lods: Array = child.get_meta("lods")
					MeshSwap.to((child as MultiMeshInstance3D).multimesh, lods[mini(lod, lods.size() - 1)])
		else:  # m97: 가까이 보니 나무가 없는 칸이다. 먼 판만 코앞에 서 있지 않게 접고 다시 펴지 않는다
			_show_far(key, false)


## t109: 붉나무와 오리나무는 먼 갓 목록에 없어 NEAR_M 밖에서 사라졌다. 섬 전체의 자리에 같은 모델의 먼 사진 판(끝 단계)을 세워 두고,
## 가까운 칸이 보이는 동안만 그 자리의 판을 접는다

func _variants(assets: Dictionary, kind: String) -> Array:
	var from: Dictionary = assets.get("scenery" if kind in ["wind_pine", "hornbeam", "azalea", "sorbus", "sumac", "styrax", "alder"] else "grove", {})
	return from.get(kind, [])


## 이 갈래가 칸에서 쓸 모양 하나. 소사나무 모델이 없으면 신갈
func _pick(assets: Dictionary, kind: int, roll: int) -> Dictionary:
	var variants: Array = _variants(assets, KINDS[kind])
	var only: Array[int] = []
	if kind == 3 and variants.is_empty():
		variants = _variants(assets, "tree_broad")
		only = SHINGAL
	elif kind == 1:
		only = SHINGAL
	elif kind == 4:
		only = OTHER_OAK
	elif kind == 5 and variants.is_empty():  # 팥배나무 모델이 없으면 다른 참나무
		variants = _variants(assets, "tree_broad")
		only = OTHER_OAK
	elif kind == 6 and variants.is_empty():  # 때죽나무 모델이 없어도 같은 대신
		variants = _variants(assets, "tree_broad")
		only = OTHER_OAK
	if variants.is_empty():
		return {}
	if not only.is_empty() and variants.size() > only.max():
		return variants[only[posmod(roll, only.size())]]
	return variants[posmod(roll, variants.size())]


## t90 소나무 셋 중 하나 밑에 진달래 떨기(10월: 꽃 없이 붉은 잎). 막지 않고 그림자도 없다
func _add_azalea(tile: Node3D, rows: Array, list: PackedFloat32Array, assets: Dictionary) -> void:
	var variants: Array = _variants(assets, "azalea")
	if variants.is_empty():
		return
	var spots: Array = []
	for kind: int in [0, 2]:
		for i: int in rows[kind]:
			var turn: float = list[i + 6]
			if fposmod(turn * 7.13, 1.0) < 0.34:
				var at := Vector2(list[i], list[i + 1]) + Vector2.from_angle(turn * 3.0) * (0.8 + fposmod(turn * 2.9, 1.0) * 0.9)
				var pos := Vector3(at.x, float(world.height_at(at)) - 0.05, at.y)
				spots.append(Transform3D(Basis(Vector3.UP, turn * 5.0).scaled(Vector3.ONE * (0.75 + fposmod(turn * 4.3, 1.0) * 0.5)), pos))
	if spots.is_empty():
		return
	var info: Dictionary = variants[0]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = info["lods"][0]
	mm.instance_count = spots.size()
	var middle := Vector3((tile.get_meta("mid") as Vector2).x, (spots[0] as Transform3D).origin.y, (tile.get_meta("mid") as Vector2).y)  # 거리 제한은 노드 자리에서 잰다
	var buffer := PackedFloat32Array()
	for world_xf: Transform3D in spots:
		var xf := Transform3D(world_xf.basis, world_xf.origin - middle)
		for row: int in 3:
			buffer.append_array([xf.basis.x[row], xf.basis.y[row], xf.basis.z[row], xf.origin[row]])
		buffer.append_array([fposmod(xf.origin.x * 0.37, 1.0), fposmod(xf.origin.z * 0.61, 1.0), 0.0, 9.99])
	mm.buffer = buffer
	var node := MultiMeshInstance3D.new()
	node.name = "Azalea"
	node.position = middle
	node.multimesh = mm
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visibility_range_end = 45.0
	node.set_meta("lods", info["lods"])
	node.set_meta("solid_kind", "shrub")
	node.set_meta("solid_xforms", [])
	tile.add_child(node)

## t85 무리 나무: 붉나무(숲 가장자리·길섶)와 오리나무(개울가), 2~4그루씩. [x, z, 돌림, 크기, 모양] 가운데 마른 땅만
func _clump_spots(key: Vector2i, assets: Dictionary, kind: String) -> Array:
	if _variants(assets, kind).is_empty():
		return []
	return _clumps_in(Rect2(Vector2(key) * TILE, Vector2(TILE, TILE)), kind)

func _add_clumps(tile: Node3D, spots: Array, assets: Dictionary, kind: String) -> int:
	var variants: Array = _variants(assets, kind)
	var made := 0
	for v: int in variants.size():
		var here: Array = spots.filter(func(s: PackedFloat32Array) -> bool: return posmod(int(s[4]), variants.size()) == v)
		if not here.is_empty():
			made += _add_clump(tile, here, variants[v], "%s_%d" % [kind, v])
	return made


func _add_clump(tile: Node3D, spots: Array, info: Dictionary, label: String) -> int:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = info["lods"][0]
	mm.instance_count = spots.size()
	var buffer := PackedFloat32Array()
	var xforms: Array = []
	for spot: PackedFloat32Array in spots:
		var pos := Vector3(spot[0], float(world.height_at(Vector2(spot[0], spot[1]))) - 0.08, spot[1])
		var basis := Basis(Vector3.UP, spot[2]).scaled(Vector3.ONE * spot[3])
		xforms.append(Transform3D(basis, pos))
		for row: int in 3:
			buffer.append_array([basis.x[row], basis.y[row], basis.z[row], pos[row]])
		buffer.append_array([fposmod(spot[2] * 1.7, 1.0), fposmod(spot[2] * 5.3, 1.0), 0.0, 9.99])
	mm.buffer = buffer
	mm.set_meta("trace_buffer", buffer)
	var node := MultiMeshInstance3D.new()
	node.name = label
	node.multimesh = mm
	node.set_meta("lods", info["lods"])
	node.set_meta("solid_kind", "tree_broad")
	node.set_meta("solid_xforms", xforms)
	tile.add_child(node)
	return mm.instance_count


func _build(key: Vector2i, assets: Dictionary) -> Node3D:
	var list: PackedFloat32Array = core.call("summit", Rect2(Vector2(key) * TILE, Vector2(TILE, TILE)), 0.0, land)
	var shrubs: Array = _clump_spots(key, assets, "sumac")
	var alders: Array = _clump_spots(key, assets, "alder")
	if list.is_empty() and shrubs.is_empty() and alders.is_empty():
		return null
	var rows: Array = [[], [], [], [], [], [], []]
	for i: int in range(0, list.size(), 7):
		var at := Vector2(list[i], list[i + 1])
		if String(world.biome_at(at)) == "RIDGE":
			rows[int(list[i + 2])].append(i)
	var tile := Node3D.new()
	tile.set_meta("lod", 0)
	tile.set_meta("mid", (Vector2(key) + Vector2(0.5, 0.5)) * TILE)
	var count := 0
	for kind: int in KINDS.size():
		# 칸마다 갈래별 모양 하나: 그리기 호출을 칸당 일곱 아래로
		var info: Dictionary = _pick(assets, kind, key.x * 7 + key.y * 13 + kind)
		if (rows[kind] as Array).is_empty() or info.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = info["lods"][0]
		mm.instance_count = (rows[kind] as Array).size()
		var buffer := PackedFloat32Array()
		buffer.resize(mm.instance_count * 16)
		var xforms: Array = []
		for k: int in mm.instance_count:
			var i: int = rows[kind][k]
			var wide: float = list[i + 5] / maxf(float(info["radius"]), 0.5)
			var high: float = list[i + 4] / maxf(float(info["height"]), 0.5)
			var pos := Vector3(list[i], float(world.height_at(Vector2(list[i], list[i + 1]))) - 0.15, list[i + 1])
			var basis := Basis(Vector3.UP, list[i + 6]) * Basis.from_scale(Vector3(wide, high, wide))
			xforms.append(Transform3D(basis, pos))
			var b: int = k * 16
			for row: int in 3:
				buffer[b + row * 4] = basis.x[row]
				buffer[b + row * 4 + 1] = basis.y[row]
				buffer[b + row * 4 + 2] = basis.z[row]
				buffer[b + row * 4 + 3] = pos[row]
			buffer[b + 12] = fposmod(list[i + 6] * 1.7, 1.0)
			buffer[b + 13] = fposmod(list[i + 6] * 5.3, 1.0)
			buffer[b + 15] = 9.99
		mm.buffer = buffer
		mm.set_meta("trace_buffer", buffer)
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.set_meta("lods", info["lods"])
		node.set_meta("solid_kind", "tree_broad" if kind == 3 or kind >= 5 else KINDS[kind])  # 소사·팥배·때죽도 넓은잎처럼 막고 벤다
		node.set_meta("solid_xforms", xforms)
		tile.add_child(node)
		count += mm.instance_count
	_add_azalea(tile, rows, list, assets)
	count += _add_clumps(tile, shrubs, assets, "sumac") + _add_clumps(tile, alders, assets, "alder")
	tile.set_meta("trees", count)
	trees_made += count
	add_child(tile)
	return tile

func _add_far_clumps(assets: Dictionary) -> void:
	for kind: String in CLUMPS:
		var variants: Array = _variants(assets, kind)
		if variants.is_empty():
			continue
		var groups: Dictionary = {}  # Vector3i(모양, 칸) -> 자리
		for spot: PackedFloat32Array in _clumps_in(Rect2(-1024.0, -1024.0, 2048.0, 2048.0), kind):
			var key := Vector3i(posmod(int(spot[4]), variants.size()), floori(spot[0] / CLUMP_CELL), floori(spot[1] / CLUMP_CELL))
			if not groups.has(key):
				groups[key] = []
			(groups[key] as Array).append(spot)
		for key: Vector3i in groups:
			var spots: Array = groups[key]
			var lods: Array = variants[key.x]["lods"]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = true
			mm.mesh = lods[lods.size() - 1]
			mm.instance_count = spots.size()
			for k: int in spots.size():
				var spot: PackedFloat32Array = spots[k]
				var at := Vector2(spot[0], spot[1])
				var xf := Transform3D(Basis(Vector3.UP, spot[2]).scaled(Vector3.ONE * spot[3]), Vector3(at.x, float(world.height_at(at)) - 0.08, at.y))
				mm.set_instance_transform(k, xf)
				mm.set_instance_custom_data(k, Color(fposmod(spot[2] * 1.7, 1.0), fposmod(spot[2] * 5.3, 1.0), 0.0, 9.99))
				var tile_key := Vector2i((at / TILE).floor())
				if not far_at.has(tile_key):
					far_at[tile_key] = []
				(far_at[tile_key] as Array).append([mm, k, xf])
			var node := MultiMeshInstance3D.new()
			node.multimesh = mm
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(node)
			far_clumps.append(node)

## m97: 길과 빈터가 지나는 칸(먼 갓 목록은 길을 모른다) -> 그 칸에 정말 서는 나무들
func _cleared_tiles() -> Dictionary:
	var out: Dictionary = {}
	var ends: PackedVector2Array = land.get("paths", PackedVector2Array())
	for i: int in range(0, ends.size() - 1, 2):
		var steps: int = int(ends[i].distance_to(ends[i + 1]) / 3.0) + 1
		for k: int in steps + 1:
			_mark_tiles(out, ends[i].lerp(ends[i + 1], float(k) / steps), 4.0)
	for c: Vector3 in land.get("clears", PackedVector3Array()):
		_mark_tiles(out, Vector2(c.x, c.y), c.z)
	return out


func _mark_tiles(out: Dictionary, at: Vector2, reach: float) -> void:
	var low := Vector2i(((at - Vector2(reach, reach)) / TILE).floor())
	var high := Vector2i(((at + Vector2(reach, reach)) / TILE).floor())
	for x: int in range(low.x, high.x + 1):
		for z: int in range(low.y, high.y + 1):
			if not out.has(Vector2i(x, z)):
				out[Vector2i(x, z)] = null


## 지운 나무의 먼 판인가. 먼 갓 하나는 CROWN_BIN 칸의 나무들을 묶은 것이라 그 둘레에 남은 나무가 있으면 세운다
func _is_cleared(cleared: Dictionary, at: Vector2) -> bool:
	var key := Vector2i((at / TILE).floor())
	if not cleared.has(key):
		return false
	if cleared[key] == null:
		cleared[key] = core.call("summit", Rect2(Vector2(key) * TILE - Vector2.ONE * CROWN_BIN, Vector2.ONE * (TILE + CROWN_BIN * 2.0)), 0.0, land)
	var trees: PackedFloat32Array = cleared[key]
	for i: int in range(0, trees.size(), 7):
		if Vector2(trees[i], trees[i + 1]).distance_squared_to(at) < CROWN_BIN * CROWN_BIN * 0.5:
			return false
	return true


func _add_far_species(assets: Dictionary) -> void:
	var groups: Dictionary = {}  # Vector3i(갈래, 칸) -> 자리
	var cleared: Dictionary = _cleared_tiles()
	for spot: PackedFloat32Array in species_spots:
		if _is_cleared(cleared, Vector2(spot[0], spot[1])):
			continue
		var key := Vector3i(int(spot[4]), floori(spot[0] / CLUMP_CELL), floori(spot[1] / CLUMP_CELL))
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(spot)
	for key: Vector3i in groups:
		var info: Dictionary = _pick(assets, key.x, 0)
		if info.is_empty():
			continue
		var spots: Array = groups[key]
		var lods: Array = info["lods"]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = lods[lods.size() - 1]
		mm.instance_count = spots.size()
		for k: int in spots.size():
			var spot: PackedFloat32Array = spots[k]
			var at := Vector2(spot[0], spot[1])
			var turn: float = fposmod(spot[0] * 0.37 + spot[1] * 0.61, 1.0)
			var wide: float = spot[3] / maxf(float(info.get("radius", 2.0)), 0.5)
			var basis := Basis(Vector3.UP, turn * TAU) * Basis.from_scale(Vector3(wide, spot[2] / maxf(float(info.get("height", 5.0)), 0.5), wide))
			var xf := Transform3D(basis, Vector3(at.x, float(world.height_at(at)) - 0.15, at.y))
			mm.set_instance_transform(k, xf)
			mm.set_instance_custom_data(k, Color(fposmod(turn * 1.7, 1.0), fposmod(turn * 5.3, 1.0), 0.0, 9.99))
			var tile_key := Vector2i((at / TILE).floor())
			if not far_at.has(tile_key):
				far_at[tile_key] = []
			(far_at[tile_key] as Array).append([mm, k, xf])
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
		far_clumps.append(node)

func _show_far(key: Vector2i, shown: bool) -> void:
	if not far_at.has(key) or _far_hidden.has(key) != shown:
		return
	if shown:
		_far_hidden.erase(key)
	else:
		_far_hidden[key] = true
	for entry: Array in far_at[key]:
		var xf: Transform3D = entry[2]
		(entry[0] as MultiMesh).set_instance_transform(entry[1], xf if shown else Transform3D(Basis.from_scale(Vector3.ZERO), xf.origin))

func _clumps_in(rect: Rect2, kind: String) -> Array:
	var list: PackedFloat32Array = core.call("summit", rect, CLUMPS[kind], land)
	var out: Array = []
	for i: int in range(0, list.size(), 5):
		if String(world.biome_at(Vector2(list[i], list[i + 1]))) in ["MEADOW", "LOWLAND_FOREST", "RIDGE"] \
				and not preload("res://world/region_scatter.gd").blocks_view(world, Vector2(list[i], list[i + 1]), 8.0, 3.0):  # t110
			out.append(list.slice(i, i + 5))
	return out


## 붉나무는 그루마다 물든 정도가 달라 보이게 모양(최대 셋)마다 MultiMesh 하나. 넓은잎처럼 막고 벤다
