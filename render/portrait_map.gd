# file: render/portrait_map.gd
extends RefCounted

static func paint(source: Image) -> Dictionary:
	if source == null:
		return {"ok": false}
	if source.is_empty():
		return {"ok": false}
	if source.get_width() != 1024 or source.get_height() != 1024:
		return {"ok": false}
	var work: Image = source.duplicate()
	if work.is_compressed():
		work.decompress()
	work.convert(Image.FORMAT_RGB8)
	var result: Image = Image.create(1024, 1024, false, Image.FORMAT_RGB8)
	result.blit_rect(work, Rect2i(0, 0, 1024, 1024), Vector2i(0, 0))
	var skin: Color = Color(0.85, 0.69, 0.57)
	var brow_col: Color = Color(0.28, 0.18, 0.12)
	for y: int in range(330, 861):
		var h: float = 868.0 - (float(y) - 6.0) * 90.0 / 1012.0
		for x: int in range(177, 336):
			var a: float = absf(float(x) - 256.0)
			if a < 28.0:
				var dh: float = absf(h - 802.0)
				var taper: float = 1.0 - a / 28.0
				if dh <= 0.5:
					result.set_pixel(x, y, Color(0.35, 0.12, 0.14))
				elif h > 802.0:
					if dh <= 2.5 * taper + 0.5:
						result.set_pixel(x, y, Color(0.62, 0.16, 0.17))
				else:
					if dh <= 4.5 * taper + 0.5:
						result.set_pixel(x, y, Color(0.78, 0.36, 0.32))
				continue
			var c: Color = result.get_pixel(x, y)
			var lum: float = (c.r + c.g + c.b) / 3.0
			if lum < 0.51:
				result.set_pixel(x, y, c.lerp(skin, 0.55))
			var t: float = (a - 36.0) / 20.0
			var center: float = 834.5 - 1.6 * t * t - 0.7 * t
			var half: float = 1.35 * clampf(1.2 - absf(t), 0.0, 1.0)
			if absf(h - center) <= half:
				result.set_pixel(x, y, brow_col)
	for y: int in range(512, 640):
		for x: int in range(512, 640):
			var dx: float = float(x) - 576.0
			var dy: float = float(y) - 576.0
			var d: float = sqrt(dx * dx + dy * dy)
			if d <= 23.0:
				result.set_pixel(x, y, Color(0.08, 0.05, 0.03))
			elif d <= 42.0:
				result.set_pixel(x, y, Color(0.50, 0.32, 0.18))
			else:
				result.set_pixel(x, y, Color(0.76, 0.70, 0.60))
			var hx: float = float(x) - 558.0
			var hy: float = float(y) - 558.0
			if hx * hx + hy * hy <= 25.0:
				result.set_pixel(x, y, Color(1.0, 1.0, 1.0))
	result.generate_mipmaps()
	return {"ok": true, "image": result}
