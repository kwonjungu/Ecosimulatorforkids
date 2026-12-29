# file: scenes/motion_wings.gd
extends RefCounted

const WHITE := Color(0.96, 0.96, 0.93)
const SHADE := Color(0.82, 0.84, 0.86)
const DARK := Color(0.24, 0.26, 0.30)

var _rng := RandomNumberGenerator.new()
var _material: StandardMaterial3D = null

func tick(host: Variant, delta: float) -> Dictionary:
	if host == null or not (host is Object):
		return {"ok": false}
	if not host.has_meta("animal_views") or not host.has_meta("animal_renderer"):
		return {"ok": false}
	var world: Variant = host.get("_world")
	if world == null or not world.has_method("height_at"):
		return {"ok": false}
	var views: Variant = host.get_meta("animal_views")
	var renderer: Variant = host.get_meta("animal_renderer")
	if not (views is Dictionary) or renderer == null:
		return {"ok": false}
	var species: Variant = renderer.get("_species")
	if not (species is Dictionary):
		return {"ok": false}
	var dt: float = clampf(delta, 0.0, 0.1) if is_finite(delta) else 0.0
	var count: int = 0
	for key: Variant in views:
		if str(species.get(key, "")) != "A08":
			continue
		var node: Variant = views[key]
		if not is_instance_valid(node) or not (node is Node3D):
			continue
		var view: Node3D = node
		var height: float = view.position.y - float(world.height_at(Vector2(view.position.x, view.position.z)))
		var wings: Node3D = view.get_node_or_null("Wings") as Node3D
		if height > 3.0:
			if wings == null:
				wings = _build(view)
			wings.visible = true
		elif height < 1.0 and wings != null:
			wings.visible = false
		if wings != null and wings.visible:
			count += 1
			_flap(wings, dt)
	return {"ok": true, "count": count}

func _flap(wings: Node3D, dt: float) -> void:
	var state: Dictionary = wings.get_meta("state")
	state["left"] = float(state["left"]) - dt
	if float(state["left"]) <= 0.0:
		state["glide"] = not bool(state["glide"])
		state["left"] = _rng.randf_range(1.2, 2.0) if state["glide"] else _rng.randf_range(3.0, 6.0)
	var shoulder: float = state["shoulder"]
	var elbow: float = state["elbow"]
	if state["glide"]:
		shoulder = move_toward(shoulder, 0.12, 2.5 * dt)
		elbow = move_toward(elbow, 0.0, 2.5 * dt)
	else:
		state["phase"] = fmod(float(state["phase"]) + TAU * 2.2 * dt, TAU)
		shoulder = move_toward(shoulder, 0.55 * sin(float(state["phase"])), 9.0 * dt)
		elbow = move_toward(elbow, 0.35 * sin(float(state["phase"]) - 0.7), 9.0 * dt)
	state["shoulder"] = shoulder
	state["elbow"] = elbow
	for side: float in [-1.0, 1.0]:
		var wing: Node3D = wings.get_node("WingL" if side < 0.0 else "WingR")
		wing.rotation.z = shoulder * side
		(wing.get_node("Tip") as Node3D).rotation.z = elbow * side

func _build(view: Node3D) -> Node3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.vertex_color_use_as_albedo = true
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_material.roughness = 0.85
	var wings := Node3D.new()
	wings.name = "Wings"
	view.add_child(wings)
	for side: float in [-1.0, 1.0]:
		var wing := Node3D.new()
		wing.name = "WingL" if side < 0.0 else "WingR"
		wing.position = Vector3(0.09 * side, 0.6, -0.08)
		wings.add_child(wing)
		wing.add_child(_mesh("Inner", side, [Vector3(0.0, -0.10, 0.0), Vector3(0.18, -0.12, 0.0), Vector3(0.35, -0.10, 0.0), Vector3(0.35, 0.13, 0.0), Vector3(0.20, 0.17, 0.0), Vector3(0.0, 0.11, 0.0)], [WHITE, WHITE, WHITE, SHADE, SHADE, SHADE]))
		var tip := Node3D.new()
		tip.name = "Tip"
		tip.position = Vector3(0.35 * side, 0.0, 0.0)
		wing.add_child(tip)
		tip.add_child(_mesh("Outer", side, [Vector3(0.0, -0.10, 0.0), Vector3(0.20, -0.08, 0.0), Vector3(0.36, -0.03, 0.0), Vector3(0.27, 0.01, 0.0), Vector3(0.34, 0.06, 0.0), Vector3(0.22, 0.06, 0.0), Vector3(0.25, 0.12, 0.0), Vector3(0.0, 0.13, 0.0)], [WHITE, WHITE, DARK, WHITE, DARK, WHITE, DARK, SHADE]))
	_rng.seed = hash(view.get_instance_id())
	wings.set_meta("state", {"phase": _rng.randf_range(0.0, TAU), "glide": false, "left": _rng.randf_range(3.0, 6.0), "shoulder": 0.0, "elbow": 0.0})
	return wings

# outline: (바깥쪽 x, 앞뒤 z, 0). 첫 점을 축으로 부채꼴로 잇는다.
func _mesh(part: String, side: float, outline: Array, tones: Array) -> MeshInstance3D:
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var normals := PackedVector3Array()
	for i: int in range(1, outline.size() - 1):
		for k: int in [0, i, i + 1]:
			var p: Vector3 = outline[k]
			vertices.append(Vector3(p.x * side, 0.0, p.y))
			colors.append(tones[k])
			normals.append(Vector3.UP)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var instance := MeshInstance3D.new()
	instance.name = part
	instance.mesh = mesh
	instance.material_override = _material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return instance
