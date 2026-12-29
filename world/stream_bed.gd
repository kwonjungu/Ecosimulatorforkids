# file: world/stream_bed.gd
extends RefCounted


func apply(waterways: Dictionary, seed_value: int) -> Dictionary:
	if waterways.is_empty():
		return {"ok": false}
	var required: Array[String] = ["size", "cell_size", "heights", "ocean_mask", "coast_mask", "lake_mask", "river_mask", "wetland_mask", "river_surface", "flow", "main_river", "river_length_m", "lakes"]
	for key: String in required:
		if not waterways.has(key):
			return {"ok": false}
	if not _is_integral_number(waterways["size"]):
		return {"ok": false}
	var n: int = int(waterways["size"])
	if n < 4:
		return {"ok": false}
	if not _is_finite_number(waterways["cell_size"]) or float(waterways["cell_size"]) <= 0.0:
		return {"ok": false}
	if not _is_finite_number(waterways["river_length_m"]):
		return {"ok": false}
	if not (waterways["heights"] is PackedFloat32Array):
		return {"ok": false}
	if not (waterways["river_surface"] is PackedFloat32Array):
		return {"ok": false}
	if not (waterways["ocean_mask"] is PackedByteArray):
		return {"ok": false}
	if not (waterways["coast_mask"] is PackedByteArray):
		return {"ok": false}
	if not (waterways["lake_mask"] is PackedByteArray):
		return {"ok": false}
	if not (waterways["river_mask"] is PackedByteArray):
		return {"ok": false}
	if not (waterways["wetland_mask"] is PackedByteArray):
		return {"ok": false}
	if not (waterways["flow"] is PackedVector2Array):
		return {"ok": false}
	if not (waterways["main_river"] is PackedInt32Array):
		return {"ok": false}
	if not (waterways["lakes"] is Array):
		return {"ok": false}
	var total: int = n * n
	var heights_in: PackedFloat32Array = waterways["heights"]
	var surface_in: PackedFloat32Array = waterways["river_surface"]
	var ocean_in: PackedByteArray = waterways["ocean_mask"]
	var coast_in: PackedByteArray = waterways["coast_mask"]
	var lake_in: PackedByteArray = waterways["lake_mask"]
	var river_in: PackedByteArray = waterways["river_mask"]
	var wetland_in: PackedByteArray = waterways["wetland_mask"]
	var flow_in: PackedVector2Array = waterways["flow"]
	var main_river: PackedInt32Array = waterways["main_river"]
	if heights_in.size() != total or surface_in.size() != total or ocean_in.size() != total or coast_in.size() != total or lake_in.size() != total or river_in.size() != total or wetland_in.size() != total or flow_in.size() != total:
		return {"ok": false}
	for i: int in range(total):
		if not is_finite(heights_in[i]) or not is_finite(surface_in[i]):
			return {"ok": false}
	for id: int in main_river:
		if id < 0 or id >= total:
			return {"ok": false}
	var snapshot: PackedFloat32Array = heights_in.duplicate()
	var h_work: PackedFloat32Array = heights_in.duplicate()
	var surf_work: PackedFloat32Array = surface_in.duplicate()
	var mask_work: PackedByteArray = river_in.duplicate()
	var flow_work: PackedVector2Array = flow_in.duplicate()
	var trib_mask: PackedByteArray = PackedByteArray()
	trib_mask.resize(total)
	var used: PackedByteArray = PackedByteArray()
	used.resize(total)
	var tributaries: Array = []
	var ml: int = main_river.size()
	if ml >= 5:
		var offset: int = absi(seed_value) % 3
		var idx1: int = clampi(ml / 3 + offset, 1, ml - 3)
		var idx2: int = clampi(2 * ml / 3 + offset, idx1 + 1, ml - 2)
		var confluences: PackedInt32Array = PackedInt32Array([main_river[idx1], main_river[idx2]])
		for conf: int in confluences:
			var path: PackedInt32Array = _build_path(conf, snapshot, ocean_in, coast_in, lake_in, river_in, wetland_in, used, n)
			if path.is_empty():
				continue
			var conf_surf: float = surface_in[conf]
			var surfs: PackedFloat32Array = _trib_surfaces(path, conf_surf, snapshot)
			path = path.slice(0, surfs.size())
			if path.is_empty():
				continue
			for i: int in range(path.size()):
				var cell: int = path[i]
				var surf: float = surfs[i]
				surf_work[cell] = surf
				h_work[cell] = surf - 1.0
				mask_work[cell] = 1
				trib_mask[cell] = 1
				var next_cell: int = conf if i == 0 else path[i - 1]
				var cx: int = cell % n
				var cy: int = cell / n
				var nx: int = next_cell % n
				var ny: int = next_cell / n
				flow_work[cell] = Vector2(float(nx - cx), float(ny - cy))
			var entry: Dictionary = {"id": tributaries.size(), "cells": path.duplicate(), "confluence": conf, "confluence_surface_y": float(conf_surf)}
			tributaries.append(entry)
	var lakes: Array = waterways["lakes"]
	for lake_entry: Variant in lakes:
		if not (lake_entry is Dictionary):
			continue
		var lake: Dictionary = lake_entry
		if not lake.has("cells") or not lake.has("surface_y"):
			continue
		if not (lake["cells"] is PackedInt32Array):
			continue
		if not _is_finite_number(lake["surface_y"]):
			continue
		var lake_cells: PackedInt32Array = lake["cells"]
		var surf_y: float = float(lake["surface_y"])
		_dig_lake(lake_cells, surf_y, h_work, n)
	waterways["heights"] = h_work
	waterways["river_surface"] = surf_work
	waterways["river_mask"] = mask_work
	waterways["flow"] = flow_work
	waterways["tributary_mask"] = trib_mask
	waterways["tributaries"] = tributaries
	var count: int = 0
	for b: int in trib_mask:
		if b == 1:
			count += 1
	waterways["tributary_cell_count"] = count
	return waterways

