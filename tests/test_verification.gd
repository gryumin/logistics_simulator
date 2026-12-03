extends Node

## Comprehensive verification suite covering all 17 scenarios from Table 4
## plus comparative S1 vs S2 experiment validation.

func _check(cond: bool, msg: String) -> void:
	if not cond:
		push_error("ASSERTION FAILED: " + msg)
	assert(cond, msg)


func _make_flat_params(w: float = 20.0, h: float = 8.0, cell: float = 1.0) -> ScenarioParams:
	var p := ScenarioParams.new()
	p.map_width_km = w
	p.map_height_km = h
	p.cell_size_km = cell
	p.height_scale_km = 1.0
	p.base_speed_kmh = 60.0
	p.budget_limit_km = 0.0
	p.dwell_steps = 0
	p.p0_incident = 0.0
	p.starting_fleet = 0
	p.fleet_replenish_interval_steps = 0
	p.lambda_base = 0.0
	return p


func _flat_terrain(p: ScenarioParams, fill_h: float = 0.42) -> TerrainGenerator:
	var gw := int(round(p.map_width_km / p.cell_size_km))
	var gh := int(round(p.map_height_km / p.cell_size_km))
	var t := TerrainGenerator.new()
	var heights := PackedFloat32Array()
	heights.resize((gw + 1) * (gh + 1))
	heights.fill(fill_h)
	t.set_custom_heights(p, gw, gh, heights)
	return t


func _make_node(nid: int, pos: Vector2, active: bool = true, weight: float = 1.0, act_step: int = 0) -> SimTypes.NodeData:
	var n := SimTypes.NodeData.new()
	n.id = nid
	n.label = "N%d" % nid
	n.pos_km = pos
	n.is_active = active
	n.weight = weight
	n.activation_step = act_step
	return n


func test_01_uniform_horizontal_road() -> void:
	var p := _make_flat_params(16.0, 4.0, 1.0)
	var t := _flat_terrain(p, 0.42)
	var nodes: Array[SimTypes.NodeData] = [_make_node(0, Vector2(2.0, 2.0)), _make_node(1, Vector2(12.0, 2.0))]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)

	var prop := sim.network.preview_road(0, 1)
	_check(prop.valid, "Flat road proposal should be valid")
	_check(absf(prop.length_km - 10.0) < 1e-4, "Length should be 10 km")
	var expected_h := 10.0 / (60.0 * 1.0)
	_check(absf(prop.nominal_time_ab_h - expected_h) < 1e-5, "Time A->B equals l/(v0*k)")
	_check(absf(prop.nominal_time_ba_h - expected_h) < 1e-5, "Time B->A equals l/(v0*k)")

	# Also verify truck motion takes exact 10 steps when driving 10 km at 60 km/h (1 km/min)
	sim.build_road_cmd(0, 1)
	sim.create_route_cmd([0, 1])
	var v := sim.vehicle_sys.create_vehicle(6)
	sim.assign_vehicle_cmd(v.id, 1)
	sim.start_active_phase()
	sim.step_simulation() # step 1 dispatches truck from N0 onto road
	for _s in range(9):
		sim.step_simulation()
		_check(v.current_node_id != 1, "Truck should still be en route before step 11")
	sim.step_simulation() # step 11 completes 10th minute of travel
	_check(v.current_node_id == 1, "Truck should arrive at N1 after exact 10 minutes of travel")


