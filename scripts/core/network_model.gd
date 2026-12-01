class_name NetworkModel
extends RefCounted

## Stores static nodes and monotonic road infrastructure (no road deletion allowed),
## validates road proposals against geometric/slope/bridge/tunnel constraints,
## models road construction and stochastic segment incidents, and computes edge weights.

var params: ScenarioParams
var terrain: TerrainGenerator

var clusters: Array[SimTypes.ClusterData] = []
var nodes: Array[SimTypes.NodeData] = []
var roads: Array[SimTypes.RoadData] = []
# Pair key "min_id:max_id" -> road_id
var _pair_to_road: Dictionary = {}
# Full road graph adjacency: node_id -> Array of {road_id, to_node, forward}
var adj: Dictionary = {}
# Active-only road graph adjacency: node_id -> Array of {road_id, to_node, forward}
var active_adj: Dictionary = {}
var _active_segments_sorted: Array[SimTypes.RoadSegmentData] = []

var used_budget_km: float = 0.0
var _next_road_id: int = 0
var _next_segment_id: int = 0


func setup(
	p_params: ScenarioParams,
	p_terrain: TerrainGenerator,
	p_clusters: Array[SimTypes.ClusterData],
	p_nodes: Array[SimTypes.NodeData]
) -> void:
	params = p_params
	terrain = p_terrain
	clusters = p_clusters
	nodes = p_nodes
	roads.clear()
	_pair_to_road.clear()
	adj.clear()
	active_adj.clear()
	_active_segments_sorted.clear()
	used_budget_km = 0.0
	_next_road_id = 0
	_next_segment_id = 0
	for n in nodes:
		adj[n.id] = []
		active_adj[n.id] = []


static func pair_key(u: int, v: int) -> String:
	return "%d:%d" % [mini(u, v), maxi(u, v)]


func has_road_between(u: int, v: int) -> bool:
	return _pair_to_road.has(pair_key(u, v))


func get_road_between(u: int, v: int) -> SimTypes.RoadData:
	var key := pair_key(u, v)
	if not _pair_to_road.has(key):
		return null
	return roads[int(_pair_to_road[key])]


func get_active_road_between(u: int, v: int) -> SimTypes.RoadData:
	var r := get_road_between(u, v)
	if r != null and r.status == SimTypes.RoadStatus.ACTIVE:
		return r
	return null


static func compute_slope_factor(tan_alpha: float, p_params: ScenarioParams) -> float:
	if tan_alpha >= 0.0:
		return maxf(p_params.f_min, 1.0 - p_params.c_uphill * tan_alpha)
	return maxf(p_params.f_min, 1.0 - p_params.c_downhill * absf(tan_alpha))


static func compute_segment_speed(
	seg: SimTypes.RoadSegmentData,
	forward: bool,
	p_params: ScenarioParams,
	include_jam: bool = true
) -> float:
	var tan_a := 0.0
	if seg.type == SimTypes.SegmentType.NORMAL:
		tan_a = seg.tan_alpha_ab if forward else -seg.tan_alpha_ab
	var f_a := compute_slope_factor(tan_a, p_params)
	var jam := seg.jam_factor if include_jam else 1.0
	return p_params.base_speed_kmh * seg.k_terrain * f_a * jam


static func compute_directed_weight(
	road: SimTypes.RoadData,
	from_node: int,
	p_params: ScenarioParams
) -> float:
	var forward := (from_node == road.node_a)
	var base_tau := road.nominal_time_ab_h if forward else road.nominal_time_ba_h
	if p_params.ignore_incident_weights_in_routing:
		return base_tau

	var penalty_h := 0.0
	for seg in road.segments:
		if not seg.is_incident:
			continue
		var t_rem_h := float(seg.incident_remaining_steps) / 60.0
		if seg.jam_factor <= 0.0:
			penalty_h += t_rem_h
		else:
			var nominal_v := compute_segment_speed(seg, forward, p_params, false)
			var seg_nom_time_h := seg.length_km / maxf(1e-6, nominal_v)
			var delay_h := seg_nom_time_h * (1.0 / seg.jam_factor - 1.0)
			penalty_h += minf(t_rem_h, delay_h)
	return base_tau + penalty_h


