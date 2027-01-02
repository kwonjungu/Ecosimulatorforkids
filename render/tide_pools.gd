# file: render/tide_pools.gd
extends RefCounted

const ROCKY_SHORE_ID: int = 1
const CHUNK_SPAN_M: float = 64.0
const WORLD_HALF_M: float = 1024.0
const MIN_DEPTH_M: float = 0.12
const MAX_RIM_M: float = 1.6
const RADIUS_FRACTION: float = 0.35
const SEGMENTS: int = 24
const NEIGHBOR_OFFSETS: Array = [
	Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1),
	Vector2i(-1, 0), Vector2i(1, 0),
	Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1),
]


static func _failure() -> Dictionary:
	return {"ok": false, "count": 0, "pools": []}


static func _is_int_like(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) != TYPE_FLOAT:
		return false
	var f: float = float(value)
	return is_finite(f) and f == floorf(f)


static func _is_finite_number(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) != TYPE_FLOAT:
		return false
	return is_finite(float(value))


static func _validate(waterways: Dictionary, biomes: Dictionary) -> Dictionary:
	if waterways.is_empty() or biomes.is_empty():
		return {"ok": false}
	if not waterways.has("size") or not waterways.has("cell_size") or not waterways.has("heights"):
		return {"ok": false}
	if not biomes.has("biome_ids"):
		return {"ok": false}
	var size_raw: Variant = waterways.get("size")
	if not _is_int_like(size_raw):
		return {"ok": false}
	var size: int = int(size_raw)
	if size < 1:
		return {"ok": false}
	var cell_raw: Variant = waterways.get("cell_size")
	if not _is_finite_number(cell_raw):
		return {"ok": false}
	var cell_size: float = float(cell_raw)
	if not is_finite(cell_size) or cell_size <= 0.0:
		return {"ok": false}
	if typeof(waterways.get("heights")) != TYPE_PACKED_FLOAT32_ARRAY:
		return {"ok": false}
	if typeof(biomes.get("biome_ids")) != TYPE_PACKED_BYTE_ARRAY:
		return {"ok": false}
	var heights: PackedFloat32Array = waterways.get("heights") as PackedFloat32Array
	var biome_ids: PackedByteArray = biomes.get("biome_ids") as PackedByteArray
	var expected: int = size * size
	if heights.size() != expected or biome_ids.size() != expected:
		return {"ok": false}
	return {"ok": true, "size": size, "cell_size": cell_size, "heights": heights, "biome_ids": biome_ids}


static func find_pools(waterways: Dictionary, biomes: Dictionary, chunk_coord: Vector2i) -> Dictionary:
	var checked: Dictionary = _validate(waterways, biomes)
	if not bool(checked.get("ok", false)):
		return _failure()
	var size: int = int(checked.get("size", 1))
	var cell_size: float = float(checked.get("cell_size", 1.0))
	var heights: PackedFloat32Array = checked.get("heights") as PackedFloat32Array
	var biome_ids: PackedByteArray = checked.get("biome_ids") as PackedByteArray
	var cells_per_chunk: int = maxi(1, int(round(CHUNK_SPAN_M / cell_size)))
	var half: float = float(size) * cell_size * 0.5
	var pools: Array = []
	var gz_start: int = chunk_coord.y * cells_per_chunk
	var gx_start: int = chunk_coord.x * cells_per_chunk
	for gz in range(gz_start, gz_start + cells_per_chunk):
		if gz < 0 or gz >= size:
			continue
		for gx in range(gx_start, gx_start + cells_per_chunk):
			if gx < 0 or gx >= size:
				continue
			var index: int = gz * size + gx
			if int(biome_ids[index]) != ROCKY_SHORE_ID:
				continue
			var bottom: float = float(heights[index])
			if not is_finite(bottom):
				continue
			var rim: float = 0.0
			var have_rim: bool = false
			for offset in NEIGHBOR_OFFSETS:
				var ox: int = int(offset.x)
				var oz: int = int(offset.y)
				var nx: int = gx + ox
				var nz: int = gz + oz
				if nx < 0 or nx >= size or nz < 0 or nz >= size:
					continue
				var neighbor_height: float = float(heights[nz * size + nx])
				if not is_finite(neighbor_height):
					have_rim = false
					rim = 0.0
					break
				if not have_rim or neighbor_height < rim:
					rim = neighbor_height
					have_rim = true
			if not have_rim:
				continue
			if rim - bottom < MIN_DEPTH_M or rim > MAX_RIM_M:
				continue
			var center: Vector2 = Vector2(-half + float(gx) * cell_size, -half + float(gz) * cell_size)
			var surface_y: float = bottom + maxf(0.1, (rim - bottom) * 0.3)
			var radii: PackedFloat32Array = _rim_radii(heights, size, cell_size, center, surface_y)
			var radius: float = cell_size * RADIUS_FRACTION
			for reach: float in radii:
				radius = minf(radius, reach)
			var pool: Dictionary = {
				"cell": Vector2i(gx, gz),
				"center": center,
				"position": Vector3(center.x, surface_y, center.y),
				"surface_y": surface_y,
				"bottom": bottom,
				"rim": rim,
				"radius": radius,
				"radii": radii,
			}
			pools.append(pool)
	return {"ok": true, "count": pools.size(), "pools": pools}

