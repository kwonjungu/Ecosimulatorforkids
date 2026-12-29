# file: core/grid.gd
extends RefCounted

const CELL := 16.0
const SIZE := 128
const ORIGIN := -1024.0
const CHUNK_CELLS := 4

static func _in_range(c: Vector2i) -> bool:
	return c.x >= 0 and c.x < SIZE and c.y >= 0 and c.y < SIZE

static func world_to_cell(p: Vector2) -> Vector2i:
	if p.x < ORIGIN or p.x >= ORIGIN + SIZE * CELL or p.y < ORIGIN or p.y >= ORIGIN + SIZE * CELL:
		return Vector2i(-1, -1)
	return Vector2i(int(floor((p.x - ORIGIN) / CELL)), int(floor((p.y - ORIGIN) / CELL)))

static func cell_center(c: Vector2i) -> Vector2:
	if not _in_range(c):
		return Vector2.INF
	return Vector2(ORIGIN + (float(c.x) + 0.5) * CELL, ORIGIN + (float(c.y) + 0.5) * CELL)

static func cell_id(c: Vector2i) -> int:
	if not _in_range(c):
		return -1
	return c.y * SIZE + c.x

static func id_to_cell(id: int) -> Vector2i:
	if id < 0 or id >= SIZE * SIZE:
		return Vector2i(-1, -1)
	return Vector2i(id % SIZE, id / SIZE)

static func neighbors4(c: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if not _in_range(c):
		return result
	var candidates: Array[Vector2i] = [
		Vector2i(c.x, c.y - 1),
		Vector2i(c.x, c.y + 1),
		Vector2i(c.x - 1, c.y),
		Vector2i(c.x + 1, c.y),
	]
	for n in candidates:
		if _in_range(n):
			result.append(n)
	return result

static func chunk_coord(c: Vector2i) -> Vector2i:
	if not _in_range(c):
		return Vector2i(-1, -1)
	return Vector2i(c.x / CHUNK_CELLS, c.y / CHUNK_CELLS)
