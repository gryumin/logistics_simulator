class_name DijkstraPathfinder
extends RefCounted

## Binary min-heap Dijkstra shortest pathfinder on directed graphs with non-negative weights.


static func shortest_tree(adj: Dictionary, source_id: int) -> Dictionary:
	var dist: Dictionary = {}
	var prev: Dictionary = {}
	var edge_len: Dictionary = {}
	for key in adj.keys():
		dist[key] = INF
	if not dist.has(source_id):
		return {"dist": dist, "prev": prev, "edge_len": edge_len}

	dist[source_id] = 0.0
	# Heap items: [distance, node_id]
	var heap: Array = []
	_heap_push(heap, [0.0, source_id])

	while not heap.is_empty():
		var top: Array = _heap_pop(heap)
		var d: float = top[0]
		var u: int = top[1]
		if d > float(dist[u]) + 1e-12:
			continue

		var edges: Array = adj.get(u, [])
		for edge in edges:
			var v: int = int(edge["to"])
			var w: float = float(edge["weight"])
			var nd := d + w
			var cur_v := float(dist.get(v, INF))
			if nd < cur_v - 1e-12:
				dist[v] = nd
				prev[v] = u
				edge_len[v] = float(edge.get("length_km", 0.0))
				_heap_push(heap, [nd, v])

	return {
		"dist": dist,
		"prev": prev,
		"edge_len": edge_len,
	}


static func reconstruct_path(tree: Dictionary, source_id: int, target_id: int) -> Dictionary:
	var dist_dict: Dictionary = tree["dist"]
	var total_w: float = float(dist_dict.get(target_id, INF))
	if is_inf(total_w):
		return {"found": false, "nodes": [], "total_weight": INF, "total_length_km": 0.0}

	var prev_dict: Dictionary = tree["prev"]
	var len_dict: Dictionary = tree["edge_len"]
	var rev_nodes: Array[int] = []
	var total_len := 0.0
	var cur := target_id
	rev_nodes.append(cur)
	while cur != source_id:
		if not prev_dict.has(cur):
			return {"found": false, "nodes": [], "total_weight": INF, "total_length_km": 0.0}
		total_len += float(len_dict.get(cur, 0.0))
		cur = int(prev_dict[cur])
		rev_nodes.append(cur)

	rev_nodes.reverse()
	return {
		"found": true,
		"nodes": rev_nodes,
		"total_weight": total_w,
		"total_length_km": total_len,
	}


static func shortest_path(adj: Dictionary, source_id: int, target_id: int) -> Dictionary:
	var tree := shortest_tree(adj, source_id)
	return reconstruct_path(tree, source_id, target_id)


static func _heap_push(heap: Array, item: Array) -> void:
	heap.append(item)
	var idx := heap.size() - 1
	while idx > 0:
		var parent := (idx - 1) >> 1
		if _less(heap[idx], heap[parent]):
			var tmp = heap[idx]
			heap[idx] = heap[parent]
			heap[parent] = tmp
			idx = parent
		else:
			break


static func _heap_pop(heap: Array) -> Array:
	var top: Array = heap[0]
	var last = heap.pop_back()
	if not heap.is_empty():
		heap[0] = last
		var n := heap.size()
		var idx := 0
		while true:
			var left := (idx << 1) + 1
			var right := left + 1
			var smallest := idx
			if left < n and _less(heap[left], heap[smallest]):
				smallest = left
			if right < n and _less(heap[right], heap[smallest]):
				smallest = right
			if smallest == idx:
				break
			var tmp = heap[idx]
			heap[idx] = heap[smallest]
			heap[smallest] = tmp
			idx = smallest
	return top


static func _less(a: Array, b: Array) -> bool:
	if not is_equal_approx(float(a[0]), float(b[0])):
		return float(a[0]) < float(b[0])
	return int(a[1]) < int(b[1])
