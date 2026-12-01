class_name NetworkAgent
extends RefCounted

## Automated network design and routing agent for comparative computational experiments (Section 8.1):
## - Strategy S1: Direct paths with bridges, tunnels, and allowable mountain climbs.
## - Strategy S2: Plains detours avoiding water and mountains with minimal structures.
## Both strategies share the exact same topology prioritization, route construction, and fleet assignment rules.

enum Strategy {
	S1_DIRECT = 1,
	S2_PLAINS = 2,
}


static func build_network_and_routes(sim: SimulationController, strategy: int) -> Dictionary:
	var network := sim.network
	var nodes := network.nodes
	if nodes.size() < 2:
		return {"roads_built": 0, "routes_created": 0}

	var tunnel_mode := (strategy == Strategy.S1_DIRECT)
	var roads_built := 0
	var cost_grid := _precompute_cost_grid(network.terrain, strategy)
	var road_occ := PackedByteArray()
	road_occ.resize(network.terrain.grid_w * network.terrain.grid_h)
	road_occ.fill(0)
	for existing in network.roads:
		_mark_road_occupancy(road_occ, network.terrain, existing.polyline_km)

	# Order nodes prioritizing active / high-weight cluster hubs first
	var ordered_nodes: Array[SimTypes.NodeData] = nodes.duplicate()
	ordered_nodes.sort_custom(func(a, b):
		if a.is_active != b.is_active:
			return a.is_active
		if not is_equal_approx(a.weight, b.weight):
			return a.weight > b.weight
		return a.id < b.id
	)

	var connected := {}
	connected[ordered_nodes[0].id] = true

	# Phase 1: Prim-like spanning backbone over nodes within budget (with branch-and-bound pruning)
	var safety := nodes.size() * 2
	while connected.size() < nodes.size() and safety > 0:
		safety -= 1
		var best_prop: SimTypes.RoadProposal = null
		var best_score := INF
		var best_new_nid := -1

		# Pre-collect candidate pairs sorted by Euclidean lower bound
		var pairs: Array[Dictionary] = []
		for cand in ordered_nodes:
			if connected.has(cand.id):
				continue
			var con_list: Array[SimTypes.NodeData] = []
			for cid in connected.keys():
				con_list.append(nodes[int(cid)])
			con_list.sort_custom(func(a, b):
				return a.pos_km.distance_squared_to(cand.pos_km) < b.pos_km.distance_squared_to(cand.pos_km)
			)
			var check_limit := mini(2, con_list.size())
			for idx in range(check_limit):
				var u_node := con_list[idx]
				var euclid := u_node.pos_km.distance_to(cand.pos_km)
				var lb := euclid / maxf(0.5, cand.weight)
				pairs.append({"u": u_node.id, "v": cand.id, "lb": lb})

		pairs.sort_custom(func(a, b): return float(a["lb"]) < float(b["lb"]))

		var evals := 0
		for pair in pairs:
			if float(pair["lb"]) >= best_score:
				break
			if evals >= 10 and best_prop != null:
				break
			evals += 1
			var u_id := int(pair["u"])
			var v_id := int(pair["v"])
			var prop := _find_valid_proposal(network, u_id, v_id, strategy, tunnel_mode, cost_grid, road_occ)
			if prop != null and prop.valid:
				var score := _edge_design_score(prop, strategy) / maxf(0.5, nodes[v_id].weight)
				if score < best_score:
					best_score = score
					best_prop = prop
					best_new_nid = v_id

		if best_prop == null:
			break
		var added := sim.build_road_cmd(best_prop.node_a, best_prop.node_b, _extract_waypoints(best_prop.polyline_km), tunnel_mode)
		if bool(added.get("ok", false)):
			connected[best_new_nid] = true
			roads_built += 1
			_mark_road_occupancy(road_occ, network.terrain, best_prop.polyline_km)
		else:
			break

	# Phase 2: Add strategic chords between major nodes using remaining budget
	var chord_pairs: Array[Dictionary] = []
	for i in range(ordered_nodes.size()):
		for j in range(i + 1, ordered_nodes.size()):
			var u := ordered_nodes[i]
			var v := ordered_nodes[j]
			if network.has_road_between(u.id, v.id):
				continue
			var d := maxf(0.5, u.pos_km.distance_to(v.pos_km))
			if d > 14.0:
				continue
			var gravity := (u.weight * v.weight) / d
			chord_pairs.append({"u": u.id, "v": v.id, "gravity": gravity})

	chord_pairs.sort_custom(func(a, b):
		if not is_equal_approx(float(a["gravity"]), float(b["gravity"])):
			return float(a["gravity"]) > float(b["gravity"])
		return int(a["u"]) < int(b["u"])
	)

	var chords_checked := 0
	var chords_added := 0
	for cp in chord_pairs:
		if chords_checked >= 16 or chords_added >= 6:
			break
		if sim.params.budget_limit_km > 0.0 and (sim.params.budget_limit_km - network.used_budget_km) < 2.5:
			break
		chords_checked += 1
		var prop := _find_valid_proposal(network, int(cp["u"]), int(cp["v"]), strategy, tunnel_mode, cost_grid, road_occ)
		if prop != null and prop.valid:
			var res := sim.build_road_cmd(prop.node_a, prop.node_b, _extract_waypoints(prop.polyline_km), tunnel_mode)
			if bool(res.get("ok", false)):
				roads_built += 1
				chords_added += 1
				_mark_road_occupancy(road_occ, network.terrain, prop.polyline_km)

	# Phase 3: Build unified routes covering all built active roads + assign starting fleet
	var routes_created := _build_routes_and_assign_fleet(sim)
	return {"roads_built": roads_built, "routes_created": routes_created}


