class_name StatisticsCollector
extends RefCounted

## Tracks cumulative and sliding-window KPIs (Formulas 14 & 15), fixed-bucket P95 delivery histogram,
## conservation invariant (Formula 13), collapse detection (Q_crit for T_crit), and simulation event log.

# Fixed histogram bins in minutes:
# 0..480 min: 2-min buckets (240 bins)
# 480..2280 min: 15-min buckets (120 bins)
# 2280..5880 min: 60-min buckets (60 bins)
# >= 5880 min: 1 overflow bin
const FINE_BINS := 240
const FINE_STEP_MIN := 2.0
const FINE_MAX_MIN := 480.0
const MED_BINS := 120
const MED_STEP_MIN := 15.0
const MED_MAX_MIN := 2280.0
const COARSE_BINS := 60
const COARSE_STEP_MIN := 60.0
const COARSE_MAX_MIN := 5880.0
const TOTAL_BINS := FINE_BINS + MED_BINS + COARSE_BINS + 1

var histogram_counts: PackedInt64Array = PackedInt64Array()
var total_delivered_samples: int = 0
var sum_delivery_time_h: float = 0.0
var sum_delivery_len_km: float = 0.0
var sum_vfact_ratios: float = 0.0

var max_queue_ever: int = 0
var current_max_queue: int = 0
var current_max_queue_node_id: int = -1
var max_waiting_steps_in_network: int = 0
var total_incidents_started: int = 0

var collapsed: bool = false
var collapse_step: int = -1
var collapse_node_id: int = -1

var invariant_ok: bool = true
var last_invariant_lhs: int = 0
var last_invariant_rhs: int = 0

# Bounded sliding window storage (entries pruned once older than window_steps)
var _recent_deliveries: Array[Dictionary] = [] # {step, time_h, len_km}
var event_log: Array[String] = []


func reset() -> void:
	histogram_counts.resize(TOTAL_BINS)
	histogram_counts.fill(0)
	total_delivered_samples = 0
	sum_delivery_time_h = 0.0
	sum_delivery_len_km = 0.0
	sum_vfact_ratios = 0.0
	max_queue_ever = 0
	current_max_queue = 0
	current_max_queue_node_id = -1
	max_waiting_steps_in_network = 0
	total_incidents_started = 0
	collapsed = false
	collapse_step = -1
	collapse_node_id = -1
	invariant_ok = true
	last_invariant_lhs = 0
	last_invariant_rhs = 0
	_recent_deliveries.clear()
	event_log.clear()


func log_event(step: int, msg: String) -> void:
	@warning_ignore("integer_division")
	var h := step / 60
	var m := step % 60
	event_log.append("[%02d:%02d] %s" % [h, m, msg])
	if event_log.size() > 250:
		event_log.remove_at(0)


func record_delivery(step: int, time_h: float, length_km: float) -> void:
	total_delivered_samples += 1
	var safe_time_h := maxf(1.0 / 60.0, time_h)
	sum_delivery_time_h += time_h
	sum_delivery_len_km += length_km
	sum_vfact_ratios += length_km / safe_time_h

	var time_min := maxf(0.0, time_h * 60.0)
	var b := _bin_index(time_min)
	histogram_counts[b] += 1

	_recent_deliveries.append({
		"step": step,
		"time_h": time_h,
		"len_km": length_km,
	})


func step_update(
	current_step: int,
	network: NetworkModel,
	cargo_sys: CargoSystem,
	vehicle_sys: VehicleSystem,
	params: ScenarioParams
) -> bool:
	# Prune sliding window deliveries
	var cutoff := current_step - maxi(1, params.window_steps)
	while not _recent_deliveries.is_empty() and int(_recent_deliveries[0]["step"]) < cutoff:
		_recent_deliveries.remove_at(0)

	# Check queues, max wait, and collapse criterion
	current_max_queue = 0
	current_max_queue_node_id = -1
	max_waiting_steps_in_network = 0
	var n_queued := 0

	for n in network.nodes:
		var q_len := n.queue.size()
		n_queued += q_len
		if q_len > current_max_queue:
			current_max_queue = q_len
			current_max_queue_node_id = n.id
		if q_len > max_queue_ever:
			max_queue_ever = q_len
		for item in n.queue:
			max_waiting_steps_in_network = maxi(max_waiting_steps_in_network, current_step - item.created_step)

		if q_len > params.q_crit:
			n.critical_exceed_steps += 1
			if not collapsed and n.critical_exceed_steps >= params.t_crit_steps:
				collapsed = true
				collapse_step = current_step
				collapse_node_id = n.id
				log_event(current_step, "КОЛЛАПС: очередь в N%d > %d в течение %d мин." % [
					n.id, params.q_crit, params.t_crit_steps
				])
		else:
			n.critical_exceed_steps = 0

	var n_in_veh := 0
	for v in vehicle_sys.vehicles:
		n_in_veh += v.cargo.size()
		for item in v.cargo:
			max_waiting_steps_in_network = maxi(max_waiting_steps_in_network, current_step - item.created_step)

	# Formula (13): N_created = N_queue + N_veh + N_delivered
	last_invariant_lhs = cargo_sys.n_created
	last_invariant_rhs = n_queued + n_in_veh + cargo_sys.n_delivered
	invariant_ok = (last_invariant_lhs == last_invariant_rhs)
	return invariant_ok