func preview_road(
	node_a_id: int,
	node_b_id: int,
	waypoints_km: PackedVector2Array = PackedVector2Array(),
	tunnel_on_mountains: bool = false
) -> SimTypes.RoadProposal:
	var prop := SimTypes.RoadProposal.new()
	prop.node_a = node_a_id
	prop.node_b = node_b_id

	if node_a_id == node_b_id:
		prop.error_reason = "Петли запрещены: выберите два разных узла."
		return prop
	if node_a_id < 0 or node_a_id >= nodes.size() or node_b_id < 0 or node_b_id >= nodes.size():
		prop.error_reason = "Неверный идентификатор узла."
		return prop
	if has_road_between(node_a_id, node_b_id):
		prop.error_reason = "Между этими узлами уже построена или строится дорога."
		return prop

	var poly := PackedVector2Array()
	poly.append(nodes[node_a_id].pos_km)
	for wp in waypoints_km:
		if wp.distance_to(poly[poly.size() - 1]) > 0.05:
			poly.append(wp)
	if nodes[node_b_id].pos_km.distance_to(poly[poly.size() - 1]) < 0.05 and poly.size() > 1:
		poly.remove_at(poly.size() - 1)
	poly.append(nodes[node_b_id].pos_km)
	prop.polyline_km = poly

	# Check map bounds
	for pt in poly:
		if pt.x < 0.0 or pt.y < 0.0 or pt.x > terrain.map_width_km or pt.y > terrain.map_height_km:
			prop.error_reason = "Трасса выходит за границы карты."
			return prop

	# Check intersections with existing roads and passing through unrelated nodes
	var inter_err := _check_geometry_conflicts(node_a_id, node_b_id, poly)
	if inter_err != "":
		prop.error_reason = inter_err
		return prop

	# Split polyline on heightmap cell boundaries
	var raw_segments := _split_polyline_into_segments(poly, tunnel_on_mountains)
	if raw_segments.is_empty():
		prop.error_reason = "Нулевая длина трассы."
		return prop

	_apply_structure_profiles(raw_segments)
	prop.segments = raw_segments

	# Evaluate constraints, lengths, costs, and nominal travel times
	var total_len := 0.0
	var total_cost := 0.0
	var tau_ab := 0.0
	var tau_ba := 0.0
	var cur_bridge := 0.0
	var cur_tunnel := 0.0
	var max_bridge := 0.0
	var max_tunnel := 0.0
	var max_tan := 0.0
	var steep_err := false

	for seg in raw_segments:
		total_len += seg.length_km
		total_cost += seg.cost_multiplier * seg.length_km
		if seg.type == SimTypes.SegmentType.BRIDGE:
			prop.has_bridge = true
			cur_bridge += seg.length_km
			max_bridge = maxf(max_bridge, cur_bridge)
			cur_tunnel = 0.0
		elif seg.type == SimTypes.SegmentType.TUNNEL:
			prop.has_tunnel = true
			cur_tunnel += seg.length_km
			max_tunnel = maxf(max_tunnel, cur_tunnel)
			cur_bridge = 0.0
		else:
			cur_bridge = 0.0
			cur_tunnel = 0.0
			seg.tan_alpha_ab = params.height_scale_km * (seg.h_end - seg.h_start) / seg.length_km
			seg.alpha_ab = atan(seg.tan_alpha_ab)
			var abs_t := absf(seg.tan_alpha_ab)
			max_tan = maxf(max_tan, abs_t)
			if abs_t > params.tan_alpha_max + 1e-6:
				steep_err = true

		var v_ab := compute_segment_speed(seg, true, params, false)
		var v_ba := compute_segment_speed(seg, false, params, false)
		tau_ab += seg.length_km / maxf(1e-6, v_ab)
		tau_ba += seg.length_km / maxf(1e-6, v_ba)

		var m_j := params.m_normal
		if seg.type == SimTypes.SegmentType.BRIDGE:
			m_j = params.m_bridge
		elif seg.type == SimTypes.SegmentType.TUNNEL:
			m_j = params.m_tunnel
		seg.incident_prob = minf(
			params.p_max_incident,
			params.p0_incident * (seg.length_km / maxf(0.01, params.l_ref_km)) * (1.0 + params.beta_slope * absf(seg.alpha_ab)) * m_j
		)

	prop.length_km = total_len
	prop.cost_equiv = total_cost
	prop.nominal_time_ab_h = tau_ab
	prop.nominal_time_ba_h = tau_ba
	prop.max_bridge_run_km = max_bridge
	prop.max_tunnel_run_km = max_tunnel
	prop.max_abs_tan_alpha = max_tan

	# Formula (9): T_build = T_prep + sum(kappa_j * l_j) / P_build
	prop.build_hours = params.build_prep_hours + total_cost / maxf(0.1, params.build_rate_kmh)
	prop.build_steps = maxi(1, int(round(prop.build_hours * 60.0)))

	if max_bridge > params.max_bridge_km + 1e-6:
		prop.error_reason = "Мост (%.2f км) длиннее лимита %.2f км." % [max_bridge, params.max_bridge_km]
		return prop
	if max_tunnel > params.max_tunnel_km + 1e-6:
		prop.error_reason = "Тоннель (%.2f км) длиннее лимита %.2f км." % [max_tunnel, params.max_tunnel_km]
		return prop
	if steep_err:
		prop.error_reason = "Крутизна уклона (%.3f) превышает %.2f. Используйте тоннель или объезд." % [max_tan, params.tan_alpha_max]
		return prop
	if params.budget_limit_km > 0.0 and used_budget_km + total_cost > params.budget_limit_km + 1e-5:
		prop.error_reason = "Превышен бюджет: нужно %.1f усл.км, осталось %.1f усл.км." % [
			total_cost, maxf(0.0, params.budget_limit_km - used_budget_km)
		]
		return prop

	prop.valid = true
	return prop


