class_name ExperimentRunner
extends RefCounted

## Runs paired comparative experiments (Strategy S1 vs Strategy S2) across multiple seeds
## and incident probability levels p0 using Common Random Numbers (Section 8.1),
## computing paired differences and 95% Student-t confidence intervals.

const HORIZON_STEPS := 14 * 24 * 60 # 14 days = 20160 model minutes

# Two-tailed t_{0.975, df} critical values for df = 1..30 (df=19 is 2.093024)
const T_CRIT_95 := {
	1: 12.7062, 2: 4.3027, 3: 3.1824, 4: 2.7764, 5: 2.5706,
	6: 2.4469, 7: 2.3646, 8: 2.3060, 9: 2.2622, 10: 2.2281,
	11: 2.2010, 12: 2.1788, 13: 2.1604, 14: 2.1448, 15: 2.1314,
	16: 2.1199, 17: 2.1098, 18: 2.1009, 19: 2.0930, 20: 2.0860,
	21: 2.0796, 22: 2.0739, 23: 2.0687, 24: 2.0639, 25: 2.0595,
	26: 2.0555, 27: 2.0518, 28: 2.0484, 29: 2.0452, 30: 2.0423,
}


static func run_single_strategy_run(
	base_params: ScenarioParams,
	seed_val: int,
	p0_val: float,
	strategy: int,
	horizon_steps: int = HORIZON_STEPS
) -> Dictionary:
	var p := base_params.duplicate_params() as ScenarioParams
	p.master_seed = seed_val
	p.p0_incident = p0_val

	var sim := SimulationController.new()
	sim.new_scenario(p)
	var build_info := NetworkAgent.build_network_and_routes(sim, strategy)
	sim.start_active_phase()

	for _s in range(horizon_steps):
		sim.step_simulation()
		NetworkAgent.rebalance_fleet_on_step(sim)
		if sim.stats.collapsed:
			break

	var m := sim.stats.get_cumulative_metrics(sim.step_count, sim.network, sim.cargo_sys, sim.vehicle_sys)
	m["seed"] = seed_val
	m["p0"] = p0_val
	m["strategy"] = strategy
	m["roads_built"] = int(build_info["roads_built"])
	m["routes_created"] = int(build_info["routes_created"])
	m["horizon_reached"] = (not sim.stats.collapsed and sim.step_count >= horizon_steps)
	return m


static func run_comparative_suite(
	base_params: ScenarioParams,
	num_seeds: int = 20,
	p0_levels: Array[float] = [0.0, 0.001, 0.003],
	horizon_steps: int = HORIZON_STEPS,
	start_seed: int = 1001
) -> Dictionary:
	var results_by_p0: Array[Dictionary] = []

	for p0 in p0_levels:
		var pairs: Array[Dictionary] = []
		var diff_collapse_h: Array[float] = []
		var diff_v_fact: Array[float] = []
		var diff_p95: Array[float] = []
		var diff_eta: Array[float] = []

		var s1_collapse_sum := 0.0
		var s2_collapse_sum := 0.0
		var s1_vfact_sum := 0.0
		var s2_vfact_sum := 0.0
		var s1_vfact_cnt := 0
		var s2_vfact_cnt := 0
		var s1_p95_sum := 0.0
		var s2_p95_sum := 0.0
		var s1_eta_sum := 0.0
		var s2_eta_sum := 0.0
		var s1_cinf_sum := 0.0
		var s2_cinf_sum := 0.0

		for k in range(num_seeds):
			var seed_val := start_seed + k
			var r1 := run_single_strategy_run(base_params, seed_val, p0, NetworkAgent.Strategy.S1_DIRECT, horizon_steps)
			var r2 := run_single_strategy_run(base_params, seed_val, p0, NetworkAgent.Strategy.S2_PLAINS, horizon_steps)

			var c1 := float(r1["collapse_hours"])
			var c2 := float(r2["collapse_hours"])
			s1_collapse_sum += c1
			s2_collapse_sum += c2
			diff_collapse_h.append(c1 - c2)

			var e1 := float(r1["eta_inf"])
			var e2 := float(r2["eta_inf"])
			s1_eta_sum += e1
			s2_eta_sum += e2
			diff_eta.append(e1 - e2)

			s1_cinf_sum += float(r1["c_inf_km"])
			s2_cinf_sum += float(r2["c_inf_km"])

			if bool(r1["has_deliveries"]):
				s1_vfact_sum += float(r1["v_fact_kmh"])
				s1_p95_sum += float(r1["p95_delivery_min"])
				s1_vfact_cnt += 1
			if bool(r2["has_deliveries"]):
				s2_vfact_sum += float(r2["v_fact_kmh"])
				s2_p95_sum += float(r2["p95_delivery_min"])
				s2_vfact_cnt += 1

			if bool(r1["has_deliveries"]) and bool(r2["has_deliveries"]):
				diff_v_fact.append(float(r1["v_fact_kmh"]) - float(r2["v_fact_kmh"]))
				diff_p95.append(float(r1["p95_delivery_min"]) - float(r2["p95_delivery_min"]))

			pairs.append({"seed": seed_val, "s1": r1, "s2": r2})

		var n_f := float(maxi(1, num_seeds))
		results_by_p0.append({
			"p0": p0,
			"num_seeds": num_seeds,
			"pairs": pairs,
			"s1_mean_collapse_h": s1_collapse_sum / n_f,
			"s2_mean_collapse_h": s2_collapse_sum / n_f,
			"s1_mean_v_fact": (s1_vfact_sum / float(s1_vfact_cnt)) if s1_vfact_cnt > 0 else -1.0,
			"s2_mean_v_fact": (s2_vfact_sum / float(s2_vfact_cnt)) if s2_vfact_cnt > 0 else -1.0,
			"s1_mean_p95_min": (s1_p95_sum / float(s1_vfact_cnt)) if s1_vfact_cnt > 0 else -1.0,
			"s2_mean_p95_min": (s2_p95_sum / float(s2_vfact_cnt)) if s2_vfact_cnt > 0 else -1.0,
			"s1_mean_eta_inf": s1_eta_sum / n_f,
			"s2_mean_eta_inf": s2_eta_sum / n_f,
			"s1_mean_c_inf": s1_cinf_sum / n_f,
			"s2_mean_c_inf": s2_cinf_sum / n_f,
			"ci_collapse_h": compute_student_ci95(diff_collapse_h),
			"ci_v_fact": compute_student_ci95(diff_v_fact),
			"ci_p95_min": compute_student_ci95(diff_p95),
			"ci_eta_inf": compute_student_ci95(diff_eta),
		})

	return {
		"horizon_steps": horizon_steps,
		"num_seeds": num_seeds,
		"levels": results_by_p0,
	}


