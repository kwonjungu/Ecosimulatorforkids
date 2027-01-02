# file: grove/floor.gd
# 숲 무대의 나무 밑동 둘레(이끼·낙엽·잔가지·버섯)와 통나무 곁(버섯·이끼) 무리. 가까이에서만 그린다.
extends RefCounted

const CELL: float = 16.0
const RANGE_M: float = 30.0
const BIG: Array[String] = ["log", "mossy_stump", "bracket_log"]
const FAR: Array[String] = ["log", "bracket_log", "sapling_conifer", "sapling_broad", "shrub"]  # 눈높이에서 보이는 것은 더 멀리까지
const FLARE_NEAR_M: float = 14.0  # 뿌리: 이 안은 본 모델, 밖은 삼각형 1/8 모델(8m 칸 단위로 스며들며 바뀐다)
const FLARE_CELL: float = 8.0
const FLARE_TRUNK: float = 0.25  # root_flare 모델이 맞춰진 줄기 반지름(m)

## 나무 한 그루 밑동 둘레. xz는 섬 좌표, trunk는 밑동 반지름(m)
static func around_tree(xz: Vector2, trunk: float, conifer: bool, rng: RandomNumberGenerator, old: bool = false) -> Array:
	var out: Array = []
	var side: float = rng.randf() * TAU  # 이끼와 낙엽은 한쪽에 몰린다
	for i: int in rng.randi_range(3, 6):
		out.append(_near("moss_cushion" if i % 2 == 0 else "moss", xz, side + rng.randf_range(-1.3, 1.3), trunk + rng.randf_range(0.0, 0.35), rng))
	var litter: Array = ["needles", "bundle", "cones_acorns"] if conifer else ["leaf", "leaf", "bundle"]
	# 노거수 밑에는 낙엽이 두껍고 어린나무가 드물다
	var reach: float = minf(1.5, 1.95 - trunk)
	for i: int in (rng.randi_range(24, 32) if old else rng.randi_range(10, 16)):
		out.append(_near(litter[rng.randi_range(0, 2)], xz, side + (rng.randf_range(-PI, PI) if old else rng.randf_range(-2.2, 2.2)), trunk + rng.randf_range(0.1, reach), rng))
	if rng.randf() < 0.5:
		out.append(_near("twig", xz, rng.randf() * TAU, trunk + rng.randf_range(0.3, 1.2), rng))
	if rng.randf() < 0.18:
		var turn: float = rng.randf() * TAU
		for i: int in rng.randi_range(2, 4):
			out.append(_near("mushrooms", xz, turn + rng.randf_range(-0.35, 0.35), trunk + rng.randf_range(0.1, 0.4), rng))
	# 밑동의 뿌리 벌어짐: 줄기 굵기에 맞춘다
	var flare: Dictionary = _near("root_flare", xz, 0.0, 0.0, rng)
	flare["scale"] = trunk / FLARE_TRUNK
	if not conifer:  # t101: 새 소나무는 제 뿌리가 있어 두 벌이 겹친다. 난수는 뽑은 뒤 넣지만 않는다
		out.append(flare)
	# 어린나무와 떨기 층
	if rng.randf() < (0.08 if old else 0.45):
		var young: Dictionary = _near("sapling_conifer" if conifer else "sapling_broad", xz, rng.randf() * TAU, rng.randf_range(1.3, 1.95), rng)
		young["scale"] = rng.randf_range(0.7, 1.15 if conifer else 1.9)  # 어린 소나무를 더 키우면 솔잎이 17cm 가 된다(m78)
		out.append(young)
	if rng.randf() < (0.15 if old else 0.40):
		out.append(_near("shrub", xz, rng.randf() * TAU, rng.randf_range(1.2, 1.95), rng))
	return out