func add_road(prop: SimTypes.RoadProposal, is_design_phase: bool) -> SimTypes.RoadData:
	if prop == null or not prop.valid:
		return null
	if has_road_between(prop.node_a, prop.node_b):
		return null
	if params.budget_limit_km > 0.0 and used_budget_km + prop.cost_equiv > params.budget_limit_km + 1e-5:
		return null

	var road := SimTypes.RoadData.new()
	road.id = _next_road_id
	_next_road_id += 1
	road.node_a = prop.node_a
	road.node_b = prop.node_b
	road.polyline_km = prop.polyline_km.duplicate()
	road.length_km = prop.length_km
	road.cost_equiv = prop.cost_equiv
	road.nominal_time_ab_h = prop.nominal_time_ab_h
	road.nominal_time_ba_h = prop.nominal_time_ba_h
	road.has_bridge = prop.has_bridge
	road.has_tunnel = prop.has_tunnel
	road.max_bridge_run_km = prop.max_bridge_run_km
	road.max_tunnel_run_km = prop.max_tunnel_run_km
	road.total_build_steps = 0 if is_design_phase else prop.build_steps
	road.remaining_build_steps = 0 if is_design_phase else prop.build_steps
	road.status = SimTypes.RoadStatus.ACTIVE if is_design_phase else SimTypes.RoadStatus.BUILDING

	for idx in range(prop.segments.size()):
		var seg := prop.segments[idx]
		seg.id = _next_segment_id
		_next_segment_id += 1
		seg.road_id = road.id
		seg.index_in_road = idx
		road.segments.append(seg)

	roads.append(road)
	_pair_to_road[pair_key(road.node_a, road.node_b)] = road.id
	used_budget_km += road.cost_equiv

	adj[road.node_a].append({"road_id": road.id, "to_node": road.node_b, "forward": true})
	adj[road.node_b].append({"road_id": road.id, "to_node": road.node_a, "forward": false})

	if road.status == SimTypes.RoadStatus.ACTIVE:
		_register_active_edges(road)

	return road


# Deliberately NO remove_road() method: roads are permanent and irreversible per Equation (1).
func attempt_remove_road(_road_id: int) -> bool:
	# Always blocked at the NetworkModel layer regardless of caller/UI state.
	return false


func step_construction() -> Array[SimTypes.RoadData]:
	var commissioned: Array[SimTypes.RoadData] = []
	for road in roads:
		if road.status != SimTypes.RoadStatus.BUILDING:
			continue
		road.remaining_build_steps -= 1
		if road.remaining_build_steps <= 0:
			road.remaining_build_steps = 0
			road.status = SimTypes.RoadStatus.ACTIVE
			_register_active_edges(road)
			commissioned.append(road)
	return commissioned


