class_name NodeGenerator
extends RefCounted

## Generates urban clusters (Poisson disk sampling) and nodes using inhomogeneous spatial density (Formula 2),
## assigns weights and activation schedule, and computes gravitational main directions (Formula 12).

const CLUSTER_NAMES := [
	"Центральный", "Речной", "Горный", "Северный",
	"Западный", "Восточный", "Долинный", "Южный"
]


static func generate_network_nodes(
	terrain: TerrainGenerator,
	params: ScenarioParams,
	nodes_rng: RandomNumberGenerator,
	activation_rng: RandomNumberGenerator
) -> Dictionary:
	var clusters: Array[SimTypes.ClusterData] = _generate_clusters(terrain, params, nodes_rng)
	var nodes: Array[SimTypes.NodeData] = _generate_nodes(terrain, params, clusters, nodes_rng)
	_assign_activation_schedule(nodes, clusters, params, activation_rng)
	recompute_main_directions(nodes, params)
	return {
		"clusters": clusters,
		"nodes": nodes,
	}


static func _generate_clusters(
	terrain: TerrainGenerator,
	params: ScenarioParams,
	rng: RandomNumberGenerator
) -> Array[SimTypes.ClusterData]:
	var clusters: Array[SimTypes.ClusterData] = []
	var target_c := maxi(1, params.cluster_count)
	var min_dist := params.min_cluster_dist_km
	var margin := 2.0

	var plain_candidates: Array[Vector2] = []
	var land_candidates: Array[Vector2] = []
	for cy in range(terrain.grid_h):
		for cx in range(terrain.grid_w):
			var idx := cy * terrain.grid_w + cx
			if terrain.valid_cells[idx] == 0:
				continue
			var pos := Vector2((float(cx) + 0.5) * terrain.cell_size_km, (float(cy) + 0.5) * terrain.cell_size_km)
			if pos.x < margin or pos.y < margin or pos.x > terrain.map_width_km - margin or pos.y > terrain.map_height_km - margin:
				continue
			land_candidates.append(pos)
			if terrain.cell_classes[idx] == SimTypes.TerrainClass.PLAINS:
				plain_candidates.append(pos)

	# Bridson-like Poisson disk sampling across plains first, relaxing if needed
	var attempt_dist := min_dist
	for pass_idx in range(4):
		var pool := plain_candidates if pass_idx < 2 else land_candidates
		if pool.is_empty():
			continue
		var active: Array[Vector2] = []
		for c in clusters:
			active.append(c.center_km)
		if clusters.is_empty():
			var seed_pt := pool[rng.randi_range(0, pool.size() - 1)]
			_add_cluster(clusters, seed_pt, params, rng)
			active.append(seed_pt)

		var k_samples := 40
		while not active.is_empty() and clusters.size() < target_c:
			var a_idx := rng.randi_range(0, active.size() - 1)
			var base_pt := active[a_idx]
			var found := false
			for _s in range(k_samples):
				var angle := rng.randf() * TAU
				var rad := rng.randf_range(attempt_dist, attempt_dist * 1.8)
				var cand := base_pt + Vector2(cos(angle), sin(angle)) * rad
				if cand.x < margin or cand.y < margin or cand.x > terrain.map_width_km - margin or cand.y > terrain.map_height_km - margin:
					continue
				if not terrain.is_pos_valid_land(cand):
					continue
				if pass_idx < 2 and TerrainGenerator.classify_height(terrain.sample_height(cand)) != SimTypes.TerrainClass.PLAINS:
					continue
				if _far_from_clusters(cand, clusters, attempt_dist):
					_add_cluster(clusters, cand, params, rng)
					active.append(cand)
					found = true
					break
			if not found:
				active.remove_at(a_idx)

		# Random fallback over pool if Bridson active list emptied before reaching target_c
		if clusters.size() < target_c:
			for _t in range(400):
				if clusters.size() >= target_c:
					break
				var cand := pool[rng.randi_range(0, pool.size() - 1)]
				if _far_from_clusters(cand, clusters, attempt_dist):
					_add_cluster(clusters, cand, params, rng)

		if clusters.size() >= target_c:
			break
		attempt_dist *= 0.78

	return clusters