func test_02_sloped_route_example_4_3() -> void:
	var p := _make_flat_params(20.0, 6.0, 0.5)
	p.c_uphill = 5.0
	p.c_downhill = 2.0
	p.f_min = 0.3

	# Exact analytical check of Section 4.3 Example segments:
	# 3 km plain (k=1, alpha=0), 2.5 km mtn uphill (k=0.4, tan=0.06), 1.5 km mtn downhill (k=0.4, tan=-0.10), 3 km plain
	var segs: Array[SimTypes.RoadSegmentData] = []
	var specs := [
		[3.0, 1.0, 0.0, SimTypes.SegmentType.NORMAL],
		[2.5, 0.4, 0.06, SimTypes.SegmentType.NORMAL],
		[1.5, 0.4, -0.10, SimTypes.SegmentType.NORMAL],
		[3.0, 1.0, 0.0, SimTypes.SegmentType.NORMAL],
	]
	for sp in specs:
		var s := SimTypes.RoadSegmentData.new()
		s.length_km = float(sp[0])
		s.k_terrain = float(sp[1])
		s.tan_alpha_ab = float(sp[2])
		s.alpha_ab = atan(s.tan_alpha_ab)
		s.type = int(sp[3])
		segs.append(s)

	var tau_ab_min := 0.0
	var tau_ba_min := 0.0
	for s in segs:
		tau_ab_min += (s.length_km / NetworkModel.compute_segment_speed(s, true, p, false)) * 60.0
		tau_ba_min += (s.length_km / NetworkModel.compute_segment_speed(s, false, p, false)) * 60.0

	# Example 4.3 reference values: 19.6 min and 20.6 min
	_check(absf(tau_ab_min - 19.616) < 0.05, "Example 4.3 A->B time expected ~19.6 min, got %.3f" % tau_ab_min)
	_check(absf(tau_ba_min - 20.602) < 0.05, "Example 4.3 B->A time expected ~20.6 min, got %.3f" % tau_ba_min)

	# Variant 2 (3 km tunnel + 7 km plains) via real terrain grid and preview_road
	var gw := 40
	var gh := 12
	var heights := PackedFloat32Array()
	heights.resize((gw + 1) * (gh + 1))
	for y in range(gh + 1):
		for x in range(gw + 1):
			var px := float(x) * 0.5
			if px >= 5.5 and px <= 7.5:
				heights[y * (gw + 1) + x] = 0.78 # 3.0 km mountain ridge (cells [5.0..8.0] = 3.0 km)
			else:
				heights[y * (gw + 1) + x] = 0.42
	var t := TerrainGenerator.new()
	t.set_custom_heights(p, gw, gh, heights)
	var nodes: Array[SimTypes.NodeData] = [
		_make_node(0, Vector2(1.5, 3.0)),
		_make_node(1, Vector2(11.5, 3.0)),
	]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)

	var tun_prop := sim.network.preview_road(0, 1, PackedVector2Array(), true)
	_check(tun_prop.valid, "Variant 2 tunnel road should be valid")
	_check(absf(tun_prop.length_km - 10.0) < 1e-4, "Total length should be 10 km")
	_check(absf(tun_prop.max_tunnel_run_km - 3.0) < 0.01, "Tunnel span should be 3.0 km")
	_check(absf(tun_prop.nominal_time_ab_h * 60.0 - 10.75) < 0.05, "Tunnel travel time should be 10.75 min")
	_check(absf(tun_prop.nominal_time_ab_h - tun_prop.nominal_time_ba_h) < 1e-5, "Tunnel time symmetric")
	_check(absf(tun_prop.cost_equiv - 22.0) < 0.1, "Tunnel equivalent cost should be 22.0")


func test_03_directional_edge_weights() -> void:
	var p := _make_flat_params(14.0, 6.0, 1.0)
	p.height_scale_km = 0.8
	var gw := 14
	var gh := 6
	var heights := PackedFloat32Array()
	heights.resize((gw + 1) * (gh + 1))
	for y in range(gh + 1):
		for x in range(gw + 1):
			# Gentle rising hill from left (0.35) to right (0.52) -> plains/hills slope
			heights[y * (gw + 1) + x] = 0.35 + 0.015 * float(x)
	var t := TerrainGenerator.new()
	t.set_custom_heights(p, gw, gh, heights)
	var nodes: Array[SimTypes.NodeData] = [_make_node(0, Vector2(2.0, 3.0)), _make_node(1, Vector2(10.0, 3.0))]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)

	var prop := sim.network.preview_road(0, 1, PackedVector2Array(), false)
	_check(prop.valid, "Sloped road should be valid")
	_check(prop.nominal_time_ab_h > prop.nominal_time_ba_h, "Uphill direction must take longer than downhill")
	var r := sim.network.add_road(prop, true)
	var w_ab := NetworkModel.compute_directed_weight(r, 0, p)
	var w_ba := NetworkModel.compute_directed_weight(r, 1, p)
	_check(absf(w_ab - w_ba) > 1e-4, "Directed weights must differ on sloped road")