func step_incidents(incidents_rng: RandomNumberGenerator) -> Dictionary:
	var started: Array[SimTypes.RoadSegmentData] = []
	var ended: Array[SimTypes.RoadSegmentData] = []

	for seg in _active_segments_sorted:
		if seg.is_incident:
			seg.incident_remaining_steps -= 1
			if seg.incident_remaining_steps <= 0:
				seg.is_incident = false
				seg.jam_factor = 1.0
				seg.incident_remaining_steps = 0
				ended.append(seg)
		else:
			var m_j := params.m_normal
			var d_min := params.inc_dur_normal_min
			var d_max := params.inc_dur_normal_max
			if seg.type == SimTypes.SegmentType.BRIDGE:
				m_j = params.m_bridge
				d_min = params.inc_dur_bridge_min
				d_max = params.inc_dur_bridge_max
			elif seg.type == SimTypes.SegmentType.TUNNEL:
				m_j = params.m_tunnel
				d_min = params.inc_dur_tunnel_min
				d_max = params.inc_dur_tunnel_max

			var p_j := minf(
				params.p_max_incident,
				params.p0_incident * (seg.length_km / maxf(0.01, params.l_ref_km)) * (1.0 + params.beta_slope * absf(seg.alpha_ab)) * m_j
			)
			seg.incident_prob = p_j
			var u := incidents_rng.randf()
			if u < p_j:
				seg.is_incident = true
				seg.incident_remaining_steps = maxi(1, incidents_rng.randi_range(d_min, d_max))
				var sev := incidents_rng.randf()
				if sev < params.q_stop:
					seg.jam_factor = 0.0
				else:
					seg.jam_factor = incidents_rng.randf_range(params.jam_k_min, params.jam_k_max)
				started.append(seg)

	return {"started": started, "ended": ended}


func build_full_active_weighted_adj() -> Dictionary:
	var w_adj: Dictionary = {}
	for n in nodes:
		w_adj[n.id] = []
	for road in roads:
		if road.status != SimTypes.RoadStatus.ACTIVE:
			continue
		var w_ab := compute_directed_weight(road, road.node_a, params)
		var w_ba := compute_directed_weight(road, road.node_b, params)
		w_adj[road.node_a].append({"to": road.node_b, "weight": w_ab, "length_km": road.length_km, "road_id": road.id})
		w_adj[road.node_b].append({"to": road.node_a, "weight": w_ba, "length_km": road.length_km, "road_id": road.id})
	return w_adj


func _register_active_edges(road: SimTypes.RoadData) -> void:
	active_adj[road.node_a].append({"road_id": road.id, "to_node": road.node_b, "forward": true})
	active_adj[road.node_b].append({"road_id": road.id, "to_node": road.node_a, "forward": false})
	for seg in road.segments:
		_active_segments_sorted.append(seg)
	_active_segments_sorted.sort_custom(func(a, b): return a.id < b.id)


func _split_polyline_into_segments(poly: PackedVector2Array, tunnel_on_mountains: bool) -> Array[SimTypes.RoadSegmentData]:
	var result: Array[SimTypes.RoadSegmentData] = []
	var cs := terrain.cell_size_km

	for i in range(poly.size() - 1):
		var p0 := poly[i]
		var p1 := poly[i + 1]
		var delta := p1 - p0
		var leg_len := delta.length()
		if leg_len < 1e-5:
			continue

		var ts: Array[float] = [0.0, 1.0]
		if absf(delta.x) > 1e-7:
			var min_gx := int(floor(minf(p0.x, p1.x) / cs)) + 1
			var max_gx := int(ceil(maxf(p0.x, p1.x) / cs)) - 1
			for gx in range(min_gx, max_gx + 1):
				var t := (float(gx) * cs - p0.x) / delta.x
				if t > 1e-6 and t < 1.0 - 1e-6:
					ts.append(t)
		if absf(delta.y) > 1e-7:
			var min_gy := int(floor(minf(p0.y, p1.y) / cs)) + 1
			var max_gy := int(ceil(maxf(p0.y, p1.y) / cs)) - 1
			for gy in range(min_gy, max_gy + 1):
				var t := (float(gy) * cs - p0.y) / delta.y
				if t > 1e-6 and t < 1.0 - 1e-6:
					ts.append(t)

		ts.sort()
		var prev_pt := p0
		for k in range(1, ts.size()):
			var cur_pt := p0 + delta * ts[k]
			var seg_len := prev_pt.distance_to(cur_pt)
			if seg_len < 1e-5:
				continue
			var seg := SimTypes.RoadSegmentData.new()
			seg.start_km = prev_pt
			seg.end_km = cur_pt
			seg.length_km = seg_len
			seg.h_start = terrain.sample_height(prev_pt)
			seg.h_end = terrain.sample_height(cur_pt)

			var mid_pt := (prev_pt + cur_pt) * 0.5
			var h_mid := terrain.sample_height(mid_pt)
			seg.terrain_class = TerrainGenerator.classify_height(h_mid)

			match seg.terrain_class:
				SimTypes.TerrainClass.WATER:
					seg.type = SimTypes.SegmentType.BRIDGE
					seg.k_terrain = params.k_bridge
					seg.cost_multiplier = params.cost_bridge
				SimTypes.TerrainClass.PLAINS:
					seg.type = SimTypes.SegmentType.NORMAL
					seg.k_terrain = params.k_plains
					seg.cost_multiplier = params.cost_normal
				SimTypes.TerrainClass.HILLS:
					var touches_mtn := (seg.h_start >= TerrainGenerator.HILLS_MAX or seg.h_end >= TerrainGenerator.HILLS_MAX)
					var flank_tan := absf(params.height_scale_km * (seg.h_end - seg.h_start) / seg.length_km)
					if tunnel_on_mountains and touches_mtn and flank_tan > params.tan_alpha_max:
						seg.type = SimTypes.SegmentType.TUNNEL
						seg.k_terrain = params.k_tunnel
						seg.cost_multiplier = params.cost_tunnel
					else:
						seg.type = SimTypes.SegmentType.NORMAL
						seg.k_terrain = params.k_hills
						seg.cost_multiplier = params.cost_normal
				SimTypes.TerrainClass.MOUNTAINS:
					if tunnel_on_mountains:
						seg.type = SimTypes.SegmentType.TUNNEL
						seg.k_terrain = params.k_tunnel
						seg.cost_multiplier = params.cost_tunnel
					else:
						seg.type = SimTypes.SegmentType.NORMAL
						seg.k_terrain = params.k_mountains
						seg.cost_multiplier = params.cost_normal

			result.append(seg)
			prev_pt = cur_pt

	return result