func get_cumulative_metrics(
	current_step: int,
	network: NetworkModel,
	cargo_sys: CargoSystem,
	vehicle_sys: VehicleSystem
) -> Dictionary:
	var n_created := cargo_sys.n_created
	var n_deliv := cargo_sys.n_delivered
	var n_queued := cargo_sys.count_queued_cargo(network)
	var n_in_veh := vehicle_sys.count_cargo_in_vehicles()
	var n_no_path := cargo_sys.count_no_path_cargo(network)

	var completion_ratio := (float(n_deliv) / float(n_created)) if n_created > 0 else 0.0
	var has_deliv := n_deliv > 0
	var mean_time_h := (sum_delivery_time_h / float(n_deliv)) if has_deliv else -1.0
	var p95_time_min := _estimate_p95_minutes() if has_deliv else -1.0
	var v_fact := (sum_vfact_ratios / float(n_deliv)) if has_deliv else -1.0
	var theta_ud := (60.0 * sum_delivery_time_h / sum_delivery_len_km) if (has_deliv and sum_delivery_len_km > 1e-9) else -1.0

	var c_inf := network.used_budget_km
	var eta_inf := (float(n_deliv) / c_inf) if c_inf > 1e-9 else 0.0

	var total_busy := 0
	var total_active := 0
	var total_jam_steps := 0
	for v in vehicle_sys.vehicles:
		total_busy += v.busy_steps
		total_active += v.total_active_steps
		total_jam_steps += v.wait_jam_steps
	var fleet_util := (float(total_busy) / float(total_active)) if total_active > 0 else 0.0

	return {
		"step": current_step,
		"n_created": n_created,
		"n_delivered": n_deliv,
		"n_queued": n_queued,
		"n_in_vehicles": n_in_veh,
		"backlog": n_queued + n_in_veh,
		"n_no_path": n_no_path,
		"completion_ratio": completion_ratio,
		"has_deliveries": has_deliv,
		"mean_delivery_min": (mean_time_h * 60.0) if has_deliv else -1.0,
		"p95_delivery_min": p95_time_min,
		"v_fact_kmh": v_fact,
		"theta_ud_min_km": theta_ud,
		"c_inf_km": c_inf,
		"eta_inf": eta_inf,
		"current_max_queue": current_max_queue,
		"current_max_queue_node_id": current_max_queue_node_id,
		"max_queue_ever": max_queue_ever,
		"max_waiting_min": max_waiting_steps_in_network,
		"fleet_utilization": fleet_util,
		"total_incidents": total_incidents_started,
		"jam_vehicle_hours": float(total_jam_steps) / 60.0,
		"collapsed": collapsed,
		"collapse_step": collapse_step,
		"collapse_hours": (float(collapse_step) / 60.0) if collapsed else (float(current_step) / 60.0),
		"invariant_ok": invariant_ok,
	}