func test_04_water_crossing_by_bridge() -> void:
	var p := _make_flat_params(12.0, 6.0, 0.5)
	var gw := 24
	var gh := 12
	var heights := PackedFloat32Array()
	heights.resize((gw + 1) * (gh + 1))
	for y in range(gh + 1):
		for x in range(gw + 1):
			var px := float(x) * 0.5
			heights[y * (gw + 1) + x] = 0.15 if absf(px - 6.0) < 0.05 else 0.42
	var t := TerrainGenerator.new()
	t.set_custom_heights(p, gw, gh, heights)
	var nodes: Array[SimTypes.NodeData] = [_make_node(0, Vector2(3.0, 3.0)), _make_node(1, Vector2(9.0, 3.0))]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)

	var prop := sim.network.preview_road(0, 1, PackedVector2Array(), false)
	_check(prop.valid, "1.0 km bridge over water should be valid")
	_check(prop.has_bridge, "Road must detect bridge segments over water")
	_check(prop.max_bridge_run_km <= p.max_bridge_km, "Bridge run within limit")
	_check(is_finite(prop.nominal_time_ab_h) and prop.nominal_time_ab_h > 0.0, "Bridge time must be finite & positive")
	_check(absf(prop.nominal_time_ab_h - prop.nominal_time_ba_h) < 1e-5, "Bridge profile is horizontal")


func test_05_bridge_and_tunnel_length_limits() -> void:
	var p := _make_flat_params(16.0, 6.0, 0.5)
	p.budget_limit_km = 100.0
	var gw := 32
	var gh := 12
	var heights := PackedFloat32Array()
	heights.resize((gw + 1) * (gh + 1))
	for y in range(gh + 1):
		for x in range(gw + 1):
			var px := float(x) * 0.5
			if px >= 3.0 and px <= 5.5:
				heights[y * (gw + 1) + x] = 0.10 # 2.5 km wide water (> 1.5 km limit)
			elif px >= 9.0 and px <= 13.0:
				heights[y * (gw + 1) + x] = 0.80 # 4.0 km wide mountain (> 3.0 km limit)
			else:
				heights[y * (gw + 1) + x] = 0.42
	var t := TerrainGenerator.new()
	t.set_custom_heights(p, gw, gh, heights)
	var nodes: Array[SimTypes.NodeData] = [
		_make_node(0, Vector2(1.5, 3.0)),
		_make_node(1, Vector2(7.0, 3.0)),
		_make_node(2, Vector2(14.5, 3.0)),
	]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)

	var bridge_prop := sim.network.preview_road(0, 1, PackedVector2Array(), false)
	_check(not bridge_prop.valid, "Bridge > 1.5 km must be rejected")
	_check(sim.network.add_road(bridge_prop, true) == null, "Rejected bridge must not be created")
	_check(sim.network.roads.is_empty() and sim.network.used_budget_km == 0.0, "Budget untouched after rejection")

	var tunnel_prop := sim.network.preview_road(1, 2, PackedVector2Array(), true)
	_check(not tunnel_prop.valid, "Tunnel > 3.0 km must be rejected")
	_check(sim.network.add_road(tunnel_prop, true) == null, "Rejected tunnel must not be created")
	_check(sim.network.roads.is_empty() and sim.network.used_budget_km == 0.0, "Budget untouched after tunnel rejection")


func test_06_slope_limit_exceeded() -> void:
	var p := _make_flat_params(12.0, 6.0, 0.5)
	p.height_scale_km = 1.0
	var gw := 24
	var gh := 12
	var heights := PackedFloat32Array()
	heights.resize((gw + 1) * (gh + 1))
	for y in range(gh + 1):
		for x in range(gw + 1):
			var px := float(x) * 0.5
			if px >= 5.0 and px <= 7.0:
				# Steep ridge peak 0.95 at x=6.0 -> slope = 0.25 > 0.12
				heights[y * (gw + 1) + x] = 0.95 if absf(px - 6.0) < 0.2 else 0.72
			else:
				heights[y * (gw + 1) + x] = 0.42
	var t := TerrainGenerator.new()
	t.set_custom_heights(p, gw, gh, heights)
	var nodes: Array[SimTypes.NodeData] = [_make_node(0, Vector2(3.0, 3.0)), _make_node(1, Vector2(9.0, 3.0))]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)

	var normal_prop := sim.network.preview_road(0, 1, PackedVector2Array(), false)
	_check(not normal_prop.valid, "Normal mountain road exceeding tan_alpha_max=0.12 must be rejected")

	var tunnel_prop := sim.network.preview_road(0, 1, PackedVector2Array(), true)
	_check(tunnel_prop.valid, "Tunnel through the same steep ridge <= 3 km must be allowed")


