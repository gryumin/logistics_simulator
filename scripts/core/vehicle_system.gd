class_name VehicleSystem
extends RefCounted

## Handles discrete-step vehicle movement along segments with slope and jam factors (Formula 5),
## zero-speed jam waiting without division by zero, dwell turnarounds, loading/unloading,
## and continuous live route-version transitions with empty repositioning on G(t).

var vehicles: Array[SimTypes.VehicleData] = []
var _next_vehicle_id: int = 1


func reset() -> void:
	vehicles.clear()
	_next_vehicle_id = 1


func create_vehicle(capacity: int) -> SimTypes.VehicleData:
	var v := SimTypes.VehicleData.new()
	v.id = _next_vehicle_id
	_next_vehicle_id += 1
	v.capacity = maxi(1, capacity)
	v.state = SimTypes.VehicleState.IDLE_POOL
	vehicles.append(v)
	return v


func get_vehicle(vehicle_id: int) -> SimTypes.VehicleData:
	for v in vehicles:
		if v.id == vehicle_id:
			return v
	return null


func get_idle_vehicles() -> Array[SimTypes.VehicleData]:
	var res: Array[SimTypes.VehicleData] = []
	for v in vehicles:
		if v.state == SimTypes.VehicleState.IDLE_POOL and v.route_id == -1:
			res.append(v)
	return res


func assign_vehicle_to_route(
	vehicle: SimTypes.VehicleData,
	route: SimTypes.RouteData,
	network: NetworkModel,
	route_mgr: RouteManager
) -> bool:
	if vehicle == null or route == null or route.node_ids.size() < 2:
		return false

	# Remove from previous route if any
	if vehicle.route_id != -1 and vehicle.route_id != route.id:
		var old_rt := route_mgr.get_route(vehicle.route_id)
		if old_rt != null:
			old_rt.vehicle_ids.erase(vehicle.id)

	if not route.vehicle_ids.has(vehicle.id):
		route.vehicle_ids.append(vehicle.id)

	if vehicle.state == SimTypes.VehicleState.IDLE_POOL:
		vehicle.route_id = route.id
		vehicle.route_version = route.version
		vehicle.route_index = 0
		vehicle.direction = 1
		vehicle.current_node_id = route.node_ids[0]
		vehicle.target_node_id = -1
		vehicle.current_road_id = -1
		vehicle.curr_pos_km = network.nodes[vehicle.current_node_id].pos_km
		vehicle.prev_pos_km = vehicle.curr_pos_km
		vehicle.state = SimTypes.VehicleState.DWELLING
		vehicle.dwell_remaining_steps = 0
	else:
		# Smooth transition when already in field
		vehicle.route_id = route.id
		vehicle.route_version = -1 # forces clean version transition at node
	return true


func unassign_vehicle(vehicle: SimTypes.VehicleData, route_mgr: RouteManager) -> void:
	if vehicle == null:
		return
	if vehicle.route_id != -1:
		var rt := route_mgr.get_route(vehicle.route_id)
		if rt != null:
			rt.vehicle_ids.erase(vehicle.id)
	vehicle.route_id = -1
	vehicle.route_version = 0
	if vehicle.state == SimTypes.VehicleState.DWELLING and vehicle.cargo.is_empty():
		vehicle.state = SimTypes.VehicleState.IDLE_POOL
		vehicle.current_road_id = -1
		vehicle.target_node_id = -1


func step_move_vehicles(
	network: NetworkModel,
	params: ScenarioParams
) -> Array[Dictionary]:
	# Returns array of arrival records: {vehicle: VehicleData, leftover_h: float}
	var arrivals: Array[Dictionary] = []
	var dt_h := 1.0 / 60.0

	for v in vehicles:
		v.prev_pos_km = v.curr_pos_km
		if v.state == SimTypes.VehicleState.IDLE_POOL:
			continue

		v.total_active_steps += 1
		if v.state == SimTypes.VehicleState.DWELLING:
			if v.dwell_remaining_steps > 0:
				v.dwell_remaining_steps -= 1
				v.busy_steps += 1
			continue

		# MOVING, WAITING_JAM, or REPOSITIONING
		var res := _advance_along_road(v, network, params, dt_h)
		var jammed: bool = bool(res["jammed"])
		var arrived: bool = bool(res["arrived"])
		var leftover_h: float = float(res["leftover_h"])

		if jammed:
			v.wait_jam_steps += 1
			if v.state != SimTypes.VehicleState.REPOSITIONING:
				v.state = SimTypes.VehicleState.WAITING_JAM
		else:
			if v.state == SimTypes.VehicleState.WAITING_JAM:
				v.state = SimTypes.VehicleState.MOVING
			if not v.cargo.is_empty():
				v.busy_steps += 1

		if arrived:
			arrivals.append({"vehicle": v, "leftover_h": leftover_h})

	return arrivals