func _build_path(conf: int, snapshot: PackedFloat32Array, ocean: PackedByteArray, coast: PackedByteArray, lake: PackedByteArray, river: PackedByteArray, wetland: PackedByteArray, used: PackedByteArray, n: int) -> PackedInt32Array:
	var path: PackedInt32Array = PackedInt32Array()
	var cur: int = conf
	var cur_h: float = snapshot[cur]
	var dxs: PackedInt32Array = PackedInt32Array([-1, 1, 0, 0])
	var dys: PackedInt32Array = PackedInt32Array([0, 0, -1, 1])
	for _step: int in range(8):
		var best: int = -1
		var best_h: float = -1.0e30
		var cx: int = cur % n
		var cy: int = cur / n
		for k: int in range(4):
			var nx: int = cx + dxs[k]
			var ny: int = cy + dys[k]
			if nx < 0 or nx >= n or ny < 0 or ny >= n:
				continue
			var cand: int = ny * n + nx
			if snapshot[cand] <= cur_h + 0.001 or snapshot[cand] <= 0.0:
				continue
			if ocean[cand] != 0 or coast[cand] != 0 or lake[cand] != 0 or river[cand] != 0 or wetland[cand] != 0 or used[cand] != 0:
				continue
			if snapshot[cand] > best_h or (snapshot[cand] == best_h and (best == -1 or cand < best)):
				best = cand
				best_h = snapshot[cand]
		if best == -1:
			break
		path.append(best)
		used[best] = 1
		cur = best
		cur_h = snapshot[best]
	return path


func _dig_lake(lake_cells: PackedInt32Array, surf_y: float, h_work: PackedFloat32Array, n: int) -> void:
	var total: int = n * n
	var in_set: PackedByteArray = PackedByteArray()
	in_set.resize(total)
	var valid: PackedInt32Array = PackedInt32Array()
	for id: int in lake_cells:
		if id >= 0 and id < total and in_set[id] == 0:
			in_set[id] = 1
			valid.append(id)
	if valid.is_empty():
		return
	var dist: PackedInt32Array = PackedInt32Array()
	dist.resize(total)
	var queue: PackedInt32Array = PackedInt32Array()
	var dxs: PackedInt32Array = PackedInt32Array([-1, 1, 0, 0])
	var dys: PackedInt32Array = PackedInt32Array([0, 0, -1, 1])
	for id: int in valid:
		var x: int = id % n
		var y: int = id / n
		var edge: bool = false
		for k: int in range(4):
			var nx: int = x + dxs[k]
			var ny: int = y + dys[k]
			if nx < 0 or nx >= n or ny < 0 or ny >= n or in_set[ny * n + nx] == 0:
				edge = true
				break
		if edge:
			dist[id] = 1
			queue.append(id)
	if queue.is_empty():
		for id: int in valid:
			dist[id] = 1
	else:
		var head: int = 0
		while head < queue.size():
			var cur: int = queue[head]
			head += 1
			var cx: int = cur % n
			var cy: int = cur / n
			for k: int in range(4):
				var nx: int = cx + dxs[k]
				var ny: int = cy + dys[k]
				if nx < 0 or nx >= n or ny < 0 or ny >= n:
					continue
				var nid: int = ny * n + nx
				if in_set[nid] == 1 and dist[nid] == 0:
					dist[nid] = dist[cur] + 1
					queue.append(nid)
	for id: int in valid:
		var depth: float = minf(1.0 + 0.30 * float(dist[id] - 1), 2.2)
		h_work[id] = surf_y - depth


func _is_finite_number(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	if typeof(v) == TYPE_FLOAT:
		return is_finite(float(v))
	return false


func _is_integral_number(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	if typeof(v) == TYPE_FLOAT and is_finite(float(v)):
		return float(v) == floorf(float(v))
	return false

func _trib_surfaces(path: PackedInt32Array, conf_surf: float, snapshot: PackedFloat32Array) -> PackedFloat32Array:
	var result: PackedFloat32Array = PackedFloat32Array()
	var prev: float = conf_surf
	for cell: int in path:
		var surf: float = minf(prev + 1.0, maxf(prev + 0.25, snapshot[cell] - 0.5))
		if snapshot[cell] - surf > 2.5:
			break
		result.append(surf)
		prev = surf
	return result