func test_07_static_nodes_activation_and_transit() -> void:
	var p := _make_flat_params(16.0, 6.0, 1.0)
	p.lambda_base = 0.0 # control manually until testing activation demand
	var t := _flat_terrain(p, 0.42)
	var nodes: Array[SimTypes.NodeData] = [
		_make_node(0, Vector2(2.0, 3.0), true, 2.0, 0),
		_make_node(1, Vector2(7.0, 3.0), false, 1.5, 40),
		_make_node(2, Vector2(12.0, 3.0), true, 2.0, 0),
		_make_node(3, Vector2(14.0, 3.0), false, 1.0, 80),
	]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)
	sim.build_road_cmd(0, 1)
	sim.build_road_cmd(1, 2)
	sim.create_route_cmd([0, 1])
	sim.create_route_cmd([1, 2])
	var v1 := sim.vehicle_sys.create_vehicle(6)
	var v2 := sim.vehicle_sys.create_vehicle(6)
	sim.assign_vehicle_cmd(v1.id, 1)
	sim.assign_vehicle_cmd(v2.id, 2)
	sim.start_active_phase()

	# Spawn manual cargo 0 -> 2; must transit through inactive node N1!
	var item := sim.cargo_sys.spawn_manual_cargo(0, 2, 0, sim.network, sim.route_mgr)
	_check(item != null and not item.no_path and item.path_nodes == [0, 1, 2], "Path should transit inactive N1")

	p.lambda_base = 6.0
	sim.params.lambda_base = 6.0
	for _s in range(30):
		sim.step_simulation()
	_check(sim.network.nodes.size() == 4, "|V| must remain constant")
	_check(not sim.network.nodes[1].is_active and not sim.network.nodes[3].is_active, "N1 & N3 still inactive at step 30")
	_check(sim.cargo_sys.n_delivered >= 1, "Transit cargo must deliver through inactive N1")

	# Ensure none of the auto-generated cargo before step 40 had N1 or N3 as origin/dest
	for n in sim.network.nodes:
		for c in n.queue:
			_check(c.origin_id != 1 and c.dest_id != 1 and c.origin_id != 3 and c.dest_id != 3, "Inactive nodes must not originate or receive demand")

	for _s in range(20):
		sim.step_simulation()
	_check(sim.network.nodes.size() == 4, "|V| stays constant after activation")
	_check(sim.network.nodes[1].is_active, "N1 must activate at step 40")


func test_08_active_phase_construction() -> void:
	var p := _make_flat_params(16.0, 6.0, 1.0)
	p.build_prep_hours = 0.5 # 30 min
	p.build_rate_kmh = 12.0  # 6 km / 12 = 0.5 h = 30 min -> total 60 min
	p.budget_limit_km = 50.0
	var t := _flat_terrain(p, 0.42)
	var nodes: Array[SimTypes.NodeData] = [_make_node(0, Vector2(2.0, 3.0)), _make_node(1, Vector2(8.0, 3.0))]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)
	sim.start_active_phase()

	var cmd_res := sim.build_road_cmd(0, 1)
	_check(bool(cmd_res["ok"]), "Queued road build should accept")
	sim.step_simulation() # step 1 applies queued command and ticks 1 step of construction
	var r := sim.network.roads[0]
	_check(r.status == SimTypes.RoadStatus.BUILDING, "Road must be BUILDING during active phase")
	_check(r.total_build_steps == 60, "Expected 60 build steps per Formula 9")
	_check(absf(sim.network.used_budget_km - 6.0) < 1e-4, "Budget must reserve immediately")
	_check(sim.network.get_active_road_between(0, 1) == null, "Building road must not be active")
	_check(not bool(sim.route_mgr.create_route([0, 1], sim.network)["ok"]), "Cannot create route on building road")

	for _s in range(58):
		sim.step_simulation()
	_check(r.status == SimTypes.RoadStatus.BUILDING, "Road must still be BUILDING on step 59 of 60")

	sim.step_simulation()
	_check(r.status == SimTypes.RoadStatus.ACTIVE, "Road must commission on step 60")
	_check(bool(sim.route_mgr.create_route([0, 1], sim.network)["ok"]), "Route creation allowed once commissioned")


