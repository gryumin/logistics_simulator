class_name SimulationController
extends RefCounted

## Central simulation orchestrator:
## - Manages 64-bit integer step clock (1 step = 1 model minute)
## - Splits independent RNG streams from master seed
## - Executes fixed-order simulation steps (Section 6.1)
## - Dispatches user commands immediately when paused/designing or queued to next step
## - Records deterministic command log and supports full JSON save/load state persistence

signal simulation_reset()
signal step_completed(step: int)
signal road_confirmed(road: SimTypes.RoadData)
signal road_commissioned(road: SimTypes.RoadData)
signal node_activated(node: SimTypes.NodeData)
signal incident_started(segment: SimTypes.RoadSegmentData)
signal incident_ended(segment: SimTypes.RoadSegmentData)
signal route_changed(route: SimTypes.RouteData)
signal route_deleted(route_id: int)
signal cargo_delivered(count: int)
signal collapse_occurred(step: int, node_id: int)
signal phase_changed(is_design_phase: bool)
signal command_rejected(reason: String)

var params: ScenarioParams = ScenarioParams.new()
var terrain: TerrainGenerator = TerrainGenerator.new()
var network: NetworkModel = NetworkModel.new()
var route_mgr: RouteManager = RouteManager.new()
var cargo_sys: CargoSystem = CargoSystem.new()
var vehicle_sys: VehicleSystem = VehicleSystem.new()
var stats: StatisticsCollector = StatisticsCollector.new()

var step_count: int = 0
var is_design_phase: bool = true
var is_paused: bool = true
var speed_steps_per_sec: float = 2.0
var step_alpha: float = 1.0
var _time_accumulator: float = 0.0

var terrain_rng: RandomNumberGenerator = RandomNumberGenerator.new()
var nodes_rng: RandomNumberGenerator = RandomNumberGenerator.new()
var activation_rng: RandomNumberGenerator = RandomNumberGenerator.new()
var cargo_rng: RandomNumberGenerator = RandomNumberGenerator.new()
var incidents_rng: RandomNumberGenerator = RandomNumberGenerator.new()

var pending_commands: Array[Dictionary] = []
var command_log: Array[Dictionary] = []


func new_scenario(p_params: ScenarioParams = null) -> void:
	params = p_params.duplicate_params() if p_params != null else ScenarioParams.new()
	_init_rngs(params.master_seed)

	terrain = TerrainGenerator.new()
	terrain.generate(params, terrain_rng)

	var gen_res := NodeGenerator.generate_network_nodes(terrain, params, nodes_rng, activation_rng)
	var clusters: Array[SimTypes.ClusterData] = gen_res["clusters"]
	var nodes: Array[SimTypes.NodeData] = gen_res["nodes"]

	network = NetworkModel.new()
	network.setup(params, terrain, clusters, nodes)

	_reset_runtime_subsystems()
	stats.log_event(0, "Карта сгенерирована (зерно=%d, узлов=%d, кластеров=%d)." % [
		terrain.actual_seed, nodes.size(), clusters.size()
	])
	simulation_reset.emit()


func setup_custom_world(
	p_params: ScenarioParams,
	p_terrain: TerrainGenerator,
	p_clusters: Array[SimTypes.ClusterData],
	p_nodes: Array[SimTypes.NodeData]
) -> void:
	params = p_params.duplicate_params()
	_init_rngs(params.master_seed)
	terrain = p_terrain
	network = NetworkModel.new()
	network.setup(params, terrain, p_clusters, p_nodes)
	_reset_runtime_subsystems()
	simulation_reset.emit()


func _reset_runtime_subsystems() -> void:
	route_mgr.reset()
	cargo_sys.reset()
	vehicle_sys.reset()
	stats.reset()
	step_count = 0
	is_design_phase = true
	is_paused = true
	step_alpha = 1.0
	_time_accumulator = 0.0
	pending_commands.clear()
	command_log.clear()

	for _i in range(params.starting_fleet):
		vehicle_sys.create_vehicle(params.vehicle_capacity)


