# file: render/chimney_smoke.gd
extends RefCounted

const PUFFS: int = 8
const STEP: float = 0.28
static var _live: Array = []  # 세워 둔 연기(WeakRef)
const CODE: String = """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
uniform vec2 wind_lean;
varying float rise;
void vertex() {
	rise = fract(UV2.x + TIME * 0.12);
	VERTEX.y += (rise - UV2.x) * 2.24;
	VERTEX.x += sin(TIME * 0.7 + rise * 4.0) * 0.12 * rise;
	VERTEX.xz += wind_lean * rise * 2.24;
}
void fragment() {
	float edge = 1.0 - smoothstep(0.15, 0.5, length(UV - vec2(0.5)));
	ALBEDO = vec3(0.72, 0.72, 0.74);
	ALPHA = 0.45 * edge * (1.0 - rise);
}
"""

static func build(cabin: Node3D) -> Dictionary:
	if cabin == null:
		return {"ok": false}
	var chimney: MeshInstance3D = cabin.get_node_or_null("Chimney") as MeshInstance3D
	if chimney == null or chimney.mesh == null:
		return {"ok": false}
	var old: Node = cabin.get_node_or_null("ChimneySmoke")
	if old != null:
		cabin.remove_child(old)
		old.free()
	var box: AABB = chimney.transform * chimney.mesh.get_aabb()
	var top := Vector3(box.get_center().x, box.end.y, box.get_center().z)
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var phases := PackedVector2Array()
	for i: int in PUFFS:
		var side: float = 0.30 + i * 0.07
		var center: Vector3 = top + Vector3(0.0, 0.15 + i * STEP, 0.0)
		for corner: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]:
			vertices.append(center + Vector3((corner.x - 0.5) * side, (0.5 - corner.y) * side, 0.0))
			uvs.append(corner)
			phases.append(Vector2(float(i) / PUFFS, 0.0))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = phases
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var shader := Shader.new()
	shader.code = CODE
	var material := ShaderMaterial.new()
	material.shader = shader
	var smoke := MeshInstance3D.new()
	smoke.name = "ChimneySmoke"
	smoke.mesh = mesh
	smoke.material_override = material
	smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	smoke.custom_aabb = AABB(top - Vector3(1.0, 0.0, 1.0), Vector3(2.0, 3.5, 2.0))
	smoke.extra_cull_margin = 7.0
	cabin.add_child(smoke)
	_live = _live.filter(func(w: WeakRef) -> bool: return w.get_ref() != null)
	_live.append(weakref(smoke))
	return {"ok": true, "puffs": PUFFS}


## 연기를 찾으려고 게임 전체를 훑지 않는다. 세울 때 적어 둔 연기 가운데 root 밑의 것만 바꾼다
static func update(root: Node, wind: Vector2) -> void:
	if root == null:
		return
	for ref: WeakRef in _live:
		var smoke: MeshInstance3D = ref.get_ref() as MeshInstance3D
		if smoke == null or not (smoke == root or root.is_ancestor_of(smoke)):
			continue
		var material: ShaderMaterial = smoke.material_override as ShaderMaterial
		if material == null or material.shader == null:
			continue
		var existing: Variant = material.get_shader_parameter("wind_lean")
		var current: Vector2 = existing as Vector2 if existing is Vector2 else Vector2.ZERO
		var target: Vector2 = Vector2.ZERO
		if wind.is_finite() and wind.length() > 0.00001:
			var lean_deg: float = minf(70.0, wind.length() * (70.0 / 1.5))
			target = _to_local(smoke, wind.normalized()) * tan(deg_to_rad(lean_deg))
		material.set_shader_parameter("wind_lean", current.lerp(target, 0.12))

## 세상의 바람 방향을 돌아선 오두막의 방향으로 바꾼다
static func _to_local(smoke: Node3D, dir: Vector2) -> Vector2:
	var turn: Basis = Basis.IDENTITY
	var at: Node = smoke
	while at is Node3D:
		turn = (at as Node3D).basis * turn
		at = at.get_parent()
	var local: Vector3 = turn.orthonormalized().inverse() * Vector3(dir.x, 0.0, dir.y)
	return Vector2(local.x, local.z)