static func _add_cluster(
	clusters: Array[SimTypes.ClusterData],
	center_km: Vector2,
	params: ScenarioParams,
	rng: RandomNumberGenerator
) -> void:
	var cid := clusters.size()
	var c := SimTypes.ClusterData.new()
	c.id = cid
	c.name = CLUSTER_NAMES[cid % CLUSTER_NAMES.size()]
	c.center_km = center_km
	c.radius_km = params.cluster_sigma_km
	c.weight = snappedf(rng.randf_range(2.2, 3.6), 0.1)
	clusters.append(c)


static func _far_from_clusters(cand: Vector2, clusters: Array[SimTypes.ClusterData], min_dist: float) -> bool:
	var min_sq := min_dist * min_dist
	for c in clusters:
		if cand.distance_squared_to(c.center_km) < min_sq:
			return false
	return true


static func _generate_nodes(
	terrain: TerrainGenerator,
	params: ScenarioParams,
	clusters: Array[SimTypes.ClusterData],
	rng: RandomNumberGenerator
) -> Array[SimTypes.NodeData]:
	var nodes: Array[SimTypes.NodeData] = []
	var target_n := maxi(2, params.target_node_count)
	var margin := 0.9

	# Upper bound for rejection sampling of Formula (2)
	var rho_max := params.rho_0 + float(clusters.size()) * params.rho_c
	rho_max = maxf(rho_max, 0.001)

	# Ensure at least one hub node right near each cluster center first if possible
	for c in clusters:
		if nodes.size() >= target_n:
			break
		var placed := false
		for _try in range(40):
			var offset := Vector2(rng.randf_range(-0.6, 0.6), rng.randf_range(-0.6, 0.6))
			var cand := c.center_km + offset
			if cand.x < margin or cand.y < margin or cand.x > terrain.map_width_km - margin or cand.y > terrain.map_height_km - margin:
				continue
			if not terrain.is_pos_valid_land(cand):
				continue
			if _check_node_spacing(cand, nodes, clusters, params, 1.0):
				_create_node(nodes, cand, clusters, params)
				placed = true
				break
		if not placed and terrain.is_pos_valid_land(c.center_km):
			if _check_node_spacing(c.center_km, nodes, clusters, params, 1.0):
				_create_node(nodes, c.center_km, clusters, params)

	# Sample remaining nodes by inhomogeneous density Formula (2)
	var relax := 1.0
	var max_iters := target_n * 350
	for iter in range(max_iters):
		if nodes.size() >= target_n:
			break
		if iter > 0 and iter % (target_n * 100) == 0:
			relax *= 0.85

		var cand := Vector2(
			rng.randf_range(margin, terrain.map_width_km - margin),
			rng.randf_range(margin, terrain.map_height_km - margin)
		)
		if not terrain.is_pos_valid_land(cand):
			continue
		# Avoid placing nodes directly on extreme mountain peaks so roads can attach cleanly
		if terrain.sample_height(cand) > 0.88:
			continue

		var rho := _eval_density(cand, clusters, params)
		if rng.randf() > (rho / rho_max):
			continue

		if _check_node_spacing(cand, nodes, clusters, params, relax):
			_create_node(nodes, cand, clusters, params)

	return nodes


static func _eval_density(x: Vector2, clusters: Array[SimTypes.ClusterData], params: ScenarioParams) -> float:
	var val := params.rho_0
	for c in clusters:
		var sig := maxf(0.1, c.radius_km)
		var d2 := x.distance_squared_to(c.center_km)
		val += params.rho_c * exp(-d2 / (2.0 * sig * sig))
	return val


static func _nearest_cluster(pos: Vector2, clusters: Array[SimTypes.ClusterData]) -> Dictionary:
	var best_id := -1
	var best_dist := INF
	for c in clusters:
		var d := pos.distance_to(c.center_km)
		if d < best_dist:
			best_dist = d
			best_id = c.id
	return {"id": best_id, "dist": best_dist}


static func _check_node_spacing(
	cand: Vector2,
	nodes: Array[SimTypes.NodeData],
	clusters: Array[SimTypes.ClusterData],
	params: ScenarioParams,
	relax: float
) -> bool:
	var nc := _nearest_cluster(cand, clusters)
	var cand_in_cluster := false
	if int(nc["id"]) != -1:
		var sig := clusters[int(nc["id"])].radius_km
		cand_in_cluster = float(nc["dist"]) <= sig * 1.6

	for n in nodes:
		var min_d := params.min_node_dist_bg_km
		if cand_in_cluster and n.cluster_id != -1:
			min_d = params.min_node_dist_cluster_km
		min_d *= relax
		if cand.distance_to(n.pos_km) < min_d:
			return false
	return true