static func run_sensitivity_sweep(base_params: ScenarioParams, num_seeds: int = 5, horizon_steps: int = 4320) -> Array[Dictionary]:
	var cases := [
		{"name": "Базовый сценарий", "prop": "", "val": 0.0},
		{"name": "k_mountains = 0.25", "prop": "k_mountains", "val": 0.25},
		{"name": "c_uphill = 7.0", "prop": "c_uphill", "val": 7.0},
		{"name": "m_bridge = 5.0, m_tunnel = 6.0", "prop": "m_bridge", "val": 5.0, "prop2": "m_tunnel", "val2": 6.0},
		{"name": "gamma = 0.04 1/ч", "prop": "demand_gamma", "val": 0.04},
	]
	var out: Array[Dictionary] = []
	for c in cases:
		var p := base_params.duplicate_params() as ScenarioParams
		if String(c["prop"]) != "":
			p.set(String(c["prop"]), float(c["val"]))
		if c.has("prop2"):
			p.set(String(c["prop2"]), float(c["val2"]))
		var suite := run_comparative_suite(p, num_seeds, [0.001], horizon_steps, 1001)
		var lvl: Dictionary = suite["levels"][0]
		out.append({
			"name": c["name"],
			"s1_collapse_h": lvl["s1_mean_collapse_h"],
			"s2_collapse_h": lvl["s2_mean_collapse_h"],
			"ci_collapse": lvl["ci_collapse_h"],
			"ci_v_fact": lvl["ci_v_fact"],
		})
	return out


static func compute_student_ci95(samples: Array[float]) -> Dictionary:
	var n := samples.size()
	if n == 0:
		return {"n": 0, "mean": 0.0, "sd": 0.0, "se": 0.0, "half_width": 0.0, "low": 0.0, "high": 0.0}
	var sum := 0.0
	for x in samples:
		sum += x
	var mean := sum / float(n)
	if n == 1:
		return {"n": 1, "mean": mean, "sd": 0.0, "se": 0.0, "half_width": 0.0, "low": mean, "high": mean}

	var sq := 0.0
	for x in samples:
		var d := x - mean
		sq += d * d
	var sd := sqrt(sq / float(n - 1))
	var se := sd / sqrt(float(n))
	var df := n - 1
	var t_val := float(T_CRIT_95.get(df, 1.96))
	var hw := t_val * se
	return {
		"n": n,
		"mean": mean,
		"sd": sd,
		"se": se,
		"t_crit": t_val,
		"half_width": hw,
		"low": mean - hw,
		"high": mean + hw,
	}
