# file: world/landmarks.gd
extends RefCounted

const REQUIRED := ["settlement", "dock", "farmland", "lookout", "camp", "wetland_view"]
const Water := preload("res://world/water.gd")
const Pathfinder := preload("res://world/pathfinder.gd")
const LEVEL_BANKS_M: float = 2.0  # 다리 양쪽 둑의 높이 차이
const LOW_BANK_M: float = 3.0  # 물길 바닥에서 둑까지
const BRIDGE_GAP_M: float = 90.0  # 가운데 다리는 다른 다리와 이만큼 떨어질 때만 놓는다

static func _bytes(v: Variant) -> PackedByteArray:
	if v is PackedByteArray:
		return v
	var out := PackedByteArray()
	if v is PackedInt32Array:
		var src: PackedInt32Array = v
		out.resize(src.size())
		for i: int in range(src.size()):
			out[i] = 1 if src[i] != 0 else 0
		return out
	if v is PackedFloat32Array:
		var src: PackedFloat32Array = v
		out.resize(src.size())
		for i: int in range(src.size()):
			out[i] = 1 if src[i] != 0.0 else 0
		return out
	if v is Array:
		var src: Array = v
		out.resize(src.size())
		for i: int in range(src.size()):
			out[i] = 1 if int(src[i]) != 0 else 0
		return out
	return out

static func _floats(v: Variant) -> PackedFloat32Array:
	if v is PackedFloat32Array:
		return v
	var out := PackedFloat32Array()
	if v is PackedInt32Array:
		var src: PackedInt32Array = v
		out.resize(src.size())
		for i: int in range(src.size()):
			out[i] = float(src[i])
		return out
	if v is PackedByteArray:
		var src: PackedByteArray = v
		out.resize(src.size())
		for i: int in range(src.size()):
			out[i] = float(src[i])
		return out
	if v is Array:
		var src: Array = v
		out.resize(src.size())
		for i: int in range(src.size()):
			out[i] = float(src[i])
		return out
	return out

static func _main_river_mask(v: Variant, total: int) -> PackedByteArray:
	var mask := PackedByteArray()
	mask.resize(total)
	if v is PackedByteArray and v.size() == total:
		return v
	if v is PackedInt32Array and v.size() == total:
		for i: int in range(total):
			mask[i] = 1 if v[i] != 0 else 0
		return mask
	if v is PackedFloat32Array and v.size() == total:
		for i: int in range(total):
			mask[i] = 1 if v[i] != 0.0 else 0
		return mask
	if v is Array and v.size() == total:
		for i: int in range(total):
			mask[i] = 1 if int(v[i]) != 0 else 0
		return mask
	# Otherwise treat the value as a list of cell ids.
	if v is PackedInt32Array:
		for id_v in v:
			var id: int = id_v
			if id >= 0 and id < total:
				mask[id] = 1
		return mask
	if v is Array:
		for item_v in v:
			var id: int = int(item_v)
			if id >= 0 and id < total:
				mask[id] = 1
		return mask
	if v is PackedByteArray:
		for id_v in v:
			var id: int = id_v
			if id >= 0 and id < total:
				mask[id] = 1
		return mask
	return mask

static func _biome_array(v: Variant) -> Array:
	if v is Array:
		return v
	var out: Array = []
	if v is PackedStringArray:
		for s_v in v:
			out.append(String(s_v))
		return out
	return out

static func _chosen(chosen: Array, pos: Vector2i) -> bool:
	for c_v in chosen:
		var c: Vector2i = c_v
		if c == pos:
			return true
	return false

static func _in_comp(comp: PackedByteArray, n: int, pos: Vector2i) -> bool:
	return pos.x >= 0 and pos.y >= 0 and pos.x < n and pos.y < n and comp[pos.y * n + pos.x] == 1

static func _has_neighbor(mask: PackedByteArray, n: int, pos: Vector2i) -> bool:
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	for d: Vector2i in dirs:
		var p: Vector2i = pos + d
		if p.x >= 0 and p.y >= 0 and p.x < n and p.y < n and mask[p.y * n + p.x] == 1:
			return true
	return false