func _init_rngs(master_seed: int) -> void:
	terrain_rng.seed = _mix_seed(master_seed, 1)
	nodes_rng.seed = _mix_seed(master_seed, 2)
	activation_rng.seed = _mix_seed(master_seed, 3)
	cargo_rng.seed = _mix_seed(master_seed, 4)
	incidents_rng.seed = _mix_seed(master_seed, 5)


static func _mix_seed(base_seed: int, stream_id: int) -> int:
	var x: int = base_seed ^ (stream_id * 0x5851F42D4C957F2D)
	x = (x ^ ((x >> 30) & 0x3FFFFFFFF)) * 0x3F58476D1CE4E5B9
	x = (x ^ ((x >> 27) & 0x7FFFFFFFF)) * 0x14057B7EF767814F
	return absi(x ^ ((x >> 31) & 0x1FFFFFFFF))


func start_active_phase() -> void:
	if not is_design_phase:
		return
	is_design_phase = false
	is_paused = false
	_time_accumulator = 0.0
	stats.log_event(step_count, "Запущена активная фаза симуляции.")
	phase_changed.emit(false)


func set_paused(paused: bool) -> void:
	is_paused = paused
	if paused:
		step_alpha = 1.0


func set_speed(steps_per_sec: float) -> void:
	speed_steps_per_sec = maxf(0.25, steps_per_sec)


func advance_frame(delta_sec: float) -> int:
	if is_paused or is_design_phase or stats.collapsed:
		step_alpha = 1.0
		return 0

	_time_accumulator += delta_sec * speed_steps_per_sec
	var executed := 0
	var max_steps_per_frame := 20
	while _time_accumulator >= 1.0 and executed < max_steps_per_frame and not stats.collapsed:
		_time_accumulator -= 1.0
		step_simulation()
		executed += 1

	step_alpha = clampf(_time_accumulator, 0.0, 1.0)
	if stats.collapsed:
		is_paused = true
		step_alpha = 1.0
	return executed


func submit_command(cmd: Dictionary) -> Dictionary:
	if is_paused or is_design_phase:
		var res := _execute_command(cmd)
		if bool(res["ok"]):
			var logged: Dictionary = cmd.duplicate(true)
			logged["step"] = step_count
			command_log.append(logged)
		else:
			command_rejected.emit(String(res["error"]))
		return res

	pending_commands.append(cmd.duplicate(true))
	return {"ok": true, "queued": true, "error": ""}


func build_road_cmd(node_a: int, node_b: int, waypoints_km: PackedVector2Array = PackedVector2Array(), tunnel_on_mountains: bool = false) -> Dictionary:
	var wp_arr: Array = []
	for w in waypoints_km:
		wp_arr.append([w.x, w.y])
	return submit_command({
		"type": "build_road",
		"node_a": node_a,
		"node_b": node_b,
		"waypoints": wp_arr,
		"tunnel": tunnel_on_mountains,
	})


func create_route_cmd(node_ids: Array[int], route_name: String = "") -> Dictionary:
	return submit_command({
		"type": "create_route",
		"node_ids": node_ids.duplicate(),
		"name": route_name,
	})


func update_route_cmd(route_id: int, node_ids: Array[int]) -> Dictionary:
	return submit_command({
		"type": "update_route",
		"route_id": route_id,
		"node_ids": node_ids.duplicate(),
	})


func delete_route_cmd(route_id: int) -> Dictionary:
	return submit_command({
		"type": "delete_route",
		"route_id": route_id,
	})


func assign_vehicle_cmd(vehicle_id: int, route_id: int) -> Dictionary:
	return submit_command({
		"type": "assign_vehicle",
		"vehicle_id": vehicle_id,
		"route_id": route_id,
	})


func unassign_vehicle_cmd(vehicle_id: int) -> Dictionary:
	return submit_command({
		"type": "unassign_vehicle",
		"vehicle_id": vehicle_id,
	})


func add_fleet_vehicle_cmd() -> Dictionary:
	return submit_command({"type": "add_vehicle"})


