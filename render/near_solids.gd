# file: render/near_solids.gd
# 돌과 나무토막은 64m 묶음으로 그린다. 묶음째 거리 단계를 고르면 바로 옆에 서도 묶음 가운데가 멀어 먼 모델이 나오고,
# 가운데에 서면 수백 개가 모두 자세한 모델이 된다. 그래서 묶음은 늘 먼 모델로 두고, 가까운 것만 뽑아 자세한 모델로 따로 그린다.
# 묶음의 메타 trace_buffer 는 처음 자료 그대로 둔다(걸음 막기 world/solids.gd 가 읽는다)
extends RefCounted

const KINDS: PackedStringArray = ["rock", "boulder", "cliff_rock", "rock_slab", "scree", "standing_stone", "lichen_rock", "stream_stones", "beach_stones", "sea_rock", "tide_pool_rock", "mussel_rock", "sea_stack", "stepping_stones", "summit_cairn", "meadow_stones", "bracket_log", "driftwood_log", "driftwood_root", "driftwood_small", "fallen_tree", "mossy_stump", "tree_conifer", "tree_broad", "wind_pine", "willow_old", "willow_young", "willow_bush", "shrub", "sapling_conifer", "sapling_broad", "stump", "log", "clump"]
## 키 큰 나무는 가까운 것도 그림자를 지고, 묶음 단계와 그림자는 전처럼 묶음 가운데 거리로 고른다
const TALL: PackedStringArray = ["tree_conifer", "tree_broad", "wind_pine", "willow_old", "willow_young"]
## 떨기·어린나무의 가까운 것은 전처럼 그림자가 없다
const NO_SHADE: PackedStringArray = ["shrub", "sapling_conifer", "sapling_broad", "clump"]
const NEAR_M: float = 18.0
const STEP_M: float = 2.0
## 이보다 무거운 모델은 가까워도 그림자를 그리지 않는다(삼각형 수)
const SHADOW_TRIS: int = 8000

var _units: Dictionary = {}  # 조각 -> 묶음들
var _nodes: Dictionary = {}  # "종류|번호" -> 가까운 것을 그리는 노드
var _shown: Dictionary = {}  # "종류|번호" -> true, 지금 하나라도 그린다
var _at: Vector2 = Vector2.INF
var _dirty: bool = false

static func takes(g: Dictionary, lods: int) -> bool:
	return lods >= 2 and int(g["unit_kind"]) == 1 and KINDS.has(String(g["kind"]))

## 묶음 단계와 그림자를 고를 때의 거리
static func reach(g: Dictionary, xz: Vector2) -> float:
	if TALL.has(String(g["kind"])):
		return (g["center"] as Vector2).distance_to(xz)
	return gap(g["unit"], xz)

## 묶음의 자료가 바뀌었다(벤 나무). 다음 걸음에 가까운 것을 다시 뽑는다
func redo(node: Node) -> void:
	for rows: Array in _units.values():
		for g: Dictionary in rows:
			if is_same(g.get("node", null), node):
				g["near"] = PackedInt32Array()
				(node as MultiMeshInstance3D).multimesh.remove_meta("near_masked")
				_dirty = true
				return

## 조각(64m 네모)까지의 거리. 안에 있으면 0
static func gap(unit: Vector2i, xz: Vector2) -> float:
	var low := Vector2(-1024.0 + 64.0 * float(unit.x), -1024.0 + 64.0 * float(unit.y))
	return xz.distance_to(xz.clamp(low, low + Vector2(64.0, 64.0)))

func add(g: Dictionary, radius: float) -> void:
	var data: PackedFloat32Array = (g["node"] as Node).get_meta("trace_buffer")
	var center: Vector2 = g["center"]
	var spots := PackedVector3Array()
	spots.resize(data.size() / 16)
	for i: int in spots.size():
		var k: int = i * 16
		spots[i] = Vector3(data[k + 3] + center.x, NEAR_M + radius * Vector3(data[k], data[k + 4], data[k + 8]).length(), data[k + 11] + center.y)
	g["spots"] = spots
	g["near"] = PackedInt32Array()
	var unit: Vector2i = g["unit"]
	if not _units.has(unit):
		_units[unit] = []
	(_units[unit] as Array).append(g)
	_dirty = _dirty or _at == Vector2.INF or gap(unit, _at) < NEAR_M + 8.0

func drop(g: Dictionary) -> void:
	if not g.has("spots"):
		return
	var unit: Vector2i = g["unit"]
	var rows: Array = _units.get(unit, [])
	for i: int in rows.size():
		if is_same(rows[i], g):
			rows.remove_at(i)
			break
	if rows.is_empty():
		_units.erase(unit)
	_dirty = _dirty or not (g["near"] as PackedInt32Array).is_empty()

## 같은 노드를 이어 쓰는 새 묶음으로 바꾼다
func swap(old: Dictionary, made: Dictionary) -> void:
	made["spots"] = old["spots"]
	made["near"] = old["near"]
	var rows: Array = _units.get(old["unit"], [])
	for i: int in rows.size():
		if is_same(rows[i], old):
			rows[i] = made
			return

