# file: world/pathfinder.gd
extends RefCounted

static func find_path(start: Vector2i, goal: Vector2i, passable: PackedByteArray, cost: PackedFloat32Array, width: int) -> Array[Vector2i]:
	if width <= 0:
		return []
	var height: int = passable.size() / width
	if height <= 0:
		return []
	if start.x < 0 or start.y < 0 or start.x >= width or start.y >= height:
		return []
	if goal.x < 0 or goal.y < 0 or goal.x >= width or goal.y >= height:
		return []
	var start_id: int = start.y * width + start.x
	var goal_id: int = goal.y * width + goal.x
	if start_id >= passable.size() or goal_id >= passable.size():
		return []
	if passable[start_id] == 0 or passable[goal_id] == 0:
		return []
	if start_id == goal_id:
		return [start]
	var count: int = passable.size()
	var dist := PackedFloat32Array()
	dist.resize(count)
	for i in range(count):
		dist[i] = INF
	var prev := PackedInt32Array()
	prev.resize(count)
	for i in range(count):
		prev[i] = -1
	var visited := PackedByteArray()
	visited.resize(count)
	var heap_idx := PackedInt32Array()
	var heap_d := PackedFloat32Array()
	dist[start_id] = 0.0
	heap_idx.append(start_id)
	heap_d.append(0.0)
	var dx := PackedInt32Array([1, -1, 0, 0])
	var dy := PackedInt32Array([0, 0, 1, -1])
	while heap_idx.size() > 0:
		var top_id: int = heap_idx[0]
		var top_d: float = heap_d[0]
		var last_id: int = heap_idx[heap_idx.size() - 1]
		var last_d: float = heap_d[heap_d.size() - 1]
		heap_idx.resize(heap_idx.size() - 1)
		heap_d.resize(heap_d.size() - 1)
		if heap_idx.size() > 0:
			heap_idx[0] = last_id
			heap_d[0] = last_d
			var i: int = 0
			while true:
				var left: int = i * 2 + 1
				var right: int = left + 1
				var smallest: int = i
				if left < heap_idx.size() and heap_d[left] < heap_d[smallest]:
					smallest = left
				if right < heap_idx.size() and heap_d[right] < heap_d[smallest]:
					smallest = right
				if smallest == i:
					break
				var tmp_id: int = heap_idx[i]
				var tmp_d: float = heap_d[i]
				heap_idx[i] = heap_idx[smallest]
				heap_d[i] = heap_d[smallest]
				heap_idx[smallest] = tmp_id
				heap_d[smallest] = tmp_d
				i = smallest
		if top_d > dist[top_id]:
			continue
		if visited[top_id] != 0:
			continue
		visited[top_id] = 1
		if top_id == goal_id:
			break
		var cx: int = top_id % width
		var cy: int = top_id / width
		for k in range(4):
			var nx: int = cx + dx[k]
			var ny: int = cy + dy[k]
			if nx < 0 or ny < 0 or nx >= width or ny >= height:
				continue
			var nid: int = ny * width + nx
			if nid >= count or passable[nid] == 0 or visited[nid] != 0:
				continue
			var enter_cost: float = 1.0
			if nid < cost.size():
				enter_cost = cost[nid]
			if enter_cost <= 0.0:
				enter_cost = 1.0
			var nd: float = top_d + enter_cost
			if nd < dist[nid]:
				dist[nid] = nd
				prev[nid] = top_id
				heap_idx.append(nid)
				heap_d.append(nd)
				var j: int = heap_idx.size() - 1
				while j > 0:
					var parent: int = (j - 1) / 2
					if heap_d[parent] <= heap_d[j]:
						break
					var tmp_id2: int = heap_idx[parent]
					var tmp_d2: float = heap_d[parent]
					heap_idx[parent] = heap_idx[j]
					heap_d[parent] = heap_d[j]
					heap_idx[j] = tmp_id2
					heap_d[j] = tmp_d2
					j = parent
	if dist[goal_id] == INF:
		return []
	var path: Array[Vector2i] = []
	var cur: int = goal_id
	while cur != -1:
		path.append(Vector2i(cur % width, cur / width))
		if cur == start_id:
			break
		cur = prev[cur]
	path.reverse()
	return path
