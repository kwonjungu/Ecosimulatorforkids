# file: grove/floor.gd
# 숲 무대의 나무 밑동 둘레(이끼·낙엽·잔가지·버섯)와 통나무 곁(버섯·이끼) 무리. 가까이에서만 그린다.
extends RefCounted

const CELL: float = 16.0
const RANGE_M: float = 30.0
const BIG: Array[String] = ["log", "mossy_stump"]
const FAR: Array[String] = ["sapling_conifer", "sapling_broad", "shrub"]  # 눈높이에서 보이는 것은 더 멀리까지
const FLARE_TRUNK: float = 0.25  # root_flare 모델이 맞춰진 줄기 반지름(m)

## 나무 한 그루 밑동 둘레. xz는 섬 좌표, trunk는 밑동 반지름(m)
static func around_tree(xz: Vector2, trunk: float, conifer: bool, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	var side: float = rng.randf() * TAU  # 이끼와 낙엽은 한쪽에 몰린다
	for i: int in rng.randi_range(3, 6):
		out.append(_near("moss_cushion" if i % 2 == 0 else "moss", xz, side + rng.randf_range(-1.3, 1.3), trunk + rng.randf_range(0.0, 0.35), rng))
	var litter: Array = ["needles", "bundle", "cones_acorns"] if conifer else ["leaf", "leaf", "bundle"]
	for i: int in rng.randi_range(10, 16):
		out.append(_near(litter[rng.randi_range(0, 2)], xz, side + rng.randf_range(-2.2, 2.2), trunk + rng.randf_range(0.1, 1.5), rng))
	if rng.randf() < 0.5:
		out.append(_near("twig", xz, rng.randf() * TAU, trunk + rng.randf_range(0.3, 1.2), rng))
	if rng.randf() < 0.18:
		var turn: float = rng.randf() * TAU
		for i: int in rng.randi_range(2, 4):
			out.append(_near("mushrooms", xz, turn + rng.randf_range(-0.35, 0.35), trunk + rng.randf_range(0.1, 0.4), rng))
	# 밑동의 뿌리 벌어짐: 줄기 굵기에 맞춘다
	var flare: Dictionary = _near("root_flare", xz, 0.0, 0.0, rng)
	flare["scale"] = trunk / FLARE_TRUNK
	out.append(flare)
	# 어린나무와 떨기 층
	if rng.randf() < 0.45:
		var young: Dictionary = _near("sapling_conifer" if conifer else "sapling_broad", xz, rng.randf() * TAU, rng.randf_range(1.3, 1.95), rng)
		young["scale"] = rng.randf_range(0.7, 1.9)
		out.append(young)
	if rng.randf() < 0.40:
		out.append(_near("shrub", xz, rng.randf() * TAU, rng.randf_range(1.2, 1.95), rng))
	return out

## 햇빛 드는 틈의 무리 하나: 풀 뭉치 1~2, 고사리 2~4, 둘레의 낙엽과 솔방울
static func gap(xz: Vector2, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	for i: int in rng.randi_range(1, 2):
		out.append(_near("forest_patch", xz, rng.randf() * TAU, rng.randf_range(0.0, 1.4), rng))
	for i: int in rng.randi_range(2, 4):
		out.append(_near("fern", xz, rng.randf() * TAU, rng.randf_range(0.4, 2.0), rng))
	for i: int in rng.randi_range(2, 4):
		out.append(_near("cones_acorns" if i % 2 == 0 else "moss_cushion", xz, rng.randf() * TAU, rng.randf_range(1.0, 2.8), rng))
	return out

## 쓰러진 통나무나 그루터기 하나와 그 곁의 버섯·이끼
static func around_log(xz: Vector2, rng: RandomNumberGenerator) -> Array:
	var out: Array = [_near("log" if rng.randf() < 0.65 else "mossy_stump", xz, 0.0, 0.0, rng)]
	for i: int in rng.randi_range(4, 6):
		out.append(_near("mushrooms", xz, rng.randf() * TAU, rng.randf_range(0.35, 1.0), rng))
	for i: int in rng.randi_range(5, 8):
		out.append(_near("moss_cushion", xz, rng.randf() * TAU, rng.randf_range(0.3, 1.1), rng))
	for i: int in rng.randi_range(1, 3):
		out.append(_near("fern", xz, rng.randf() * TAU, rng.randf_range(0.9, 1.7), rng))
	return out

static func _near(kind: String, xz: Vector2, angle: float, reach: float, rng: RandomNumberGenerator) -> Dictionary:
	return {"kind": kind, "xz": xz + Vector2(cos(angle), sin(angle)) * reach, "yaw": rng.randf() * TAU, "scale": rng.randf_range(0.75, 1.25), "r": rng.randf(), "g": rng.randf(), "pick": rng.randi()}

## rows(around_*의 결과)를 16m 칸마다 종류별 MultiMesh 하나로 root 아래에 만든다. 물과 spawn 1.5m 안은 뺀다. 놓은 수를 돌려준다
static func build(root: Node3D, world: RefCounted, rows: Array, assets: Dictionary, spawn: Vector2, minute: int) -> int:
	var groups: Dictionary = {}
	var dry: Dictionary = {}
	for row: Dictionary in rows:
		var kind: String = row["kind"]
		var xz: Vector2 = row["xz"]
		if not assets.has(kind) or (assets[kind] as Array).is_empty():
			continue
		if xz.distance_to(spawn) < (2.6 if kind in BIG else 1.5):
			continue
		var wet: Vector2i = Vector2i(floori(xz.x / 2.0), floori(xz.y / 2.0))
		if not dry.has(wet):
			dry[wet] = String(world.water_at(xz, minute, {}).get("kind", "DRY")) == "DRY"
		if not dry[wet]:
			continue
		var key: Array = [Vector2i(floori(xz.x / CELL), floori(xz.y / CELL)), kind]
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(row)
	var total: int = 0
	for key: Array in groups:
		var list: Array = groups[key]
		var variants: Array = assets[key[1]]
		var variant: Dictionary = variants[int(list[0]["pick"]) % variants.size()]
		var origin := Vector3((key[0].x + 0.5) * CELL, float(world.height_at((Vector2(key[0]) + Vector2(0.5, 0.5)) * CELL)), (key[0].y + 0.5) * CELL)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = (variant["lods"] as Array)[0]
		mm.instance_count = list.size()
		var placed: Array[Transform3D] = []
		for i: int in list.size():
			var row: Dictionary = list[i]
			var xz: Vector2 = row["xz"]
			var h: float = world.height_at(xz)
			var up := Vector3(h - world.height_at(xz + Vector2(0.5, 0.0)), 0.5, h - world.height_at(xz + Vector2(0.0, 0.5))).normalized()
			var basis := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, float(row["yaw"])) * Basis.from_scale(Vector3.ONE * float(row["scale"]))
			placed.append(Transform3D(basis, Vector3(xz.x, h - 0.01, xz.y)))
			mm.set_instance_transform(i, Transform3D(basis, placed[i].origin - origin))
			mm.set_instance_custom_data(i, Color(row["r"], row["g"], 0.0, ((RANGE_M * 2.0 if key[1] in FAR else RANGE_M) + 8.0) / 100.0))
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
	return total