static func _create_node(
	nodes: Array[SimTypes.NodeData],
	pos_km: Vector2,
	clusters: Array[SimTypes.ClusterData],
	_params: ScenarioParams
) -> void:
	var nid := nodes.size()
	var n := SimTypes.NodeData.new()
	n.id = nid
	n.pos_km = pos_km
	n.label = "N%d" % nid

	var nc := _nearest_cluster(pos_km, clusters)
	var cid := int(nc["id"])
	var dist := float(nc["dist"])
	if cid != -1 and dist <= clusters[cid].radius_km * 1.6:
		var c := clusters[cid]
		n.cluster_id = cid
		var factor := clampf(1.25 - 0.35 * (dist / maxf(0.1, c.radius_km)), 0.75, 1.30)
		n.weight = snappedf(c.weight * factor, 0.05)
		c.node_ids.append(nid)
	else:
		n.cluster_id = -1
		n.weight = 1.0

	nodes.append(n)


static func _assign_activation_schedule(
	nodes: Array[SimTypes.NodeData],
	clusters: Array[SimTypes.ClusterData],
	params: ScenarioParams,
	rng: RandomNumberGenerator
) -> void:
	if nodes.is_empty():
		return
	var start_count := clampi(params.initial_active_nodes, 2, nodes.size())

	# Pick top-weight node from distinct largest clusters first
	var sorted_clusters := clusters.duplicate()
	sorted_clusters.sort_custom(func(a, b):
		if not is_equal_approx(a.weight, b.weight):
			return a.weight > b.weight
		return a.id < b.id
	)

	var chosen := {}
	for c in sorted_clusters:
		if chosen.size() >= start_count:
			break
		var best_nid := -1
		var best_w := -1.0
		for nid in c.node_ids:
			if nodes[nid].weight > best_w:
				best_w = nodes[nid].weight
				best_nid = nid
		if best_nid != -1:
			chosen[best_nid] = true

	# Fill remaining start_count slots by highest node weight
	if chosen.size() < start_count:
		var by_weight := nodes.duplicate()
		by_weight.sort_custom(func(a, b):
			if not is_equal_approx(a.weight, b.weight):
				return a.weight > b.weight
			return a.id < b.id
		)
		for n in by_weight:
			if chosen.size() >= start_count:
				break
			chosen[n.id] = true

	var remaining: Array[SimTypes.NodeData] = []
	for n in nodes:
		if chosen.has(n.id):
			n.is_active = true
			n.activation_step = 0
		else:
			n.is_active = false
			remaining.append(n)

	# Deterministic Fisher-Yates shuffle on activation_rng, slightly prioritizing cluster nodes earlier
	remaining.sort_custom(func(a, b): return a.id < b.id)
	for i in range(remaining.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := remaining[i]
		remaining[i] = remaining[j]
		remaining[j] = tmp

	var interval := maxi(1, params.activation_interval_steps)
	for idx in range(remaining.size()):
		remaining[idx].activation_step = (idx + 1) * interval


static func recompute_main_directions(nodes: Array[SimTypes.NodeData], params: ScenarioParams) -> void:
	var active_nodes: Array[SimTypes.NodeData] = []
	for n in nodes:
		if n.is_active:
			active_nodes.append(n)
		else:
			n.main_directions.clear()
			n.main_direction_probs.clear()

	if active_nodes.size() < 2:
		for n in active_nodes:
			n.main_directions.clear()
			n.main_direction_probs.clear()
		return

	var k_limit := maxi(1, params.main_directions_k)
	var eta := params.demand_eta
	for src in active_nodes:
		var candidates: Array[Dictionary] = []
		for dst in active_nodes:
			if dst.id == src.id:
				continue
			var dist := maxf(0.1, src.pos_km.distance_to(dst.pos_km))
			var score := dst.weight * pow(dist, -eta)
			candidates.append({"id": dst.id, "score": score})

		candidates.sort_custom(func(a, b):
			if not is_equal_approx(a["score"], b["score"]):
				return a["score"] > b["score"]
			return int(a["id"]) < int(b["id"])
		)

		src.main_directions.clear()
		src.main_direction_probs.clear()
		var take := mini(k_limit, candidates.size())
		var sum_score := 0.0
		for i in range(take):
			sum_score += float(candidates[i]["score"])
		for i in range(take):
			src.main_directions.append(int(candidates[i]["id"]))
			src.main_direction_probs.append(float(candidates[i]["score"]) / maxf(1e-12, sum_score))
