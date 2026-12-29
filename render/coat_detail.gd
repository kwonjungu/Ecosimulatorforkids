# file: render/coat_detail.gd
extends RefCounted

const SCALE: float = 906.0 / 1.7
const X_MIN: float = 75.0
const X_MAX: float = 135.0
const Y_MIN: float = 670.0
const Y_MAX: float = 750.0
const EDGE: float = 8.0

static func refine(source: Image, surface: Array) -> Dictionary:
	if source == null:
		return {"ok": false}
	if surface.is_empty():
		return {"ok": false}
	if source.get_width() <= 0 or source.get_height() <= 0:
		return {"ok": false}
	if surface.size() != Mesh.ARRAY_MAX:
		return {"ok": false}
	if not (surface[0] is PackedVector3Array):
		return {"ok": false}
	if not (surface[4] is PackedVector2Array):
		return {"ok": false}
	if not (surface[Mesh.ARRAY_INDEX] is PackedInt32Array):
		return {"ok": false}
	var verts: PackedVector3Array = surface[0]
	var uvs: PackedVector2Array = surface[4]
	var indices: PackedInt32Array = surface[Mesh.ARRAY_INDEX]
	if verts.is_empty() or uvs.is_empty() or indices.is_empty():
		return {"ok": false}
	if indices.size() % 3 != 0:
		return {"ok": false}
	for idx in indices:
		if idx < 0 or idx >= verts.size() or idx >= uvs.size():
			return {"ok": false}
	var work: Image = source.duplicate()
	if work.is_compressed():
		work.decompress()
	work.convert(Image.FORMAT_RGB8)
	var w: int = work.get_width()
	var h: int = work.get_height()
	for i in range(0, indices.size(), 3):
		var va: Vector3 = verts[indices[i]]
		var vb: Vector3 = verts[indices[i + 1]]
		var vc: Vector3 = verts[indices[i + 2]]
		var center: Vector3 = (va + vb + vc) / 3.0
		if center.z <= 0.0:
			continue
		var cx: float = center.x * SCALE
		var cy: float = center.y * SCALE
		if cy < Y_MIN or cy > Y_MAX:
			continue
		if absf(cx) < X_MIN or absf(cx) > X_MAX:
			continue
		var ua: Vector2 = uvs[indices[i]]
		var ub: Vector2 = uvs[indices[i + 1]]
		var uc: Vector2 = uvs[indices[i + 2]]
		var min_u: float = minf(ua.x, minf(ub.x, uc.x))
		var max_u: float = maxf(ua.x, maxf(ub.x, uc.x))
		var min_v: float = minf(ua.y, minf(ub.y, uc.y))
		var max_v: float = maxf(ua.y, maxf(ub.y, uc.y))
		var px0: int = clampi(int(floor(min_u * float(w))), 0, w - 1)
		var px1: int = clampi(int(ceil(max_u * float(w))) - 1, 0, w - 1)
		var py0: int = clampi(int(floor(min_v * float(h))), 0, h - 1)
		var py1: int = clampi(int(ceil(max_v * float(h))) - 1, 0, h - 1)
		for py in range(py0, py1 + 1):
			var v: float = (float(py) + 0.5) / float(h)
			for px in range(px0, px1 + 1):
				var u: float = (float(px) + 0.5) / float(w)
				var weights: Vector3 = _weights(Vector2(u, v), ua, ub, uc)
				if weights.x < 0.0 or weights.y < 0.0 or weights.z < 0.0:
					continue
				var ip: Vector3 = va * weights.x + vb * weights.y + vc * weights.z
				var sx: float = ip.x * SCALE
				var sy: float = ip.y * SCALE
				var edge: float = _edge_factor(absf(sx), sy)
				if edge <= 0.0:
					continue
				var pattern: float = _pattern_factor(sx, sy)
				var mult: float = 1.0 + (pattern - 1.0) * edge
				var col: Color = work.get_pixel(px, py)
				work.set_pixel(px, py, Color(clampf(col.r * mult, 0.0, 1.0), clampf(col.g * mult, 0.0, 1.0), clampf(col.b * mult, 0.0, 1.0), col.a))
	work.generate_mipmaps()
	return {"ok": true, "image": work}

static func _weights(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> Vector3:
	var v0: Vector2 = b - a
	var v1: Vector2 = c - a
	var v2: Vector2 = p - a
	var denom: float = v0.x * v1.y - v0.y * v1.x
	if absf(denom) < 0.000000001:
		return Vector3(-1.0, -1.0, -1.0)
	var wb: float = (v2.x * v1.y - v2.y * v1.x) / denom
	var wc: float = (v0.x * v2.y - v0.y * v2.x) / denom
	return Vector3(1.0 - wb - wc, wb, wc)

static func _edge_factor(ax: float, ay: float) -> float:
	var fx: float = 1.0
	if ax < X_MIN:
		fx = clampf((ax - (X_MIN - EDGE)) / EDGE, 0.0, 1.0)
	elif ax > X_MAX:
		fx = clampf(((X_MAX + EDGE) - ax) / EDGE, 0.0, 1.0)
	var fy: float = 1.0
	if ay < Y_MIN:
		fy = clampf((ay - (Y_MIN - EDGE)) / EDGE, 0.0, 1.0)
	elif ay > Y_MAX:
		fy = clampf(((Y_MAX + EDGE) - ay) / EDGE, 0.0, 1.0)
	return fx * fy

static func _pattern_factor(x: float, y: float) -> float:
	var weave: float = 1.0 + 0.12 * sin(x * 0.85) * cos(y * 0.85)
	var seam_y: float = 712.0 - 0.42 * (absf(x) - 95.0)
	var d: float = absf(y - seam_y)
	var seam: float = 1.0 - 0.23 * exp(-d * d * 0.5)
	return weave * seam
