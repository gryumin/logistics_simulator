class_name SimTypes
extends RefCounted

## Core data structures and enums matching Table 1 and Table 2 of the theoretical specification.

enum TerrainClass {
	WATER = 0,
	PLAINS = 1,
	HILLS = 2,
	MOUNTAINS = 3,
}

enum SegmentType {
	NORMAL = 0,
	BRIDGE = 1,
	TUNNEL = 2,
}

enum RoadStatus {
	BUILDING = 0,
	ACTIVE = 1,
}

enum VehicleState {
	IDLE_POOL = 0,
	MOVING = 1,
	DWELLING = 2,
	WAITING_JAM = 3,
	REPOSITIONING = 4,
}

enum CargoState {
	IN_QUEUE = 0,
	IN_VEHICLE = 1,
	DELIVERED = 2,
}


class ClusterData extends RefCounted:
	var id: int = 0
	var name: String = ""
	var center_km: Vector2 = Vector2.ZERO
	var radius_km: float = 2.2
	var weight: float = 2.5
	var node_ids: Array[int] = []

	func to_dict() -> Dictionary:
		return {
			"id": id,
			"name": name,
			"center_km": [center_km.x, center_km.y],
			"radius_km": radius_km,
			"weight": weight,
			"node_ids": node_ids.duplicate(),
		}

	static func from_dict(d: Dictionary) -> ClusterData:
		var c := ClusterData.new()
		c.id = int(d["id"])
		c.name = String(d.get("name", ""))
		var ck: Array = d["center_km"]
		c.center_km = Vector2(float(ck[0]), float(ck[1]))
		c.radius_km = float(d["radius_km"])
		c.weight = float(d["weight"])
		for nid in d["node_ids"]:
			c.node_ids.append(int(nid))
		return c


class CargoItem extends RefCounted:
	var id: int = 0
	var origin_id: int = -1
	var dest_id: int = -1
	var created_step: int = 0
	var path_nodes: Array[int] = []
	var path_next_idx: int = 1
	var distance_traveled_km: float = 0.0
	var state: int = CargoState.IN_QUEUE
	var no_path: bool = false

	func next_hop_id() -> int:
		if no_path or path_nodes.is_empty() or path_next_idx >= path_nodes.size():
			return -1
		return path_nodes[path_next_idx]

	func to_dict() -> Dictionary:
		return {
			"id": id,
			"origin_id": origin_id,
			"dest_id": dest_id,
			"created_step": created_step,
			"path_nodes": path_nodes.duplicate(),
			"path_next_idx": path_next_idx,
			"distance_traveled_km": distance_traveled_km,
			"state": state,
			"no_path": no_path,
		}

	static func from_dict(d: Dictionary) -> CargoItem:
		var item := CargoItem.new()
		item.id = int(d["id"])
		item.origin_id = int(d["origin_id"])
		item.dest_id = int(d["dest_id"])
		item.created_step = int(d["created_step"])
		for nid in d["path_nodes"]:
			item.path_nodes.append(int(nid))
		item.path_next_idx = int(d["path_next_idx"])
		item.distance_traveled_km = float(d["distance_traveled_km"])
		item.state = int(d["state"])
		item.no_path = bool(d["no_path"])
		return item