func step(parent: Node3D, xz: Vector2, assets: Dictionary) -> void:
	if not _dirty and _at.distance_squared_to(xz) < STEP_M * STEP_M:
		return
	_at = xz
	_dirty = false
	var fresh: Dictionary = {}
	for unit: Vector2i in _units:
		var close: bool = gap(unit, xz) < NEAR_M + 8.0
		for g: Dictionary in _units[unit]:
			var was: PackedInt32Array = g["near"]
			if not close and was.is_empty():
				continue
			var now := PackedInt32Array()
			if close:
				var spots: PackedVector3Array = g["spots"]
				for i: int in spots.size():
					var s: Vector3 = spots[i]
					var dx: float = s.x - xz.x
					var dz: float = s.z - xz.y
					if dx * dx + dz * dz < s.y * s.y:
						now.append(i)
			if now != was:
				g["near"] = now
				_mask(g)
			if not now.is_empty():
				var name: String = String(g["kind"]) + "|" + str(int(g["variant"]))
				if not fresh.has(name):
					fresh[name] = []
				(fresh[name] as Array).append(g)
	for name: String in _shown:
		if not fresh.has(name) and is_instance_valid(_nodes.get(name, null)):
			(_nodes[name] as Node3D).visible = false
			var gone: MultiMesh = (_nodes[name] as MultiMeshInstance3D).multimesh
			gone.instance_count = 0  # 옛 자리 자료를 남기지 않는다(거처·숲 무대를 새로 비운 뒤에도 옛 나무가 남아 읽혔다)
			gone.remove_meta("trace_buffer")
	_shown.clear()
	for name: String in fresh:
		_shown[name] = true
		_fill(parent, name, fresh[name], assets)

## 가까운 것은 묶음에서 크기를 0으로 해 숨긴다
func _mask(g: Dictionary) -> void:
	if not is_instance_valid(g.get("node", null)):
		return
	var node: MultiMeshInstance3D = g["node"]
	var mm: MultiMesh = node.multimesh
	var data: PackedFloat32Array = node.get_meta("trace_buffer")
	var near: PackedInt32Array = g["near"]
	if near.is_empty():
		mm.buffer = data
		mm.remove_meta("cpu_buffer")
		mm.remove_meta("near_masked")
		return
	data = data.duplicate()
	for i: int in near:
		var k: int = i * 16
		for j: int in [0, 1, 2, 4, 5, 6, 8, 9, 10]:
			data[k + j] = 0.0
	mm.buffer = data
	mm.set_meta("cpu_buffer", data)
	mm.set_meta("near_masked", true)  # 벌목(render/tree_fall.gd)은 처음 자료를 읽는다

func _fill(parent: Node3D, name: String, rows: Array, assets: Dictionary) -> void:
	var node: MultiMeshInstance3D = _nodes.get(name, null) if is_instance_valid(_nodes.get(name, null)) else null
	if node == null:
		var first: Dictionary = rows[0]
		var mesh: Mesh = ((assets[String(first["kind"])] as Array)[int(first["variant"])]["lods"] as Array)[0]
		node = MultiMeshInstance3D.new()
		node.name = "Near_" + name.replace("|", "_")
		var made := MultiMesh.new()
		made.transform_format = MultiMesh.TRANSFORM_3D
		made.use_custom_data = true
		made.mesh = mesh
		node.multimesh = made
		if first["kind"] == "rock" or first["kind"] == "boulder":  # t115: 가까운 바위도 밑동을 물들인다(render/scatter_view.gd 와 같은 값)
			node.set_instance_shader_parameter("ground_y", float((assets[String(first["kind"])] as Array)[int(first["variant"])].get("height", 0.0)) * (0.25 if first["kind"] == "rock" else 0.30))
		var tris: int = 0
		if mesh is ArrayMesh:
			for s: int in mesh.get_surface_count():
				tris += (mesh as ArrayMesh).surface_get_array_index_len(s) / 3
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if TALL.has(String(first["kind"])) or (tris <= SHADOW_TRIS and not NO_SHADE.has(String(first["kind"]))) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(node)
		_nodes[name] = node
	var out := PackedFloat32Array()
	for g: Dictionary in rows:
		var data: PackedFloat32Array = (g["node"] as Node).get_meta("trace_buffer")
		var center: Vector2 = g["center"]
		for i: int in g["near"]:
			var at: int = out.size()
			out.append_array(data.slice(i * 16, i * 16 + 16))
			out[at + 3] += center.x
			out[at + 11] += center.y
	var mm: MultiMesh = node.multimesh
	if mm.instance_count != out.size() / 16:
		mm.instance_count = out.size() / 16
	if mm.has_meta("trace_buffer") and mm.get_meta("trace_buffer") == out:
		node.visible = true
		return
	mm.buffer = out
	mm.set_meta("trace_buffer", out)
	node.visible = true