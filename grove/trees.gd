# file: grove/trees.gd
extends RefCounted

var _field: RefCounted = null
var _shade: PackedFloat32Array = PackedFloat32Array()

func run(field: RefCounted, infos: Dictionary, seed_value: int = 7, radius: float = 150.0) -> Array:
	_field = field
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	var count: int = int(3.141592653589793 * radius * radius * 0.14)
	var px: Array = []
	var pz: Array = []
	var ps: Array = []
	var pcrown: Array = []
	var placed: Array = []
	var grid: Dictionary = {}
	for i: int in range(count):
		var ang: float = rng.randf_range(0.0, TAU)
		var dist: float = sqrt(rng.randf()) * radius
		var x: float = cos(ang) * dist
		var z: float = sin(ang) * dist
		if z > field.edge_z(x) + 1.0:
			continue
		var forest_v: float = field.forest(x, z)
		var patch_v: float = field.patch(x, z, 1.0)
		var d: float = lerpf(0.024, 0.07, forest_v) * lerpf(0.7, 1.25, patch_v)
		if rng.randf() > d / 0.14 * 1.55:
			continue
		var pd: float = field.path_dist(x, z)
		if pd < 1.55:
			continue
		var young: bool = rng.randf() < lerpf(0.45, 0.2, forest_v)
		var scale: float = rng.randf_range(0.55, 0.75) if young else rng.randf_range(0.86, 1.12)
		var cx: int = int(floor(x / 6.0))
		var cz: int = int(floor(z / 6.0))
		var ok: bool = true
		for gx: int in range(cx - 1, cx + 2):
			for gz: int in range(cz - 1, cz + 2):
				var cell: Array = grid.get(Vector2i(gx, gz), [])
				for idx: int in cell:
					var dx: float = x - px[idx]
					var dz: float = z - pz[idx]
					if sqrt(dx * dx + dz * dz) < 1.35 * (scale + ps[idx]):
						ok = false
						break
				if not ok:
					break
			if not ok:
				break
		if not ok:
			continue
		var kind: String = "tree_conifer" if field.patch(x, z, 2.0) + rng.randf_range(-0.2, 0.2) > 0.52 else "tree_broad"
		var variant: int = rng.randi_range(0, 4)
		var kind_infos: Array = infos[kind] as Array
		var info: Dictionary = kind_infos[variant] as Dictionary
		var info_h: float = float(info["height"])
		var info_r: float = float(info["radius"])
		var trunk: float = info_h * scale * (0.0165 if kind == "tree_conifer" else 0.022)
		var crown: float = info_r * scale * 0.82
		var tilt: Basis
		if pd < 6.5 and not young:
			var dir: float = 1.0 if field.path_x(z) > x else -1.0
			tilt = Basis(Vector3(0.0, 0.0, 1.0), -dir * rng.randf_range(0.05, 0.13))
		else:
			var phi: float = rng.randf_range(0.0, TAU)
			tilt = Basis(Vector3(cos(phi), 0.0, sin(phi)), rng.randf_range(0.0, 0.07))
		var yaw: float = rng.randf_range(0.0, TAU)
		var basis: Basis = tilt * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT * scale, Vector3.UP * scale, Vector3.BACK * scale)
		var entry: Dictionary = {
			"kind": kind,
			"variant": variant,
			"basis": basis,
			"custom": Color(rng.randf(), rng.randf(), 0.0, 9.99),
			"trunk": trunk,
			"crown": crown,
			"scale": scale,
			"young": young,
			"x": x,
			"z": z,
		}
		placed.append(entry)
		var my_idx: int = px.size()
		px.append(x)
		pz.append(z)
		ps.append(scale)
		pcrown.append(crown)
		var key: Vector2i = Vector2i(cx, cz)
		if not grid.has(key):
			grid[key] = []
		(grid[key] as Array).append(my_idx)
	placed = _grow_old(field, placed, seed_value, px, pz, ps, pcrown)
	for entry: Dictionary in placed:
		if sqrt(entry["x"] * entry["x"] + entry["z"] * entry["z"]) < 45.0:
			field.add_mound(Vector2(entry["x"], entry["z"]), entry["trunk"] * 0.55, entry["trunk"] * 4.5)
	var result: Array = []
	for entry: Dictionary in placed:
		var xf: Transform3D = Transform3D(entry["basis"], Vector3(entry["x"], field.height(entry["x"], entry["z"]) - 0.02, entry["z"]))
		result.append({
			"kind": entry["kind"],
			"variant": entry["variant"],
			"xform": xf,
			"custom": entry["custom"],
			"trunk": entry["trunk"],
			"crown": entry["crown"],
			"scale": entry["scale"],
			"young": entry["young"],
			"old": entry.get("old", false),
		})
	_build_shade(px, pz, pcrown)
	return result