func get_window_metrics(network: NetworkModel) -> Dictionary:
	var n_win := _recent_deliveries.size()
	var c_inf := network.used_budget_km
	if n_win == 0:
		return {
			"has_deliveries": false,
			"n_delivered": 0,
			"mean_delivery_min": -1.0,
			"p95_delivery_min": -1.0,
			"v_fact_kmh": -1.0,
			"theta_ud_min_km": -1.0,
			"eta_inf": 0.0,
		}

	var sum_t := 0.0
	var sum_l := 0.0
	var sum_r := 0.0
	var times_min: Array[float] = []
	for rec in _recent_deliveries:
		var th: float = float(rec["time_h"])
		var lk: float = float(rec["len_km"])
		sum_t += th
		sum_l += lk
		sum_r += lk / maxf(1.0 / 60.0, th)
		times_min.append(th * 60.0)
	times_min.sort()
	var p95_idx := clampi(int(ceil(0.95 * float(times_min.size()))) - 1, 0, times_min.size() - 1)

	return {
		"has_deliveries": true,
		"n_delivered": n_win,
		"mean_delivery_min": (sum_t / float(n_win)) * 60.0,
		"p95_delivery_min": times_min[p95_idx],
		"v_fact_kmh": sum_r / float(n_win),
		"theta_ud_min_km": (60.0 * sum_t / sum_l) if sum_l > 1e-9 else -1.0,
		"eta_inf": (float(n_win) / c_inf) if c_inf > 1e-9 else 0.0,
	}


func _bin_index(time_min: float) -> int:
	if time_min < FINE_MAX_MIN:
		return clampi(int(floor(time_min / FINE_STEP_MIN)), 0, FINE_BINS - 1)
	if time_min < MED_MAX_MIN:
		return FINE_BINS + clampi(int(floor((time_min - FINE_MAX_MIN) / MED_STEP_MIN)), 0, MED_BINS - 1)
	if time_min < COARSE_MAX_MIN:
		return FINE_BINS + MED_BINS + clampi(int(floor((time_min - MED_MAX_MIN) / COARSE_STEP_MIN)), 0, COARSE_BINS - 1)
	return TOTAL_BINS - 1


func _bin_upper_minutes(idx: int) -> float:
	if idx < FINE_BINS:
		return float(idx + 1) * FINE_STEP_MIN
	if idx < FINE_BINS + MED_BINS:
		return FINE_MAX_MIN + float(idx - FINE_BINS + 1) * MED_STEP_MIN
	if idx < FINE_BINS + MED_BINS + COARSE_BINS:
		return MED_MAX_MIN + float(idx - FINE_BINS - MED_BINS + 1) * COARSE_STEP_MIN
	return COARSE_MAX_MIN + 60.0


func _estimate_p95_minutes() -> float:
	if total_delivered_samples <= 0:
		return -1.0
	var target := int(ceil(0.95 * float(total_delivered_samples)))
	var acc := 0
	for i in range(TOTAL_BINS):
		acc += histogram_counts[i]
		if acc >= target:
			return _bin_upper_minutes(i)
	return COARSE_MAX_MIN


func to_dict() -> Dictionary:
	return {
		"histogram_counts": Array(histogram_counts),
		"total_delivered_samples": total_delivered_samples,
		"sum_delivery_time_h": sum_delivery_time_h,
		"sum_delivery_len_km": sum_delivery_len_km,
		"sum_vfact_ratios": sum_vfact_ratios,
		"max_queue_ever": max_queue_ever,
		"current_max_queue": current_max_queue,
		"current_max_queue_node_id": current_max_queue_node_id,
		"max_waiting_steps_in_network": max_waiting_steps_in_network,
		"total_incidents_started": total_incidents_started,
		"collapsed": collapsed,
		"collapse_step": collapse_step,
		"collapse_node_id": collapse_node_id,
		"invariant_ok": invariant_ok,
		"recent_deliveries": _recent_deliveries.duplicate(true),
		"event_log": event_log.duplicate(),
	}


func from_dict(d: Dictionary) -> void:
	reset()
	var h_arr: Array = d["histogram_counts"]
	for i in range(mini(TOTAL_BINS, h_arr.size())):
		histogram_counts[i] = int(h_arr[i])
	total_delivered_samples = int(d["total_delivered_samples"])
	sum_delivery_time_h = float(d["sum_delivery_time_h"])
	sum_delivery_len_km = float(d["sum_delivery_len_km"])
	sum_vfact_ratios = float(d["sum_vfact_ratios"])
	max_queue_ever = int(d["max_queue_ever"])
	current_max_queue = int(d["current_max_queue"])
	current_max_queue_node_id = int(d["current_max_queue_node_id"])
	max_waiting_steps_in_network = int(d["max_waiting_steps_in_network"])
	total_incidents_started = int(d["total_incidents_started"])
	collapsed = bool(d["collapsed"])
	collapse_step = int(d["collapse_step"])
	collapse_node_id = int(d["collapse_node_id"])
	invariant_ok = bool(d["invariant_ok"])
	for rd in d.get("recent_deliveries", []):
		_recent_deliveries.append(rd)
	for ev in d.get("event_log", []):
		event_log.append(String(ev))
