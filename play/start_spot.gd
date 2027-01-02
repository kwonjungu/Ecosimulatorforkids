# file: play/start_spot.gd
extends RefCounted

const Grid := preload("res://core/grid.gd")
const GRID_SIZE := 128
const CELL_COUNT := 16384
const CLOSER_M := 6.0  # 칸 가운데(덤불에서 16m)에서 집 쪽 덤불로 다가선 거리. 16m 밖의 청설모는 화면에서 몇 화소뿐이다

static var prefer := -1  # 섬 모양 2: 지금 섬의 시작 덤불 칸(core/simulation.gd new_game 이 정한다). 1에서는 -1

static var fixed := Vector2.INF  # 다른 동네: 정해 둔 시작 자리. 섬에서는 INF

static func pick(passable: PackedByteArray, plants: Dictionary, homes: PackedInt32Array) -> Dictionary:
	if passable.size() != CELL_COUNT:
		return {"ok": false}
	if fixed.is_finite():
		return {"ok": true, "position": fixed, "home_cell_id": Grid.cell_id(Grid.world_to_cell(fixed)), "reason": "REGION"}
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

	for home_id in (PackedInt32Array([prefer]) if prefer >= 0 and homes.has(prefer) else homes):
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
			var toward: Vector2i = arrival_cell - (arrival_cell - home_cell).sign()
			if p03[Grid.cell_id(toward)] > 0.0:
				best_position += best_position.direction_to(Grid.cell_center(toward)) * CLOSER_M

	if not best_found:
		return {"ok": false}
	return {"ok": true, "position": best_position, "home_cell_id": best_home_id, "reason": "A06_P03"}
