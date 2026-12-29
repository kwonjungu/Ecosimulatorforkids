# file: play/start_spot.gd
extends RefCounted

const Grid := preload("res://core/grid.gd")
const GRID_SIZE := 128
const CELL_COUNT := 16384

static func pick(passable: PackedByteArray, plants: Dictionary, homes: PackedInt32Array) -> Dictionary:
	if passable.size() != CELL_COUNT:
		return {"ok": false}
	if not plants.has("P03"):
		return {"ok": false}
	var raw_p03: Variant = plants["P03"]
	if not (raw_p03 is PackedFloat32Array):
		return {"ok": false}
	var p03: PackedFloat32Array = raw_p03
	if p03.size() != CELL_COUNT:
		return {"ok": false}

	var directions: Array[Vector2i] = [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]
	var best_found := false
	var best_count := -1
	var best_home_id := 0
	var best_position := Vector2.ZERO

	for home_id in homes:
		if home_id < 0 or home_id >= CELL_COUNT:
			continue
		if passable[home_id] == 0:
			continue
		if not (p03[home_id] > 0.0):
			continue

		var home_cell: Vector2i = Grid.id_to_cell(home_id)
		var arrival_cell := Vector2i(-1, -1)
		var has_arrival := false
		for direction in directions:
			var middle_cell: Vector2i = home_cell + direction
			var middle_id: int = Grid.cell_id(middle_cell)
			if middle_id < 0 or passable[middle_id] == 0:
				continue
			var next_cell: Vector2i = middle_cell + direction
			var next_id: int = Grid.cell_id(next_cell)
			if next_id < 0 or passable[next_id] == 0:
				continue
			arrival_cell = next_cell
			has_arrival = true
			break
		if not has_arrival:
			continue

		var rich_neighbor_count := 0
		for neighbor_cell in Grid.neighbors4(home_cell):
			var neighbor_id: int = Grid.cell_id(neighbor_cell)
			if neighbor_id < 0 or passable[neighbor_id] == 0:
				continue
			if p03[neighbor_id] > 0.0:
				rich_neighbor_count += 1

		if rich_neighbor_count > best_count:
			best_found = true
			best_count = rich_neighbor_count
			best_home_id = home_id
			best_position = Grid.cell_center(arrival_cell)

	if not best_found:
		return {"ok": false}
	return {"ok": true, "position": best_position, "home_cell_id": best_home_id, "reason": "A06_P03"}
