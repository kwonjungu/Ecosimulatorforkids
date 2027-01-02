# file: res://render/bush.gd
extends RefCounted

const _KEYS: Array[String] = ["body", "fruit", "stem", "torn"]
## 모양이 여러 벌일 때의 노드 이름. "body" 는 첫 모양(비어 있어도 만든다: 다른 코드가 있는지로 본다)
const BODIES: Array[String] = ["body", "body_v1", "body_v2", "body_v3"]
const FARS: Array[String] = ["far_v0", "far_v1", "far_v2", "far_v3"]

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

	var variants: Array = meshes.get("variants", []) as Array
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

	var names: Array[String] = _KEYS.duplicate()
	var shapes: Dictionary = {}
	for i: int in variants.size():
		for pair: Array in [[BODIES[i], "body"], [FARS[i], "far"]]:
			var label: String = pair[0]
			if not names.has(label):
				names.append(label)
			shapes[label] = (variants[i] as Dictionary)[pair[1]]
			buffers[label] = PackedFloat32Array()
			counts[label] = 0

	for bush: Variant in bushes:
		var data: Dictionary = bush as Dictionary
		var position: Vector3 = data["position"] as Vector3
		var mass_value: Variant = data["mass"]
		var eaten: int = int(data["eaten"])
		var angle: float = rng.randf_range(0.0, TAU)
		var scale_value: float = rng.randf_range(0.8, 1.2)
		var label: String = "body"
		var slots: Array = []
		var far: bool = false
		if not variants.is_empty():
			# 같은 자리는 언제나 같은 모양, 방향, 크기
			var own := RandomNumberGenerator.new()
			own.seed = hash([roundi(position.x * 4.0), roundi(position.z * 4.0), seed_value])
			var shape: int = own.randi_range(0, variants.size() - 1)
			angle = own.randf_range(0.0, TAU)
			scale_value = own.randf_range(0.8, 1.25)
			far = bool(data.get("far", false))
			label = FARS[shape] if far else BODIES[shape]
			slots = (variants[shape] as Dictionary)["slots"]
		var body_basis: Basis = Basis(Vector3.UP, angle).scaled(Vector3.ONE * scale_value)
		var body_xf := Transform3D(body_basis, position)
		_append_transform(buffers, counts, label, body_xf)
		if far:
			continue

		var fruit_count: int = clampi(floori(float(mass_value) / 30.0), 0, 6)
		for i: int in range(6):
			var slot_angle: float = TAU * float(i) / 6.0
			var local_origin := Vector3(0.4 * cos(slot_angle), 0.65, 0.4 * sin(slot_angle))
			var slot_xf: Transform3D = body_xf * Transform3D(Basis(Vector3.UP, slot_angle), local_origin)
			if not slots.is_empty():
				slot_xf = body_xf * (slots[i] as Transform3D)  # +X 가 가지 방향
			if i == eaten:
				_append_transform(buffers, counts, "stem", slot_xf)
				_append_transform(buffers, counts, "torn", slot_xf)
			elif i < fruit_count:
				_append_transform(buffers, counts, "fruit", slot_xf)

	for key: String in names:
		var count: int = int(counts[key])
		if count <= 0 and not (key == "body" and not variants.is_empty()):
			continue
		var data: PackedFloat32Array = buffers[key]
		var mm := MultiMesh.new()
		mm.use_colors = false
		mm.use_custom_data = false
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = (shapes[key] if shapes.has(key) else meshes[key]) as Mesh
		mm.instance_count = count
		if count > 0:
			mm.buffer = data
		mm.set_meta("trace_buffer", data)
		var instance := MultiMeshInstance3D.new()
		instance.name = key
		instance.multimesh = mm
		instance.material_override = materials["body" if shapes.has(key) else key] as BaseMaterial3D
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if BODIES.has(key) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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
