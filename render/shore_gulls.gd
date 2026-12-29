# file: render/shore_gulls.gd
extends RefCounted

static func build(dock: Node3D) -> Dictionary:
	if dock == null or not dock.has_meta("length_m") or not dock.has_meta("deck_y"):
		return {"ok": false}
	var length: float = dock.get_meta("length_m")
	var intervals: int = ceili(length / 2.5)
	if intervals < 2:
		return {"ok": false}
	var old: Node = dock.get_node_or_null("ShoreGulls")
	if old != null:
		dock.remove_child(old)
		old.free()
	var holder := Node3D.new()
	holder.name = "ShoreGulls"
	dock.add_child(holder)
	var top: float = float(dock.get_meta("deck_y")) + 0.95
	var seats: Array = [[intervals, -1.08, 0.4], [intervals - 1, 1.08, -1.9], [intervals - 2, -1.08, 2.6]]
	for n: int in 3:
		var gull := _gull()
		gull.name = "Gull_%d" % n
		gull.position = Vector3(seats[n][1], top, minf(seats[n][0] * 2.5, length))
		gull.rotation.y = seats[n][2]
		holder.add_child(gull)
	return {"ok": true, "count": 3}

static func _paint(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.9
	return mat

static func _part(gull: Node3D, label: String, mesh: Mesh, at: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = label
	mi.mesh = mesh
	mi.position = at
	mi.scale = size
	mi.material_override = mat
	gull.add_child(mi)
	return mi

static func _gull() -> Node3D:
	var gull := Node3D.new()
	var ball := SphereMesh.new()
	ball.radius = 0.5
	ball.height = 1.0
	var white := _paint(Color(0.93, 0.93, 0.91))
	var grey := _paint(Color(0.52, 0.55, 0.60))
	var orange := _paint(Color(0.92, 0.66, 0.16))
	_part(gull, "Body", ball, Vector3(0.0, 0.16, 0.0), Vector3(0.34, 0.17, 0.15), white)
	_part(gull, "Head", ball, Vector3(0.15, 0.27, 0.0), Vector3(0.11, 0.10, 0.09), white)
	_part(gull, "WingL", ball, Vector3(-0.05, 0.18, -0.065), Vector3(0.34, 0.10, 0.04), grey)
	_part(gull, "WingR", ball, Vector3(-0.05, 0.18, 0.065), Vector3(0.34, 0.10, 0.04), grey)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.018
	cone.height = 0.08
	var beak := _part(gull, "Beak", cone, Vector3(0.23, 0.265, 0.0), Vector3.ONE, orange)
	beak.rotation.z = -PI * 0.5
	var leg := CylinderMesh.new()
	leg.top_radius = 0.01
	leg.bottom_radius = 0.01
	leg.height = 0.1
	_part(gull, "LegL", leg, Vector3(0.0, 0.05, -0.03), Vector3.ONE, orange)
	_part(gull, "LegR", leg, Vector3(0.0, 0.05, 0.03), Vector3.ONE, orange)
	return gull
