# file: world/cover.gd
# 동물이 숨는 것: 지금 그려진 나무와 덤불의 자리(청설모가 갈래를 고를 때만 부른다)
extends RefCounted
const MeshSwap := preload("res://render/mesh_swap.gd")

const KINDS: Array[String] = ["tree_conifer", "tree_broad", "wind_pine", "sapling_conifer", "sapling_broad", "shrub", "willow_old", "willow_young", "willow_bush"]
const BUSHES: Array[String] = ["shrub", "sapling_conifer", "sapling_broad", "willow_bush"]

## reach 가 음수면 몸을 가릴 덤불(과 어린 나무)만 본다: 토끼
static func near(xz: Vector2, reach: float, host: Node) -> PackedVector2Array:
	var out := PackedVector2Array()
	for row: Array in around(xz, absf(reach), host, BUSHES if reach < 0.0 else KINDS):
		var at: Vector3 = (row[1] as Transform3D).origin
		out.append(Vector2(at.x, at.z))
	return out

## 그려진 흩뿌림 가운데 둘레의 것: [종류, 놓인 자리와 방향, 메시]. 보이는 거리 100m 이하는 16m 칸, 그보다 멀면 64m 칸 묶음이다
static func around(xz: Vector2, reach: float, host: Node, kinds: Array[String]) -> Array:
	var out: Array = []
	var view: Variant = host.get_meta("scatter_view") if is_instance_valid(host) and host.has_meta("scatter_view") else null
	var assets: Dictionary = host.get_meta("scatter_assets", {}) if view != null else {}
	if assets.is_empty():
		return out
	var groups: Dictionary = view.get("_groups")
	for kind: String in kinds:
		for unit_kind: int in [0, 1]:
			var size: float = 16.0 if unit_kind == 0 else 64.0
			var shift := Vector2.ZERO if unit_kind == 0 else Vector2(1024.0, 1024.0)
			var low := Vector2i(((xz - Vector2(reach, reach) + shift) / size).floor())
			var high := Vector2i(((xz + Vector2(reach, reach) + shift) / size).floor())
			for x: int in range(low.x, high.x + 1):
				for y: int in range(low.y, high.y + 1):
					for variant: int in (assets.get(kind, []) as Array).size():
						var g: Variant = groups.get(view._key_str(unit_kind, Vector2i(x, y), kind, variant))
						if g == null:
							continue
						var shown: Dictionary = g if g.get("built", false) else g.get("old", {})
						var node: Variant = shown.get("node", null)
						if not is_instance_valid(node):
							continue
						var made := node as Node3D
						var many: Object = made.get("multimesh")  # MultiMesh. 화면 없는 시험에서는 같은 이름의 흉내를 쓴다
						var base: Transform3D = made.global_transform if made.is_inside_tree() else made.transform
						var count: int = int(many.get("instance_count"))
						# get_instance_transform은 그리기 스레드를 기다리고 처음에는 GPU에서 자료를 되읽는다(몇 ms). 지닌 값이 있으면 그것을 읽는다
						var kept := PackedFloat32Array()
						if many is MultiMesh:
							kept = MeshSwap._kept(many as MultiMesh)
						var has_kept: bool = count > 0 and kept.size() == count * 16
						for i: int in count:
							var local: Transform3D
							if has_kept:
								var j: int = i * 16
								local = Transform3D(Vector3(kept[j], kept[j + 4], kept[j + 8]), Vector3(kept[j + 1], kept[j + 5], kept[j + 9]), Vector3(kept[j + 2], kept[j + 6], kept[j + 10]), Vector3(kept[j + 3], kept[j + 7], kept[j + 11]))
							else:
								local = many.call("get_instance_transform", i) as Transform3D
							var placed: Transform3D = base * local
							if placed.basis.y.length_squared() < 0.0001:  # 벤 나무
								continue
							if absf(placed.origin.x - xz.x) <= reach and absf(placed.origin.z - xz.y) <= reach:
								out.append([kind, placed, many.get("mesh")])
	return out
