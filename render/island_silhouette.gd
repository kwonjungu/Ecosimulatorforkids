# file: render/island_silhouette.gd
extends RefCounted

const _GRID_N: int = 65
const _STEP_M: float = 32.0
const _ORIGIN_M: float = -1024.0
const _OFFSET_M: float = -1.5
const _DISCARD_RADIUS_M: float = 240.0
const _FAR_CAM: Vector2 = Vector2(1000000.0, 1000000.0)

var _material: ShaderMaterial = null

func build(parent: Node3D, world: RefCounted) -> Dictionary:
	if parent == null or not is_instance_valid(parent):
		return {"ok": false}
	if world == null or not is_instance_valid(world):
		return {"ok": false}
	if not world.has_method("height_at") or not world.has_method("biome_at"):
		return {"ok": false}

	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(_GRID_N * _GRID_N)
	var colors: PackedColorArray = PackedColorArray()
	colors.resize(_GRID_N * _GRID_N)
	var cover: PackedVector2Array = PackedVector2Array()  # 숲과 풀밭의 몫
	cover.resize(_GRID_N * _GRID_N)
	var dry: PackedVector2Array = PackedVector2Array()  # 뭍이면 1
	dry.resize(_GRID_N * _GRID_N)
	var max_height: float = -1000000000.0

	for iz: int in range(_GRID_N):
		var z: float = _ORIGIN_M + float(iz) * _STEP_M
		for ix: int in range(_GRID_N):
			var x: float = _ORIGIN_M + float(ix) * _STEP_M
			var base_y: float = float(world.height_at(Vector2(x, z)))
			if not is_finite(base_y):
				return {"ok": false}
			var biome: String = String(world.biome_at(Vector2(x, z)))
			var y: float = base_y + _OFFSET_M
			if biome == "LOWLAND_FOREST":
				y += _jag_for(ix, iz)
			if not is_finite(y):
				return {"ok": false}
			var idx: int = iz * _GRID_N + ix
			heights[idx] = y
			colors[idx] = (_color_for(biome) if biome == "OCEAN" else _shade(_color_for(biome), ix, iz, base_y)).srgb_to_linear()
			# 높은 곳일수록 풀이 성겨 바위색이 드러난다(_shade와 같은 높이)
			var green: float = 1.0 - clampf((base_y - 40.0) / 50.0, 0.0, 1.0) * 0.6
			cover[idx] = Vector2(green if biome == "LOWLAND_FOREST" else 0.0, green if biome in ["MEADOW", "FRESHWATER", "ESTUARY"] else (0.45 if biome == "RIDGE" else 0.0))
			dry[idx] = Vector2(0.0 if biome == "OCEAN" else 1.0, 0.0)
			if y > max_height:
				max_height = y

	var vertices: PackedVector3Array = PackedVector3Array()
	vertices.resize(_GRID_N * _GRID_N)
	var normals: PackedVector3Array = PackedVector3Array()
	normals.resize(_GRID_N * _GRID_N)
	for iz: int in range(_GRID_N):
		var z: float = _ORIGIN_M + float(iz) * _STEP_M
		for ix: int in range(_GRID_N):
			var x: float = _ORIGIN_M + float(ix) * _STEP_M
			var idx: int = iz * _GRID_N + ix
			vertices[idx] = Vector3(x, heights[idx], z)
			normals[idx] = _normal_for(heights, ix, iz)

	var indices: PackedInt32Array = PackedInt32Array()
	indices.resize((_GRID_N - 1) * (_GRID_N - 1) * 6)
	var pos: int = 0
	for iz: int in range(_GRID_N - 1):
		for ix: int in range(_GRID_N - 1):
			var a: int = iz * _GRID_N + ix
			var b: int = a + 1
			var c: int = a + _GRID_N
			var d: int = c + 1
			indices[pos] = a
			pos += 1
			indices[pos] = b
			pos += 1
			indices[pos] = c
			pos += 1
			indices[pos] = b
			pos += 1
			indices[pos] = d
			pos += 1
			indices[pos] = c
			pos += 1

	var old: Node = parent.get_node_or_null("IslandSilhouette")
	if old != null:
		old.queue_free()
		parent.remove_child(old)

	var root: Node3D = Node3D.new()
	root.name = "IslandSilhouette"
	root.position = Vector3.ZERO
	parent.add_child(root)

	var mesh_instance: MeshInstance3D = MeshInstance3D.new()
	mesh_instance.name = "SilhouetteMesh"
	mesh_instance.position = Vector3.ZERO
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = cover
	arrays[Mesh.ARRAY_TEX_UV2] = dry
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh_instance.mesh = mesh

	var material: ShaderMaterial = ShaderMaterial.new()
	var shader: Shader = Shader.new()
	shader.code = _shader_code()
	material.shader = shader
	material.set_shader_parameter("cam_xz", _FAR_CAM)
	material.set_shader_parameter("discard_radius_m", _DISCARD_RADIUS_M)
	mesh_instance.material_override = material
	_material = material

	root.add_child(mesh_instance)

	var triangles: int = indices.size() / 3
	if indices.is_empty():
		triangles = vertices.size() / 3
	return {"ok": true, "root": root, "triangles": triangles, "vertices": vertices.size(), "max_height": max_height}