static func rebalance_fleet_on_step(sim: SimulationController) -> void:
	var idle := sim.vehicle_sys.get_idle_vehicles()
	if idle.is_empty():
		return
	var routes := sim.route_mgr.get_routes_sorted()
	if routes.is_empty():
		return

	for v in idle:
		var best_rt: SimTypes.RouteData = null
		var best_pressure := -1.0
		for rt in routes:
			var q_sum := 0.0
			for nid in rt.node_ids:
				q_sum += float(sim.network.nodes[nid].queue.size()) + sim.network.nodes[nid].weight * 0.25
			var pressure := q_sum / float(maxi(1, rt.vehicle_ids.size()))
			if pressure > best_pressure:
				best_pressure = pressure
				best_rt = rt
		if best_rt != null:
			sim.assign_vehicle_cmd(v.id, best_rt.id)


static func _precompute_cost_grid(terrain: TerrainGenerator, strategy: int) -> PackedFloat32Array:
	var gw := terrain.grid_w
	var gh := terrain.grid_h
	var grid := PackedFloat32Array()
	grid.resize(gw * gh)
	for i in range(gw * gh):
		var t_cls := terrain.cell_classes[i]
		if strategy == Strategy.S1_DIRECT:
			match t_cls:
				SimTypes.TerrainClass.WATER: grid[i] = 2.6
				SimTypes.TerrainClass.PLAINS: grid[i] = 1.0
				SimTypes.TerrainClass.HILLS: grid[i] = 1.4
				SimTypes.TerrainClass.MOUNTAINS: grid[i] = 2.0
		else:
			match t_cls:
				SimTypes.TerrainClass.WATER: grid[i] = 60.0
				SimTypes.TerrainClass.PLAINS: grid[i] = 1.0
				SimTypes.TerrainClass.HILLS: grid[i] = 2.2
				SimTypes.TerrainClass.MOUNTAINS: grid[i] = 24.0
	return grid


static func _mark_road_occupancy(occ: PackedByteArray, terrain: TerrainGenerator, poly: PackedVector2Array) -> void:
	var gw := terrain.grid_w
	var gh := terrain.grid_h
	var cs := terrain.cell_size_km
	for i in range(poly.size() - 1):
		var a := poly[i]
		var b := poly[i + 1]
		var dist := a.distance_to(b)
		var steps := maxi(2, int(ceil(dist / (cs * 0.5))))
		for s in range(1, steps):
			var p := a.lerp(b, float(s) / float(steps))
			if p.distance_to(poly[0]) < 0.35 or p.distance_to(poly[poly.size() - 1]) < 0.35:
				continue
			var c := terrain.get_cell_coords(p)
			if c.x >= 0 and c.y >= 0 and c.x < gw and c.y < gh:
				occ[c.y * gw + c.x] = 1


