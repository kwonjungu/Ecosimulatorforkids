extends RefCounted


const GameData := preload("res://core/game_data.gd")

func _smoothstep(a: float, b: float, v: float) -> float:
	var t: float = clamp((v - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


func sparse(field: RefCounted, x: float, z: float) -> float:
	return _smoothstep(0.60, 0.70, field.patch(x, z, 5.0))


func run(field: RefCounted, trees: RefCounted, trunks: Array, seed_value: int = 7, rect: Rect2 = Rect2(-42, -46, 84, 90)) -> Dictionary:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	var trunk_grid: Dictionary = {}
	for t in trunks:
		var ox: float = (t["xform"] as Transform3D).origin.x
		var oz: float = (t["xform"] as Transform3D).origin.z
		var key: Vector2i = Vector2i(int(floor(ox / 4.0)), int(floor(oz / 4.0)))
		if not trunk_grid.has(key):
			trunk_grid[key] = []
		(trunk_grid[key] as Array).append([ox, oz, float(t["trunk"])])
	var names: Array[String] = ["grass_short", "grass_mid", "grass_tall", "grass_dry"]
	var field_dens: Array[float] = [11.0, 8.0, 9.0, 8.0]
	var forest_dens: Array[float] = [1.8, 1.9, 1.2, 1.0]
	var variant_counts: Array[int] = [4, 4, 4, 5]
	var clump_k: Array[float] = [1.2, 0.9, 0.4, 0.3]
	var result: Dictionary = {}
	var x0: float = rect.position.x
	var z0: float = rect.position.y
	var w: float = rect.size.x
	var h: float = rect.size.y
	for ki: int in range(4):
		var cand: float = max(field_dens[ki], forest_dens[ki] * 1.55) * 1.35
		var step: float = 1.0 / sqrt(cand)
		var nx: int = int(ceil(w / step))
		var nz: int = int(ceil(h / step))
		var list: Array = []
		for ix: int in range(nx):
			var cx: float = x0 + ix * step
			for iz: int in range(nz):
				var cz: float = z0 + iz * step
				var x: float = min(cx + rng.randf() * step, x0 + w)
				var z: float = min(cz + rng.randf() * step, z0 + h)
				var pd: float = field.path_dist(x, z)
				if pd < 0.55:
					continue
				var f: float = field.forest(x, z)
				var sh: float = trees.shade_at(x, z)
				var cf: float
				if ki == 0:
					cf = clamp(0.25 + 1.5 * field.clump(x, z, clump_k[ki]), 0.0, 1.35)
				elif ki == 1:
					cf = clamp(0.15 + 1.7 * field.clump(x, z, clump_k[ki]), 0.0, 1.35)
				elif ki == 2:
					cf = _smoothstep(0.52, 0.66, field.clump(x, z, clump_k[ki]))
				else:
					cf = _smoothstep(0.68, 0.78, field.clump(x, z, clump_k[ki]))
				var dens: float = lerpf(field_dens[ki], forest_dens[ki] * (1.55 - sh), f) * cf * (1.0 - 0.92 * sparse(field, x, z))
				if pd < 1.2:
					dens *= _smoothstep(0.55, 1.2, pd)
					if ki != 0:
						dens *= 0.3
				if dens <= 0.0:
					continue
				if rng.randf() > dens / cand:
					continue
				var cell: Vector2i = Vector2i(int(floor(x / 4.0)), int(floor(z / 4.0)))
				var blocked: bool = false
				for ddx: int in range(-1, 2):
					for ddz: int in range(-1, 2):
						var nk: Vector2i = Vector2i(cell.x + ddx, cell.y + ddz)
						if not trunk_grid.has(nk):
							continue
						for entry in trunk_grid[nk]:
							var dx: float = x - float(entry[0])
							var dz: float = z - float(entry[1])
							var tr: float = float(entry[2])
							if dx * dx + dz * dz < tr * tr:
								blocked = true
								break
						if blocked:
							break
					if blocked:
						break
				if blocked:
					continue
				var sc: float = rng.randf_range(0.65, 1.35) * lerpf(1.15, 1.0, f)
				var tilt: float = rng.randf() * 0.3
				var phi: float = rng.randf() * TAU
				var rot: float = rng.randf() * TAU
				var tilt_basis: Basis = Basis(Vector3(cos(phi), 0.0, sin(phi)), tilt)
				var basis: Basis = tilt_basis * Basis(Vector3.UP, rot) * Basis().scaled(Vector3.ONE * sc)
				var xform: Transform3D = Transform3D(basis, Vector3(x, field.height(x, z), z))
				var r: float = rng.randf()
				if ki == 2 or ki == 3:
					r *= 0.55
				var end_dist: float
				if r < 0.08:
					end_dist = 55.0
				elif r < 0.26:
					end_dist = 35.0
				elif r < 0.62:
					end_dist = 18.0
				else:
					end_dist = 9.0
				var custom: Color = Color(clamp(field.patch(x, z, 3.0) + rng.randf_range(-0.06, 0.06), 0.0, 1.0), rng.randf(), 0.0, end_dist / 100.0)
				list.append([rng.randi_range(0, variant_counts[ki] - 1), xform, custom])
		result[names[ki]] = list
	return result

func run_tick(field: RefCounted, trees: RefCounted, trunks: Array, seed_value: int = 7, rect: Rect2 = Rect2(-42, -46, 84, 90), tick: Signal = Signal()) -> Dictionary:
	var reader: Object = GameData.bake_reader()
	if reader != null:
		var baked: Variant = reader.call("grass_field", seed_value, rect, trunks)
		if baked is Dictionary:
			return baked
	var mark: int = Time.get_ticks_usec()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	var trunk_grid: Dictionary = {}
	for t in trunks:
		var ox: float = (t["xform"] as Transform3D).origin.x
		var oz: float = (t["xform"] as Transform3D).origin.z
		var key: Vector2i = Vector2i(int(floor(ox / 4.0)), int(floor(oz / 4.0)))
		if not trunk_grid.has(key):
			trunk_grid[key] = []
		(trunk_grid[key] as Array).append([ox, oz, float(t["trunk"])])
	var names: Array[String] = ["grass_short", "grass_mid", "grass_tall", "grass_dry"]
	var field_dens: Array[float] = [11.0, 8.0, 9.0, 8.0]
	var forest_dens: Array[float] = [1.8, 1.9, 1.2, 1.0]
	var variant_counts: Array[int] = [4, 4, 4, 5]
	var clump_k: Array[float] = [1.2, 0.9, 0.4, 0.3]
	var result: Dictionary = {}
	var x0: float = rect.position.x
	var z0: float = rect.position.y
	var w: float = rect.size.x
	var h: float = rect.size.y
	for ki: int in range(4):
		var cand: float = max(field_dens[ki], forest_dens[ki] * 1.55) * 1.35
		var step: float = 1.0 / sqrt(cand)
		var nx: int = int(ceil(w / step))
		var nz: int = int(ceil(h / step))
		var list: Array = []
		for ix: int in range(nx):
			if not tick.is_null() and Time.get_ticks_usec() - mark > 6000:
				await tick
				mark = Time.get_ticks_usec()
			var cx: float = x0 + ix * step
			for iz: int in range(nz):
				var cz: float = z0 + iz * step
				var x: float = min(cx + rng.randf() * step, x0 + w)
				var z: float = min(cz + rng.randf() * step, z0 + h)
				var pd: float = field.path_dist(x, z)
				if pd < 0.55:
					continue
				var f: float = field.forest(x, z)
				var sh: float = trees.shade_at(x, z)
				var cf: float
				if ki == 0:
					cf = clamp(0.25 + 1.5 * field.clump(x, z, clump_k[ki]), 0.0, 1.35)
				elif ki == 1:
					cf = clamp(0.15 + 1.7 * field.clump(x, z, clump_k[ki]), 0.0, 1.35)
				elif ki == 2:
					cf = _smoothstep(0.52, 0.66, field.clump(x, z, clump_k[ki]))
				else:
					cf = _smoothstep(0.68, 0.78, field.clump(x, z, clump_k[ki]))
				var dens: float = lerpf(field_dens[ki], forest_dens[ki] * (1.55 - sh), f) * cf * (1.0 - 0.92 * sparse(field, x, z))
				if pd < 1.2:
					dens *= _smoothstep(0.55, 1.2, pd)
					if ki != 0:
						dens *= 0.3
				if dens <= 0.0:
					continue
				if rng.randf() > dens / cand:
					continue
				var cell: Vector2i = Vector2i(int(floor(x / 4.0)), int(floor(z / 4.0)))
				var blocked: bool = false
				for ddx: int in range(-1, 2):
					for ddz: int in range(-1, 2):
						var nk: Vector2i = Vector2i(cell.x + ddx, cell.y + ddz)
						if not trunk_grid.has(nk):
							continue
						for entry in trunk_grid[nk]:
							var dx: float = x - float(entry[0])
							var dz: float = z - float(entry[1])
							var tr: float = float(entry[2])
							if dx * dx + dz * dz < tr * tr:
								blocked = true
								break
						if blocked:
							break
					if blocked:
						break
				if blocked:
					continue
				var sc: float = rng.randf_range(0.65, 1.35) * lerpf(1.15, 1.0, f)
				var tilt: float = rng.randf() * 0.3
				var phi: float = rng.randf() * TAU
				var rot: float = rng.randf() * TAU
				var tilt_basis: Basis = Basis(Vector3(cos(phi), 0.0, sin(phi)), tilt)
				var basis: Basis = tilt_basis * Basis(Vector3.UP, rot) * Basis().scaled(Vector3.ONE * sc)
				var xform: Transform3D = Transform3D(basis, Vector3(x, field.height(x, z), z))
				var r: float = rng.randf()
				if ki == 2 or ki == 3:
					r *= 0.55
				var end_dist: float
				if r < 0.08:
					end_dist = 55.0
				elif r < 0.26:
					end_dist = 35.0
				elif r < 0.62:
					end_dist = 18.0
				else:
					end_dist = 9.0
				var custom: Color = Color(clamp(field.patch(x, z, 3.0) + rng.randf_range(-0.06, 0.06), 0.0, 1.0), rng.randf(), 0.0, end_dist / 100.0)
				list.append([rng.randi_range(0, variant_counts[ki] - 1), xform, custom])
		result[names[ki]] = list
	return result

