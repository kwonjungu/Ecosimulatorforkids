extends RefCounted
## 나무 밑동 둘레 땅의 옅은 그늘(t94). 가까운 나무에만 둔다. 비추는 그늘(Decal)이라 비탈에도 붙는다

const KINDS: Array[String] = ["tree_conifer", "tree_broad", "wind_pine", "willow_old", "willow_young", "zelkova", "dead_snag", "hornbeam"]
const NEAR := 45.0   # 이보다 가까운 묶음에 만든다
const FAR := 60.0    # 이보다 멀어지면 지운다
const DARK := 0.75   # 가운데의 진하기

static var _blot: GradientTexture2D = null


static func blot() -> GradientTexture2D:
	if _blot == null:
		var ramp := Gradient.new()
		ramp.offsets = PackedFloat32Array([0.0, 0.3, 0.65, 1.0])
		ramp.colors = PackedColorArray([Color(0.06, 0.05, 0.03, DARK), Color(0.06, 0.05, 0.03, DARK * 0.9), Color(0.06, 0.05, 0.03, DARK * 0.45), Color(0.06, 0.05, 0.03, 0.0)])
		_blot = GradientTexture2D.new()
		_blot.gradient = ramp
		_blot.fill = GradientTexture2D.FILL_RADIAL
		_blot.fill_from = Vector2(0.5, 0.5)
		_blot.fill_to = Vector2(1.0, 0.5)
		_blot.width = 64
		_blot.height = 64
	return _blot


## 밑동에서 그늘 끝까지(m). 나무 크기를 따라 0.6~0.9
static func reach(xform: Transform3D) -> float:
	return clampf(0.8 * xform.basis.x.length(), 0.6, 0.9)


## 숲 무대(GroveRoot)의 나무: 자리는 solid_entries 에 있다. 무대마다 한 번만 만든다(멀면 Decal 이 스스로 흐려진다)
static func grove(parent: Node3D) -> void:
	var host: Node = parent.get_parent()
	if host == null or not host.has_meta("view_stage"):
		return
	var stage: Variant = host.get_meta("view_stage")
	var root: Node = (stage as Node).get_node_or_null("GroveRoot") if is_instance_valid(stage) else null
	if not (root is Node3D) or root.has_node(^"Foot"):
		return
	var items: Array = []
	for e: Dictionary in root.get_meta("solid_entries", []):
		if KINDS.has(String(e["kind"])):
			items.append({"xform": e["xf"]})
	if not items.is_empty():
		sync(root as Node3D, items, "tree_broad", 0.0)


## 묶음 node 아래에 밑동 그늘을 만들거나 지운다. node 는 (x, 0, z) 에 놓인 묶음이다
static func sync(node: Node3D, items: Array, kind: String, dist: float) -> void:
	if not KINDS.has(kind):
		return
	var held: Node = node.get_node_or_null(^"Foot")
	if dist > FAR:
		if held != null:
			held.free()
		return
	if held != null or dist > NEAR:
		return
	var foot := Node3D.new()
	foot.name = "Foot"
	node.add_child(foot)
	var base := Vector3(node.position.x, 0.0, node.position.z)
	for item: Dictionary in items:
		var xform: Transform3D = item["xform"]
		var r: float = reach(xform)
		var decal := Decal.new()
		decal.texture_albedo = blot()
		decal.size = Vector3(r * 2.0, 1.2, r * 2.0)  # 비탈에서도 땅에 닿게 위아래 0.6m
		decal.upper_fade = 0.2
		decal.lower_fade = 0.2
		decal.normal_fade = 0.5  # 곧추선 줄기에는 안 비춘다
		decal.distance_fade_enabled = true
		decal.distance_fade_begin = 35.0
		decal.distance_fade_length = 10.0
		foot.add_child(decal)
		decal.position = xform.origin - base