class NodeData extends RefCounted:
	var id: int = 0
	var label: String = ""
	var pos_km: Vector2 = Vector2.ZERO
	var cluster_id: int = -1
	var weight: float = 1.0
	var is_active: bool = false
	var activation_step: int = 0
	var current_demand_rate: float = 0.0
	var main_directions: Array[int] = []
	var main_direction_probs: Array[float] = []
	var queue: Array[CargoItem] = []
	var critical_exceed_steps: int = 0

	func to_dict() -> Dictionary:
		var q_arr: Array = []
		for c in queue:
			q_arr.append(c.to_dict())
		return {
			"id": id,
			"label": label,
			"pos_km": [pos_km.x, pos_km.y],
			"cluster_id": cluster_id,
			"weight": weight,
			"is_active": is_active,
			"activation_step": activation_step,
			"current_demand_rate": current_demand_rate,
			"main_directions": main_directions.duplicate(),
			"main_direction_probs": main_direction_probs.duplicate(),
			"queue": q_arr,
			"critical_exceed_steps": critical_exceed_steps,
		}

	static func from_dict(d: Dictionary) -> NodeData:
		var n := NodeData.new()
		n.id = int(d["id"])
		n.label = String(d.get("label", ""))
		var pk: Array = d["pos_km"]
		n.pos_km = Vector2(float(pk[0]), float(pk[1]))
		n.cluster_id = int(d["cluster_id"])
		n.weight = float(d["weight"])
		n.is_active = bool(d["is_active"])
		n.activation_step = int(d["activation_step"])
		n.current_demand_rate = float(d.get("current_demand_rate", 0.0))
		for md in d["main_directions"]:
			n.main_directions.append(int(md))
		for mp in d["main_direction_probs"]:
			n.main_direction_probs.append(float(mp))
		for cd in d["queue"]:
			n.queue.append(CargoItem.from_dict(cd))
		n.critical_exceed_steps = int(d["critical_exceed_steps"])
		return n


class RoadSegmentData extends RefCounted:
	var id: int = 0
	var road_id: int = -1
	var index_in_road: int = 0
	var start_km: Vector2 = Vector2.ZERO
	var end_km: Vector2 = Vector2.ZERO
	var type: int = SegmentType.NORMAL
	var terrain_class: int = TerrainClass.PLAINS
	var k_terrain: float = 1.0
	var cost_multiplier: float = 1.0
	var length_km: float = 0.0
	var h_start: float = 0.4
	var h_end: float = 0.4
	var tan_alpha_ab: float = 0.0
	var alpha_ab: float = 0.0
	var incident_prob: float = 0.0
	var is_incident: bool = false
	var jam_factor: float = 1.0
	var incident_remaining_steps: int = 0

	func to_dict() -> Dictionary:
		return {
			"id": id,
			"road_id": road_id,
			"index_in_road": index_in_road,
			"start_km": [start_km.x, start_km.y],
			"end_km": [end_km.x, end_km.y],
			"type": type,
			"terrain_class": terrain_class,
			"k_terrain": k_terrain,
			"cost_multiplier": cost_multiplier,
			"length_km": length_km,
			"h_start": h_start,
			"h_end": h_end,
			"tan_alpha_ab": tan_alpha_ab,
			"alpha_ab": alpha_ab,
			"incident_prob": incident_prob,
			"is_incident": is_incident,
			"jam_factor": jam_factor,
			"incident_remaining_steps": incident_remaining_steps,
		}

	static func from_dict(d: Dictionary) -> RoadSegmentData:
		var s := RoadSegmentData.new()
		s.id = int(d["id"])
		s.road_id = int(d["road_id"])
		s.index_in_road = int(d["index_in_road"])
		var sk: Array = d["start_km"]
		var ek: Array = d["end_km"]
		s.start_km = Vector2(float(sk[0]), float(sk[1]))
		s.end_km = Vector2(float(ek[0]), float(ek[1]))
		s.type = int(d["type"])
		s.terrain_class = int(d["terrain_class"])
		s.k_terrain = float(d["k_terrain"])
		s.cost_multiplier = float(d["cost_multiplier"])
		s.length_km = float(d["length_km"])
		s.h_start = float(d["h_start"])
		s.h_end = float(d["h_end"])
		s.tan_alpha_ab = float(d["tan_alpha_ab"])
		s.alpha_ab = float(d["alpha_ab"])
		s.incident_prob = float(d["incident_prob"])
		s.is_incident = bool(d["is_incident"])
		s.jam_factor = float(d["jam_factor"])
		s.incident_remaining_steps = int(d["incident_remaining_steps"])
		return s