func test_09_road_deletion_blocked() -> void:
	var p := _make_flat_params(12.0, 6.0, 1.0)
	var t := _flat_terrain(p, 0.42)
	var nodes: Array[SimTypes.NodeData] = [_make_node(0, Vector2(2.0, 3.0)), _make_node(1, Vector2(8.0, 3.0))]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)
	sim.build_road_cmd(0, 1)
	_check(sim.network.roads.size() == 1, "Road added")
	_check(not sim.network.has_method("remove_road"), "NetworkModel must not expose remove_road")
	_check(not sim.network.attempt_remove_road(0), "attempt_remove_road must always return false")
	_check(sim.network.roads.size() == 1, "Road must remain permanent")


func test_10_disconnected_service_graph() -> void:
	var p := _make_flat_params(16.0, 6.0, 1.0)
	var t := _flat_terrain(p, 0.42)
	var nodes: Array[SimTypes.NodeData] = [
		_make_node(0, Vector2(2.0, 3.0)),
		_make_node(1, Vector2(7.0, 3.0)),
		_make_node(2, Vector2(13.0, 3.0)),
	]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)
	sim.build_road_cmd(0, 1)
	sim.create_route_cmd([0, 1])
	var v := sim.vehicle_sys.create_vehicle(6)
	sim.assign_vehicle_cmd(v.id, 1)
	sim.start_active_phase()

	var item := sim.cargo_sys.spawn_manual_cargo(0, 2, 0, sim.network, sim.route_mgr)
	_check(item.no_path, "Cargo to unreachable N2 must have no_path=true")
	for _s in range(25):
		sim.step_simulation()
	_check(sim.network.nodes[0].queue.size() == 1, "Unreachable cargo stays in origin queue")
	_check(sim.cargo_sys.n_delivered == 0, "No phantom delivery on disconnected service graph")


func test_11_vehicle_capacity_limit() -> void:
	var p := _make_flat_params(12.0, 6.0, 1.0)
	p.vehicle_capacity = 3
	p.dwell_steps = 2
	var t := _flat_terrain(p, 0.42)
	var nodes: Array[SimTypes.NodeData] = [_make_node(0, Vector2(2.0, 3.0)), _make_node(1, Vector2(7.0, 3.0))]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)
	sim.build_road_cmd(0, 1)
	sim.create_route_cmd([0, 1])
	var v := sim.vehicle_sys.create_vehicle(3)
	sim.assign_vehicle_cmd(v.id, 1)
	sim.start_active_phase()

	for _i in range(15):
		sim.cargo_sys.spawn_manual_cargo(0, 1, 0, sim.network, sim.route_mgr)

	for _s in range(60):
		sim.step_simulation()
		_check(v.cargo.size() <= v.capacity, "Cargo in truck must never exceed capacity")
		_check(sim.stats.invariant_ok, "Conservation invariant must hold at every step")
	_check(sim.cargo_sys.n_delivered > 0, "Cargo should be getting delivered batch by batch")


func test_12_slowdown_incident() -> void:
	var p := _make_flat_params(12.0, 6.0, 1.0)
	var t := _flat_terrain(p, 0.42)
	var nodes: Array[SimTypes.NodeData] = [_make_node(0, Vector2(2.0, 3.0)), _make_node(1, Vector2(8.0, 3.0))]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)
	sim.build_road_cmd(0, 1)
	var road := sim.network.roads[0]
	var seg := road.segments[2]

	# Trigger slowdown k_jam = 0.25 for 6 steps
	seg.is_incident = true
	seg.jam_factor = 0.25
	seg.incident_remaining_steps = 6
	var v_nom := NetworkModel.compute_segment_speed(seg, true, p, false)
	var v_jam := NetworkModel.compute_segment_speed(seg, true, p, true)
	_check(absf(v_jam - 0.25 * v_nom) < 1e-4, "Speed during slowdown must scale by jam_factor")
	var w_jam := NetworkModel.compute_directed_weight(road, 0, p)
	_check(w_jam > road.nominal_time_ab_h, "Incident increases edge weight per Formula 8")

	sim.start_active_phase()
	for _s in range(6):
		sim.step_simulation()
	_check(not seg.is_incident and seg.jam_factor == 1.0, "Incident clears after delta_T_inc")
	_check(absf(NetworkModel.compute_segment_speed(seg, true, p, true) - v_nom) < 1e-4, "Nominal speed restored")


