# file: scenes/main_deck.gd
# 물 위에 놓인 길(잔교, 다리, 습지 데크)에 올라서 있는지 본다. 그 위에서는 걷는 수심도 발소리도 물이 아니다.
extends RefCounted

const Structures = preload("res://world/structures.gd")


## 밟고 있는 것의 발소리("plank", "dirt"). 올라서 있지 않으면 "". water는 그 자리의 수심 조회 결과다.
## rise는 앞을 내다볼 때만 준다: 그만큼 걸어가는 동안 계단으로 오를 수 있는 높이. standing은 지금 이미 길 위에 있는가
static func surface(main: Node, feet: Vector3, water: Dictionary, rise: float = 0.0, standing: bool = false) -> String:
	var places: Node = main.get_node_or_null("SettlementRoot")
	if places == null:
		return ""
	var dock: Node3D = places.get_node_or_null("LM_dock") as Node3D
	var judged: Node = null  # 잔교 윗면은 여기서 판정한다. 아래 반복문이 0.9m 기준으로 다시 보면 그 밑 물속이 널판이 된다
	if dock != null and dock.has_meta("dock_plan"):
		var plan: Dictionary = dock.get_meta("dock_plan") as Dictionary
		if plan.has("deck_y") and plan.has("width_m") and plan.has("length_m"):
			judged = dock
			var under: bool = float(water.get("depth", 0.0)) > 0.0 and feet.y < float(water.get("surface_y", 0.0)) - 0.1  # 밀물에 잠긴 진입로 가장자리는 물이다
			if feet.y >= Structures.dock_top(dock, feet) - 0.6 and not under:
				return "plank"
	for child: Node in places.get_children():
		var node: Node3D = child as Node3D
		if node == null:
			continue
		for body_name: String in ["SlabCollision", "DeckCollision", "EndRamps"]:
			if node == judged and body_name == "DeckCollision":
				continue
			var body: Node = node.get_node_or_null(body_name)
			if body != null and _over(body, node.transform.affine_inverse() * feet, node.position.y, water, rise, standing):
				return "plank" if body_name == "DeckCollision" else "rock"  # 돌다리와 돌계단
	return ""


## 충돌 모양(상자, 계단 볼록체) 가운데 하나를 밟고 있는가. 널 사이 틈은 0.05m까지 잇는다.
## 윗면보다 0.9m 넘게 아래면 그 밑(강, 바다)에 있는 것이다. 계단은 아래쪽이 물에 잠기므로 발이 수면 위일 때만 친다
static func _over(body: Node, at: Vector3, base_y: float, water: Dictionary, rise: float = 0.0, standing: bool = false) -> bool:
	for child: Node in body.get_children():
		var shape: CollisionShape3D = child as CollisionShape3D
		if shape == null:
			continue
		if shape.shape is BoxShape3D:
			var half: Vector3 = (shape.shape as BoxShape3D).size * 0.5
			var off: Vector3 = at - shape.position
			if absf(off.x) <= half.x + 0.05 and absf(off.z) <= half.z + 0.05 and off.y + (rise if standing else 0.0) >= half.y - 0.9:
				return true
		elif shape.shape is ConvexPolygonShape3D:
			var low := Vector3(INF, INF, INF)
			var high := Vector3(-INF, -INF, -INF)
			var foot_y: float = -INF  # z 가 가장 작은 끝과 큰 끝의 윗면 높이. 어느 쪽이 발치여도 된다
			var head_y: float = -INF
			for point: Vector3 in (shape.shape as ConvexPolygonShape3D).points:
				low = low.min(point)
				high = high.max(point)
			for point: Vector3 in (shape.shape as ConvexPolygonShape3D).points:
				if point.z < low.z + 0.001:
					foot_y = maxf(foot_y, point.y)
				if point.z > high.z - 0.001:
					head_y = maxf(head_y, point.y)
			if at.x < low.x - 0.05 or at.x > high.x + 0.05 or at.z < low.z - 0.05 or at.z > high.z + 0.05:
				continue
			var ramp: float = lerpf(foot_y, head_y, clampf((at.z - low.z) / maxf(high.z - low.z, 0.001), 0.0, 1.0))
			var y: float = maxf(at.y, minf(ramp, at.y + rise))  # 앞을 볼 때는 거기까지 올라가 있을 높이
			var under: bool = float(water.get("depth", 0.0)) > 0.0 and base_y + y < float(water.get("surface_y", 0.0)) - 0.1
			if y >= ramp - 0.35 and not under:
				return true
	return false