static func _first_free(best_mask: PackedByteArray, n: int, chosen: Array, y_start: int, y_step: int) -> Vector2i:
	var y: int = y_start
	while y >= 0 and y < n:
		for x: int in range(n):
			var pos := Vector2i(x, y)
			if not _chosen(chosen, pos) and _in_comp(best_mask, n, pos):
				return pos
		y += y_step
	return Vector2i(-1, -1)

static func _crossing_banks(idx: int, n: int, ocean: PackedByteArray, lake: PackedByteArray, river: PackedByteArray) -> Array[int]:
	var x: int = idx % n
	var y: int = idx / n
	var pairs: Array = []
	if x > 0 and x < n - 1:
		pairs.append([idx - 1, idx + 1])
	if y > 0 and y < n - 1:
		pairs.append([idx - n, idx + n])
	for pair: Array in pairs:
		var a: int = pair[0]
		var b: int = pair[1]
		if ocean[a] == 0 and lake[a] == 0 and river[a] == 0 and ocean[b] == 0 and lake[b] == 0 and river[b] == 0:
			return [a, b]
	return []

static func _full_result(n: int, cell_size: float, passable: PackedByteArray, cost: PackedFloat32Array, landmarks: Dictionary, bridges: Array[Vector2i], max_walk: float, flow_arr: PackedVector2Array = PackedVector2Array(), river_surface_arr: PackedFloat32Array = PackedFloat32Array(), river_arr: PackedByteArray = PackedByteArray(), heights_arr: PackedFloat32Array = PackedFloat32Array(), outlets_arr: Array = []) -> Dictionary:
	return {"size": n, "cell_size": cell_size, "passable": passable, "cost": cost, "landmarks": landmarks, "bridges": bridges, "max_walk_distance_m": max_walk, "flow": flow_arr, "river_surface": river_surface_arr, "river_mask": river_arr, "heights": heights_arr, "lake_outlets": outlets_arr}