func test_13_full_stop_jam_and_recovery() -> void:
	var p := _make_flat_params(12.0, 6.0, 1.0)
	var t := _flat_terrain(p, 0.42)
	var nodes: Array[SimTypes.NodeData] = [_make_node(0, Vector2(2.0, 3.0)), _make_node(1, Vector2(8.0, 3.0))]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)
	sim.build_road_cmd(0, 1)
	sim.create_route_cmd([0, 1])
	var v := sim.vehicle_sys.create_vehicle(6)
	sim.assign_vehicle_cmd(v.id, 1)
	sim.start_active_phase()

	sim.cargo_sys.spawn_manual_cargo(0, 1, 0, sim.network, sim.route_mgr)
	sim.step_simulation() # loads and enters MOVING on seg 0
	var road := sim.network.roads[0]
	var block_seg := road.segments[1]
	block_seg.is_incident = true
	block_seg.jam_factor = 0.0
	block_seg.incident_remaining_steps = 5

	var w_full_stop := NetworkModel.compute_directed_weight(road, 0, p)
	_check(is_finite(w_full_stop) and w_full_stop > road.nominal_time_ab_h, "Edge weight must stay finite & positive at k_jam=0")

	sim.step_simulation() # reaches seg 1 and hits k_jam=0
	sim.step_simulation() # waits in jam
	_check(v.state == SimTypes.VehicleState.WAITING_JAM, "Truck must enter WAITING_JAM on full stop")
	_check(not is_nan(v.curr_pos_km.x) and not is_nan(v.curr_pos_km.y), "No NaN on zero speed")
	var frozen_pos := v.curr_pos_km
	sim.step_simulation()
	_check(v.curr_pos_km.distance_to(frozen_pos) < 1e-6, "ds = 0 while jammed")

	for _s in range(15):
		sim.step_simulation()
		_check(sim.stats.invariant_ok, "Conservation invariant holds across jam and recovery")
	_check(sim.cargo_sys.n_delivered == 1, "Truck resumes and delivers cargo after jam clears")


func test_14_live_route_change_on_the_fly() -> void:
	var p := _make_flat_params(14.0, 8.0, 1.0)
	p.dwell_steps = 2
	var t := _flat_terrain(p, 0.42)
	var nodes: Array[SimTypes.NodeData] = [
		_make_node(0, Vector2(2.0, 2.0)),
		_make_node(1, Vector2(8.0, 2.0)),
		_make_node(2, Vector2(8.0, 6.0)),
		_make_node(3, Vector2(2.0, 6.0)),
	]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)
	sim.build_road_cmd(0, 1)
	sim.build_road_cmd(1, 2)
	sim.build_road_cmd(0, 3)
	sim.build_road_cmd(3, 2)
	sim.create_route_cmd([0, 1, 2])
	var v := sim.vehicle_sys.create_vehicle(6)
	sim.assign_vehicle_cmd(v.id, 1)
	sim.start_active_phase()

	sim.cargo_sys.spawn_manual_cargo(0, 1, 0, sim.network, sim.route_mgr)
	sim.cargo_sys.spawn_manual_cargo(0, 2, 0, sim.network, sim.route_mgr)
	# Move truck onto road 0-1 carrying both items
	for _s in range(3):
		sim.step_simulation()
	_check(v.state == SimTypes.VehicleState.MOVING and v.target_node_id == 1, "Truck heading to N1")
	_check(v.cargo.size() == 2, "Truck carrying 2 items")

	# Mid-flight: remove N1 from route -> new version [0, 3, 2]
	sim.update_route_cmd(1, [0, 3, 2])
	var saw_reposition := false
	var prev_pos := v.curr_pos_km
	for _s in range(40):
		sim.step_simulation()
		# Check continuous trajectory (max 1.05 km/step at 60 km/h)
		_check(v.curr_pos_km.distance_to(prev_pos) <= 1.05, "No teleportation on route update")
		prev_pos = v.curr_pos_km
		_check(sim.stats.invariant_ok, "Invariant (13) holds at every step of route transition")
		if v.state == SimTypes.VehicleState.REPOSITIONING:
			saw_reposition = true

	_check(saw_reposition, "Truck arriving at removed node N1 must reposition empty to new route")
	_check(v.route_version == 2, "Truck adopted new route version 2")
	_check(sim.cargo_sys.n_delivered >= 1, "Cargo to N1 delivered at N1 before repositioning; transit cargo kept safely in N1 queue")