static func _edge_design_score(prop: SimTypes.RoadProposal, strategy: int) -> float:
	if strategy == Strategy.S1_DIRECT:
		return 0.5 * (prop.nominal_time_ab_h + prop.nominal_time_ba_h) * 60.0 + 0.12 * prop.cost_equiv
	return prop.cost_equiv + 0.15 * (prop.nominal_time_ab_h + prop.nominal_time_ba_h) * 60.0


static func _find_valid_proposal(
	network: NetworkModel,
	u: int,
	v: int,
	strategy: int,
	tunnel_on_mountains: bool,
	cost_grid: PackedFloat32Array,
	road_occ: PackedByteArray
) -> SimTypes.RoadProposal:
	var direct := network.preview_road(u, v, PackedVector2Array(), tunnel_on_mountains)
	if direct.valid:
		if strategy == Strategy.S1_DIRECT:
			return direct
		# For S2, accept direct straight line immediately if it has no bridges/tunnels and minimal mountains
		if not direct.has_bridge and not direct.has_tunnel:
			return direct

	# Terrain-aware weighted A* avoiding existing roads & steep obstacles
	var wps := _find_terrain_waypoints(network, u, v, cost_grid, road_occ)
	if not wps.is_empty():
		var routed := network.preview_road(u, v, wps, tunnel_on_mountains)
		if routed.valid:
			return routed

	if direct.valid:
		return direct
	return null


static func _find_terrain_waypoints(
	network: NetworkModel,
	u: int,
	v: int,
	cost_grid: PackedFloat32Array,
	road_occ: PackedByteArray
) -> PackedVector2Array:
	var terrain := network.terrain
	var cs := terrain.cell_size_km
	var start_c := terrain.get_cell_coords(network.nodes[u].pos_km)
	var goal_c := terrain.get_cell_coords(network.nodes[v].pos_km)
	var gw := terrain.grid_w
	var gh := terrain.grid_h

	var start_idx := start_c.y * gw + start_c.x
	var goal_idx := goal_c.y * gw + goal_c.x
	if start_idx == goal_idx:
		return PackedVector2Array()

	var g_score := PackedFloat32Array()
	g_score.resize(gw * gh)
	g_score.fill(INF)
	var prev := PackedInt32Array()
	prev.resize(gw * gh)
	prev.fill(-1)
	var closed := PackedByteArray()
	closed.resize(gw * gh)
	closed.fill(0)

	g_score[start_idx] = 0.0
	var heap: Array = []
	DijkstraPathfinder._heap_push(heap, [float(start_c.distance_to(goal_c)) * cs * 1.35, start_idx])

	var dirs: Array[Vector2i] = [
		Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
		Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)
	]

	var found := false
	var expansions := 0
	while not heap.is_empty() and expansions < 1400:
		expansions += 1
		var top := DijkstraPathfinder._heap_pop(heap)
		var cur := int(top[1])
		if cur == goal_idx:
			found = true
			break
		if closed[cur] == 1:
			continue
		closed[cur] = 1

		var cx := cur % gw
		@warning_ignore("integer_division")
		var cy := cur / gw
		for d in dirs:
			var nx := cx + d.x
			var ny := cy + d.y
			if nx < 0 or ny < 0 or nx >= gw or ny >= gh:
				continue
			var nidx := ny * gw + nx
			if closed[nidx] == 1:
				continue

			var step_dist := cs * (1.4142135 if (d.x != 0 and d.y != 0) else 1.0)
			var weight := cost_grid[nidx]
			if road_occ[nidx] == 1 and nidx != goal_idx:
				weight += 120.0

			var ng := g_score[cur] + step_dist * weight
			if ng < g_score[nidx]:
				g_score[nidx] = ng
				prev[nidx] = cur
				var dx := float(nx - goal_c.x)
				var dy := float(ny - goal_c.y)
				var heur := sqrt(dx * dx + dy * dy) * cs * 1.35
				DijkstraPathfinder._heap_push(heap, [ng + heur, nidx])

	if not found:
		return PackedVector2Array()

	var cell_pts := PackedVector2Array()
	var c_idx := goal_idx
	while c_idx != -1 and c_idx != start_idx:
		var px := (float(c_idx % gw) + 0.5) * cs
		@warning_ignore("integer_division")
		var py := (float(c_idx / gw) + 0.5) * cs
		cell_pts.append(Vector2(px, py))
		c_idx = prev[c_idx]
	cell_pts.reverse()

	if cell_pts.size() <= 1:
		return PackedVector2Array()
	cell_pts.remove_at(cell_pts.size() - 1)

	var full_pts := PackedVector2Array()
	full_pts.append(network.nodes[u].pos_km)
	for p in cell_pts:
		full_pts.append(p)
	full_pts.append(network.nodes[v].pos_km)

	var simplified := _rdp_simplify(full_pts, cs * 0.9)
	var wps := PackedVector2Array()
	for i in range(1, simplified.size() - 1):
		wps.append(simplified[i])
	return wps


