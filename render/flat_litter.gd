# file: render/flat_litter.gd
# 갯벌에 조개껍데기, 떠밀려 온 풀, 자갈을 뭉쳐 놓는다. 배치 표(world/scatter_rules.gd)와 따로, 가까운 둘레만 그린다
extends RefCounted

const KINDS: PackedStringArray = ["shells", "wrack_line", "beach_stones"]
const RADIUS := 40.0
const STEP := 2.0
const MOVE := 16.0

## 놓을 자리 [종류 번호, x, z, 돌림, 크기]. 자리만으로 정해져 다시 지어도 같다
static func spots(world: Object, center: Vector2) -> Array:
	var out: Array = []
	var drift := FastNoiseLite.new()
	drift.seed = 505
	drift.frequency = 1.0 / 13.0
	var reach: int = int(RADIUS / STEP)
	var base := Vector2i(floori(center.x / STEP), floori(center.y / STEP))
	for dz in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			var cell: Vector2i = base + Vector2i(dx, dz)
			var rng := RandomNumberGenerator.new()
			rng.seed = hash(cell)
			var at := (Vector2(cell) + Vector2(rng.randf(), rng.randf())) * STEP
			if drift.get_noise_2d(at.x, at.y) < 0.18 or rng.randf() > 0.55 or at.distance_to(center) > RADIUS:
				continue
			if String(world.biome_at(at)) != "ESTUARY":
				continue
			var h: float = float(world.height_at(at))
			if h < -0.1 or h > 1.6:
				continue
			var roll: float = rng.randf()
			var kind: int = 0 if roll < 0.55 else (1 if roll < 0.85 else 2)
			out.append([kind, at.x, at.y, rng.randf() * TAU, rng.randf_range(0.6, 1.1)])
	return out

static func update(parent: Node3D, world: Object, assets: Dictionary, player_xz: Vector2) -> void:
	var root: Node3D = parent.get_node_or_null("FlatLitter") as Node3D
	if root != null and (root.get_meta("center") as Vector2).distance_to(player_xz) < MOVE:
		return
	if root == null:
		root = Node3D.new()
		root.name = "FlatLitter"
		parent.add_child(root)
	root.set_meta("center", player_xz)
	for old: Node in root.get_children():
		root.remove_child(old)
		old.free()
	var by_mesh: Dictionary = {}
	for s: Array in spots(world, player_xz):
		var variants: Array = assets.get(KINDS[int(s[0])], [])
		if variants.is_empty():
			continue
		var variant: Dictionary = variants[absi(hash(Vector2(s[1], s[2]))) % variants.size()]
		var lods: Array = variant.get("lods", [])
		if lods.is_empty():
			continue
		var scale: float = float(s[4])
		var y: float = float(world.height_at(Vector2(s[1], s[2]))) - float(variant.get("height", 0.0)) * scale * 0.2
		var list: Array = by_mesh.get_or_add(lods[0], [])
		list.append(Transform3D(Basis(Vector3.UP, float(s[3])).scaled(Vector3.ONE * scale), Vector3(s[1], y, s[2])))
	for mesh: Mesh in by_mesh:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = (by_mesh[mesh] as Array).size()
		for i in mm.instance_count:
			mm.set_instance_transform(i, by_mesh[mesh][i])
			mm.set_instance_custom_data(i, Color(0.5, 0.5, 0.5, 0.6))
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.visibility_range_end = RADIUS + 15.0
		root.add_child(node)
