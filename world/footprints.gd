# file: world/footprints.gd
# 시설이 차지한 땅. 덤불과 흩뿌림은 이 안에 그리지 않는다.
extends RefCounted

## [{"t": 시설의 자리, "r": 시설 좌표의 네모, "long": 길게 뻗은 것인가}]. main 아래 SettlementRoot를 본다
static func of(main: Node, only: Array = []) -> Array:
	var out: Array = []
	var places: Node = main.get_node_or_null("SettlementRoot") if main != null else null
	if places == null:
		return out
	for child: Node in places.get_children():
		var node := child as Node3D
		if node == null or not node.has_meta("structure_type") or not (only.is_empty() or only.has(String(node.get_meta("structure_type")))):
			continue
		match String(node.get_meta("structure_type")):
			"cabin":
				_add(out, node.transform, Rect2(-3.2, -2.8, 6.4, 7.2))
			"camp":
				_add(out, node.transform, Rect2(-2.0, -1.6, 4.0, 5.4))
			"lookout":
				_add(out, node.transform, Rect2(-2.0, -2.0, 4.0, 4.8))
			"upo_boats":
				_add(out, node.transform, Rect2(-3.5, -3.5, 7.0, 7.0), true)  # 배가 풀과 고사리에 묻히지 않게
			"upo_blind":
				_add(out, node.transform, Rect2(-2.0, -1.4, 4.0, 4.0), true)
			"farmland":
				_add(out, node.transform, Rect2(-2.6, -1.9, 5.2, 3.8))
			"bridge":
				# 끝의 돌계단(EndRamps)까지 비운다
				var near: float = -8.2
				var far: float = 8.2
				var ramps: Node = node.get_node_or_null("EndRamps")
				for part: Node in ramps.get_children() if ramps != null else []:
					var shape: CollisionShape3D = part as CollisionShape3D
					if shape != null and shape.shape is ConvexPolygonShape3D:
						for point: Vector3 in (shape.shape as ConvexPolygonShape3D).points:
							near = minf(near, point.z)
							far = maxf(far, point.z)
				_add(out, node.transform, Rect2(-2.1, near, 4.2, far - near), true)
			"wetland_deck":
				var back: float = -3.1
				var body: Node = node.get_node_or_null("DeckCollision")
				for part: Node in body.get_children() if body != null else []:
					var shape: CollisionShape3D = part as CollisionShape3D
					if shape != null and shape.shape is ConvexPolygonShape3D:
						for point: Vector3 in (shape.shape as ConvexPolygonShape3D).points:
							back = minf(back, point.z)
				_add(out, node.transform, Rect2(-1.2, back, 2.4, 3.1 - back), true)
			"dock":
				var plan: Dictionary = node.get_meta("dock_plan", {})
				_add(out, node.transform, Rect2(-1.35, -0.4, 2.7, float(plan.get("length_m", 0.0)) + 0.4), true)
				var walkway := node.get_node_or_null("Walkway") as Node3D
				if walkway != null:
					_add(out, node.transform * walkway.transform, Rect2(-1.1, 0.0, 2.2, float(walkway.get_meta("reach", 0.0))), true)
	return out

## 비를 가리는 시설. 밭과 배 자리는 하늘이 열려 있다
const ROOFED: Array = ["cabin", "camp", "lookout", "upo_blind", "bridge", "wetland_deck", "dock"]

static func _add(out: Array, t: Transform3D, r: Rect2, long: bool = false) -> void:
	out.append({"t": t, "r": r, "long": long})

## 풀과 열매가 솟으면 안 되는 곳: 집, 야영지, 전망대, 밭 (길게 뻗은 시설 빼고)
static func rooms(main: Node) -> Array:
	return of(main).filter(func(row: Dictionary) -> bool: return not row["long"])

## 오두막 벽 안인가. 안에서는 줍기가 없다
static func in_cabin(main: Node, xz: Vector2) -> bool:
	var places: Node = main.get_node_or_null("SettlementRoot") if main != null else null
	for child: Node in places.get_children() if places != null else []:
		var node := child as Node3D
		if node != null and String(node.get_meta("structure_type", "")) == "cabin":
			if inside([{"t": node.transform, "r": Rect2(-2.75, -2.35, 5.5, 4.7)}], xz, 0.0):
				return true
	return false

static func inside(rects: Array, xz: Vector2, margin: float) -> bool:
	for row: Dictionary in rects:
		var at: Vector3 = (row["t"] as Transform3D).affine_inverse() * Vector3(xz.x, (row["t"] as Transform3D).origin.y, xz.y)
		if (row["r"] as Rect2).grow(margin).has_point(Vector2(at.x, at.z)):
			return true
	return false

## 발자국 안의 점을 가장 가까운 마른 바깥 자리로 옮긴다. 밖이면 그대로 돌려준다
static func clear_spot(rects: Array, xz: Vector2, margin: float, world: Object) -> Vector2:
	if not inside(rects, xz, margin):
		return xz
	for step: int in range(1, 41):
		var radius: float = 0.5 * step
		for k: int in 16:
			var at: Vector2 = xz + Vector2.from_angle(TAU * k / 16.0) * radius
			if inside(rects, at, margin):
				continue
			if world != null and world.has_method("water_at") and String((world.call("water_at", at, 720, {}) as Dictionary).get("kind", "DRY")) != "DRY":
				continue
			return at
	return xz

## 길게 뻗은 시설(부두, 다리, 데크)을 덮는 작은 네모들. 흩뿌림의 비울 곳에 더한다
static func strips(rects: Array) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for row: Dictionary in rects:
		if not row["long"]:
			continue
		var r: Rect2 = row["r"]
		var side: float = r.size.x + 0.6
		var z: float = r.position.y
		while z < r.end.y + 0.75:
			var at: Vector3 = (row["t"] as Transform3D) * Vector3(r.position.x + r.size.x * 0.5, 0.0, minf(z, r.end.y))
			out.append(Rect2(Vector2(at.x, at.z) - Vector2(side, side) * 0.5, Vector2(side, side)))
			z += 1.5
	return out