func step_process_arrivals_and_loading(
	arrivals: Array[Dictionary],
	current_step: int,
	network: NetworkModel,
	route_mgr: RouteManager,
	cargo_sys: CargoSystem,
	params: ScenarioParams,
	stats: StatisticsCollector
) -> Dictionary:
	var delivered_total := 0
	var queue_deltas: Dictionary = {} # node_id -> {U: int, B: int}

	# Step A: handle vehicles that just arrived at target_node_id
	for rec in arrivals:
		var v: SimTypes.VehicleData = rec["vehicle"]
		var node := network.nodes[v.current_node_id]
		if not v.cargo.is_empty():
			var u_res := cargo_sys.unload_at_node(v, node, current_step, route_mgr, stats)
			delivered_total += int(u_res["delivered"])
			var qd: Dictionary = queue_deltas.get(node.id, {"U": 0, "B": 0})
			qd["U"] = int(qd["U"]) + int(u_res["transited"])
			queue_deltas[node.id] = qd

		v.current_road_id = -1
		v.target_node_id = -1

		if v.route_id == -1:
			v.state = SimTypes.VehicleState.IDLE_POOL
			continue

		var rt := route_mgr.get_route(v.route_id)
		if rt == null:
			v.route_id = -1
			v.state = SimTypes.VehicleState.IDLE_POOL
			continue

		if v.state == SimTypes.VehicleState.REPOSITIONING:
			v.reposition_step_idx += 1
			var idx_in_rt := _find_best_route_index(rt, v.current_node_id, v.direction)
			if idx_in_rt != -1:
				v.route_version = rt.version
				v.route_index = idx_in_rt
				_normalize_pendulum_direction(v, rt)
				v.reposition_path_nodes.clear()
				v.reposition_step_idx = 0
				v.state = SimTypes.VehicleState.DWELLING
				v.dwell_remaining_steps = params.dwell_steps
			elif v.reposition_step_idx < v.reposition_path_nodes.size() - 1:
				var next_rep := v.reposition_path_nodes[v.reposition_step_idx + 1]
				_start_road_leg(v, v.current_node_id, next_rep, network, SimTypes.VehicleState.REPOSITIONING)
			else:
				_begin_reposition_or_snap(v, rt, network)
			continue

		# Normal route arrival
		if v.route_version != rt.version:
			_begin_reposition_or_snap(v, rt, network)
			if v.state == SimTypes.VehicleState.DWELLING:
				v.dwell_remaining_steps = params.dwell_steps
		else:
			v.route_index = clampi(v.route_index + v.direction, 0, rt.node_ids.size() - 1)
			_normalize_pendulum_direction(v, rt)
			v.state = SimTypes.VehicleState.DWELLING
			v.dwell_remaining_steps = params.dwell_steps

	# Step B: dispatch all DWELLING vehicles whose dwell_remaining_steps <= 0
	for v in vehicles:
		if v.state != SimTypes.VehicleState.DWELLING or v.dwell_remaining_steps > 0:
			continue

		if v.route_id == -1:
			if not v.cargo.is_empty() and v.current_node_id != -1:
				var u_node := network.nodes[v.current_node_id]
				var u_res := cargo_sys.unload_at_node(v, u_node, current_step, route_mgr, stats)
				delivered_total += int(u_res["delivered"])
			if v.cargo.is_empty():
				v.state = SimTypes.VehicleState.IDLE_POOL
				v.current_road_id = -1
				v.target_node_id = -1
			continue

		var rt := route_mgr.get_route(v.route_id)
		if rt == null or rt.node_ids.size() < 2:
			v.route_id = -1
			if v.cargo.is_empty():
				v.state = SimTypes.VehicleState.IDLE_POOL
			continue

		if v.route_version != rt.version:
			_begin_reposition_or_snap(v, rt, network)
			if v.state != SimTypes.VehicleState.DWELLING:
				continue

		_normalize_pendulum_direction(v, rt)
		var next_idx := v.route_index + v.direction
		if next_idx < 0 or next_idx >= rt.node_ids.size():
			continue

		var next_stop_id := rt.node_ids[next_idx]
		var node := network.nodes[v.current_node_id]
		var loaded := cargo_sys.load_for_next_hop(v, node, next_stop_id)
		if loaded > 0:
			var qd: Dictionary = queue_deltas.get(node.id, {"U": 0, "B": 0})
			qd["B"] = int(qd["B"]) + loaded
			queue_deltas[node.id] = qd

		_start_road_leg(v, v.current_node_id, next_stop_id, network, SimTypes.VehicleState.MOVING)

	return {"delivered": delivered_total, "queue_deltas": queue_deltas}


func count_cargo_in_vehicles() -> int:
	var total := 0
	for v in vehicles:
		total += v.cargo.size()
	return total