func test_15_pause_and_speedup_equivalence() -> void:
	var p := _make_flat_params(32.0, 20.0, 0.25)
	p.master_seed = 314
	p.p0_incident = 0.002
	p.starting_fleet = 4
	p.lambda_base = 3.0

	var sim_a := SimulationController.new()
	sim_a.new_scenario(p)
	NetworkAgent.build_network_and_routes(sim_a, NetworkAgent.Strategy.S1_DIRECT)
	sim_a.start_active_phase()
	sim_a.set_paused(true)
	for _f in range(10):
		sim_a.advance_frame(0.5)
	_check(sim_a.step_count == 0 and sim_a.cargo_sys.n_created == 0, "Pause must completely freeze state")

	var sim_b := SimulationController.new()
	sim_b.new_scenario(p)
	NetworkAgent.build_network_and_routes(sim_b, NetworkAgent.Strategy.S1_DIRECT)
	sim_b.start_active_phase()
	sim_b.set_speed(1.0)
	for _f in range(60):
		sim_b.advance_frame(1.0)

	var sim_c := SimulationController.new()
	sim_c.new_scenario(p)
	NetworkAgent.build_network_and_routes(sim_c, NetworkAgent.Strategy.S1_DIRECT)
	sim_c.start_active_phase()
	sim_c.set_speed(15.0)
	for _f in range(4):
		sim_c.advance_frame(1.0) # 4 frames * 15 steps/frame = 60 steps

	_check(sim_b.step_count == 60 and sim_c.step_count == 60, "Both runs reach step 60")
	_check(sim_b.cargo_sys.n_created == sim_c.cargo_sys.n_created, "Identical demand across speed-up")
	_check(sim_b.cargo_sys.n_delivered == sim_c.cargo_sys.n_delivered, "Identical deliveries across speed-up")
	_check(sim_b.stats.total_incidents_started == sim_c.stats.total_incidents_started, "Identical incidents across speed-up")


func test_16_deterministic_replay_and_save_load() -> void:
	var p := ScenarioParams.new()
	p.master_seed = 777
	p.p0_incident = 0.002
	p.budget_limit_km = 120.0

	var sim1 := SimulationController.new()
	sim1.new_scenario(p)
	NetworkAgent.build_network_and_routes(sim1, NetworkAgent.Strategy.S1_DIRECT)
	sim1.start_active_phase()
	var saved_mid: Dictionary = {}
	for s in range(1, 181):
		if s == 45:
			sim1.add_fleet_vehicle_cmd()
		sim1.step_simulation()
		if s == 90:
			saved_mid = sim1.save_state_dict()

	var sim2 := SimulationController.new()
	sim2.replay_command_log(p, sim1.command_log, 180)
	_check(sim1.cargo_sys.n_created == sim2.cargo_sys.n_created, "Replay matches n_created")
	_check(sim1.cargo_sys.n_delivered == sim2.cargo_sys.n_delivered, "Replay matches n_delivered")
	_check(sim1.stats.total_incidents_started == sim2.stats.total_incidents_started, "Replay matches incidents")

	# Verify save/load state mid-run continues identically
	var sim3 := SimulationController.new()
	_check(sim3.load_state_dict(saved_mid), "Load mid-run state succeeds")
	for _s in range(91, 181):
		sim3.step_simulation()
	_check(sim1.cargo_sys.n_created == sim3.cargo_sys.n_created, "Save/load matches n_created")
	_check(sim1.cargo_sys.n_delivered == sim3.cargo_sys.n_delivered, "Save/load matches n_delivered")
	_check(sim1.stats.total_incidents_started == sim3.stats.total_incidents_started, "Save/load matches incidents")


