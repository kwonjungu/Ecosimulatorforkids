# file: render/portrait_shape.gd
extends RefCounted

func _quad(out_idx: PackedInt32Array, a: int, b: int, d: int, e: int, sg: float) -> void:
	if sg > 0.0:
		out_idx.append(a)
		out_idx.append(d)
		out_idx.append(b)
		out_idx.append(b)
		out_idx.append(d)
		out_idx.append(e)
	else:
		out_idx.append(a)
		out_idx.append(b)
		out_idx.append(d)
		out_idx.append(b)
		out_idx.append(e)
		out_idx.append(d)

func shape(source: Array) -> Dictionary:
	var scale: float = 1.7 / 906.0
	if source.size() < 13:
		return {"ok": false}
	if source[0] == null or source[1] == null or source[4] == null or source[10] == null or source[11] == null or source[12] == null:
		return {"ok": false}
	if not (source[0] is PackedVector3Array) or not (source[1] is PackedVector3Array) or not (source[4] is PackedVector2Array) or not (source[10] is PackedInt32Array) or not (source[11] is PackedFloat32Array) or not (source[12] is PackedInt32Array):
		return {"ok": false}
	var pos_in: PackedVector3Array = source[0]
	var norm_in: PackedVector3Array = source[1]
	var uv_in: PackedVector2Array = source[4]
	var bones_in: PackedInt32Array = source[10]
	var weights_in: PackedFloat32Array = source[11]
	var idx_in: PackedInt32Array = source[12]
	if pos_in.is_empty() or norm_in.is_empty() or uv_in.is_empty() or bones_in.is_empty() or weights_in.is_empty() or idx_in.is_empty():
		return {"ok": false}
	var vcount: int = pos_in.size()
	if norm_in.size() != vcount or uv_in.size() != vcount or bones_in.size() != vcount * 4 or weights_in.size() != vcount * 4 or idx_in.size() % 3 != 0:
		return {"ok": false}
	var eye_bone: int = -1
	for i in range(vcount):
		var px0: float = uv_in[i].x * 1024.0
		var py0: float = uv_in[i].y * 1024.0
		if px0 > 512.0 and px0 < 640.0 and py0 > 512.0 and py0 < 640.0:
			eye_bone = bones_in[i * 4]
			break
	if eye_bone < 0:
		return {"ok": false}
	var out_pos: PackedVector3Array = PackedVector3Array()
	var out_norm: PackedVector3Array = PackedVector3Array()
	var out_uv: PackedVector2Array = PackedVector2Array()
	var out_bones: PackedInt32Array = PackedInt32Array()
	var out_weights: PackedFloat32Array = PackedFloat32Array()
	var out_idx: PackedInt32Array = PackedInt32Array()
	for i in range(vcount):
		var p: Vector3 = pos_in[i] / scale
		var uv: Vector2 = uv_in[i]
		var px: float = uv.x * 1024.0
		var py: float = uv.y * 1024.0
		if px < 512.0 and p.z > 20.0 and absf(p.x) < 30.0:
			var dx: float = absf(p.x) - 16.0
			var dy: float = p.y - 826.0
			p.z -= 1.2 * exp(-(dx * dx + dy * dy) / 392.0)
		out_pos.append(p * scale)
		var n: Vector3 = norm_in[i]
		if px >= 774.0 and p.z > 0.0 and ((py < 506.0 and p.y > 890.0) or (py > 650.0 and p.y > 745.0)):
			var radial: Vector3 = Vector3(p.x, 0.0, p.z)
			if radial.length() > 0.1:
				radial = radial.normalized()
			else:
				radial = Vector3(0.0, 0.0, 1.0)
			var tgt: Vector3 = (radial * 0.65 + Vector3(0.0, 1.0, 0.0) * 0.75).normalized()
			n = (n * 0.5 + tgt * 0.5).normalized()
		if n.length() > 0.001:
			out_norm.append(n.normalized())
		else:
			out_norm.append(Vector3(0.0, 0.0, 1.0))
		out_uv.append(uv)
	for i in range(vcount * 4):
		out_bones.append(bones_in[i])
		out_weights.append(weights_in[i])
	for t in range(idx_in.size() / 3):
		var f: int = idx_in[t * 3]
		var fp: Vector3 = pos_in[f] / scale
		var fuv: Vector2 = uv_in[f]
		var fpx: float = fuv.x * 1024.0
		var fpy: float = fuv.y * 1024.0
		var drop: bool = false
		if fpx > 512.0 and fpx < 640.0 and fpy > 512.0 and fpy < 640.0:
			drop = true
		if fpx >= 19.0 and fpx <= 61.0 and fpy >= 249.0 and fpy <= 371.0 and absf(fp.x) > 34.0:
			drop = true
		if fpx > 512.0 and fpx < 768.0 and fpy < 512.0 and fp.z > 6.0 and absf(fp.x) > 43.0:
			drop = true
		if not drop:
			out_idx.append(idx_in[t * 3])
			out_idx.append(idx_in[t * 3 + 1])
			out_idx.append(idx_in[t * 3 + 2])
	for side in [-1, 1]:
		var sg: float = float(side)
		var base: int = out_pos.size()
		for r in range(17):
			for c in range(25):
				var u: float = float(c - 12) / 12.0 * 10.0
				var v: float = float(r - 8) / 8.0 * 6.0
				var fu: float = 1.0 - v * v / 36.0
				var fv: float = 1.0 - 0.35 * u * u / 100.0
				var z: float = 40.0 + 2.3 * (1.0 - fu) * fv
				var dzu: float = 2.3 * (v * v / 36.0) * (-0.7 * u / 100.0)
				var dzv: float = 2.3 * fv * (v / 18.0)
				out_pos.append(Vector3((sg * 16.0 + sg * u) * scale, (826.0 + v) * scale, z * scale))
				out_norm.append(Vector3(-sg * dzu, -dzv, 1.0).normalized())
				out_uv.append(Vector2((576.0 + u / 10.0 * 72.0) / 1024.0, (576.0 + v / 6.0 * 46.0) / 1024.0))
				out_bones.append(eye_bone)
				out_bones.append(eye_bone)
				out_bones.append(eye_bone)
				out_bones.append(eye_bone)
				out_weights.append(1.0)
				out_weights.append(0.0)
				out_weights.append(0.0)
				out_weights.append(0.0)
		for r in range(16):
			for c in range(24):
				var a: int = base + r * 25 + c
				_quad(out_idx, a, a + 1, a + 25, a + 26, sg)
		base = out_pos.size()
		for r in range(9):
			for c in range(25):
				var nu: float = float(c - 12) / 12.0 * 10.0
				var nv: float = float(r - 4) / 4.0 * 6.0
				var u: float = nu
				var v: float = nv * (1.0 - nu * nu / 100.0)
				var fu: float = 1.0 - v * v / 36.0
				var fv: float = 1.0 - 0.35 * u * u / 100.0
				var z: float = 42.2 + 1.5 * fu * fv
				var dz_du: float = 1.5 * fu * (-0.7 * u / 100.0)
				var dz_dv: float = 1.5 * fv * (-2.0 * v / 36.0)
				var dv_dnu: float = -nv * nu / 50.0
				var dz_dnu: float = dz_du + dz_dv * dv_dnu
				out_pos.append(Vector3((sg * 16.0 + sg * u) * scale, (826.0 + v) * scale, z * scale))
				out_norm.append(Vector3(-sg * dz_dnu, -dz_dv, 1.0).normalized())
				out_uv.append(Vector2((576.0 + nu / 10.0 * 72.0) / 1024.0, (576.0 + nv / 6.0 * 46.0) / 1024.0))
				out_bones.append(eye_bone)
				out_bones.append(eye_bone)
				out_bones.append(eye_bone)
				out_bones.append(eye_bone)
				out_weights.append(1.0)
				out_weights.append(0.0)
				out_weights.append(0.0)
				out_weights.append(0.0)
		for r in range(8):
			for c in range(24):
				var a: int = base + r * 25 + c
				_quad(out_idx, a, a + 1, a + 25, a + 26, sg)
		base = out_pos.size()
		for r in range(17):
			for c in range(17):
				var ey: float = 810.0 + float(r - 8) * 26.0 / 16.0
				var ez: float = 2.0 + float(c - 8) * 16.0 / 16.0
				var rim: float = 5.0 * pow(absf(float(c - 8)) / 8.0, 2.0) + 1.5 * pow(absf(float(r - 8)) / 8.0, 2.0)
				var dent: float = 3.0 * exp(-(pow(float(c - 8), 2.0) + pow(float(r - 8), 2.0)) / 12.0)
				var ex: float = sg * (39.0 + rim - dent)
				out_pos.append(Vector3(ex * scale, ey * scale, ez * scale))
				out_norm.append(Vector3(sg * 1.0, -0.25 * float(r - 8) / 8.0, -0.25 * float(c - 8) / 8.0).normalized())
				out_uv.append(Vector2((40.0 + float(c - 8) * 2.0) / 1024.0, (310.0 + float(r - 8) * 4.0) / 1024.0))
				out_bones.append(eye_bone)
				out_bones.append(eye_bone)
				out_bones.append(eye_bone)
				out_bones.append(eye_bone)
				out_weights.append(1.0)
				out_weights.append(0.0)
				out_weights.append(0.0)
				out_weights.append(0.0)
		for r in range(16):
			for c in range(16):
				var a: int = base + r * 17 + c
				_quad(out_idx, a, a + 1, a + 17, a + 18, -sg)
		for s in range(4):
			var sbase: int = out_pos.size()
			for i in range(15):
				var t: float = float(i) / 14.0
				var ph: float = t * 6.2831853 * 2.0 + float(s)
				var cx: float = sg * (48.0 + sin(ph) * 1.2 + float(s % 2) * 1.0 - 0.5)
				var cz: float = 15.5 + cos(ph) * 1.5 + float(s / 2) * 1.0 - 0.5
				var cy: float = 834.0 - t * 64.0
				for k in range(7):
					var ang: float = float(k % 6) / 6.0 * 6.2831853
					var ox: float = cos(ang) * 0.30
					var oz: float = sin(ang) * 0.30
					out_pos.append(Vector3((cx + ox) * scale, cy * scale, (cz + oz) * scale))
					var nn: Vector3 = Vector3(ox, 0.0, oz)
					if nn.length() > 0.001:
						out_norm.append(nn.normalized())
					else:
						out_norm.append(Vector3(sg, 0.0, 0.0))
					out_uv.append(Vector2((518.0 + t * 244.0) / 1024.0, (6.0 + float(k % 6) / 5.0 * 500.0) / 1024.0))
					out_bones.append(eye_bone)
					out_bones.append(eye_bone)
					out_bones.append(eye_bone)
					out_bones.append(eye_bone)
					out_weights.append(1.0)
					out_weights.append(0.0)
					out_weights.append(0.0)
					out_weights.append(0.0)
			for i in range(14):
				for k in range(6):
					var a: int = sbase + i * 7 + k
					_quad(out_idx, a, a + 1, a + 7, a + 8, sg)
	var arrays: Array = []
	arrays.resize(13)
	for i in range(13):
		arrays[i] = []
	arrays[0] = out_pos
	arrays[1] = out_norm
	arrays[4] = out_uv
	arrays[10] = out_bones
	arrays[11] = out_weights
	arrays[12] = out_idx
	return {"ok": true, "arrays": arrays}