static func _rdp_simplify(pts: PackedVector2Array, eps: float) -> PackedVector2Array:
	if pts.size() <= 2:
		return pts
	var max_d := 0.0
	var idx := 0
	var a := pts[0]
	var b := pts[pts.size() - 1]
	for i in range(1, pts.size() - 1):
		var c := Geometry2D.get_closest_point_to_segment(pts[i], a, b)
		var d := pts[i].distance_to(c)
		if d > max_d:
			max_d = d
			idx = i
	if max_d > eps:
		var left := _rdp_simplify(pts.slice(0, idx + 1), eps)
		var right := _rdp_simplify(pts.slice(idx, pts.size()), eps)
		var out := left.duplicate()
		for j in range(1, right.size()):
			out.append(right[j])
		return out
	var res := PackedVector2Array()
	res.append(a)
	res.append(b)
	return res


static func _extract_waypoints(poly: PackedVector2Array) -> PackedVector2Array:
	var wps := PackedVector2Array()
	for i in range(1, poly.size() - 1):
		wps.append(poly[i])
	return wps


static func _build_routes_and_assign_fleet(sim: SimulationController) -> int:
	var network := sim.network
	if network.roads.is_empty():
		return 0

	var covered_roads := {}
	var created := 0

	var all_roads := network.roads.duplicate()
	all_roads.sort_custom(func(a, b): return a.id < b.id)

	for start_road in all_roads:
		if covered_roads.has(start_road.id):
			continue
		var seq: Array[int] = [start_road.node_a, start_road.node_b]
		covered_roads[start_road.id] = true

		var extended := true
		while extended and seq.size() < 5:
			extended = false
			var tail := seq[seq.size() - 1]
			for edge in network.active_adj.get(tail, []):
				var rid := int(edge["road_id"])
				var nxt := int(edge["to_node"])
				if not covered_roads.has(rid) and not seq.has(nxt):
					seq.append(nxt)
					covered_roads[rid] = true
					extended = true
					break
			if seq.size() >= 5:
				break
			var head := seq[0]
			for edge in network.active_adj.get(head, []):
				var rid := int(edge["road_id"])
				var prv := int(edge["to_node"])
				if not covered_roads.has(rid) and not seq.has(prv):
					seq.insert(0, prv)
					covered_roads[rid] = true
					extended = true
					break

		var res := sim.create_route_cmd(seq)
		if bool(res.get("ok", false)):
			created += 1

	var routes := sim.route_mgr.get_routes_sorted()
	var idle := sim.vehicle_sys.get_idle_vehicles()
	if routes.is_empty() or idle.is_empty():
		return created

	for i in range(idle.size()):
		var best_rt: SimTypes.RouteData = null
		var best_score := -1.0
		for rt in routes:
			var w_sum := 0.0
			for nid in rt.node_ids:
				w_sum += network.nodes[nid].weight
			var sc := w_sum / float(maxi(1, rt.vehicle_ids.size()) + 0.5)
			if sc > best_score:
				best_score = sc
				best_rt = rt
		if best_rt != null:
			sim.assign_vehicle_cmd(idle[i].id, best_rt.id)

	return created