static func _carve_lake_outlets(waterways: Dictionary, n: int, heights_in: PackedFloat32Array, ocean: PackedByteArray, lake: PackedByteArray, river_in: PackedByteArray, main_river_mask: PackedByteArray) -> Dictionary:
	var total: int = n * n
	var heights_out: PackedFloat32Array = heights_in.duplicate()
	var river_out: PackedByteArray = river_in.duplicate()
	var surface_out: PackedFloat32Array = _floats(waterways.get("river_surface", PackedFloat32Array()))
	if surface_out.size() != total:
		var fixed_surface: PackedFloat32Array = PackedFloat32Array()
		fixed_surface.resize(total)
		for i: int in range(mini(surface_out.size(), total)):
			fixed_surface[i] = surface_out[i]
		surface_out = fixed_surface
	else:
		surface_out = surface_out.duplicate()
	var flow_out: PackedVector2Array = PackedVector2Array()
	var flow_in: Variant = waterways.get("flow", PackedVector2Array())
	if flow_in is PackedVector2Array and (flow_in as PackedVector2Array).size() == total:
		flow_out = (flow_in as PackedVector2Array).duplicate()
	else:
		flow_out.resize(total)
	var outlet_mask: PackedByteArray = PackedByteArray()
	outlet_mask.resize(total)
	var outlets: Array = []
	if n <= 0 or heights_in.size() != total or ocean.size() != total or lake.size() != total or river_in.size() != total or main_river_mask.size() != total:
		waterways["river_mask"] = river_out
		waterways["heights"] = heights_out
		waterways["river_surface"] = surface_out
		waterways["flow"] = flow_out
		return {"river_mask": river_out, "heights": heights_out, "river_surface": surface_out, "flow": flow_out, "outlet_mask": outlet_mask, "outlets": outlets}
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	var seen_lake: PackedByteArray = PackedByteArray()
	seen_lake.resize(total)
	for start_id: int in range(total):
		if lake[start_id] != 1 or seen_lake[start_id] == 1:
			continue
		var comp: Array[int] = []
		var stack: Array[int] = [start_id]
		seen_lake[start_id] = 1
		while stack.size() > 0:
			var cur_id: int = stack.pop_back()
			comp.append(cur_id)
			var cx0: int = cur_id % n
			var cy0: int = cur_id / n
			for d0: Vector2i in dirs:
				var nx0: int = cx0 + d0.x
				var ny0: int = cy0 + d0.y
				if nx0 < 0 or ny0 < 0 or nx0 >= n or ny0 >= n:
					continue
				var nid0: int = ny0 * n + nx0
				if lake[nid0] == 1 and seen_lake[nid0] == 0:
					seen_lake[nid0] = 1
					stack.append(nid0)
		var visit_ex: PackedByteArray = PackedByteArray()
		visit_ex.resize(total)
		var parent_ex: PackedInt32Array = PackedInt32Array()
		parent_ex.resize(total)
		parent_ex.fill(-2)
		var queue_ex: Array[int] = []
		for cid_ex: int in comp:
			visit_ex[cid_ex] = 1
			queue_ex.append(cid_ex)
		var found_target: int = -1
		var last_ex: int = -1
		var head_ex: int = 0
		while head_ex < queue_ex.size() and found_target < 0:
			var cur_ex: int = queue_ex[head_ex]
			head_ex += 1
			var ex_x: int = cur_ex % n
			var ex_y: int = cur_ex / n
			for d_ex: Vector2i in dirs:
				var nx_ex: int = ex_x + d_ex.x
				var ny_ex: int = ex_y + d_ex.y
				if nx_ex < 0 or ny_ex < 0 or nx_ex >= n or ny_ex >= n:
					continue
				var nid_ex: int = ny_ex * n + nx_ex
				if main_river_mask[nid_ex] == 1 or ocean[nid_ex] == 1:
					found_target = nid_ex
					last_ex = cur_ex
					break
				if river_out[nid_ex] == 1 and visit_ex[nid_ex] == 0:
					visit_ex[nid_ex] = 1
					parent_ex[nid_ex] = cur_ex
					queue_ex.append(nid_ex)
		if found_target >= 0:
			if last_ex >= 0 and lake[last_ex] == 0:
				var rev_ex: Array[int] = []
				var cur_rev: int = last_ex
				while cur_rev >= 0 and lake[cur_rev] == 0:
					if river_out[cur_rev] == 1 and main_river_mask[cur_rev] == 0:
						rev_ex.append(cur_rev)
					cur_rev = parent_ex[cur_rev]
				rev_ex.reverse()
				if rev_ex.size() > 0:
					var path_ex: PackedInt32Array = PackedInt32Array()
					for pid_ex: int in rev_ex:
						outlet_mask[pid_ex] = 1
						path_ex.append(pid_ex)
					var first_ex: int = rev_ex[0]
					var lake_surface_ex: float = 0.0
					var fx: int = first_ex % n
					var fy: int = first_ex / n
					for d_lake: Vector2i in dirs:
						var lx: int = fx + d_lake.x
						var ly: int = fy + d_lake.y
						if lx < 0 or ly < 0 or lx >= n or ly >= n:
							continue
						var nid_lake: int = ly * n + lx
						if lake[nid_lake] == 1:
							lake_surface_ex = float(surface_out[nid_lake])
							break
					var target_surface_ex: float = 0.0 if ocean[found_target] == 1 else float(surface_out[found_target])
					outlets.append({"path": path_ex, "target": found_target, "lake_surface": lake_surface_ex, "target_surface": target_surface_ex})
			continue
		var boundary: int = -1
		var boundary_h: float = INF
		for cid2: int in comp:
			var bx2: int = cid2 % n
			var by2: int = cid2 / n
			for d2: Vector2i in dirs:
				var nx2: int = bx2 + d2.x
				var ny2: int = by2 + d2.y
				if nx2 < 0 or ny2 < 0 or nx2 >= n or ny2 >= n:
					continue
				var nid2: int = ny2 * n + nx2
				if lake[nid2] != 0 or ocean[nid2] == 1 or main_river_mask[nid2] == 1 or river_out[nid2] == 1:
					continue
				var bh: float = heights_out[nid2]
				if bh < boundary_h or (bh == boundary_h and (boundary < 0 or nid2 < boundary)):
					boundary = nid2
					boundary_h = bh
		if boundary < 0:
			continue
		var lake_surface: float = 0.0
		var lake_nb: int = -1
		var bx: int = boundary % n
		var by: int = boundary / n
		for d3: Vector2i in dirs:
			var nx3: int = bx + d3.x
			var ny3: int = by + d3.y
			if nx3 < 0 or ny3 < 0 or nx3 >= n or ny3 >= n:
				continue
			var nid3: int = ny3 * n + nx3
			if lake[nid3] == 1 and (lake_nb < 0 or nid3 < lake_nb):
				lake_nb = nid3
				lake_surface = float(surface_out[nid3])
		var parent: PackedInt32Array = PackedInt32Array()
		parent.resize(total)
		parent.fill(-2)
		var visited: PackedByteArray = PackedByteArray()
		visited.resize(total)
		var queue: Array[int] = [boundary]
		visited[boundary] = 1
		parent[boundary] = -1
		var head: int = 0
		var target: int = -1
		var last: int = -1
		while head < queue.size() and target < 0:
			var cur: int = queue[head]
			head += 1
			var cx: int = cur % n
			var cy: int = cur / n
			for d4: Vector2i in dirs:
				var tx: int = cx + d4.x
				var ty: int = cy + d4.y
				if tx < 0 or ty < 0 or tx >= n or ty >= n:
					continue
				var tnid: int = ty * n + tx
				if main_river_mask[tnid] == 1 or ocean[tnid] == 1:
					target = tnid
					last = cur
					break
			if target >= 0:
				break
			for d5: Vector2i in dirs:
				var mx: int = cx + d5.x
				var my: int = cy + d5.y
				if mx < 0 or my < 0 or mx >= n or my >= n:
					continue
				var mnid: int = my * n + mx
				if visited[mnid] == 1 or lake[mnid] == 1 or ocean[mnid] == 1 or main_river_mask[mnid] == 1 or river_out[mnid] == 1:
					continue
				if heights_out[mnid] < heights_out[cur]:
					visited[mnid] = 1
					parent[mnid] = cur
					queue.append(mnid)
		if target < 0:
			continue
		var rev: Array[int] = []
		var cur_path: int = last
		while cur_path >= 0:
			rev.append(cur_path)
			cur_path = parent[cur_path]
		rev.reverse()
		if rev.size() == 0:
			continue
		var target_surface: float = 0.0 if ocean[target] == 1 else float(surface_out[target])
		var steps: int = rev.size() + 1
		if lake_surface - target_surface < float(steps) * 0.01:
			continue
		var path: PackedInt32Array = PackedInt32Array()
		for i: int in range(rev.size()):
			var pid: int = rev[i]
			path.append(pid)
			var nxt: int = rev[i + 1] if i + 1 < rev.size() else target
			var surf: float = lake_surface + (target_surface - lake_surface) * float(i + 1) / float(steps)
			surface_out[pid] = surf
			heights_out[pid] = surf - 0.4
			river_out[pid] = 1
			outlet_mask[pid] = 1
			flow_out[pid] = Vector2(float(nxt % n - pid % n), float(nxt / n - pid / n))
		outlets.append({"path": path, "target": target, "lake_surface": lake_surface, "target_surface": target_surface})
	waterways["river_mask"] = river_out
	waterways["heights"] = heights_out
	waterways["river_surface"] = surface_out
	waterways["flow"] = flow_out
	return {"river_mask": river_out, "heights": heights_out, "river_surface": surface_out, "flow": flow_out, "outlet_mask": outlet_mask, "outlets": outlets}

