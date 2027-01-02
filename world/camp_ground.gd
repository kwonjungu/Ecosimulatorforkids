extends RefCounted
# 오두막 마당의 밟힌 땅(t107): 문에서 사립으로, 불자리와 물통과 장작더미로 풀이 닳아 흙이 비친다.
# 놓기가 끝난 위에 얇은 그물 하나를 얹는다(난수 차례를 건드리지 않는다). 가장자리는 들쭉날쭉 풀 속으로 스며든다

const CELL := 0.25
const FROM := Vector2(-6.0, -1.0)
const TO := Vector2(8.0, 9.5)
const LIFT := 0.015
const MOST := 0.88
# [점들, 반폭]. 점 하나는 둥근 자리. 오두막 가운데에서 잰 m
const WAYS := [
	[[Vector2(0.0, 2.8), Vector2(0.15, 4.6), Vector2(-0.1, 6.4), Vector2(0.1, 8.6)], 0.8],
	[[Vector2(0.4, 3.6), Vector2(2.2, 4.2), Vector2(4.2, 3.7)], 0.45],
	[[Vector2(-0.4, 3.7), Vector2(-2.6, 2.6), Vector2(-3.9, 0.6)], 0.38],
	[[Vector2(4.6, 3.6)], 1.35],
	[[Vector2(2.9, 4.4)], 0.65],
]

## 밟힌 정도 0..MOST. p 는 오두막 가운데에서 잰 자리
static func worn(p: Vector2) -> float:
	var rough := (_noise(p * 2.3) - 0.5) * 0.7 + (_noise(p * 6.1 + Vector2(17.0, 5.0)) - 0.5) * 0.35
	var best := 0.0
	for way: Array in WAYS:
		var pts: Array = way[0]
		var d := p.distance_to(pts[0])
		for k in range(1, pts.size()):
			d = minf(d, p.distance_to(Geometry2D.get_closest_point_to_segment(p, pts[k - 1], pts[k])))
		var half: float = way[1]
		best = maxf(best, 1.0 - smoothstep(half * 0.45, half + 0.35, d + rough))
	return best * MOST * (0.72 + 0.28 * _noise(p * 3.7 + Vector2(3.0, 31.0)))

static func _noise(p: Vector2) -> float:
	var i := p.floor()
	var f := p - i
	f = f * f * (Vector2(3.0, 3.0) - 2.0 * f)
	var h := func(at: Vector2) -> float: return fposmod(sin(at.dot(Vector2(12.9898, 78.233))) * 43758.5453, 1.0)
	return lerpf(lerpf(h.call(i), h.call(i + Vector2(1.0, 0.0)), f.x), lerpf(h.call(i + Vector2(0.0, 1.0)), h.call(i + Vector2.ONE), f.x), f.y)

static func build(parent: Node3D, world: RefCounted, cabin: Vector2, textures: Dictionary) -> MeshInstance3D:
	var nx := int((TO.x - FROM.x) / CELL) + 1
	var nz := int((TO.y - FROM.y) / CELL) + 1
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for z in nz:
		for x in nx:
			var at := FROM + Vector2(x, z) * CELL
			var xz := cabin + at
			verts.append(Vector3(xz.x, float(world.height_at(xz)) + LIFT, xz.y))
			colors.append(Color(0.36, 0.27, 0.17, worn(at)))
	for z in nz - 1:
		for x in nx - 1:
			var i := z * nx + x
			if maxf(maxf(colors[i].a, colors[i + 1].a), maxf(colors[i + nx].a, colors[i + nx + 1].a)) > 0.01:
				indices.append_array([i, i + 1, i + nx + 1, i, i + nx + 1, i + nx])
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 1.0
	# 길 띠와 같은 흙 그림. albedo_color 는 그림의 평균을 1 로 되돌린다
	if textures.get("ground_soil_albedo", null) is Texture2D:
		mat.albedo_texture = textures["ground_soil_albedo"]
		mat.albedo_color = Color(2.6, 2.9, 3.3)
		mat.uv1_triplanar = true
		mat.uv1_world_triplanar = true
		mat.uv1_scale = Vector3(0.4, 0.4, 0.4)
	var node := MeshInstance3D.new()
	node.name = "WornYard"
	node.mesh = mesh
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)
	return node