## 노거수: 숲 안쪽에 서로 OLD_APART m 넘게 떨어진 나무 몇 그루를 키우고, 수관에 눌리는 둘레 나무와 가까운 어린나무는 뺀다
const OLD_APART: float = 28.0

func _grow_old(field: RefCounted, placed: Array, seed_value: int, px: Array, pz: Array, ps: Array, pcrown: Array) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + 9173
	var order: Array = []
	for i: int in placed.size():
		order.insert(rng.randi_range(0, order.size()), i)
	var picks: Array = []
	var gone: Dictionary = {}
	for i: int in order:
		var e: Dictionary = placed[i]
		if gone.has(i) or e["young"] or field.forest(px[i], pz[i]) < 0.6 or field.path_dist(px[i], pz[i]) < 6.5:
			continue
		var at := Vector2(px[i], pz[i])
		if picks.any(func(j: int) -> bool: return at.distance_to(Vector2(px[j], pz[j])) < OLD_APART):
			continue
		picks.append(i)
		var big: float = rng.randf_range(1.30, 1.55)
		var grow: float = big / float(e["scale"])
		e["scale"] = big
		e["trunk"] = float(e["trunk"]) * grow
		e["crown"] = float(e["crown"]) * grow
		e["basis"] = (e["basis"] as Basis) * Basis.from_scale(Vector3.ONE * grow)
		e["old"] = true
		pcrown[i] = e["crown"]
		for j: int in placed.size():
			if j == i or picks.has(j):
				continue
			var far: float = at.distance_to(Vector2(px[j], pz[j]))
			if far < 1.35 * (big + float(ps[j])) or (placed[j]["young"] and far < 6.0):
				gone[j] = true
				pcrown[j] = 0.0
	var kept: Array = []
	for i: int in placed.size():
		if not gone.has(i):
			kept.append(placed[i])
	return kept

func _build_shade(px: Array, pz: Array, pcrown: Array) -> void:
	_shade = PackedFloat32Array()
	_shade.resize(256 * 256)
	for i: int in range(px.size()):
		var x: float = px[i]
		var z: float = pz[i]
		var crown: float = pcrown[i]
		if crown <= 0.0:
			continue
		var reach: float = crown * 1.05
		var ix0: int = maxi(0, int(floor((x - reach + 64.0) / 0.5)))
		var ix1: int = mini(255, int(floor((x + reach + 64.0) / 0.5)))
		var iz0: int = maxi(0, int(floor((z - reach + 64.0) / 0.5)))
		var iz1: int = mini(255, int(floor((z + reach + 64.0) / 0.5)))
		for iz: int in range(iz0, iz1 + 1):
			var cz: float = -64.0 + (iz + 0.5) * 0.5
			for ix: int in range(ix0, ix1 + 1):
				var cx: float = -64.0 + (ix + 0.5) * 0.5
				var dx: float = cx - x
				var dz: float = cz - z
				var q: float = sqrt(dx * dx + dz * dz) / crown
				if q < 1.05:
					var factor: float = 0.85 * (1.0 - smoothstep(0.55, 1.05, q))
					var idx: int = iz * 256 + ix
					_shade[idx] = 1.0 - (1.0 - _shade[idx]) * (1.0 - factor)

func shade_at(x: float, z: float) -> float:
	var ix: int = int(floor((x + 64.0) / 0.5))
	var iz: int = int(floor((z + 64.0) / 0.5))
	if ix < 0 or ix >= 256 or iz < 0 or iz >= 256:
		return _field.forest(x, z) * 0.7
	return _shade[iz * 256 + ix]