static func _make_disk(radii: PackedFloat32Array, depth: float) -> ArrayMesh:
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var colors: PackedColorArray = PackedColorArray()
	var depths: PackedVector2Array = PackedVector2Array()  # 물 셰이더는 깊이를 UV2.x에서, 흐름을 UV에서 읽는다
	var indices: PackedInt32Array = PackedInt32Array()
	vertices.append(Vector3.ZERO)
	normals.append(Vector3.UP)
	uvs.append(Vector2.ZERO)
	depths.append(Vector2(depth, 0.0))
	colors.append(Color(0.0, 0.0, depth, 0.0))  # a 는 평면 반사의 몫. 거울은 호수 높이 하나뿐이라 웅덩이에 쓰면 어긋난다
	for i in range(SEGMENTS):
		var angle: float = TAU * float(i) / float(SEGMENTS)
		var c: float = cos(angle)
		var s: float = sin(angle)
		vertices.append(Vector3(c * radii[i], 0.0, s * radii[i]))
		normals.append(Vector3.UP)
		uvs.append(Vector2.ZERO)
		depths.append(Vector2(depth, 0.0))
		colors.append(Color(0.0, 0.0, depth, 0.0))  # a 는 평면 반사의 몫. 거울은 호수 높이 하나뿐이라 웅덩이에 쓰면 어긋난다
	for i in range(SEGMENTS):
		indices.append(0)
		indices.append(1 + i)  # 위에서 볼 때 시계 방향이 앞면. 거꾸로면 물밑 화면으로 그려진다
		indices.append(1 + (i + 1) % SEGMENTS)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = depths
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func build_chunk(parent: Node3D, chunk_coord: Vector2i, waterways: Dictionary, biomes: Dictionary, material: Material) -> Dictionary:
	if parent == null or material == null:
		return _failure()
	var result: Dictionary = find_pools(waterways, biomes, chunk_coord)
	if not bool(result.get("ok", false)):
		return _failure()
	var root_name: String = "TidePools_%d_%d" % [chunk_coord.x, chunk_coord.y]
	var children: Array = parent.get_children()
	for idx in range(children.size()):
		var child: Node = children[idx] as Node
		if child != null and child.name == root_name:
			parent.remove_child(child)
			child.free()
			break
	var pools: Array = result.get("pools", []) as Array
	if pools.is_empty():
		return result
	var root: Node3D = Node3D.new()
	root.name = root_name
	root.position = Vector3.ZERO
	parent.add_child(root)
	var origin_xz: Vector2 = Vector2(-WORLD_HALF_M + float(chunk_coord.x) * CHUNK_SPAN_M, -WORLD_HALF_M + float(chunk_coord.y) * CHUNK_SPAN_M)
	for idx in range(pools.size()):
		var pool: Dictionary = pools[idx] as Dictionary
		var cell: Vector2i = pool.get("cell", Vector2i.ZERO) as Vector2i
		var center: Vector2 = pool.get("center", Vector2.ZERO) as Vector2
		var surface_y: float = float(pool.get("surface_y", 0.0))
		var bottom: float = float(pool.get("bottom", 0.0))
		var instance: MeshInstance3D = MeshInstance3D.new()
		instance.name = "TidePool_%d_%d" % [cell.x, cell.y]
		instance.position = Vector3(center.x - origin_xz.x, surface_y, center.y - origin_xz.y)
		instance.material_override = material
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.mesh = _make_disk(pool.get("radii", PackedFloat32Array()) as PackedFloat32Array, surface_y - bottom)
		root.add_child(instance)
	return result

const TerrainMesh := preload("res://render/terrain_mesh.gd")

static func _rim_radii(heights: PackedFloat32Array, size: int, cell_size: float, center: Vector2, surface_y: float) -> PackedFloat32Array:
	var radii := PackedFloat32Array()
	var limit: float = cell_size * RADIUS_FRACTION
	for i in range(SEGMENTS):
		var angle: float = TAU * float(i) / float(SEGMENTS)
		var dir := Vector2(cos(angle), sin(angle))
		var low: float = 0.0
		var high: float = limit
		if TerrainMesh.sample_grid_bilinear(heights, size, cell_size, center + dir * limit) >= surface_y:
			for step in range(16):
				var mid: float = (low + high) * 0.5
				if TerrainMesh.sample_grid_bilinear(heights, size, cell_size, center + dir * mid) < surface_y:
					low = mid
				else:
					high = mid
		radii.append(high)
	return radii
