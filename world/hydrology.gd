# file: world/hydrology.gd
extends RefCounted

const DEFAULT_CELL_SIZE := 16.0

func _finite(v: float) -> bool:
	return v == v and v != INF and v != -INF

func _neigh(id: int, n: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var x := id % n
	var y := id / n
	if x > 0:
		out.append(id - 1)
	if x + 1 < n:
		out.append(id + 1)
	if y > 0:
		out.append(id - n)
	if y + 1 < n:
		out.append(id + n)
	return out

func build_waterways(heights: PackedFloat32Array, seed_value: int, cell_size: float = 16.0) -> Dictionary:
	if heights.is_empty() or not _finite(cell_size) or cell_size <= 0.0:
		return {}
	var total := heights.size()
	var n := int(round(sqrt(float(total))))
	if n < 16 or n * n != total:
		return {}
	for i in range(total):
		if not _finite(heights[i]):
			return {}
	var corrected := heights.duplicate()
	var ocean_mask := PackedByteArray()
	ocean_mask.resize(total)
	var queue := PackedInt32Array()
	for i in range(total):
		var x := i % n
		var y := i / n
		if (x == 0 or x == n - 1 or y == 0 or y == n - 1) and heights[i] <= 0.0:
			ocean_mask[i] = 1
			queue.append(i)
	var qh := 0
	while qh < queue.size():
		var cur := queue[qh]
		qh += 1
		for nb in _neigh(cur, n):
			if ocean_mask[nb] == 0 and heights[nb] <= 0.0:
				ocean_mask[nb] = 1
				queue.append(nb)
	var ocean_count := 0
	for i in range(total):
		if ocean_mask[i] == 1:
			ocean_count += 1
	if ocean_count == 0 or ocean_count == total:
		return {}
	var coast_mask := PackedByteArray()
	coast_mask.resize(total)
	var coast_count := 0
	for i in range(total):
		if ocean_mask[i] != 0:
			continue
		for nb in _neigh(i, n):
			if ocean_mask[nb] == 1:
				coast_mask[i] = 1
				coast_count += 1
				break
	if coast_count == 0:
		return {}
	var dist_ocean := PackedInt32Array()
	dist_ocean.resize(total)
	var parent_ocean := PackedInt32Array()
	parent_ocean.resize(total)
	for i in range(total):
		dist_ocean[i] = -1
		parent_ocean[i] = -1
	var bfs := PackedInt32Array()
	for i in range(total):
		if ocean_mask[i] == 1:
			dist_ocean[i] = 0
			bfs.append(i)
	var bh := 0
	while bh < bfs.size():
		var cur := bfs[bh]
		bh += 1
		for nb in _neigh(cur, n):
			if dist_ocean[nb] == -1:
				dist_ocean[nb] = dist_ocean[cur] + 1
				parent_ocean[nb] = cur
				bfs.append(nb)
	var source_id := -1
	var best_dist := -1
	var best_h := -INF
	for i in range(total):
		if ocean_mask[i] != 0 or coast_mask[i] != 0:
			continue
		if dist_ocean[i] > best_dist or (dist_ocean[i] == best_dist and heights[i] > best_h):
			best_dist = dist_ocean[i]
			best_h = heights[i]
			source_id = i
	if source_id == -1:
		for i in range(total):
			if ocean_mask[i] != 0:
				continue
			if dist_ocean[i] > best_dist or (dist_ocean[i] == best_dist and heights[i] > best_h):
				best_dist = dist_ocean[i]
				best_h = heights[i]
				source_id = i
	if source_id == -1:
		return {}
	var main_river := PackedInt32Array()
	var cur := source_id
	while true:
		main_river.append(cur)
		if ocean_mask[cur] == 1:
			break
		cur = parent_ocean[cur]
		if cur == -1:
			return {}
	if main_river.size() < 2:
		return {}
	var river_surface := PackedFloat32Array()
	river_surface.resize(total)
	var prev_surface := 0.0
	for k in range(main_river.size()):
		var id := main_river[k]
		if k == main_river.size() - 1:
			river_surface[id] = 0.0
		else:
			var s := heights[id]
			if k == 0:
				if s < 0.0:
					s = 0.0
			else:
				if s > prev_surface - 0.01:
					s = prev_surface - 0.01
				if s < 0.0:
					s = 0.0
			river_surface[id] = s
			prev_surface = s
			corrected[id] = s - 1.0
	var river_mask := PackedByteArray()
	river_mask.resize(total)
	for k in range(main_river.size() - 1):
		river_mask[main_river[k]] = 1
	var lake_mask := PackedByteArray()
	lake_mask.resize(total)
	var lakes: Array[Dictionary] = []
	var candidates: Array = []
	for i in range(total):
		if ocean_mask[i] == 0 and coast_mask[i] == 0 and river_mask[i] == 0 and dist_ocean[i] >= 2:
			candidates.append(i)
	candidates.sort_custom(func(a: int, b: int) -> bool:
		if heights[a] != heights[b]:
			return heights[a] < heights[b]
		return a < b
	)
	var target_lakes := 1 + ((seed_value & 0x7fffffff) % 2)
	var made := 0
	for ci in range(candidates.size()):
		if made >= target_lakes:
			break
		var seed_id := int(candidates[ci])
		if lake_mask[seed_id] == 1:
			continue
		var threshold := heights[seed_id] + 2.0
		var blob := PackedInt32Array()
		var seen := PackedByteArray()
		seen.resize(total)
		var bq := PackedInt32Array()
		bq.append(seed_id)
		seen[seed_id] = 1
		var bhi := 0
		while bhi < bq.size() and blob.size() < 30:
			var c := bq[bhi]
			bhi += 1
			blob.append(c)
			for nb in _neigh(c, n):
				if seen[nb] == 1 or ocean_mask[nb] != 0 or coast_mask[nb] != 0 or river_mask[nb] != 0 or lake_mask[nb] != 0 or (heights[nb] < heights[seed_id] and heights[nb] <= 0.85):
					continue
				if heights[nb] > threshold:
					continue
				seen[nb] = 1
				bq.append(nb)
		if blob.size() >= 2:
			var surf := -INF
			var sum_x := 0
			var sum_y := 0
			for bid in blob:
				lake_mask[bid] = 1
				if heights[bid] > surf:
					surf = heights[bid]
				sum_x += bid % n
				sum_y += bid / n
			surf += 0.5
			for bid in blob:
				river_surface[bid] = surf
				corrected[bid] = surf - 1.0
			lakes.append({"id": made, "cells": blob, "center": Vector2i(sum_x / blob.size(), sum_y / blob.size()), "surface_y": surf})
			made += 1
	if lakes.is_empty():
		var fallback_id := -1
		var f_dist := -1
		var f_h := INF
		for i in range(total):
			if ocean_mask[i] != 0 or coast_mask[i] != 0 or river_mask[i] != 0:
				continue
			if dist_ocean[i] > f_dist or (dist_ocean[i] == f_dist and heights[i] < f_h):
				f_dist = dist_ocean[i]
				f_h = heights[i]
				fallback_id = i
		if fallback_id != -1:
			var surf := heights[fallback_id] + 0.5
			lake_mask[fallback_id] = 1
			river_surface[fallback_id] = surf
			corrected[fallback_id] = surf - 1.0
			var blob := PackedInt32Array()
			blob.append(fallback_id)
			lakes.append({"id": 0, "cells": blob, "center": Vector2i(fallback_id % n, fallback_id / n), "surface_y": surf})
	if lakes.is_empty():
		return {}
	var wetland_mask := PackedByteArray()
	wetland_mask.resize(total)
	var non_ocean_count := total - ocean_count
	var mouth := main_river[main_river.size() - 1]
	var mx := mouth % n
	var my := mouth / n
	var wet_target := maxi(1, int(round(0.02 * float(non_ocean_count))))
	var wet_candidate_mask := PackedByteArray()
	wet_candidate_mask.resize(total)
	for i in range(total):
		if ocean_mask[i] != 0 or lake_mask[i] != 0 or river_mask[i] != 0:
			continue
		if abs((i % n) - mx) + abs((i / n) - my) > 24:
			continue
		wet_candidate_mask[i] = 1
	var wet_added := 0
	var wet_seed_id := -1
	for ridx in range(main_river.size() - 1, -1, -1):
		var wet_best_h := INF
		var wet_best_id := -1
		for nb in _neigh(main_river[ridx], n):
			if wet_candidate_mask[nb] == 1 and wetland_mask[nb] == 0 and (corrected[nb] < wet_best_h or (corrected[nb] == wet_best_h and nb < wet_best_id)):
				wet_best_h = corrected[nb]
				wet_best_id = nb
		if wet_best_id != -1:
			wet_seed_id = wet_best_id
			break
	if wet_seed_id != -1:
		wetland_mask[wet_seed_id] = 1
		if corrected[wet_seed_id] > 7.5:
			corrected[wet_seed_id] = 7.5
		elif corrected[wet_seed_id] <= 0.0:
			corrected[wet_seed_id] = 0.10
		wet_added += 1
	while wet_added < wet_target:
		var wet_pick_id := -1
		var wet_pick_h := INF
		for i in range(total):
			if wetland_mask[i] == 0:
				continue
			for nb in _neigh(i, n):
				if wet_candidate_mask[nb] == 1 and wetland_mask[nb] == 0 and (corrected[nb] < wet_pick_h or (corrected[nb] == wet_pick_h and nb < wet_pick_id)):
					wet_pick_h = corrected[nb]
					wet_pick_id = nb
		if wet_pick_id == -1:
			var wet_global_h := INF
			var wet_global_id := -1
			for i in range(total):
				if wet_candidate_mask[i] == 1 and wetland_mask[i] == 0 and (corrected[i] < wet_global_h or (corrected[i] == wet_global_h and i < wet_global_id)):
					wet_global_h = corrected[i]
					wet_global_id = i
			if wet_global_id == -1:
				break
			wet_pick_id = wet_global_id
		wetland_mask[wet_pick_id] = 1
		if corrected[wet_pick_id] > 7.5:
			corrected[wet_pick_id] = 7.5
		elif corrected[wet_pick_id] <= 0.0:
			corrected[wet_pick_id] = 0.10
		wet_added += 1
	for i in range(total):
		if wetland_mask[i] != 1:
			continue
		var wx := i % n
		var wy := i / n
		var is_edge := wx == 0 or wx == n - 1 or wy == 0 or wy == n - 1
		if not is_edge:
			for nb in _neigh(i, n):
				if wetland_mask[nb] == 0:
					is_edge = true
					break
		if is_edge:
			if corrected[i] > 7.5:
				corrected[i] = 7.5
		else:
			corrected[i] = 0.03 + float((i * 37 + 11) % 15) * 0.01
	var settled: Dictionary = _settle_river(main_river, corrected, river_surface, ocean_mask, lake_mask, river_mask, wetland_mask, n)
	corrected = settled["heights"]
	river_surface = settled["river_surface"]
	var intertidal_mask: PackedByteArray = PackedByteArray()
	intertidal_mask.resize(total)
	var intertidal_queue: PackedInt32Array = PackedInt32Array()
	for i: int in range(total):
		if ocean_mask[i] != 0 or lake_mask[i] != 0 or river_mask[i] != 0 or corrected[i] > 0.85:
			continue
		for nb: int in _neigh(i, n):
			if ocean_mask[nb] != 0:
				intertidal_mask[i] = 1
				intertidal_queue.append(i)
				break
	var intertidal_head: int = 0
	while intertidal_head < intertidal_queue.size():
		var intertidal_cur: int = intertidal_queue[intertidal_head]
		intertidal_head += 1
		for nb: int in _neigh(intertidal_cur, n):
			if intertidal_mask[nb] != 0:
				continue
			if ocean_mask[nb] != 0 or lake_mask[nb] != 0 or river_mask[nb] != 0 or corrected[nb] > 0.85:
				continue
			intertidal_mask[nb] = 1
			intertidal_queue.append(nb)
	var flow := PackedVector2Array()
	flow.resize(total)
	for k in range(main_river.size() - 1):
		var a := main_river[k]
		var b := main_river[k + 1]
		flow[a] = Vector2(float((b % n) - (a % n)), float((b / n) - (a / n)))
	var result := {}
	result["size"] = n
	result["cell_size"] = cell_size
	result["heights"] = corrected
	result["ocean_mask"] = ocean_mask
	result["coast_mask"] = coast_mask
	result["lake_mask"] = lake_mask
	result["river_mask"] = river_mask
	result["wetland_mask"] = wetland_mask
	result["intertidal_mask"] = intertidal_mask
	result["river_surface"] = river_surface
	result["flow"] = flow
	result["main_river"] = main_river
	result["river_length_m"] = float(maxi(0, main_river.size() - 1)) * cell_size
	result["lakes"] = lakes
	return result

func _settle_river(main_river: PackedInt32Array, heights: PackedFloat32Array, surface: PackedFloat32Array, ocean: PackedByteArray, lake: PackedByteArray, river: PackedByteArray, wetland: PackedByteArray, n: int) -> Dictionary:
	var h: PackedFloat32Array = heights.duplicate()
	var s: PackedFloat32Array = surface.duplicate()
	for k in range(main_river.size() - 2, -1, -1):
		var id: int = main_river[k]
		s[id] = minf(s[id], s[main_river[k + 1]] + 1.5)
		h[id] = s[id] - 1.0
	for k in range(main_river.size() - 1):
		var id: int = main_river[k]
		for nb: int in _neigh(id, n):
			if ocean[nb] != 0 or lake[nb] != 0 or river[nb] != 0 or wetland[nb] != 0:
				continue
			if h[nb] < s[id]:
				h[nb] = s[id] + 0.2
	return {"heights": h, "river_surface": s}