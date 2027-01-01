# file: render/cliff_talus_view.gd
extends RefCounted

const GameData := preload("res://core/game_data.gd")
const TerrainMesh := preload("res://render/terrain_mesh.gd")

const CHUNK_M: float = 64.0
const STEEP: float = 0.65
const FLAT: float = 0.35
const NEAR_M: float = 8.0
const FAR_M: float = 14.0

func build_chunk(parent: Node3D, coord: Vector2i, waterways: Dictionary, biomes: Dictionary, assets: Dictionary) -> Dictionary:
	if parent == null or coord.x < 0 or coord.x > 31 or coord.y < 0 or coord.y > 31:
		return {"ok": false}
	var n: int = int(waterways.get("size", 0))
	var cell: float = float(waterways.get("cell_size", 0.0))
	var heights: PackedFloat32Array = waterways.get("heights", PackedFloat32Array())
	var slope: PackedFloat32Array = biomes.get("slope", PackedFloat32Array())
	if n < 2 or cell <= 0.0 or heights.size() != n * n or slope.size() != n * n:
		return {"ok": false}
	var used: Dictionary = assets if not assets.is_empty() else GameData.scenery_assets()
	if (used.get("scree", []) as Array).is_empty():
		return {"ok": false}
	var label: String = "CliffTalus_%d_%d" % [coord.x, coord.y]
	var old: Node = parent.get_node_or_null(label)
	if old != null:
		parent.remove_child(old)
		old.free()
	var origin := Vector2(-1024.0 + CHUNK_M * coord.x, -1024.0 + CHUNK_M * coord.y)
	var area := Rect2(origin, Vector2(CHUNK_M, CHUNK_M))
	var lo := Vector2i(((origin + Vector2(1024.0 - FAR_M, 1024.0 - FAR_M)) / cell).floor())
	var hi := Vector2i(((origin + Vector2(1024.0 + CHUNK_M + FAR_M, 1024.0 + CHUNK_M + FAR_M)) / cell).ceil())
	var groups: Dictionary = {}
	var counts: Dictionary = {"scree": 0, "beach_stones": 0}
	for j: int in range(maxi(0, lo.y), mini(n, hi.y + 1)):
		for i: int in range(maxi(0, lo.x), mini(n, hi.x + 1)):
			if slope[j * n + i] < STEEP:
				continue
			var down := -Vector2(
				heights[j * n + mini(i + 1, n - 1)] - heights[j * n + maxi(i - 1, 0)],
				heights[mini(j + 1, n - 1) * n + i] - heights[maxi(j - 1, 0) * n + i])
			if down.length() < 0.001:
				continue
			down = down.normalized()
			var top: Vector2 = Vector2(i, j) * cell - Vector2(1024.0, 1024.0)
			for kind: String in ["scree", "beach_stones"]:
				var variants: Array = used.get(kind, [])
				if variants.is_empty():
					continue
				for k: int in (8 if kind == "scree" else 3):
					var rng := RandomNumberGenerator.new()
					rng.seed = hash(Vector4i(i, j, k, kind.length()))
					var at: Vector2 = top + down.rotated(rng.randf_range(-0.5, 0.5)) * rng.randf_range(NEAR_M, FAR_M)
					if not area.has_point(at) or TerrainMesh.sample_grid_bilinear(slope, n, cell, at) > FLAT:
						continue
					var ground: float = TerrainMesh.sample_grid_bilinear(heights, n, cell, at)
					if ground > heights[j * n + i]:
						continue
					var size: float = rng.randf_range(0.75, 1.35)
					var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3.ONE * size)
					if kind == "scree":  # 비탈을 따라 눕는다
						var here: float = TerrainMesh.surface_height(waterways, biomes, at)
						var normal := Vector3(here - TerrainMesh.surface_height(waterways, biomes, at + Vector2(0.5, 0.0)), 0.5, here - TerrainMesh.surface_height(waterways, biomes, at + Vector2(0.0, 0.5))).normalized()
						basis = Basis(Quaternion(Vector3.UP, normal)) * Basis(Vector3.UP, atan2(normal.x, normal.z)).scaled(Vector3.ONE * size)  # +Z 가 비탈 아래
					var key := Vector2i(0 if kind == "scree" else 1, rng.randi_range(0, variants.size() - 1))
					if not groups.has(key):
						groups[key] = []
					(groups[key] as Array).append(Transform3D(basis, Vector3(at.x - origin.x, minf(TerrainMesh.surface_height(waterways, biomes, at), heights[j * n + i]), at.y - origin.y)))
					counts[kind] += 1
	if not groups.is_empty():
		var root := Node3D.new()
		root.name = label
		root.position = Vector3(origin.x, 0.0, origin.y)
		parent.add_child(root)
		for key: Vector2i in groups:
			var kind: String = "scree" if key.x == 0 else "beach_stones"
			var items: Array = groups[key]
			var multi := MultiMesh.new()
			multi.transform_format = MultiMesh.TRANSFORM_3D
			multi.mesh = used[kind][key.y]["lods"][0]
			multi.instance_count = items.size()
			for index: int in items.size():
				multi.set_instance_transform(index, items[index])
			var node := MultiMeshInstance3D.new()
			node.name = "%s_%d" % [kind, key.y]
			node.multimesh = multi
			node.set_meta("transforms", items)
			root.add_child(node)
	return {"ok": true, "scree": counts["scree"], "beach_stones": counts["beach_stones"]}