class RoadData extends RefCounted:
	var id: int = 0
	var node_a: int = -1
	var node_b: int = -1
	var polyline_km: PackedVector2Array = PackedVector2Array()
	var segments: Array[RoadSegmentData] = []
	var length_km: float = 0.0
	var cost_equiv: float = 0.0
	var status: int = RoadStatus.BUILDING
	var total_build_steps: int = 0
	var remaining_build_steps: int = 0
	var nominal_time_ab_h: float = 0.0
	var nominal_time_ba_h: float = 0.0
	var has_bridge: bool = false
	var has_tunnel: bool = false
	var max_bridge_run_km: float = 0.0
	var max_tunnel_run_km: float = 0.0

	func other_node(nid: int) -> int:
		return node_b if nid == node_a else node_a

	func to_dict() -> Dictionary:
		var poly: Array = []
		for pt in polyline_km:
			poly.append([pt.x, pt.y])
		var segs: Array = []
		for s in segments:
			segs.append(s.to_dict())
		return {
			"id": id,
			"node_a": node_a,
			"node_b": node_b,
			"polyline_km": poly,
			"segments": segs,
			"length_km": length_km,
			"cost_equiv": cost_equiv,
			"status": status,
			"total_build_steps": total_build_steps,
			"remaining_build_steps": remaining_build_steps,
			"nominal_time_ab_h": nominal_time_ab_h,
			"nominal_time_ba_h": nominal_time_ba_h,
			"has_bridge": has_bridge,
			"has_tunnel": has_tunnel,
			"max_bridge_run_km": max_bridge_run_km,
			"max_tunnel_run_km": max_tunnel_run_km,
		}

	static func from_dict(d: Dictionary) -> RoadData:
		var r := RoadData.new()
		r.id = int(d["id"])
		r.node_a = int(d["node_a"])
		r.node_b = int(d["node_b"])
		for pt in d["polyline_km"]:
			r.polyline_km.append(Vector2(float(pt[0]), float(pt[1])))
		for sd in d["segments"]:
			r.segments.append(RoadSegmentData.from_dict(sd))
		r.length_km = float(d["length_km"])
		r.cost_equiv = float(d["cost_equiv"])
		r.status = int(d["status"])
		r.total_build_steps = int(d["total_build_steps"])
		r.remaining_build_steps = int(d["remaining_build_steps"])
		r.nominal_time_ab_h = float(d["nominal_time_ab_h"])
		r.nominal_time_ba_h = float(d["nominal_time_ba_h"])
		r.has_bridge = bool(d["has_bridge"])
		r.has_tunnel = bool(d["has_tunnel"])
		r.max_bridge_run_km = float(d["max_bridge_run_km"])
		r.max_tunnel_run_km = float(d["max_tunnel_run_km"])
		return r


class RoadProposal extends RefCounted:
	var valid: bool = false
	var error_reason: String = ""
	var node_a: int = -1
	var node_b: int = -1
	var polyline_km: PackedVector2Array = PackedVector2Array()
	var segments: Array[RoadSegmentData] = []
	var length_km: float = 0.0
	var cost_equiv: float = 0.0
	var nominal_time_ab_h: float = 0.0
	var nominal_time_ba_h: float = 0.0
	var build_steps: int = 0
	var build_hours: float = 0.0
	var has_bridge: bool = false
	var has_tunnel: bool = false
	var max_bridge_run_km: float = 0.0
	var max_tunnel_run_km: float = 0.0
	var max_abs_tan_alpha: float = 0.0


class RouteData extends RefCounted:
	var id: int = 0
	var name: String = ""
	var color: Color = Color.CORNFLOWER_BLUE
	var version: int = 1
	var node_ids: Array[int] = []
	var vehicle_ids: Array[int] = []

	func to_dict() -> Dictionary:
		return {
			"id": id,
			"name": name,
			"color": [color.r, color.g, color.b, color.a],
			"version": version,
			"node_ids": node_ids.duplicate(),
			"vehicle_ids": vehicle_ids.duplicate(),
		}

	static func from_dict(d: Dictionary) -> RouteData:
		var rt := RouteData.new()
		rt.id = int(d["id"])
		rt.name = String(d["name"])
		var col: Array = d["color"]
		rt.color = Color(float(col[0]), float(col[1]), float(col[2]), float(col[3]))
		rt.version = int(d["version"])
		for nid in d["node_ids"]:
			rt.node_ids.append(int(nid))
		for vid in d["vehicle_ids"]:
			rt.vehicle_ids.append(int(vid))
		return rt