func _advance_along_road(
	v: SimTypes.VehicleData,
	network: NetworkModel,
	params: ScenarioParams,
	dt_h: float
) -> Dictionary:
	if v.current_road_id < 0 or v.current_road_id >= network.roads.size():
		return {"arrived": false, "jammed": false, "leftover_h": 0.0}

	var road := network.roads[v.current_road_id]
	var remaining_h := dt_h
	var arrived := false
	var jammed := false

	while remaining_h > 1e-12:
		var seg := road.segments[v.current_segment_idx]
		var speed_kmh := NetworkModel.compute_segment_speed(seg, v.road_forward, params, true)
		if speed_kmh <= 0.0:
			jammed = true
			break

		var dist_left := maxf(0.0, seg.length_km - v.pos_on_segment_km)
		var max_dist := speed_kmh * remaining_h
		if max_dist < dist_left - 1e-12:
			v.pos_on_segment_km += max_dist
			_add_cargo_distance(v, max_dist)
			remaining_h = 0.0
		else:
			var time_used := dist_left / speed_kmh
			_add_cargo_distance(v, dist_left)
			remaining_h = maxf(0.0, remaining_h - time_used)
			var next_seg := v.current_segment_idx + (1 if v.road_forward else -1)
			if next_seg >= 0 and next_seg < road.segments.size():
				v.current_segment_idx = next_seg
				v.pos_on_segment_km = 0.0
			else:
				arrived = true
				v.current_node_id = v.target_node_id
				v.curr_pos_km = network.nodes[v.current_node_id].pos_km
				break

	if not arrived:
		var seg := road.segments[v.current_segment_idx]
		var t := clampf(v.pos_on_segment_km / maxf(1e-6, seg.length_km), 0.0, 1.0)
		v.curr_pos_km = seg.start_km.lerp(seg.end_km, t) if v.road_forward else seg.end_km.lerp(seg.start_km, t)

	return {"arrived": arrived, "jammed": jammed, "leftover_h": remaining_h}


static func _add_cargo_distance(v: SimTypes.VehicleData, dist_km: float) -> void:
	if dist_km <= 0.0 or v.cargo.is_empty():
		return
	for item in v.cargo:
		item.distance_traveled_km += dist_km


func _start_road_leg(
	v: SimTypes.VehicleData,
	from_node_id: int,
	to_node_id: int,
	network: NetworkModel,
	new_state: int
) -> void:
	var road := network.get_active_road_between(from_node_id, to_node_id)
	if road == null or road.segments.is_empty():
		v.state = SimTypes.VehicleState.DWELLING
		v.dwell_remaining_steps = 0
		return
	v.current_road_id = road.id
	v.target_node_id = to_node_id
	v.road_forward = (road.node_a == from_node_id)
	v.current_segment_idx = 0 if v.road_forward else (road.segments.size() - 1)
	v.pos_on_segment_km = 0.0
	v.state = new_state


func _begin_reposition_or_snap(v: SimTypes.VehicleData, rt: SimTypes.RouteData, network: NetworkModel) -> void:
	var idx_in_rt := _find_best_route_index(rt, v.current_node_id, v.direction)
	if idx_in_rt != -1:
		v.route_version = rt.version
		v.route_index = idx_in_rt
		_normalize_pendulum_direction(v, rt)
		v.reposition_path_nodes.clear()
		v.reposition_step_idx = 0
		v.state = SimTypes.VehicleState.DWELLING
		return

	# Find shortest path in full active road graph G(t) to nearest node of new route version
	var full_adj := network.build_full_active_weighted_adj()
	var tree := DijkstraPathfinder.shortest_tree(full_adj, v.current_node_id)
	var best_path: Dictionary = {}
	var best_w := INF
	for target_nid in rt.node_ids:
		var cand := DijkstraPathfinder.reconstruct_path(tree, v.current_node_id, target_nid)
		if bool(cand["found"]) and float(cand["total_weight"]) < best_w:
			best_w = float(cand["total_weight"])
			best_path = cand

	if best_path.is_empty() or not bool(best_path.get("found", false)):
		v.state = SimTypes.VehicleState.IDLE_POOL
		v.route_id = -1
		return

	v.reposition_path_nodes = best_path["nodes"]
	v.reposition_step_idx = 0
	if v.reposition_path_nodes.size() >= 2:
		_start_road_leg(
			v,
			v.reposition_path_nodes[0],
			v.reposition_path_nodes[1],
			network,
			SimTypes.VehicleState.REPOSITIONING
		)


static func _find_best_route_index(rt: SimTypes.RouteData, node_id: int, cur_dir: int) -> int:
	if cur_dir < 0:
		for i in range(rt.node_ids.size() - 1, -1, -1):
			if rt.node_ids[i] == node_id:
				return i
	else:
		for i in range(rt.node_ids.size()):
			if rt.node_ids[i] == node_id:
				return i
	return -1


static func _normalize_pendulum_direction(v: SimTypes.VehicleData, rt: SimTypes.RouteData) -> void:
	if rt.node_ids.size() < 2:
		return
	if v.route_index <= 0:
		v.route_index = 0
		v.direction = 1
	elif v.route_index >= rt.node_ids.size() - 1:
		v.route_index = rt.node_ids.size() - 1
		v.direction = -1


func to_dict() -> Dictionary:
	var v_arr: Array = []
	for v in vehicles:
		v_arr.append(v.to_dict())
	return {
		"next_vehicle_id": _next_vehicle_id,
		"vehicles": v_arr,
	}


func from_dict(d: Dictionary) -> void:
	reset()
	_next_vehicle_id = int(d["next_vehicle_id"])
	for vd in d["vehicles"]:
		vehicles.append(SimTypes.VehicleData.from_dict(vd))
