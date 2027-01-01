extends RefCounted

const Structures := preload("res://world/structures.gd")
const CampModel := preload("res://render/camp_model.gd")


static func build(camp: Node3D) -> Dictionary:
	if camp == null:
		return {"ok": false}
	var old: Node = camp.get_node_or_null("CampGear")
	if old != null:
		camp.remove_child(old)
		old.free()
	var gear := Node3D.new()
	gear.name = "CampGear"
	camp.add_child(gear)
	var ridge := Structures.Part.new()
	ridge.pole(Vector3(0.0, 1.52, -1.3), Vector3(0.0, 1.52, 1.3), 0.04)
	ridge.attach(gear, "RidgePole", Structures.make_material(6))
	var posts := Structures.Part.new()
	for z: float in [-1.3, 1.3]:
		posts.pole(Vector3(0.0, 0.0, z), Vector3(0.0, 1.52, z), 0.05)
	posts.attach(gear, "EndPosts", Structures.make_material(6))
	var flap := Structures.Part.new()
	var left := Vector3(-1.4, 0.05, -1.3)
	var right := Vector3(1.4, 0.05, -1.3)
	var top := Vector3(0.0, 1.49, -1.3)
	flap.face(left, right, top, top)
	flap.face(right, left, top, top)
	flap.attach(gear, "BackFlap", Structures.make_material(3))
	var roll := Structures.Part.new()
	roll.pole(Vector3(-0.45, 0.2, -0.85), Vector3(0.45, 0.2, -0.85), 0.18)
	roll.attach(gear, "Bedroll", Structures.make_material(3))
	var tripod := Structures.Part.new()
	var apex := Vector3(0.0, 1.5, 2.6)
	for i: int in range(3):
		var angle: float = TAU * float(i) / 3.0 + PI * 0.5
		tripod.pole(Vector3(0.75 * cos(angle), 0.0, 2.6 + 0.75 * sin(angle)), apex, 0.035)
	tripod.pole(apex, Vector3(0.0, 0.98, 2.6), 0.012)
	tripod.attach(gear, "Tripod", Structures.make_material(6))
	var pot := Structures.Part.new()
	pot.pole(Vector3(0.0, 0.72, 2.6), Vector3(0.0, 0.98, 2.6), 0.2)
	pot.attach(gear, "Pot", Structures.make_material(4))
	CampModel.dress(camp)  # 구운 야영지 모델이 있으면 위의 면들 대신 그것을 보인다
	return {"ok": true, "root": gear}