func update_camera(cam_pos: Vector3) -> Dictionary:
	if _material == null or not is_instance_valid(_material):
		return {"ok": false}
	if not is_finite(cam_pos.x) or not is_finite(cam_pos.y) or not is_finite(cam_pos.z):
		return {"ok": false}
	var cam_xz: Vector2 = Vector2(cam_pos.x, cam_pos.z)
	_material.set_shader_parameter("cam_xz", cam_xz)
	return {"ok": true, "cam_xz": cam_xz}

func _jag_for(ix: int, iz: int) -> float:
	var h: int = ix * 374761393 + iz * 668265263 + 974634
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	var bucket: int = abs(h % 4001)
	return 8.0 + float(bucket) / 1000.0

func _color_for(biome: String) -> Color:
	match biome:
		"OCEAN":
			return Color(0.16, 0.32, 0.42)
		"BEACH":
			return Color(0.76, 0.68, 0.50)
		"ROCKY_SHORE":
			return Color(0.42, 0.42, 0.40)
		"ESTUARY":
			return Color(0.45, 0.52, 0.38)
		"MEADOW":
			return Color(0.38, 0.52, 0.26)
		"LOWLAND_FOREST":
			return Color(0.18, 0.34, 0.20)
		"RIDGE":
			return Color(0.55, 0.53, 0.48)
		"FRESHWATER":
			return Color(0.30, 0.48, 0.44)
		_:
			return Color(0.38, 0.52, 0.26)

func _normal_for(heights: PackedFloat32Array, ix: int, iz: int) -> Vector3:
	var idx: int = iz * _GRID_N + ix
	var dhdx: float = 0.0
	if ix > 0 and ix < _GRID_N - 1:
		dhdx = (heights[idx + 1] - heights[idx - 1]) / (2.0 * _STEP_M)
	elif ix == 0:
		dhdx = (heights[idx + 1] - heights[idx]) / _STEP_M
	else:
		dhdx = (heights[idx] - heights[idx - 1]) / _STEP_M
	var dhdz: float = 0.0
	if iz > 0 and iz < _GRID_N - 1:
		dhdz = (heights[idx + _GRID_N] - heights[idx - _GRID_N]) / (2.0 * _STEP_M)
	elif iz == 0:
		dhdz = (heights[idx + _GRID_N] - heights[idx]) / _STEP_M
	else:
		dhdz = (heights[idx] - heights[idx - _GRID_N]) / _STEP_M
	return Vector3(-dhdx, 1.0, -dhdz).normalized()

