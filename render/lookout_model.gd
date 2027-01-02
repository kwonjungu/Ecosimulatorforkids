extends RefCounted
# 블렌더로 만든 전망 초소(res://assets/house/lookout_*.glb, forge/house/lookout.py)를 build_lookout 의 뿌리에 입힌다.
# 옛 면은 지우지 않고 감춘다(시험과 단단한 것이 이름으로 찾는다). 모델이 없으면 아무것도 하지 않는다.

const Camp := preload("res://render/camp_model.gd")  # 돌, 쇠 재질을 함께 쓴다
const Structures := preload("res://world/structures.gd")
const DIR := "res://assets/house/"
const FAR_M := 32.0
const OLD: Array[String] = ["Footings", "Posts", "Braces", "Platform", "Rails", "Roof", "LookoutProps", "Ladder", "LadderRungs", "Lantern"]  # LanternGlow 는 남긴다

static var use_new := true
static var _near: Node = null
static var _far: Node = null
static var _looked := false
static var _wood: Array = []  # [색과 거칠기, 굴곡]. 바랜 소나무(forge/house/lookout_tex.py)
static var _material_cache: ShaderMaterial = null


## 시험과 사진용: 밖에서 읽은 모델을 쓴다. null 이면 다시 res:// 를 본다
static func set_source(near: Node, far: Node, wood: Array = []) -> void:
	_near = near
	_far = far
	_wood = wood
	_material_cache = null
	_looked = near != null


static func available() -> bool:
	if not _looked:
		_looked = true
		_near = Camp._scene(DIR + "lookout_near.glb")
		_far = Camp._scene(DIR + "lookout_far.glb")
		_wood = [Camp._map("lookout_wood", false), Camp._map("lookout_wood_n", true)]
	return _near != null and _far != null and Camp.available()


static func _material() -> ShaderMaterial:
	if _material_cache == null:
		_material_cache = Camp._material().duplicate()
		if _wood.size() == 2 and _wood[0] != null and _wood[1] != null:
			_material_cache.set_shader_parameter("tex_wood", _wood[0])
			_material_cache.set_shader_parameter("tex_wood_n", _wood[1])
	return _material_cache


## 받침돌이 땅 위로 0.4 m 드러나게 하나씩 앉힌다(돌은 땅속으로 2 m 남짓 있다)
static func _seat(lookout: Node3D, holder: Node3D) -> void:
	var ground: Array = Structures._ground
	if ground.is_empty():
		return
	for i in 4:
		var node := holder.get_node_or_null("Footing%d" % i) as Node3D
		if node == null:
			continue
		var at: Vector3 = lookout.transform * Vector3(-1.5 if i < 2 else 1.5, 0.0, -1.5 if i % 2 == 0 else 1.5)
		node.position.y = clampf(Structures._drawn_y(ground[0], Vector2(at.x, at.z)) - lookout.position.y + 0.4 - 0.31, -0.6, 1.4)


static func _adopt(holder: Node3D, source: Node, far: bool) -> void:
	var copy: Node = source.duplicate()
	for found: Node in copy.find_children("*", "MeshInstance3D", true, false):
		var node := found as MeshInstance3D
		var label: String = str(node.name)
		node.owner = null
		node.get_parent().remove_child(node)
		node.material_override = _material()
		if far:
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.visibility_range_begin = FAR_M
			node.visibility_range_begin_margin = 2.0
		else:
			node.visibility_range_end = FAR_M
			node.visibility_range_end_margin = 2.0
		node.name = label
		holder.add_child(node)
	copy.free()


static func dress(lookout: Node3D) -> bool:
	if lookout == null:
		return false
	var before: Node = lookout.get_node_or_null("LookoutModel")
	if before != null:
		lookout.remove_child(before)
		before.free()
	var ok: bool = use_new and available()
	for label: String in OLD:
		var old := lookout.get_node_or_null(label) as Node3D
		if old != null:
			old.visible = not ok
	if not ok:
		return false
	var holder := Node3D.new()
	holder.name = "LookoutModel"
	lookout.add_child(holder)
	_adopt(holder, _near, false)
	_adopt(holder, _far, true)
	_seat(lookout, holder)
	# 등불 유리를 줄여 쇠 살이 앞에 읽히게 한다(가운데 자리는 그대로)
	var glow := lookout.get_node_or_null("LanternGlow") as Node3D
	if glow != null:
		glow.scale = Vector3.ONE * 0.8
		glow.position = Vector3(1.85, 4.05, 1.5) * 0.2
	return true