func step_simulation() -> void:
	if stats.collapsed:
		return
	step_count += 1
	var events_need_recompute := false

	# 1. Apply queued user commands
	if not pending_commands.is_empty():
		var cmds := pending_commands.duplicate()
		pending_commands.clear()
		for cmd in cmds:
			var res := _execute_command(cmd)
			if bool(res["ok"]):
				var logged: Dictionary = cmd.duplicate(true)
				logged["step"] = step_count
				command_log.append(logged)
				if bool(res.get("rebuild_paths", false)):
					events_need_recompute = true
			else:
				command_rejected.emit(String(res["error"]))

	# Fleet replenishment rule (Section 2.3)
	if params.fleet_replenish_interval_steps > 0 and params.fleet_replenish_amount > 0:
		if step_count % params.fleet_replenish_interval_steps == 0:
			for _k in range(params.fleet_replenish_amount):
				vehicle_sys.create_vehicle(params.vehicle_capacity)
			stats.log_event(step_count, "Пополнение парка: +%d грузовик(а)." % params.fleet_replenish_amount)

	# 2. Commission finished roads & activate scheduled nodes
	var commissioned := network.step_construction()
	for road in commissioned:
		events_need_recompute = true
		stats.log_event(step_count, "Дорога #%d (N%d–N%d) введена в эксплуатацию." % [road.id, road.node_a, road.node_b])
		road_commissioned.emit(road)

	var newly_activated := false
	for node in network.nodes:
		if not node.is_active and step_count >= node.activation_step:
			node.is_active = true
			newly_activated = true
			stats.log_event(step_count, "Активирован узел N%d." % node.id)
			node_activated.emit(node)
	if newly_activated:
		NodeGenerator.recompute_main_directions(network.nodes, params)

	# 3. Roll new incidents and resolve finished ones
	var inc_res := network.step_incidents(incidents_rng)
	var inc_started: Array = inc_res["started"]
	var inc_ended: Array = inc_res["ended"]
	for seg in inc_started:
		events_need_recompute = true
		stats.total_incidents_started += 1
		var mode_str := "полная остановка" if seg.jam_factor <= 0.0 else ("затор %.0f%%" % [seg.jam_factor * 100.0])
		stats.log_event(step_count, "Инцидент на дороге #%d (%s, %d мин)." % [
			seg.road_id, mode_str, seg.incident_remaining_steps
		])
		incident_started.emit(seg)
	for seg in inc_ended:
		events_need_recompute = true
		incident_ended.emit(seg)

	# If paths changed due to road commissioning or incidents before cargo generation, update service graph first
	if events_need_recompute:
		route_mgr.rebuild_service_graph(network, params)
		cargo_sys.recalculate_all_queue_paths(network, route_mgr)
		events_need_recompute = false

	# 4. Generate cargo demand (Formulas 11 & 12)
	cargo_sys.step_generate_demand(step_count, network, route_mgr, params, cargo_rng)

	# 5. Move vehicles along segments
	var arrivals := vehicle_sys.step_move_vehicles(network, params)

	# 6. Process arrivals, unloading, and loading
	var arr_res := vehicle_sys.step_process_arrivals_and_loading(
		arrivals, step_count, network, route_mgr, cargo_sys, params, stats
	)
	var delivered_cnt: int = int(arr_res["delivered"])
	if delivered_cnt > 0:
		cargo_delivered.emit(delivered_cnt)

	# 7. Event-driven path recalculation (if any events queued)
	if events_need_recompute:
		route_mgr.rebuild_service_graph(network, params)
		cargo_sys.recalculate_all_queue_paths(network, route_mgr)

	# 8. Update metrics, check conservation invariant (13) and collapse
	var prev_collapsed := stats.collapsed
	stats.step_update(step_count, network, cargo_sys, vehicle_sys, params)
	if not prev_collapsed and stats.collapsed:
		is_paused = true
		collapse_occurred.emit(stats.collapse_step, stats.collapse_node_id)

	step_completed.emit(step_count)


