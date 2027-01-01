extends RefCounted
## 새 물에서 뜬 것(수련, 개구리밥)은 그려지는 수면을 따라 오르내린다. 물이 없어지면 바닥에 눕는다.
## 놓을 때의 수면(720분)에서 잰 높이 차를 지킨다. 물때가 2 cm 넘게 바뀌었거나 새로 지은 묶음만 다시 놓는다.
const Water := preload("res://world/water.gd")
const KINDS: Array[String] = ["lily_pads", "lily_flower", "duckweed"]
const BUDGET_USEC := 500

static func run(view: RefCounted, world: RefCounted, minute: int, weather: Dictionary) -> int:
	if not Water.unified or not world.has_method("wade_water_at"):
		return 0
	var groups: Variant = view.get("_groups")
	if not groups is Dictionary:
		return 0
	var key := Vector2i(roundi(Water.tide_height(minute) * 50.0), roundi(Water.wet_level(weather) * 50.0))
	var start := Time.get_ticks_usec()
	var moved := 0
	for g: Dictionary in (groups as Dictionary).values():
		var node: Variant = g.get("node", null)
		if not KINDS.has(String(g.get("kind", ""))) or not is_instance_valid(node):
			continue
		if g.get("float_key") == key and g.get("float_node") == node:
			continue
		var mm: MultiMesh = (node as MultiMeshInstance3D).multimesh
		if g.get("float_node") != node:  # 처음이거나 다시 지은 묶음: 놓인 높이와 그때 수면의 차를 적어 둔다
			var base: PackedFloat32Array = (mm.get_meta("trace_buffer") as PackedFloat32Array).duplicate()
			var lift := PackedFloat32Array()
			for i: int in mm.instance_count:
				var at := Vector2(base[i * 16 + 3] + node.position.x, base[i * 16 + 11] + node.position.z)
				lift.append(base[i * 16 + 7] + node.position.y - float(world.wade_water_at(at, 720, {}).get("surface_y", 0.0)))
			g["float_base"] = base
			g["float_lift"] = lift
			g["float_node"] = node
		var buffer: PackedFloat32Array = (g["float_base"] as PackedFloat32Array).duplicate()
		for i: int in mm.instance_count:
			var at := Vector2(buffer[i * 16 + 3] + node.position.x, buffer[i * 16 + 11] + node.position.z)
			buffer[i * 16 + 7] = float(world.wade_water_at(at, minute, weather).get("surface_y", 0.0)) + float(g["float_lift"][i]) - node.position.y
		mm.set_buffer(buffer)
		mm.set_meta("trace_buffer", buffer)
		node.set_meta("trace_buffer", buffer)
		g["float_key"] = key
		moved += mm.instance_count
		if Time.get_ticks_usec() - start > BUDGET_USEC:
			break
	return moved
