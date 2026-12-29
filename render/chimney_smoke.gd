# file: render/chimney_smoke.gd
extends RefCounted

const PUFFS: int = 8
const STEP: float = 0.28
const CODE: String = """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
varying float rise;
void vertex() {
	rise = fract(UV2.x + TIME * 0.12);
	VERTEX.y += (rise - UV2.x) * 2.24;
	VERTEX.x += sin(TIME * 0.7 + rise * 4.0) * 0.12 * rise;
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
	cabin.add_child(smoke)
	return {"ok": true, "puffs": PUFFS}