func test_17_long_session_memory_and_precision() -> void:
	var p := ScenarioParams.new()
	p.master_seed = 909
	p.p0_incident = 0.001
	p.q_crit = 10000 # avoid premature collapse for long stability test
	p.budget_limit_km = 140.0

	var sim := SimulationController.new()
	sim.new_scenario(p)
	NetworkAgent.build_network_and_routes(sim, NetworkAgent.Strategy.S1_DIRECT)
	sim.start_active_phase()

	for _s in range(2000):
		sim.step_simulation()
		NetworkAgent.rebalance_fleet_on_step(sim)
		_check(sim.stats.invariant_ok, "Invariant must hold on every step of long session")

	_check(sim.step_count == 2000, "Exact integer step count")
	_check(sim.cargo_sys.n_delivered > 0, "Long session must complete deliveries")
	var live_objects := sim.cargo_sys.count_queued_cargo(sim.network) + sim.vehicle_sys.count_cargo_in_vehicles()
	_check(live_objects == sim.cargo_sys.n_created - sim.cargo_sys.n_delivered, "Live cargo memory strictly bounded")


func test_18_comparative_s1_vs_s2_experiment() -> void:
	var p := ScenarioParams.new()
	p.budget_limit_km = 110.0
	var suite := ExperimentRunner.run_comparative_suite(p, 3, [0.0, 0.002], 480, 1001)
	var levels: Array = suite["levels"]
	_check(levels.size() == 2, "Experiment suite covers both p0 levels")
	for lvl in levels:
		var ci_c: Dictionary = lvl["ci_collapse_h"]
		_check(int(ci_c["n"]) == 3, "3 paired seeds evaluated")
		_check(is_finite(float(ci_c["mean"])) and is_finite(float(ci_c["low"])) and is_finite(float(ci_c["high"])), "CI finite")


func test_19_route_deletion_and_live_edit_continuity() -> void:
	var p := _make_flat_params(16.0, 8.0, 1.0)
	p.dwell_steps = 1
	var t := _flat_terrain(p, 0.42)
	var nodes: Array[SimTypes.NodeData] = [
		_make_node(0, Vector2(2.0, 4.0)),
		_make_node(1, Vector2(7.0, 4.0)),
		_make_node(2, Vector2(12.0, 4.0)),
	]
	var sim := SimulationController.new()
	sim.setup_custom_world(p, t, [], nodes)
	sim.build_road_cmd(0, 1)
	sim.build_road_cmd(1, 2)
	sim.create_route_cmd([0, 1])
	var v := sim.vehicle_sys.create_vehicle(6)
	sim.assign_vehicle_cmd(v.id, 1)
	sim.start_active_phase()

	# Edit approved route to extend to N2 while running
	sim.cargo_sys.spawn_manual_cargo(0, 2, 0, sim.network, sim.route_mgr)
	sim.step_simulation()
	var upd := sim.update_route_cmd(1, [0, 1, 2])
	_check(bool(upd["ok"]), "Approved route edit succeeds")
	for _s in range(4):
		sim.step_simulation()
		_check(sim.stats.invariant_ok, "Invariant holds after route edit")
	_check(sim.route_mgr.get_route(1).version == 2, "Route version bumped to 2")
	_check(not sim.network.nodes[0].queue.is_empty() or not v.cargo.is_empty(), "Cargo present before deletion")

	# Delete the route while truck is en route
	var del_res := sim.delete_route_cmd(1)
	_check(bool(del_res["ok"]), "Delete route command queues/succeeds")
	for _s in range(25):
		sim.step_simulation()
		_check(sim.stats.invariant_ok, "Invariant (13) holds during and after route deletion")

	_check(sim.route_mgr.get_route(1) == null, "Route removed from RouteManager")
	_check(sim.network.roads.size() == 2, "Physical roads remain permanent after route deletion")
	_check(v.state == SimTypes.VehicleState.IDLE_POOL and v.route_id == -1, "Vehicle returns cleanly to IDLE_POOL")
	_check(v.cargo.is_empty(), "Vehicle unloaded all cargo cleanly before becoming idle")

	# Replay consistency with delete_route in command log
	var sim2 := SimulationController.new()
	sim2.replay_command_log(p, sim.command_log, sim.step_count)
	_check(sim2.route_mgr.get_route(1) == null, "Replay reproduces route deletion")
	_check(sim2.cargo_sys.n_delivered == sim.cargo_sys.n_delivered, "Replay matches deliveries after delete")