func _shader_code() -> String:
	return "shader_type spatial;\n" \
		+ "render_mode cull_disabled, depth_draw_opaque;\n" \
		+ "uniform vec2 cam_xz = vec2(1000000.0, 1000000.0);\n" \
		+ "uniform float discard_radius_m : hint_range(0.0, 1000.0) = 240.0;\n" \
		+ "varying vec2 world_xz;\n" \
		+ "float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }\n" \
		+ "float lumps(vec2 p) {\n" \
		+ "\tvec2 i = floor(p);\n" \
		+ "\tvec2 f = fract(p);\n" \
		+ "\tf = f * f * (3.0 - 2.0 * f);\n" \
		+ "\treturn mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);\n" \
		+ "}\n" \
		+ "void vertex() {\n" \
		+ "\tworld_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;\n" \
		+ "}\n" \
		+ "void fragment() {\n" \
		+ "\tif (length(world_xz - cam_xz) < discard_radius_m) {\n" \
		+ "\t\tdiscard;\n" \
		+ "\t}\n" \
		+ "\t// UV.x 숲, UV.y 풀밭의 몫. 나무 머리(8m)와 숲 덩어리(30m), 넓은 색 바뀜(110m)을 얼룩으로 만든다\n" \
		+ "\tvec2 q = world_xz + 5.0 * vec2(lumps(world_xz * 0.06), lumps(world_xz.yx * 0.06 + 9.0));\n" \
		+ "\tfloat px = max(length(dFdx(world_xz)), length(dFdy(world_xz)));\n" \
		+ "\tfloat crown = mix(0.5, lumps(q * 0.125), 1.0 - smoothstep(4.0, 12.0, px));\n" \
		+ "\tfloat stand = lumps(q * 0.033 + 17.0);\n" \
		+ "\tfloat wide = lumps(world_xz * 0.009 + 5.0);\n" \
		+ "\tfloat tone = crown * 0.5 + stand * 0.5;\n" \
		+ "\tfloat bright = clamp(dot(COLOR.rgb, vec3(0.3, 0.59, 0.11)), 0.0, 1.0);\n" \
		+ "\tvec3 wood = mix(vec3(0.032, 0.050, 0.020), vec3(0.120, 0.135, 0.045), smoothstep(0.22, 0.78, tone)) * (0.80 + 0.40 * wide) * clamp(bright / 0.075, 0.7, 1.4);\n" \
		+ "\tvec3 field = mix(vec3(0.115, 0.140, 0.045), vec3(0.235, 0.190, 0.080), smoothstep(0.42, 0.72, wide * 0.55 + stand * 0.45)) * (0.72 + 0.56 * tone) * clamp(bright / 0.195, 0.7, 1.4);\n" \
		+ "\tvec3 land = COLOR.rgb * (1.0 + (tone - 0.5) * 0.35 * UV2.x);\n" \
		+ "\tland = mix(land, field, clamp(UV.y, 0.0, 1.0));\n" \
		+ "\tland = mix(land, wood, clamp(UV.x, 0.0, 1.0));\n" \
		+ "\tALBEDO = land;\n" \
		+ "\tROUGHNESS = 0.95;\n" \
		+ "\tSPECULAR = 0.0;\n" \
		+ "}\n"

func _shade(base: Color, ix: int, iz: int, y: float) -> Color:
	var k: int = posmod(ix * 73856093 ^ iz * 19349663, 25)
	var factor: float = 1.0 + 0.01 * float(posmod(k + 12, 25) - 12)
	var lit: Color = Color(clampf(base.r * factor, 0.0, 1.0), clampf(base.g * factor, 0.0, 1.0), clampf(base.b * factor, 0.0, 1.0), base.a)
	var t: float = clampf((y - 40.0) / 50.0, 0.0, 1.0) * 0.6
	return lit.lerp(_color_for("RIDGE"), t)