func _apply_structure_profiles(segments: Array[SimTypes.RoadSegmentData]) -> void:
	# Bridges and tunnels have horizontal profile; elevation delta transfers to adjacent NORMAL segments.
	var n := segments.size()
	var i := 0
	while i < n:
		if segments[i].type == SimTypes.SegmentType.NORMAL:
			i += 1
			continue
		var r0 := i
		var r1 := i
		while r1 + 1 < n and segments[r1 + 1].type != SimTypes.SegmentType.NORMAL:
			r1 += 1

		var h_in := segments[r0].h_start
		var h_out := segments[r1].h_end
		var h_struct := 0.5 * (h_in + h_out)
		if r0 == 0 and r1 < n - 1:
			h_struct = h_in
		elif r0 > 0 and r1 == n - 1:
			h_struct = h_out

		for j in range(r0, r1 + 1):
			segments[j].h_start = h_struct
			segments[j].h_end = h_struct
			segments[j].tan_alpha_ab = 0.0
			segments[j].alpha_ab = 0.0

		if r0 > 0 and segments[r0 - 1].type == SimTypes.SegmentType.NORMAL:
			segments[r0 - 1].h_end = h_struct
		if r1 + 1 < n and segments[r1 + 1].type == SimTypes.SegmentType.NORMAL:
			segments[r1 + 1].h_start = h_struct

		i = r1 + 1


func _check_geometry_conflicts(node_a_id: int, node_b_id: int, poly: PackedVector2Array) -> String:
	# Prevent passing through unrelated nodes
	for n in nodes:
		if n.id == node_a_id or n.id == node_b_id:
			continue
		for i in range(poly.size() - 1):
			var closest := Geometry2D.get_closest_point_to_segment(n.pos_km, poly[i], poly[i + 1])
			if closest.distance_to(n.pos_km) < 0.22:
				return "Трасса проходит слишком близко к промежуточному узлу N%d." % n.id

	# Prevent crossing or overlapping existing roads outside shared endpoints
	var prop_rect := _poly_aabb(poly).grow(0.08)
	for road in roads:
		var r_poly := road.polyline_km
		if not prop_rect.intersects(_poly_aabb(r_poly).grow(0.08)):
			continue
		for i in range(poly.size() - 1):
			var a1 := poly[i]
			var a2 := poly[i + 1]
			var seg_rect := Rect2(a1, Vector2.ZERO).expand(a2).grow(0.08)
			for j in range(r_poly.size() - 1):
				var b1 := r_poly[j]
				var b2 := r_poly[j + 1]
				if not seg_rect.intersects(Rect2(b1, Vector2.ZERO).expand(b2).grow(0.08)):
					continue
				if _segments_conflict(a1, a2, b1, b2):
					return "Пересечение или наложение с дорогой #%d (N%d-N%d) запрещено." % [
						road.id, road.node_a, road.node_b
					]
	return ""


