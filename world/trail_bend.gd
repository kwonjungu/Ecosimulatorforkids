# file: world/trail_bend.gd
extends RefCounted
# 오솔길을 굽히는 셈. 띠(world/homestead.gd)와 길가 풀(world/landmark_trails.gd)이 같은 굽음을 쓴다


# 칸 가운데를 잇는 길은 자로 그은 듯 곧다. 꺾임을 둥글리고 좌우로 1m 안에서 굽힌다. 두 끝과 거처 우회점(pin)은 그대로
static func meander(world: RefCounted, pts: PackedVector2Array, cabin_rect: Rect2, pin: Vector2 = Vector2.INF) -> PackedVector2Array:
	var held: int = -1
	for i in range(pts.size()):
		if pts[i].distance_to(pin) <= 0.15:
			held = i
	var soft: PackedVector2Array = pts.duplicate()
	for pass_i in range(3):
		var before: PackedVector2Array = soft.duplicate()
		for i in range(1, soft.size() - 1):
			if i != held and before[i - 1].distance_to(before[i + 1]) < 5.0:
				soft[i] = (before[i - 1] + before[i] * 2.0 + before[i + 1]) * 0.25
	var along: PackedFloat32Array = PackedFloat32Array([0.0])
	for i in range(1, soft.size()):
		along.append(along[i - 1] + soft[i - 1].distance_to(soft[i]))
	var out: PackedVector2Array = pts.duplicate()
	for i in range(1, soft.size() - 1):
		var d: float = along[i]
		var dir: Vector2 = (soft[i + 1] - soft[i - 1]).normalized()
		if i == held:
			continue
		var near: float = minf(d, along[-1] - d)
		if held >= 0:
			near = minf(near, absf(d - along[held]))
		var taper: float = clampf(near / 6.0, 0.0, 1.0)
		var off: float = 0.62 * sin(d * 0.46 + 1.3) + 0.3 * sin(d * 1.07)
		var p: Vector2 = soft[i] + Vector2(-dir.y, dir.x) * off * taper
		if not cabin_rect.has_point(p) and _firm(world, p):
			out[i] = p
	return out


static func _firm(world: RefCounted, xz: Vector2) -> bool:
	var e: float = 0.5
	var dx: float = float(world.height_at(xz + Vector2(e, 0.0))) - float(world.height_at(xz - Vector2(e, 0.0)))
	var dz: float = float(world.height_at(xz + Vector2(0.0, e))) - float(world.height_at(xz - Vector2(0.0, e)))
	return _dry(world, xz) and rad_to_deg(atan(sqrt(dx * dx + dz * dz))) <= 28.0


static func _dry(world: RefCounted, xz: Vector2) -> bool:
	var w: Variant = world.water_at(xz, 720, {})
	if not (w is Dictionary):
		return false
	var wd: Dictionary = w as Dictionary
	return String(wd.get("kind", "")) == "DRY" or float(wd.get("surface_y", INF)) <= float(world.height_at(xz))

