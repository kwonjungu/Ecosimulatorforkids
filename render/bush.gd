# file: res://render/bush.gd
extends RefCounted

const _KEYS: Array[String] = ["body", "fruit", "stem", "torn"]

func build(parent: Node3D, bushes: Array, meshes: Dictionary, materials: Dictionary, seed_value: int) -> Dictionary:
	if parent == null or bushes.is_empty():
		return {"ok": false}
	for key: String in _KEYS:
		if not meshes.has(key) or not materials.has(key):
			return {"ok": false}
		var mesh: Variant = meshes[key]
		var material: Variant = materials[key]
		if mesh == null or material == null:
			return {"ok": false}
		if not (mesh is Mesh) or not (material is BaseMaterial3D):
			return {"ok": false}
		if (mesh as Mesh).get_surface_count() != 1:
			return {"ok": false}

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value

	var buffers: Dictionary = {
		"body": PackedFloat32Array(),
		"fruit": PackedFloat32Array(),
		"stem": PackedFloat32Array(),
		"torn": PackedFloat32Array(),
	}
	var counts: Dictionary = {
		"body": 0,
		"fruit": 0,
		"stem": 0,
		"torn": 0,
	}

	for bush: Variant in bushes:
		var data: Dictionary = bush as Dictionary
		var position: Vector3 = data["position"] as Vector3
		var mass_value: Variant = data["mass"]
		var eaten: int = int(data["eaten"])
		var angle: float = rng.randf_range(0.0, TAU)
		var scale_value: float = rng.randf_range(0.8, 1.2)
		var body_basis: Basis = Basis(Vector3.UP, angle).scaled(Vector3.ONE * scale_value)
		var body_xf := Transform3D(body_basis, position)
		_append_transform(buffers, counts, "body", body_xf)

		var fruit_count: int = clampi(floori(float(mass_value) / 30.0), 0, 6)
		for i: int in range(6):
			var slot_angle: float = TAU * float(i) / 6.0
			var local_origin := Vector3(0.4 * cos(slot_angle), 0.65, 0.4 * sin(slot_angle))
			var slot_xf: Transform3D = body_xf * Transform3D(Basis(Vector3.UP, slot_angle), local_origin)
			if i == eaten:
				_append_transform(buffers, counts, "stem", slot_xf)
				_append_transform(buffers, counts, "torn", slot_xf)
			elif i < fruit_count:
				_append_transform(buffers, counts, "fruit", slot_xf)

	for key: String in _KEYS:
		var count: int = int(counts[key])
		if count <= 0:
			continue
		var data: PackedFloat32Array = buffers[key]
		var mm := MultiMesh.new()
		mm.use_colors = false
		mm.use_custom_data = false
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = meshes[key] as Mesh
		mm.instance_count = count
		mm.buffer = data
		mm.set_meta("trace_buffer", data)
		var instance := MultiMeshInstance3D.new()
		instance.name = key
		instance.multimesh = mm
		instance.material_override = materials[key] as BaseMaterial3D
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(instance)

	return {"ok": true}

func _append_transform(buffers: Dictionary, counts: Dictionary, key: String, xf: Transform3D) -> void:
	var data: PackedFloat32Array = buffers[key]
	for row: int in range(3):
		data.append(xf.basis.x[row])
		data.append(xf.basis.y[row])
		data.append(xf.basis.z[row])
		data.append(xf.origin[row])
	buffers[key] = data
	counts[key] = int(counts[key]) + 1