func _execute_command(cmd: Dictionary) -> Dictionary:
	var ctype := String(cmd.get("type", ""))
	match ctype:
		"build_road":
			var wp_vec := PackedVector2Array()
			for w in cmd.get("waypoints", []):
				wp_vec.append(Vector2(float(w[0]), float(w[1])))
			var prop := network.preview_road(
				int(cmd["node_a"]),
				int(cmd["node_b"]),
				wp_vec,
				bool(cmd.get("tunnel", false))
			)
			if not prop.valid:
				return {"ok": false, "error": prop.error_reason}
			var road := network.add_road(prop, is_design_phase)
			if road == null:
				return {"ok": false, "error": "Не удалось добавить дорогу."}
			var status_txt := "введена" if is_design_phase else ("строится %d мин" % road.total_build_steps)
			stats.log_event(step_count, "Дорога #%d (N%d–N%d, %.2f км, %s)." % [
				road.id, road.node_a, road.node_b, road.length_km, status_txt
			])
			road_confirmed.emit(road)
			return {"ok": true, "error": "", "road": road, "rebuild_paths": is_design_phase}

		"create_route":
			var nids: Array[int] = []
			for nid in cmd.get("node_ids", []):
				nids.append(int(nid))
			var res := route_mgr.create_route(nids, network, String(cmd.get("name", "")))
			if not bool(res["ok"]):
				return res
			var rt: SimTypes.RouteData = res["route"]
			stats.log_event(step_count, "Создан %s (%d ост.)." % [rt.name, rt.node_ids.size()])
			route_changed.emit(rt)
			return {"ok": true, "error": "", "route": rt, "rebuild_paths": false}

		"update_route":
			var rid := int(cmd["route_id"])
			var nids: Array[int] = []
			for nid in cmd.get("node_ids", []):
				nids.append(int(nid))
			var res := route_mgr.update_route(rid, nids, network)
			if not bool(res["ok"]):
				return res
			var rt: SimTypes.RouteData = res["route"]
			route_mgr.rebuild_service_graph(network, params)
			cargo_sys.recalculate_all_queue_paths(network, route_mgr)
			stats.log_event(step_count, "%s обновлён (v%d)." % [rt.name, rt.version])
			route_changed.emit(rt)
			return {"ok": true, "error": "", "route": rt, "rebuild_paths": true}

		"delete_route":
			var rid := int(cmd["route_id"])
			var rt := route_mgr.get_route(rid)
			if rt == null:
				return {"ok": false, "error": "Маршрут не найден."}
			var assigned_ids: Array[int] = rt.vehicle_ids.duplicate()
			for vid in assigned_ids:
				var veh := vehicle_sys.get_vehicle(vid)
				if veh != null:
					vehicle_sys.unassign_vehicle(veh, route_mgr)
			var del_res: Dictionary = route_mgr.delete_route(rid)
			if not bool(del_res["ok"]):
				return del_res
			route_mgr.rebuild_service_graph(network, params)
			cargo_sys.recalculate_all_queue_paths(network, route_mgr)
			stats.log_event(step_count, "%s удалён." % String(del_res["route_name"]))
			route_deleted.emit(rid)
			return {"ok": true, "error": "", "rebuild_paths": true}

		"assign_vehicle":
			var vid := int(cmd["vehicle_id"])
			var rid := int(cmd["route_id"])
			var v := vehicle_sys.get_vehicle(vid)
			var rt := route_mgr.get_route(rid)
			if v == null or rt == null:
				return {"ok": false, "error": "Грузовик или маршрут не найден."}
			if not vehicle_sys.assign_vehicle_to_route(v, rt, network, route_mgr):
				return {"ok": false, "error": "Не удалось назначить грузовик."}
			route_mgr.rebuild_service_graph(network, params)
			cargo_sys.recalculate_all_queue_paths(network, route_mgr)
			stats.log_event(step_count, "Грузовик #%d назначен на %s." % [v.id, rt.name])
			route_changed.emit(rt)
			return {"ok": true, "error": "", "rebuild_paths": true}

		"unassign_vehicle":
			var vid := int(cmd["vehicle_id"])
			var v := vehicle_sys.get_vehicle(vid)
			if v == null:
				return {"ok": false, "error": "Грузовик не найден."}
			var old_rid := v.route_id
			vehicle_sys.unassign_vehicle(v, route_mgr)
			route_mgr.rebuild_service_graph(network, params)
			cargo_sys.recalculate_all_queue_paths(network, route_mgr)
			var rt := route_mgr.get_route(old_rid)
			if rt != null:
				route_changed.emit(rt)
			return {"ok": true, "error": "", "rebuild_paths": true}

		"add_vehicle":
			var v := vehicle_sys.create_vehicle(params.vehicle_capacity)
			stats.log_event(step_count, "Добавлен грузовик #%d в парк." % v.id)
			return {"ok": true, "error": "", "vehicle": v, "rebuild_paths": false}

	return {"ok": false, "error": "Неизвестная команда: %s" % ctype}


