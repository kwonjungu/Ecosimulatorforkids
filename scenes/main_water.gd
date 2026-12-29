# file: scenes/main_water.gd
# move_out.py가 원래 함수를 글자 그대로 옮겼다. host는 부른 장면이다.
extends RefCounted




func _water_distance_m(host: Variant, xz: Vector2, biome: String) -> float:
	var coastal_default: bool = biome == "OCEAN" or biome == "BEACH" or biome == "ROCKY_SHORE" or biome == "ESTUARY" or biome == "FRESHWATER"
	var world_object: Variant = null
	if host is Object:
		world_object = (host as Object).get("_world")
	var world_id: int = 0
	if world_object is Object:
		world_id = (world_object as Object).get_instance_id()
	var shape_key: Variant = null
	if world_object is Object:
		for property_name: String in ["_waterways", "waterways"]:
			var probed_value: Variant = (world_object as Object).get(property_name)
			if probed_value != null:
				if probed_value is Dictionary:
					var probed_dict: Dictionary = probed_value as Dictionary
					shape_key = [int(probed_dict.get("size", probed_dict.get("n", 0))), float(probed_dict.get("cell_size", probed_dict.get("cs", 0.0))), probed_dict.get("ocean_mask"), probed_dict.get("lake_mask"), probed_dict.get("river_mask"), probed_dict.get("wetland_mask")]
				else:
					shape_key = probed_value
				break
	var cache_hit: bool = false
	var cache_cells: PackedVector2Array = PackedVector2Array()
	var cache_cs: float = 0.0
	var cache_half: float = 0.0
	if host is Object and world_object is Object and (host as Object).has_meta("water_distance_cache"):
		var cached_value: Variant = (host as Object).get_meta("water_distance_cache")
		if cached_value is Dictionary:
			var cached: Dictionary = cached_value as Dictionary
			var cached_n: int = int(cached.get("n", 0))
			var cached_cs_value: float = float(cached.get("cs", 0.0))
			var cached_half_value: float = float(cached.get("half", 0.0))
			var cached_cell_value: Variant = cached.get("cell", Vector2i(-1, -1))
			var cached_cells_value: Variant = cached.get("cells", null)
			if cached_n > 0 and cached_cs_value > 0.0 and cached_cells_value is PackedVector2Array and int(cached.get("world_id", 0)) == world_id and cached.get("shape", null) == shape_key:
				var current_gx: int = floori((xz.x + cached_half_value) / cached_cs_value)
				var current_gy: int = floori((xz.y + cached_half_value) / cached_cs_value)
				if current_gx >= 0 and current_gy >= 0 and current_gx < cached_n and current_gy < cached_n and Vector2i(current_gx, current_gy) == cached_cell_value:
					cache_hit = true
					cache_cells = cached_cells_value as PackedVector2Array
					cache_cs = cached_cs_value
					cache_half = cached_half_value
	if cache_hit:
		var best_cached: float = 120.0
		var found_cached: bool = false
		for cell_point: Vector2 in cache_cells:
			var cell_x0: float = cell_point.x * cache_cs - cache_half
			var cell_z0: float = cell_point.y * cache_cs - cache_half
			var cell_closest_x: float = clampf(xz.x, cell_x0, cell_x0 + cache_cs)
			var cell_closest_z: float = clampf(xz.y, cell_z0, cell_z0 + cache_cs)
			var cell_distance: float = Vector2(xz.x - cell_closest_x, xz.y - cell_closest_z).length()
			found_cached = true
			if cell_distance < best_cached:
				best_cached = cell_distance
		if not found_cached:
			return 120.0
		return minf(best_cached, 120.0)
	if host._world == null or not host._world.has_method("get_world_data"):
		return 0.0 if coastal_default else 120.0
	var world_data_value: Variant = host._world.get_world_data()
	if not (world_data_value is Dictionary):
		return 0.0 if coastal_default else 120.0
	var world_data: Dictionary = world_data_value as Dictionary
	var waterways_value: Variant = world_data.get("waterways", {})
	if not (waterways_value is Dictionary):
		return 0.0 if coastal_default else 120.0
	var waterways: Dictionary = waterways_value as Dictionary
	if waterways.is_empty():
		return 0.0 if coastal_default else 120.0
	var n: int = int(waterways.get("size", waterways.get("n", 0)))
	var cs: float = float(waterways.get("cell_size", waterways.get("cs", 0.0)))
	if n <= 0 or cs <= 0.0:
		return 0.0 if coastal_default else 120.0
	var ocean_mask: PackedByteArray = PackedByteArray()
	var ocean_value: Variant = waterways.get("ocean_mask", PackedByteArray())
	if ocean_value is PackedByteArray:
		ocean_mask = ocean_value as PackedByteArray
	elif ocean_value is Array:
		for byte_value: Variant in (ocean_value as Array):
			ocean_mask.append(int(byte_value))
	var lake_mask: PackedByteArray = PackedByteArray()
	var lake_value: Variant = waterways.get("lake_mask", PackedByteArray())
	if lake_value is PackedByteArray:
		lake_mask = lake_value as PackedByteArray
	elif lake_value is Array:
		for byte_value: Variant in (lake_value as Array):
			lake_mask.append(int(byte_value))
	var river_mask: PackedByteArray = PackedByteArray()
	var river_value: Variant = waterways.get("river_mask", PackedByteArray())
	if river_value is PackedByteArray:
		river_mask = river_value as PackedByteArray
	elif river_value is Array:
		for byte_value: Variant in (river_value as Array):
			river_mask.append(int(byte_value))
	var wetland_mask: PackedByteArray = PackedByteArray()
	var wetland_value: Variant = waterways.get("wetland_mask", PackedByteArray())
	if wetland_value is PackedByteArray:
		wetland_mask = wetland_value as PackedByteArray
	elif wetland_value is Array:
		for byte_value: Variant in (wetland_value as Array):
			wetland_mask.append(int(byte_value))
	var required_size: int = n * n
	if ocean_mask.is_empty() and lake_mask.is_empty() and river_mask.is_empty() and wetland_mask.is_empty():
		return 0.0 if coastal_default else 120.0
	if (not ocean_mask.is_empty() and ocean_mask.size() < required_size) or (not lake_mask.is_empty() and lake_mask.size() < required_size) or (not river_mask.is_empty() and river_mask.size() < required_size) or (not wetland_mask.is_empty() and wetland_mask.size() < required_size):
		return 0.0 if coastal_default else 120.0
	var half: float = float(n) * cs * 0.5
	var gx0: int = floori((xz.x + half) / cs)
	var gy0: int = floori((xz.y + half) / cs)
	if gx0 < 0 or gy0 < 0 or gx0 >= n or gy0 >= n:
		return 0.0
	var water_cells: PackedVector2Array = PackedVector2Array()
	for dy: int in range(-6, 7):
		for dx: int in range(-6, 7):
			var gx: int = gx0 + dx
			var gy: int = gy0 + dy
			if gx < 0 or gy < 0 or gx >= n or gy >= n:
				continue
			var index: int = gy * n + gx
			var has_water: bool = false
			if ocean_mask.size() >= required_size and ocean_mask[index] == 1:
				has_water = true
			elif lake_mask.size() >= required_size and lake_mask[index] == 1:
				has_water = true
			elif river_mask.size() >= required_size and river_mask[index] == 1:
				has_water = true
			elif wetland_mask.size() >= required_size and wetland_mask[index] == 1:
				has_water = true
			if not has_water:
				continue
			water_cells.append(Vector2(float(gx), float(gy)))
	var best: float = 120.0
	var found: bool = false
	for water_cell: Vector2 in water_cells:
		var x0: float = water_cell.x * cs - half
		var z0: float = water_cell.y * cs - half
		var closest_x: float = clampf(xz.x, x0, x0 + cs)
		var closest_z: float = clampf(xz.y, z0, z0 + cs)
		var distance: float = Vector2(xz.x - closest_x, xz.y - closest_z).length()
		found = true
		if distance < best:
			best = distance
	if host is Object:
		(host as Object).set_meta("water_distance_cache", {"world_id": world_id, "shape": shape_key, "n": n, "cs": cs, "half": half, "cell": Vector2i(gx0, gy0), "cells": water_cells})
	if not found:
		return 120.0
	return minf(best, 120.0)