static func _poly_aabb(poly: PackedVector2Array) -> Rect2:
	if poly.is_empty():
		return Rect2()
	var r := Rect2(poly[0], Vector2.ZERO)
	for i in range(1, poly.size()):
		r = r.expand(poly[i])
	return r


static func _segments_conflict(a1: Vector2, a2: Vector2, b1: Vector2, b2: Vector2) -> bool:
	var shared_pt := false
	var shared_pos := Vector2.ZERO
	if a1.distance_to(b1) < 1e-4 or a1.distance_to(b2) < 1e-4:
		shared_pt = true
		shared_pos = a1
	elif a2.distance_to(b1) < 1e-4 or a2.distance_to(b2) < 1e-4:
		shared_pt = true
		shared_pos = a2

	if shared_pt:
		# Allow touching at shared node only if they don't overlap along nearly the same ray
		var da := (a2 - a1) if a1.distance_to(shared_pos) < 1e-4 else (a1 - a2)
		var db := (b2 - b1) if b1.distance_to(shared_pos) < 1e-4 else (b1 - b2)
		if da.length() > 1e-5 and db.length() > 1e-5:
			var cos_ang := da.normalized().dot(db.normalized())
			if cos_ang > 0.996: # < ~5 degrees overlap at same endpoint
				return true
		# Also check if other endpoint lands inside the other segment
		var a_other := a2 if a1.distance_to(shared_pos) < 1e-4 else a1
		var b_other := b2 if b1.distance_to(shared_pos) < 1e-4 else b1
		if Geometry2D.get_closest_point_to_segment(a_other, b1, b2).distance_to(a_other) < 0.05:
			return true
		if Geometry2D.get_closest_point_to_segment(b_other, a1, a2).distance_to(b_other) < 0.05:
			return true
		return false

	var hit: Variant = Geometry2D.segment_intersects_segment(a1, a2, b1, b2)
	if hit != null:
		return true

	# Check near-overlap / touching interior
	if Geometry2D.get_closest_point_to_segment(a1, b1, b2).distance_to(a1) < 0.04:
		return true
	if Geometry2D.get_closest_point_to_segment(a2, b1, b2).distance_to(a2) < 0.04:
		return true
	if Geometry2D.get_closest_point_to_segment(b1, a1, a2).distance_to(b1) < 0.04:
		return true
	if Geometry2D.get_closest_point_to_segment(b2, a1, a2).distance_to(b2) < 0.04:
		return true

	return false


func to_dict() -> Dictionary:
	var cl_arr: Array = []
	for c in clusters:
		cl_arr.append(c.to_dict())
	var nd_arr: Array = []
	for n in nodes:
		nd_arr.append(n.to_dict())
	var rd_arr: Array = []
	for r in roads:
		rd_arr.append(r.to_dict())
	return {
		"clusters": cl_arr,
		"nodes": nd_arr,
		"roads": rd_arr,
		"used_budget_km": used_budget_km,
		"next_road_id": _next_road_id,
		"next_segment_id": _next_segment_id,
	}


func from_dict(d: Dictionary, p_params: ScenarioParams, p_terrain: TerrainGenerator) -> void:
	params = p_params
	terrain = p_terrain
	clusters.clear()
	nodes.clear()
	roads.clear()
	_pair_to_road.clear()
	adj.clear()
	active_adj.clear()
	_active_segments_sorted.clear()

	for cd in d["clusters"]:
		clusters.append(SimTypes.ClusterData.from_dict(cd))
	for nd in d["nodes"]:
		var node := SimTypes.NodeData.from_dict(nd)
		nodes.append(node)
		adj[node.id] = []
		active_adj[node.id] = []
	for rd in d["roads"]:
		var road := SimTypes.RoadData.from_dict(rd)
		roads.append(road)
		_pair_to_road[pair_key(road.node_a, road.node_b)] = road.id
		adj[road.node_a].append({"road_id": road.id, "to_node": road.node_b, "forward": true})
		adj[road.node_b].append({"road_id": road.id, "to_node": road.node_a, "forward": false})
		if road.status == SimTypes.RoadStatus.ACTIVE:
			_register_active_edges(road)

	used_budget_km = float(d["used_budget_km"])
	_next_road_id = int(d["next_road_id"])
	_next_segment_id = int(d["next_segment_id"])