func replay_command_log(p_params: ScenarioParams, p_command_log: Array[Dictionary], target_step: int) -> void:
	new_scenario(p_params)
	var by_step: Dictionary = {}
	for cmd in p_command_log:
		var s := int(cmd.get("step", 0))
		if not by_step.has(s):
			by_step[s] = []
		by_step[s].append(cmd)

	# Execute step-0 design commands immediately
	for cmd in by_step.get(0, []):
		_execute_command(cmd)
		var logged: Dictionary = cmd.duplicate(true)
		logged["step"] = 0
		command_log.append(logged)

	is_design_phase = false
	is_paused = false
	for s in range(1, target_step + 1):
		for cmd in by_step.get(s, []):
			pending_commands.append(cmd.duplicate(true))
		step_simulation()
		if stats.collapsed:
			break


func save_state_dict() -> Dictionary:
	return {
		"version": 1,
		"step_count": step_count,
		"is_design_phase": is_design_phase,
		"params": params.to_dict(),
		"terrain": terrain.to_dict(),
		"network": network.to_dict(),
		"routes": route_mgr.to_dict(),
		"cargo": cargo_sys.to_dict(),
		"vehicles": vehicle_sys.to_dict(),
		"stats": stats.to_dict(),
		"rng_states": {
			"terrain": terrain_rng.state,
			"nodes": nodes_rng.state,
			"activation": activation_rng.state,
			"cargo": cargo_rng.state,
			"incidents": incidents_rng.state,
		},
		"pending_commands": pending_commands.duplicate(true),
		"command_log": command_log.duplicate(true),
	}


func load_state_dict(d: Dictionary) -> bool:
	if not d.has("params") or not d.has("terrain") or not d.has("network"):
		return false
	params = ScenarioParams.from_dict(d["params"]) as ScenarioParams
	terrain = TerrainGenerator.new()
	terrain.from_dict(d["terrain"], params)
	network = NetworkModel.new()
	network.from_dict(d["network"], params, terrain)
	route_mgr.from_dict(d["routes"], network, params)
	cargo_sys.from_dict(d["cargo"])
	vehicle_sys.from_dict(d["vehicles"])
	stats.from_dict(d["stats"])

	step_count = int(d["step_count"])
	is_design_phase = bool(d["is_design_phase"])
	is_paused = true
	step_alpha = 1.0
	_time_accumulator = 0.0

	var rngs: Dictionary = d["rng_states"]
	terrain_rng.state = int(rngs["terrain"])
	nodes_rng.state = int(rngs["nodes"])
	activation_rng.state = int(rngs["activation"])
	cargo_rng.state = int(rngs["cargo"])
	incidents_rng.state = int(rngs["incidents"])

	pending_commands.clear()
	for pc in d.get("pending_commands", []):
		pending_commands.append(pc)
	command_log.clear()
	for cl in d.get("command_log", []):
		command_log.append(cl)

	simulation_reset.emit()
	return true


func save_to_file(path: String) -> Error:
	var dir_path := path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir_path):
		DirAccess.make_dir_recursive_absolute(dir_path)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(save_state_dict(), "\t"))
	file.close()
	return OK


func load_from_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var txt := file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		return false
	return load_state_dict(parsed as Dictionary)
