class_name CargoSystem
extends RefCounted

## Handles Poisson transport demand generation (Formula 11), gravitational destination selection (Formula 12),
## queue management, FIFO loading without head-of-line blocking, and transit/delivery unloading.

var next_cargo_id: int = 1
var n_created: int = 0
var n_delivered: int = 0


func reset() -> void:
	next_cargo_id = 1
	n_created = 0
	n_delivered = 0


func step_generate_demand(
	current_step: int,
	network: NetworkModel,
	route_mgr: RouteManager,
	params: ScenarioParams,
	cargo_rng: RandomNumberGenerator
) -> int:
	var active_nodes: Array[SimTypes.NodeData] = []
	for n in network.nodes:
		if n.is_active:
			active_nodes.append(n)

	if active_nodes.size() < 2:
		for n in active_nodes:
			n.current_demand_rate = 0.0
		return 0

	var created_this_step := 0
	for src in active_nodes:
		var age_h := maxf(0.0, float(current_step - src.activation_step) / 60.0)
		# Formula (11): lambda_i(t) = lambda_base * w_i * (1 + gamma * (t - T_act))
		var lambda_i := params.lambda_base * src.weight * (1.0 + params.demand_gamma * age_h)
		src.current_demand_rate = lambda_i
		var mu := maxf(0.0, lambda_i / 60.0) # delta_t = 1/60 h
		var count := _sample_poisson(mu, cargo_rng)
		for _k in range(count):
			var dest_id := _sample_destination(src, active_nodes, params, cargo_rng)
			if dest_id == -1 or dest_id == src.id:
				continue
			var item := SimTypes.CargoItem.new()
			item.id = next_cargo_id
			next_cargo_id += 1
			item.origin_id = src.id
			item.dest_id = dest_id
			item.created_step = current_step
			item.state = SimTypes.CargoState.IN_QUEUE
			assign_path_for_cargo(item, src.id, route_mgr)
			src.queue.append(item)
			n_created += 1
			created_this_step += 1

	return created_this_step


func spawn_manual_cargo(
	origin_id: int,
	dest_id: int,
	current_step: int,
	network: NetworkModel,
	route_mgr: RouteManager
) -> SimTypes.CargoItem:
	if origin_id == dest_id:
		return null
	if origin_id < 0 or origin_id >= network.nodes.size() or dest_id < 0 or dest_id >= network.nodes.size():
		return null
	var item := SimTypes.CargoItem.new()
	item.id = next_cargo_id
	next_cargo_id += 1
	item.origin_id = origin_id
	item.dest_id = dest_id
	item.created_step = current_step
	item.state = SimTypes.CargoState.IN_QUEUE
	assign_path_for_cargo(item, origin_id, route_mgr)
	network.nodes[origin_id].queue.append(item)
	n_created += 1
	return item


func assign_path_for_cargo(cargo: SimTypes.CargoItem, at_node_id: int, route_mgr: RouteManager) -> void:
	var res := route_mgr.find_cargo_path(at_node_id, cargo.dest_id)
	if bool(res["found"]):
		cargo.path_nodes = res["nodes"]
		cargo.path_next_idx = 1
		cargo.no_path = false
	else:
		cargo.path_nodes.clear()
		cargo.path_next_idx = 0
		cargo.no_path = true


func recalculate_all_queue_paths(network: NetworkModel, route_mgr: RouteManager) -> void:
	for n in network.nodes:
		for item in n.queue:
			assign_path_for_cargo(item, n.id, route_mgr)


func unload_at_node(
	vehicle: SimTypes.VehicleData,
	node: SimTypes.NodeData,
	current_step: int,
	route_mgr: RouteManager,
	stats: StatisticsCollector
) -> Dictionary:
	var delivered := 0
	var transited := 0
	for item in vehicle.cargo:
		if item.dest_id == node.id:
			item.state = SimTypes.CargoState.DELIVERED
			n_delivered += 1
			delivered += 1
			var time_h := float(current_step - item.created_step) / 60.0
			stats.record_delivery(current_step, time_h, item.distance_traveled_km)
		else:
			item.state = SimTypes.CargoState.IN_QUEUE
			assign_path_for_cargo(item, node.id, route_mgr)
			node.queue.append(item)
			transited += 1
	vehicle.cargo.clear()
	return {"delivered": delivered, "transited": transited}


func load_for_next_hop(vehicle: SimTypes.VehicleData, node: SimTypes.NodeData, next_stop_id: int) -> int:
	if next_stop_id == -1 or vehicle.cargo.size() >= vehicle.capacity or node.queue.is_empty():
		return 0
	var loaded := 0
	var remaining: Array[SimTypes.CargoItem] = []
	for item in node.queue:
		if vehicle.cargo.size() < vehicle.capacity and not item.no_path and item.next_hop_id() == next_stop_id:
			item.state = SimTypes.CargoState.IN_VEHICLE
			vehicle.cargo.append(item)
			loaded += 1
		else:
			remaining.append(item)
	node.queue = remaining
	return loaded


func count_queued_cargo(network: NetworkModel) -> int:
	var total := 0
	for n in network.nodes:
		total += n.queue.size()
	return total


func count_no_path_cargo(network: NetworkModel) -> int:
	var total := 0
	for n in network.nodes:
		for item in n.queue:
			if item.no_path:
				total += 1
	return total


static func _sample_poisson(mu: float, rng: RandomNumberGenerator) -> int:
	if mu <= 0.0:
		return 0
	if mu < 30.0:
		var l_val := exp(-mu)
		var k := 0
		var p := 1.0
		while true:
			k += 1
			p *= rng.randf()
			if p <= l_val:
				return k - 1
	# Ahrens-Dieter / rejection-safe normal approx fallback for large lambda
	var std := sqrt(mu)
	var u1 := maxf(1e-12, rng.randf())
	var u2 := rng.randf()
	var z := sqrt(-2.0 * log(u1)) * cos(TAU * u2)
	return maxi(0, int(round(mu + std * z)))


static func _sample_destination(
	src: SimTypes.NodeData,
	active_nodes: Array[SimTypes.NodeData],
	params: ScenarioParams,
	rng: RandomNumberGenerator
) -> int:
	var n_other := active_nodes.size() - 1
	if n_other <= 0:
		return -1

	var u := rng.randf()
	if u < params.demand_epsilon or src.main_directions.is_empty():
		var pick_idx := rng.randi_range(0, n_other - 1)
		var cur := 0
		for cand in active_nodes:
			if cand.id == src.id:
				continue
			if cur == pick_idx:
				return cand.id
			cur += 1
		return -1

	var r := rng.randf()
	var acc := 0.0
	for i in range(src.main_directions.size()):
		acc += src.main_direction_probs[i]
		if r <= acc:
			return src.main_directions[i]
	return src.main_directions[src.main_directions.size() - 1]


func to_dict() -> Dictionary:
	return {
		"next_cargo_id": next_cargo_id,
		"n_created": n_created,
		"n_delivered": n_delivered,
	}


func from_dict(d: Dictionary) -> void:
	next_cargo_id = int(d["next_cargo_id"])
	n_created = int(d["n_created"])
	n_delivered = int(d["n_delivered"])
