class_name ScenarioParams
extends Resource

## Scenario configuration for LogisticSim matching the theoretical model parameters.

@export_group("Map & Terrain")
@export var master_seed: int = 2026
@export var map_width_km: float = 32.0
@export var map_height_km: float = 20.0
@export var cell_size_km: float = 0.25
@export var height_scale_km: float = 0.70
@export var noise_frequency: float = 0.022
@export var noise_octaves: int = 4
@export var noise_lacunarity: float = 2.0
@export var noise_gain: float = 0.35
@export var noise_amplitude: float = 2.25
@export var max_map_attempts: int = 20
@export var min_valid_land_ratio: float = 0.42

@export_group("Terrain Speed & Cost")
@export var k_plains: float = 1.00
@export var k_hills: float = 0.70
@export var k_mountains: float = 0.40
@export var k_bridge: float = 0.85
@export var k_tunnel: float = 0.80
@export var cost_normal: float = 1.0
@export var cost_bridge: float = 4.0
@export var cost_tunnel: float = 5.0

@export_group("Slope & Geometry Limits")
@export var base_speed_kmh: float = 60.0
@export var c_uphill: float = 5.0
@export var c_downhill: float = 2.0
@export var f_min: float = 0.30
@export var tan_alpha_max: float = 0.12
@export var max_bridge_km: float = 1.5
@export var max_tunnel_km: float = 3.0

@export_group("Clusters & Nodes")
@export var cluster_count: int = 4
@export var target_node_count: int = 18
@export var min_cluster_dist_km: float = 7.0
@export var cluster_sigma_km: float = 2.2
@export var rho_0: float = 0.04
@export var rho_c: float = 1.0
@export var min_node_dist_cluster_km: float = 1.2
@export var min_node_dist_bg_km: float = 2.4
@export var initial_active_nodes: int = 3
@export var activation_interval_steps: int = 90

@export_group("Incidents")
@export var p0_incident: float = 0.001
@export var l_ref_km: float = 1.0
@export var beta_slope: float = 10.0
@export var m_normal: float = 1.0
@export var m_bridge: float = 3.0
@export var m_tunnel: float = 4.0
@export var p_max_incident: float = 0.05
@export var q_stop: float = 0.25
@export var jam_k_min: float = 0.10
@export var jam_k_max: float = 0.40
@export var inc_dur_normal_min: int = 10
@export var inc_dur_normal_max: int = 25
@export var inc_dur_bridge_min: int = 20
@export var inc_dur_bridge_max: int = 45
@export var inc_dur_tunnel_min: int = 25
@export var inc_dur_tunnel_max: int = 60
@export var ignore_incident_weights_in_routing: bool = false

@export_group("Construction & Budget")
@export var build_prep_hours: float = 0.5
@export var build_rate_kmh: float = 12.0
@export var budget_limit_km: float = 95.0

@export_group("Fleet & Demand")
@export var vehicle_capacity: int = 6
@export var starting_fleet: int = 6
@export var fleet_replenish_interval_steps: int = 360
@export var fleet_replenish_amount: int = 1
@export var dwell_steps: int = 4
@export var lambda_base: float = 3.0
@export var demand_gamma: float = 0.02
@export var demand_epsilon: float = 0.15
@export var demand_eta: float = 1.5
@export var main_directions_k: int = 4

@export_group("Collapse & Statistics")
@export var q_crit: int = 35
@export var t_crit_steps: int = 120
@export var window_steps: int = 180


func duplicate_params() -> Resource:
	return duplicate(true)


func to_dict() -> Dictionary:
	return {
		"master_seed": master_seed,
		"map_width_km": map_width_km,
		"map_height_km": map_height_km,
		"cell_size_km": cell_size_km,
		"height_scale_km": height_scale_km,
		"noise_frequency": noise_frequency,
		"noise_octaves": noise_octaves,
		"noise_lacunarity": noise_lacunarity,
		"noise_gain": noise_gain,
		"noise_amplitude": noise_amplitude,
		"max_map_attempts": max_map_attempts,
		"min_valid_land_ratio": min_valid_land_ratio,
		"k_plains": k_plains,
		"k_hills": k_hills,
		"k_mountains": k_mountains,
		"k_bridge": k_bridge,
		"k_tunnel": k_tunnel,
		"cost_normal": cost_normal,
		"cost_bridge": cost_bridge,
		"cost_tunnel": cost_tunnel,
		"base_speed_kmh": base_speed_kmh,
		"c_uphill": c_uphill,
		"c_downhill": c_downhill,
		"f_min": f_min,
		"tan_alpha_max": tan_alpha_max,
		"max_bridge_km": max_bridge_km,
		"max_tunnel_km": max_tunnel_km,
		"cluster_count": cluster_count,
		"target_node_count": target_node_count,
		"min_cluster_dist_km": min_cluster_dist_km,
		"cluster_sigma_km": cluster_sigma_km,
		"rho_0": rho_0,
		"rho_c": rho_c,
		"min_node_dist_cluster_km": min_node_dist_cluster_km,
		"min_node_dist_bg_km": min_node_dist_bg_km,
		"initial_active_nodes": initial_active_nodes,
		"activation_interval_steps": activation_interval_steps,
		"p0_incident": p0_incident,
		"l_ref_km": l_ref_km,
		"beta_slope": beta_slope,
		"m_normal": m_normal,
		"m_bridge": m_bridge,
		"m_tunnel": m_tunnel,
		"p_max_incident": p_max_incident,
		"q_stop": q_stop,
		"jam_k_min": jam_k_min,
		"jam_k_max": jam_k_max,
		"inc_dur_normal_min": inc_dur_normal_min,
		"inc_dur_normal_max": inc_dur_normal_max,
		"inc_dur_bridge_min": inc_dur_bridge_min,
		"inc_dur_bridge_max": inc_dur_bridge_max,
		"inc_dur_tunnel_min": inc_dur_tunnel_min,
		"inc_dur_tunnel_max": inc_dur_tunnel_max,
		"ignore_incident_weights_in_routing": ignore_incident_weights_in_routing,
		"build_prep_hours": build_prep_hours,
		"build_rate_kmh": build_rate_kmh,
		"budget_limit_km": budget_limit_km,
		"vehicle_capacity": vehicle_capacity,
		"starting_fleet": starting_fleet,
		"fleet_replenish_interval_steps": fleet_replenish_interval_steps,
		"fleet_replenish_amount": fleet_replenish_amount,
		"dwell_steps": dwell_steps,
		"lambda_base": lambda_base,
		"demand_gamma": demand_gamma,
		"demand_epsilon": demand_epsilon,
		"demand_eta": demand_eta,
		"main_directions_k": main_directions_k,
		"q_crit": q_crit,
		"t_crit_steps": t_crit_steps,
		"window_steps": window_steps,
	}


static func from_dict(d: Dictionary) -> Resource:
	var script_res: GDScript = load("res://scripts/core/scenario_params.gd")
	var p = script_res.new()
	for key in d.keys():
		if key in p:
			p.set(key, d[key])
	return p