class VehicleData extends RefCounted:
	var id: int = 0
	var capacity: int = 6
	var route_id: int = -1
	var route_version: int = 0
	var route_index: int = 0
	var direction: int = 1 # +1 forward along route.node_ids, -1 backward
	var state: int = VehicleState.IDLE_POOL
	var current_node_id: int = -1
	var target_node_id: int = -1
	var current_road_id: int = -1
	var road_forward: bool = true
	var current_segment_idx: int = 0
	var pos_on_segment_km: float = 0.0
	var dwell_remaining_steps: int = 0
	var cargo: Array[CargoItem] = []
	var reposition_path_nodes: Array[int] = []
	var reposition_step_idx: int = 0
	var prev_pos_km: Vector2 = Vector2.ZERO
	var curr_pos_km: Vector2 = Vector2.ZERO
	var wait_jam_steps: int = 0
	var busy_steps: int = 0
	var total_active_steps: int = 0

	func to_dict() -> Dictionary:
		var c_arr: Array = []
		for item in cargo:
			c_arr.append(item.to_dict())
		return {
			"id": id,
			"capacity": capacity,
			"route_id": route_id,
			"route_version": route_version,
			"route_index": route_index,
			"direction": direction,
			"state": state,
			"current_node_id": current_node_id,
			"target_node_id": target_node_id,
			"current_road_id": current_road_id,
			"road_forward": road_forward,
			"current_segment_idx": current_segment_idx,
			"pos_on_segment_km": pos_on_segment_km,
			"dwell_remaining_steps": dwell_remaining_steps,
			"cargo": c_arr,
			"reposition_path_nodes": reposition_path_nodes.duplicate(),
			"reposition_step_idx": reposition_step_idx,
			"prev_pos_km": [prev_pos_km.x, prev_pos_km.y],
			"curr_pos_km": [curr_pos_km.x, curr_pos_km.y],
			"wait_jam_steps": wait_jam_steps,
			"busy_steps": busy_steps,
			"total_active_steps": total_active_steps,
		}

	static func from_dict(d: Dictionary) -> VehicleData:
		var v := VehicleData.new()
		v.id = int(d["id"])
		v.capacity = int(d["capacity"])
		v.route_id = int(d["route_id"])
		v.route_version = int(d["route_version"])
		v.route_index = int(d["route_index"])
		v.direction = int(d["direction"])
		v.state = int(d["state"])
		v.current_node_id = int(d["current_node_id"])
		v.target_node_id = int(d["target_node_id"])
		v.current_road_id = int(d["current_road_id"])
		v.road_forward = bool(d["road_forward"])
		v.current_segment_idx = int(d["current_segment_idx"])
		v.pos_on_segment_km = float(d["pos_on_segment_km"])
		v.dwell_remaining_steps = int(d["dwell_remaining_steps"])
		for cd in d["cargo"]:
			v.cargo.append(CargoItem.from_dict(cd))
		for rpn in d["reposition_path_nodes"]:
			v.reposition_path_nodes.append(int(rpn))
		v.reposition_step_idx = int(d["reposition_step_idx"])
		var pp: Array = d["prev_pos_km"]
		var cp: Array = d["curr_pos_km"]
		v.prev_pos_km = Vector2(float(pp[0]), float(pp[1]))
		v.curr_pos_km = Vector2(float(cp[0]), float(cp[1]))
		v.wait_jam_steps = int(d["wait_jam_steps"])
		v.busy_steps = int(d["busy_steps"])
		v.total_active_steps = int(d["total_active_steps"])
		return v
