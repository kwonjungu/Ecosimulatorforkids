extends RefCounted
# 같은 모델·같은 거리 단계의 숲 묶음(8m 칸)을 32m 덩어리 하나로 그린다. 보이는 것은 같고 그리기 명령만 준다.
# 가장 가까운 단계(0)는 합치지 않는다: 손대기·밟힘이 그 인스턴스를 고친다. 원래 노드는 남고 layers만 0이 된다.
# 풀·나무 인스턴스 좌표는 월드 좌표이고 노드는 원점에 있어 버퍼를 이어 붙이면 된다

const CELLS := 4  # 덩어리 한 변의 칸 수

var _dirty: Dictionary = {}  # 다시 짤 덩어리
var _made: Dictionary = {}  # 덩어리 -> {메시: [합친 노드, 들어간 원래 노드 id]}
var _layers: Dictionary = {}  # 숨긴 원래 노드 -> 그전 layers

func block_of(c: Vector2i) -> Vector2i:
	return Vector2i(floori(float(c.x) / CELLS), floori(float(c.y) / CELLS))

func touch(c: Vector2i) -> void:
	_dirty[block_of(c)] = true

# 한 번에 한 덩어리만 다시 짠다(걸을 때 여러 덩어리가 한꺼번에 바뀌어도 한 프레임에 몰리지 않게).
# 다시 짜기 전까지는 옛 합친 노드가 그대로 그려지므로 빠지거나 겹치는 인스턴스는 없다
func flush(root: Node3D, entries: Array) -> void:
	if _dirty.is_empty() or root == null:
		return
	var block: Vector2i = _dirty.keys()[0]
	_dirty.erase(block)
	var groups: Dictionary = {}  # 메시 -> 원래 노드 목록
	for entry: Dictionary in entries:
		if block_of(entry["c"]) != block:
			continue
		for kind: String in ["tree", "grass"]:
			var lod: int = int(entry[kind + "_lod"])
			var show: bool = bool(entry[kind + "_vis"])
			for child: Dictionary in (entry["trees" if kind == "tree" else "grass"] as Array):
				var node: Variant = child["node"]
				if not is_instance_valid(node):
					continue
				_show(node)
				if lod > 0 and show:
					var mesh: Mesh = (child["mm"] as MultiMesh).mesh
					if not groups.has(mesh):
						groups[mesh] = []
					(groups[mesh] as Array).append(node)
	var old: Dictionary = _made.get(block, {})
	var made: Dictionary = {}
	for mesh: Mesh in groups:
		var members: Array = groups[mesh]
		if members.size() < 2:
			continue
		var ids := PackedInt64Array()
		for node: MultiMeshInstance3D in members:
			ids.append(node.get_instance_id())
			_layers[node] = node.layers
			node.layers = 0
		if old.has(mesh) and old[mesh][1] == ids and is_instance_valid(old[mesh][0]):
			made[mesh] = old[mesh]
			old.erase(mesh)
			continue
		var buffer := PackedFloat32Array()
		for node: MultiMeshInstance3D in members:
			var from: MultiMesh = node.multimesh
			# 손대지 않은 묶음은 처음 버퍼를 쓴다: GPU에서 되읽지 않는다
			buffer.append_array(from.get_meta("trace_buffer") if from.has_meta("trace_buffer") and not from.has_meta("touched") else from.buffer)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = buffer.size() / 16
		mm.buffer = buffer
		var merged := MultiMeshInstance3D.new()
		merged.multimesh = mm
		merged.set_meta("grove_merged", true)
		root.add_child(merged, false, Node.INTERNAL_MODE_BACK)  # get_children()에 안 잡힌다: 원래 묶음을 세는 코드는 그대로
		made[mesh] = [merged, ids]
	for gone: Array in old.values():
		if is_instance_valid(gone[0]):
			(gone[0] as Node).free()
	_made[block] = made

## 원래 묶음 하나의 자료가 바뀌었다. 그것을 넣은 합친 노드는 다음 flush에서 다시 짠다
func stale(id: int) -> void:
	for block: Vector2i in _made:
		for made: Array in (_made[block] as Dictionary).values():
			if (made[1] as PackedInt64Array).has(id):
				made[1] = PackedInt64Array()
				_dirty[block] = true

func _show(node: MultiMeshInstance3D) -> void:
	if _layers.has(node):
		node.layers = _layers[node]
		_layers.erase(node)
