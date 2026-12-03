class_name RouteManager
extends RefCounted

## Manages pendulum routes, route versioning, vehicle assignments,
## construction of the directed service graph G_serv(t), and event-driven shortest-path cache.

const ROUTE_PALETTE := [
	Color("#E63946"),
	Color("#2A9D8F"),
	Color("#E9C46A"),
	Color("#457B9D"),
	Color("#F4A261"),
	Color("#9B5DE5"),
	Color("#00BBF9"),
	Color("#F15BB5"),
	Color("#8AC926"),
	Color("#FF595E"),
]

var routes: Dictionary = {} # route_id -> RouteData
var _next_route_id: int = 1
var service_adj: Dictionary = {} # node_id -> Array of {to, weight, length_km, road_id}
var _shortest_trees: Dictionary = {} # src_node_id -> tree


func reset() -> void:
	routes.clear()
	_next_route_id = 1
	service_adj.clear()
	_shortest_trees.clear()


func validate_route_nodes(node_ids: Array[int], network: NetworkModel) -> String:
	if node_ids.size() < 2:
		return "Маршрут должен содержать не менее 2 узлов."
	for i in range(node_ids.size() - 1):
		var u := node_ids[i]
		var v := node_ids[i + 1]
		if u == v:
			return "Маршрут не может содержать два одинаковых узла подряд."
		var road := network.get_active_road_between(u, v)
		if road == null:
			return "Между узлами N%d и N%d нет действующей дороги." % [u, v]
	return ""


func create_route(node_ids: Array[int], network: NetworkModel, custom_name: String = "") -> Dictionary:
	var err := validate_route_nodes(node_ids, network)
	if err != "":
		return {"ok": false, "error": err, "route": null}

	var rt := SimTypes.RouteData.new()
	rt.id = _next_route_id
	_next_route_id += 1
	rt.name = custom_name if custom_name != "" else ("Маршрут %d" % rt.id)
	rt.color = ROUTE_PALETTE[(rt.id - 1) % ROUTE_PALETTE.size()]
	rt.version = 1
	rt.node_ids = node_ids.duplicate()
	routes[rt.id] = rt
	return {"ok": true, "error": "", "route": rt}


func update_route(route_id: int, new_node_ids: Array[int], network: NetworkModel) -> Dictionary:
	if not routes.has(route_id):
		return {"ok": false, "error": "Маршрут не найден."}
	var err := validate_route_nodes(new_node_ids, network)
	if err != "":
		return {"ok": false, "error": err}

	var rt: SimTypes.RouteData = routes[route_id]
	rt.node_ids = new_node_ids.duplicate()
	rt.version += 1
	return {"ok": true, "error": "", "route": rt}


func delete_route(route_id: int) -> Dictionary:
	if not routes.has(route_id):
		return {"ok": false, "error": "Маршрут не найден."}
	var rt: SimTypes.RouteData = routes[route_id]
	var affected_vehicles: Array[int] = rt.vehicle_ids.duplicate()
	var rt_name := rt.name
	routes.erase(route_id)
	return {
		"ok": true,
		"error": "",
		"route_name": rt_name,
		"vehicle_ids": affected_vehicles,
	}


func find_active_road_path(from_node_id: int, to_node_id: int, network: NetworkModel) -> Array[int]:
	if from_node_id == to_node_id:
		return [from_node_id]
	var w_adj := network.build_full_active_weighted_adj()
	var res := DijkstraPathfinder.shortest_path(w_adj, from_node_id, to_node_id)
	if not bool(res["found"]):
		return []
	var out: Array[int] = []
	for nid in res["nodes"]:
		out.append(int(nid))
	return out


func get_route(route_id: int) -> SimTypes.RouteData:
	return routes.get(route_id, null)


func get_routes_sorted() -> Array[SimTypes.RouteData]:
	var arr: Array[SimTypes.RouteData] = []
	for rt in routes.values():
		arr.append(rt)
	arr.sort_custom(func(a, b): return a.id < b.id)
	return arr


func get_routes_on_road(node_a: int, node_b: int) -> Array[SimTypes.RouteData]:
	var res: Array[SimTypes.RouteData] = []
	for rt in get_routes_sorted():
		for i in range(rt.node_ids.size() - 1):
			var u := rt.node_ids[i]
			var v := rt.node_ids[i + 1]
			if (u == node_a and v == node_b) or (u == node_b and v == node_a):
				res.append(rt)
				break
	return res


func rebuild_service_graph(network: NetworkModel, params: ScenarioParams) -> void:
	service_adj.clear()
	_shortest_trees.clear()

	for n in network.nodes:
		service_adj[n.id] = []

	# Track unique directed pairs (u -> v) covered by routes that have >= 1 assigned vehicle
	var added_pairs := {}
	for rt in get_routes_sorted():
		if rt.vehicle_ids.is_empty() or rt.node_ids.size() < 2:
			continue
		for i in range(rt.node_ids.size() - 1):
			var u := rt.node_ids[i]
			var v := rt.node_ids[i + 1]
			var road := network.get_active_road_between(u, v)
			if road == null:
				continue
			var key_uv := "%d>%d" % [u, v]
			if not added_pairs.has(key_uv):
				added_pairs[key_uv] = true
				var w_uv := NetworkModel.compute_directed_weight(road, u, params)
				service_adj[u].append({"to": v, "weight": w_uv, "length_km": road.length_km, "road_id": road.id})
			var key_vu := "%d>%d" % [v, u]
			if not added_pairs.has(key_vu):
				added_pairs[key_vu] = true
				var w_vu := NetworkModel.compute_directed_weight(road, v, params)
				service_adj[v].append({"to": u, "weight": w_vu, "length_km": road.length_km, "road_id": road.id})

	# Precompute shortest-path trees from all nodes that have at least one outgoing service edge
	for src_id in service_adj.keys():
		var out_edges: Array = service_adj[src_id]
		if not out_edges.is_empty():
			_shortest_trees[src_id] = DijkstraPathfinder.shortest_tree(service_adj, int(src_id))


func find_cargo_path(from_node_id: int, to_node_id: int) -> Dictionary:
	if from_node_id == to_node_id:
		var arr: Array[int] = [from_node_id]
		return {"found": true, "nodes": arr, "total_weight": 0.0, "total_length_km": 0.0}
	if not _shortest_trees.has(from_node_id):
		return {"found": false, "nodes": [], "total_weight": INF, "total_length_km": 0.0}
	return DijkstraPathfinder.reconstruct_path(_shortest_trees[from_node_id], from_node_id, to_node_id)


func to_dict() -> Dictionary:
	var r_arr: Array = []
	for rt in get_routes_sorted():
		r_arr.append(rt.to_dict())
	return {
		"next_route_id": _next_route_id,
		"routes": r_arr,
	}


func from_dict(d: Dictionary, network: NetworkModel, params: ScenarioParams) -> void:
	reset()
	_next_route_id = int(d["next_route_id"])
	for rd in d["routes"]:
		var rt := SimTypes.RouteData.from_dict(rd)
		routes[rt.id] = rt
	rebuild_service_graph(network, params)