## 햇빛 드는 틈의 무리 하나: 풀 뭉치 1~2, 둘레의 낙엽과 솔방울. 고사리는 scatter_rules 한 갈래로만 난다(FINAL.md)
static func gap(xz: Vector2, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	for i: int in rng.randi_range(1, 2):
		out.append(_near("forest_patch", xz, rng.randf() * TAU, rng.randf_range(0.0, 1.4), rng))
	for i: int in rng.randi_range(2, 4):
		out.append(_near("cones_acorns" if i % 2 == 0 else "moss_cushion", xz, rng.randf() * TAU, rng.randf_range(1.0, 2.8), rng))
	return out

## 쓰러진 통나무나 그루터기 하나와 그 곁의 버섯·이끼
static func around_log(xz: Vector2, rng: RandomNumberGenerator) -> Array:
	var out: Array = [_near("log", xz, 0.0, 0.0, rng)]  # 자연림에는 톱으로 벤 그루터기가 없다(FINAL.md)
	for i: int in rng.randi_range(4, 6):
		out.append(_near("mushrooms", xz, rng.randf() * TAU, rng.randf_range(0.35, 1.0), rng))
	for i: int in rng.randi_range(5, 8):
		out.append(_near("moss_cushion", xz, rng.randf() * TAU, rng.randf_range(0.3, 1.1), rng))
	return out

## 뿌리 모델의 나무 면에 줄기의 껍질 재질을 입힌 사본. 꼭짓점 색은 줄기처럼 (0,0,0,그늘), 무늬 길이는 줄기 그림(V 1 = 5.5m)에 맞춘다
static var _barks: Dictionary = {}

static func _barked(mesh: Mesh, bark: Variant) -> Mesh:
	if bark == null:
		return mesh
	var id: Array = [mesh, bark]
	if _barks.has(id):
		return _barks[id]
	var out := ArrayMesh.new()
	for s: int in mesh.get_surface_count():
		var a: Array = mesh.surface_get_arrays(s)
		var mat: Material = mesh.surface_get_material(s)
		if mat != null and mat.resource_name.begins_with("solid_tile_bark"):
			var uv: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
			var col := PackedColorArray()
			var old: Variant = a[Mesh.ARRAY_COLOR]
			for i: int in uv.size():
				uv[i] = Vector2(uv[i].x, uv[i].y * 0.09)
				col.append(Color(0, 0, 0, clampf((old[i] as Color).v * 1.6, 0.75, 1.0) if old != null else 1.0))
			a[Mesh.ARRAY_TEX_UV] = uv
			a[Mesh.ARRAY_COLOR] = col
			mat = bark
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
		out.surface_set_material(s, mat)
	_barks[id] = out
	return out

static func _near(kind: String, xz: Vector2, angle: float, reach: float, rng: RandomNumberGenerator) -> Dictionary:
	return {"kind": kind, "xz": xz + Vector2(cos(angle), sin(angle)) * reach, "yaw": rng.randf() * TAU, "scale": rng.randf_range(0.75, 1.25), "r": rng.randf(), "g": rng.randf(), "pick": rng.randi()}

## 고사리 위로 올라오는 굵은 쓰러진 줄기 하나: 이끼 낀 것 또는 버섯 핀 썩은 것, 묻힌 깊이가 다르고 곁에 갓 떨어진 가지
static func deadfall(xz: Vector2, rng: RandomNumberGenerator) -> Array:
	var trunk: Dictionary = _near("log" if rng.randf() < 0.6 else "bracket_log", xz, 0.0, 0.0, rng)
	trunk["scale"] = rng.randf_range(1.6, 2.2)
	trunk["sink"] = rng.randf_range(0.02, 0.22)
	var out: Array = [trunk]
	for i: int in rng.randi_range(1, 3):
		var branch: Dictionary = _near("fallen_branches", xz, rng.randf() * TAU, rng.randf_range(1.0, 3.0), rng)
		branch["scale"] = rng.randf_range(1.0, 1.8)
		out.append(branch)
	for i: int in rng.randi_range(3, 5):
		out.append(_near("moss_cushion" if i % 2 == 0 else "mushrooms", xz, rng.randf() * TAU, rng.randf_range(0.5, 1.3), rng))
	return out

## rows(around_*의 결과)를 16m 칸마다 종류별 MultiMesh 하나로 root 아래에 만든다. 물과 spawn 1.5m 안은 뺀다. 놓은 수를 돌려준다
static func build(root: Node3D, world: RefCounted, rows: Array, assets: Dictionary, spawn: Vector2, minute: int) -> int:
	var groups: Dictionary = {}
	var dry: Dictionary = {}
	for row: Dictionary in rows:
		var kind: String = row["kind"]
		var xz: Vector2 = row["xz"]
		if kind == "mushrooms":
			continue  # t80: 버섯은 render/mushrooms.gd 가 죽은 나무와 흙에만 놓는다
		if not assets.has(kind) or (assets[kind] as Array).is_empty():
			continue
		if xz.distance_to(spawn) < (2.6 if kind in BIG else 1.5):
			continue
		var wet: Vector2i = Vector2i(floori(xz.x / 2.0), floori(xz.y / 2.0))
		if not dry.has(wet):
			dry[wet] = String(world.water_at(xz, minute, {}).get("kind", "DRY")) == "DRY"
		if not dry[wet]:
			continue
		var cell: float = FLARE_CELL if kind == "root_flare" else CELL
		var key: Array = [Vector2i(floori(xz.x / cell), floori(xz.y / cell)), kind, row.get("bark")]
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(row)
	var total: int = 0
	for key: Array in groups:
		var list: Array = groups[key]
		var variants: Array = assets[key[1]]
		var variant: Dictionary = variants[int(list[0]["pick"]) % variants.size()]
		var span: float = FLARE_CELL if key[1] == "root_flare" else CELL
		var origin := Vector3((key[0].x + 0.5) * span, float(world.height_at((Vector2(key[0]) + Vector2(0.5, 0.5)) * span)), (key[0].y + 0.5) * span)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = _barked((variant["lods"] as Array)[0], key[2])
		mm.instance_count = list.size()
		var lods: Array = variant["lods"]
		var twin: MultiMesh = null  # 먼 모델의 묶음. duplicate()는 자료를 개수보다 먼저 넣으려다 실패해 빈 묶음이 된다
		if key[1] == "root_flare" and lods.size() > 1:
			twin = MultiMesh.new()
			twin.transform_format = MultiMesh.TRANSFORM_3D
			twin.use_custom_data = true
			twin.mesh = _barked(lods[1], key[2])
			twin.instance_count = list.size()
		var placed: Array[Transform3D] = []
		var data := PackedFloat32Array()
		for i: int in list.size():
			var row: Dictionary = list[i]
			var xz: Vector2 = row["xz"]
			var h: float = world.height_at(xz)
			var up := Vector3(h - world.height_at(xz + Vector2(0.5, 0.0)), 0.5, h - world.height_at(xz + Vector2(0.0, 0.5))).normalized()
			var basis := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, float(row["yaw"])) * Basis.from_scale(Vector3.ONE * float(row["scale"]))
			placed.append(Transform3D(basis, Vector3(xz.x, h - 0.01 - float(row.get("sink", 0.0)), xz.y)))
			var o: Vector3 = placed[i].origin - origin
			data.append_array([basis.x.x, basis.y.x, basis.z.x, o.x, basis.x.y, basis.y.y, basis.z.y, o.y, basis.x.z, basis.y.z, basis.z.z, o.z, row["r"], row["g"], 0.0, ((RANGE_M * 2.0 if key[1] in FAR else RANGE_M) + 8.0) / 100.0])
		mm.buffer = data
		mm.set_meta("trace_buffer", data)
		if twin != null:
			twin.buffer = data
			twin.set_meta("trace_buffer", data)
		var node := MultiMeshInstance3D.new()
		node.name = "Floor_%s_%d_%d" % [key[1], key[0].x, key[0].y]
		node.multimesh = mm
		if key[1] in BIG:  # 통나무와 그루터기는 걸음을 막는다
			node.set_meta("solid_kind", key[1])
			node.set_meta("solid_xforms", placed)
		node.position = origin
		node.visibility_range_end = RANGE_M * 2.0 if key[1] in FAR else RANGE_M
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if key[1] in BIG else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(node)
		total += list.size()
		if twin != null:
			var far: MultiMeshInstance3D = node.duplicate()
			far.name = String(node.name) + "_far"
			far.multimesh = twin
			far.visibility_range_begin = FLARE_NEAR_M
			far.visibility_range_begin_margin = 3.0
			node.visibility_range_end = FLARE_NEAR_M
			node.visibility_range_end_margin = 3.0
			for n: MultiMeshInstance3D in [node, far]:
				n.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			root.add_child(far)
	return total