static func generate(waterways: Dictionary, biomes: Dictionary, seed_value: int = 0) -> Dictionary:
	var _seed_value: int = seed_value
	var w_keys: Array[String] = ["size", "cell_size", "heights", "ocean_mask", "coast_mask", "lake_mask", "river_mask", "wetland_mask", "main_river"]
	for k: String in w_keys:
		if not waterways.has(k):
			return {}
	if not biomes.has("biomes") or not biomes.has("slope"):
		return {}
	var n: int = int(waterways.get("size", 0))
	if n <= 0:
		return {}
	var cell_size: float = float(waterways.get("cell_size", 16.0))
	var total: int = n * n
	var heights: PackedFloat32Array = _floats(waterways.get("heights"))
	var ocean: PackedByteArray = _bytes(waterways.get("ocean_mask"))
	var coast: PackedByteArray = _bytes(waterways.get("coast_mask"))
	var lake: PackedByteArray = _bytes(waterways.get("lake_mask"))
	var river: PackedByteArray = _bytes(waterways.get("river_mask"))
	var wetland: PackedByteArray = _bytes(waterways.get("wetland_mask"))
	var main_river: PackedByteArray = _main_river_mask(waterways.get("main_river"), total)
	var biome_arr: Array = _biome_array(biomes.get("biomes"))
	var slope: PackedFloat32Array = _floats(biomes.get("slope"))
	if heights.size() != total or ocean.size() != total or coast.size() != total or lake.size() != total or river.size() != total or wetland.size() != total or main_river.size() != total or biome_arr.size() != total or slope.size() != total:
		return {}
	var carved: Dictionary = _carve_lake_outlets(waterways, n, heights, ocean, lake, river, main_river)
	heights = carved["heights"]
	river = carved["river_mask"]
	var outlet_mask: PackedByteArray = carved["outlet_mask"]
	var outlet_flow: PackedVector2Array = carved["flow"]
	var outlet_surface: PackedFloat32Array = carved["river_surface"]
	var lake_outlets: Array = carved["outlets"]
	var passable := PackedByteArray()
	passable.resize(total)
	var cost := PackedFloat32Array()
	cost.resize(total)
	for i: int in range(total):
		passable[i] = 0 if ocean[i] == 1 or lake[i] == 1 or river[i] == 1 or slope[i] > 0.85 else 1
		var c: float = 1.0 + slope[i] * 1.5
		if wetland[i] == 1:
			c += 1.0
		if c <= 0.0 or not is_finite(c):
			c = 1.0
		cost[i] = c
	var candidates: Array[int] = []
	for i: int in range(total):
		if main_river[i] == 1 and ocean[i] == 0 and lake[i] == 0:
			candidates.append(i)
	if candidates.size() < 2:
		candidates.clear()
		for i: int in range(total):
			if river[i] == 1 and ocean[i] == 0 and lake[i] == 0:
				candidates.append(i)
	if candidates.size() < 2:
		candidates.clear()
		for i: int in range(total):
			if ocean[i] == 0 and lake[i] == 0 and passable[i] == 1:
				candidates.append(i)
	var empty_bridges: Array[Vector2i] = []
	if candidates.size() < 2:
		return _full_result(n, cell_size, passable, cost, {}, empty_bridges, 0.0, outlet_flow, outlet_surface, river, heights, lake_outlets)
	# 다리는 물길이 곧게 지나는 칸에 놓아 마주 보는 양쪽 강안을 잇는다.
	var crossings: Array[int] = []
	var banks: Dictionary = {}
	for idx: int in candidates:
		if river[idx] != 1:
			continue
		if outlet_mask[idx] == 1:
			continue
		var side: Array[int] = _crossing_banks(idx, n, ocean, lake, river)
		if side.size() == 2:
			crossings.append(idx)
			banks[idx] = side
	# 협곡이나 비탈에 다리를 걸면 한쪽 끝이 벼랑 아래로 꺼진다. 양쪽 둑이 고르고 물에서 높지 않은 곳만 남긴다
	var level: Array[int] = []
	for idx: int in crossings:
		var bank_a: float = heights[int(banks[idx][0])]
		var bank_b: float = heights[int(banks[idx][1])]
		if absf(bank_a - bank_b) <= LEVEL_BANKS_M and maxf(bank_a, bank_b) - heights[idx] <= LOW_BANK_M:
			level.append(idx)
	if level.size() >= 2:
		crossings = level
	var picked: Array[int] = []
	if crossings.size() >= 2:
		picked = [crossings[crossings.size() / 4], crossings[crossings.size() * 3 / 4]]
		var middle: int = crossings[crossings.size() / 2]
		var apart: bool = not picked.has(middle)
		for other: int in picked:
			if Vector2(middle % n - other % n, middle / n - other / n).length() * cell_size < BRIDGE_GAP_M:
				apart = false
		if apart:
			picked.append(middle)
	else:
		picked = crossings.duplicate()
		for idx: int in candidates:
			if picked.size() >= 2:
				break
			if outlet_mask[idx] == 1:
				continue
			if not picked.has(idx):
				picked.append(idx)
	var bridges: Array[Vector2i] = []
	for idx: int in picked:
		passable[idx] = 1
		cost[idx] = 1.2
		bridges.append(Vector2i(idx % n, idx / n))
		if banks.has(idx):
			for j: int in banks[idx]:
				passable[j] = 1
			continue
		for d: Vector2i in [Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0)]:
			var nx: int = idx % n + d.x
			var ny: int = idx / n + d.y
			if nx >= 0 and ny >= 0 and nx < n and ny < n:
				var j: int = ny * n + nx
				if ocean[j] == 0 and lake[j] == 0 and river[j] == 0 and slope[j] <= 0.85:
					passable[j] = 1
	var visited := PackedByteArray()
	visited.resize(total)
	var best_mask := PackedByteArray()
	best_mask.resize(total)
	var best_size: int = 0
	for start: int in range(total):
		if passable[start] == 0 or visited[start] == 1:
			continue
		var stack: Array[int] = [start]
		var cur: Array[int] = []
		visited[start] = 1
		while stack.size() > 0:
			var cur_i: int = stack.pop_back()
			cur.append(cur_i)
			var cx: int = cur_i % n
			var cy: int = cur_i / n
			var nb_list: Array[Vector2i] = [Vector2i(cx + 1, cy), Vector2i(cx - 1, cy), Vector2i(cx, cy + 1), Vector2i(cx, cy - 1)]
			for nb_v: Vector2i in nb_list:
				if nb_v.x < 0 or nb_v.y < 0 or nb_v.x >= n or nb_v.y >= n:
					continue
				var j: int = nb_v.y * n + nb_v.x
				if passable[j] == 1 and visited[j] == 0:
					visited[j] = 1
					stack.append(j)
		if cur.size() > best_size:
			best_size = cur.size()
			best_mask.fill(0)
			for ci_v in cur:
				var ci: int = ci_v
				best_mask[ci] = 1
	if best_size < 6:
		return _full_result(n, cell_size, passable, cost, {}, bridges, 0.0, outlet_flow, outlet_surface, river, heights, lake_outlets)
	var chosen: Array = []
	var settlement := Vector2i(-1, -1)
	for y: int in range(n - 1, -1, -1):
		for x: int in range(n):
			var pos := Vector2i(x, y)
			if not _in_comp(best_mask, n, pos) or heights[y * n + x] < 2.2:
				continue
			var wres: Dictionary = Water.water_at_cell(y * n + x, 180, {}, waterways)
			if String(wres.get("kind", "")) == "DRY":
				settlement = pos
				break
		if settlement.x >= 0:
			break
	if settlement.x < 0:
		settlement = _first_free(best_mask, n, chosen, n - 1, -1)
	chosen.append(settlement)
	var lookout: Vector2i = Vector2i(-1, -1)
	var thresholds: Array[float] = [22.0, 12.0, -1000000.0]
	for threshold_v: float in thresholds:
		var threshold: float = threshold_v
		var best_score: float = -1.0e30
		var best_pos: Vector2i = Vector2i(-1, -1)
		for y: int in range(n):
			for x: int in range(n):
				var pos: Vector2i = Vector2i(x, y)
				if not _chosen(chosen, pos) and _in_comp(best_mask, n, pos) and heights[y * n + x] >= threshold:
					var ring_sum: float = 0.0
					var ring_count: int = 0
					for dy: int in range(-5, 6):
						for dx: int in range(-5, 6):
							var r: int = maxi(absi(dx), absi(dy))
							if r < 3 or r > 5:
								continue
							var nx: int = x + dx
							var ny: int = y + dy
							if nx < 0 or ny < 0 or nx >= n or ny >= n:
								continue
							ring_sum += heights[ny * n + nx]
							ring_count += 1
					if ring_count == 0:
						continue
					var score: float = heights[y * n + x] - (ring_sum / float(ring_count))
					if score > best_score:
						best_score = score
						best_pos = pos
		if best_pos.x >= 0:
			lookout = best_pos
			break
	if lookout.x < 0:
		lookout = _first_free(best_mask, n, chosen, 0, 1)
	chosen.append(lookout)
	var dock := Vector2i(-1, -1)
	for y: int in range(n - 1, -1, -1):
		for x: int in range(n):
			var pos := Vector2i(x, y)
			if not _chosen(chosen, pos) and _in_comp(best_mask, n, pos) and coast[y * n + x] == 1:
				dock = pos
				break
		if dock.x >= 0:
			break
	if dock.x < 0:
		for y: int in range(n - 1, -1, -1):
			for x: int in range(n):
				var pos := Vector2i(x, y)
				if not _chosen(chosen, pos) and _in_comp(best_mask, n, pos) and _has_neighbor(ocean, n, pos):
					dock = pos
					break
			if dock.x >= 0:
				break
	if dock.x < 0:
		dock = _first_free(best_mask, n, chosen, n - 1, -1)
	chosen.append(dock)
	var farmland := Vector2i(-1, -1)
	var best_dist: int = 1000000
	for y: int in range(n):
		for x: int in range(n):
			var pos := Vector2i(x, y)
			if _chosen(chosen, pos) or not _in_comp(best_mask, n, pos) or String(biome_arr[y * n + x]) != "MEADOW":
				continue
			var d: int = absi(x - settlement.x) + absi(y - settlement.y)
			if d < best_dist:
				best_dist = d
				farmland = pos
	if farmland.x < 0:
		farmland = _first_free(best_mask, n, chosen, 0, 1)
	chosen.append(farmland)
	var wetland_view := Vector2i(-1, -1)
	for y: int in range(n):
		for x: int in range(n):
			var pos := Vector2i(x, y)
			if not _chosen(chosen, pos) and _in_comp(best_mask, n, pos) and wetland[y * n + x] == 1:
				wetland_view = pos
				break
		if wetland_view.x >= 0:
			break
	if wetland_view.x < 0:
		for y: int in range(n):
			for x: int in range(n):
				var pos := Vector2i(x, y)
				if not _chosen(chosen, pos) and _in_comp(best_mask, n, pos) and _has_neighbor(wetland, n, pos):
					wetland_view = pos
					break
			if wetland_view.x >= 0:
				break
	if wetland_view.x < 0:
		wetland_view = _first_free(best_mask, n, chosen, 0, 1)
	chosen.append(wetland_view)
	var camp := Vector2i(-1, -1)
	var far_dist: int = -1
	for y: int in range(n):
		for x: int in range(n):
			var pos := Vector2i(x, y)
			if _chosen(chosen, pos) or not _in_comp(best_mask, n, pos) or heights[y * n + x] < 2.2 or slope[y * n + x] > 0.2:
				continue
			if String(Water.water_at_cell(y * n + x, 180, {}, waterways).get("kind", "")) != "DRY":
				continue
			var d: int = absi(x - settlement.x) + absi(y - settlement.y)
			if d > far_dist:
				far_dist = d
				camp = pos
	if camp.x < 0:
		far_dist = -1
		for y: int in range(n):
			for x: int in range(n):
				var pos := Vector2i(x, y)
				if _chosen(chosen, pos) or not _in_comp(best_mask, n, pos):
					continue
				var d: int = absi(x - settlement.x) + absi(y - settlement.y)
				if d > far_dist:
					far_dist = d
					camp = pos
	if camp.x < 0:
		camp = _first_free(best_mask, n, chosen, 0, 1)
	var landmarks := {"settlement": settlement, "dock": dock, "farmland": farmland, "lookout": lookout, "camp": camp, "wetland_view": wetland_view}
	var max_walk: float = 0.0
	var keys: Array = REQUIRED.duplicate()
	for i: int in range(keys.size()):
		for j: int in range(i + 1, keys.size()):
			var a: Vector2i = landmarks[keys[i]]
			var b: Vector2i = landmarks[keys[j]]
			var path: Array[Vector2i] = Pathfinder.find_path(a, b, passable, cost, n)
			if path.size() >= 2:
				max_walk = maxf(max_walk, float(path.size() - 1) * cell_size)
	return _full_result(n, cell_size, passable, cost, landmarks, bridges, max_walk, outlet_flow, outlet_surface, river, heights, lake_outlets)

