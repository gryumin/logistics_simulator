class_name MapView
extends Node2D

## Polished 2D cartographic renderer and map input controller for LogisticSim.
## Decoupled from core simulation state; renders terrain with contour lines & hillshade,
## bathymetry, cluster halos, bridges with abutments, tunnel portals, slope chevrons,
## parallel Mini-Metro routes, stylized trucks, and live cursor tooltips.

signal node_clicked(node_id: int, button_index: int)
signal road_clicked(road_id: int)
signal terrain_clicked(pos_km: Vector2, button_index: int)
signal hover_changed(node_id: int, pos_km: Vector2)

const KM_TO_PX := 38.0

var sim: SimulationController
var camera: Camera2D

var terrain_texture: ImageTexture = null
var selected_node_id: int = -1
var selected_road_id: int = -1
var hovered_node_id: int = -1
var hovered_road_id: int = -1
var hover_pos_km: Vector2 = Vector2.ZERO
var _mouse_inside_map: bool = false

var preview_active: bool = false
var preview_from_node: int = -1
var preview_waypoints_km: PackedVector2Array = PackedVector2Array()
var preview_proposal: SimTypes.RoadProposal = null

var draft_route_nodes: Array[int] = []
var draft_hover_path: Array[int] = []
var route_edit_mode: bool = false
var active_route_highlight_id: int = -1

var _panning: bool = false
var _last_pan_screen: Vector2 = Vector2.ZERO
var _pulse_time: float = 0.0
var _font: Font = ThemeDB.fallback_font


func _ready() -> void:
	camera = Camera2D.new()
	camera.name = "MapCamera"
	camera.enabled = true
	camera.zoom = Vector2(0.82, 0.82)
	add_child(camera)


func bind_simulation(p_sim: SimulationController) -> void:
	sim = p_sim
	if not sim.simulation_reset.is_connected(_on_sim_reset):
		sim.simulation_reset.connect(_on_sim_reset)
	_on_sim_reset()


func _on_sim_reset() -> void:
	selected_node_id = -1
	selected_road_id = -1
	hovered_node_id = -1
	hovered_road_id = -1
	preview_active = false
	preview_from_node = -1
	preview_waypoints_km.clear()
	preview_proposal = null
	draft_route_nodes.clear()
	draft_hover_path.clear()
	rebuild_terrain_texture()
	center_camera()
	queue_redraw()


func center_camera() -> void:
	if sim == null or sim.terrain == null or camera == null:
		return
	var w_px := sim.terrain.map_width_km * KM_TO_PX
	var h_px := sim.terrain.map_height_km * KM_TO_PX
	camera.position = Vector2(w_px * 0.5 + 88.0, h_px * 0.5 + 6.0)
	camera.zoom = Vector2(0.84, 0.84)


func rebuild_terrain_texture() -> void:
	if sim == null or sim.terrain == null or sim.terrain.vertex_heights.is_empty():
		return
	var t := sim.terrain
	var tex_scale := 4
	var img_w := t.grid_w * tex_scale
	var img_h := t.grid_h * tex_scale
	var img := Image.create(img_w, img_h, false, Image.FORMAT_RGBA8)

	var eps_km := t.cell_size_km * 0.5
	var light_dir := Vector3(-0.65, -0.65, 0.45).normalized()
	var draw_contours := SessionManager.get_settings().show_contours

	for py in range(img_h):
		var km_y := (float(py) + 0.5) / float(tex_scale) * t.cell_size_km
		for px in range(img_w):
			var km_x := (float(px) + 0.5) / float(tex_scale) * t.cell_size_km
			var h := t.sample_height(Vector2(km_x, km_y))
			var col := _terrain_color(h)

			if h >= TerrainGenerator.WATER_MAX:
				var hx1 := t.sample_height(Vector2(minf(t.map_width_km, km_x + eps_km), km_y))
				var hx0 := t.sample_height(Vector2(maxf(0.0, km_x - eps_km), km_y))
				var hy1 := t.sample_height(Vector2(km_x, minf(t.map_height_km, km_y + eps_km)))
				var hy0 := t.sample_height(Vector2(km_x, maxf(0.0, km_y - eps_km)))
				var dzdx := (hx1 - hx0) * t.params.height_scale_km / (2.0 * eps_km)
				var dzdy := (hy1 - hy0) * t.params.height_scale_km / (2.0 * eps_km)
				var normal := Vector3(-dzdx * 3.2, -dzdy * 3.2, 1.0).normalized()
				var shade := clampf(0.85 + 0.30 * normal.dot(light_dir), 0.65, 1.15)
				col = Color(col.r * shade, col.g * shade, col.b * shade, 1.0)

				if draw_contours:
					var minor_band := fmod(h, 0.05)
					var major_band := fmod(h, 0.15)
					if major_band < 0.0045:
						col = col.darkened(0.20)
					elif minor_band < 0.003:
						col = col.darkened(0.09)
				if h < TerrainGenerator.WATER_MAX + 0.014:
					col = col.lightened(0.10) # sandy/coastal rim
			else:
				if h >= TerrainGenerator.WATER_MAX - 0.024:
					col = col.lightened(0.22)
				elif draw_contours:
					var depth_band := fmod(h, 0.08)
					if depth_band < 0.004:
						col = col.darkened(0.08)

			img.set_pixel(px, py, col)

	terrain_texture = ImageTexture.create_from_image(img)


static func _terrain_color(h: float) -> Color:
	if h < TerrainGenerator.WATER_MAX:
		var t := clampf(h / TerrainGenerator.WATER_MAX, 0.0, 1.0)
		return Color("#163E5C").lerp(Color("#478FB8"), t)
	elif h < TerrainGenerator.PLAINS_MAX:
		var t := clampf((h - TerrainGenerator.WATER_MAX) / (TerrainGenerator.PLAINS_MAX - TerrainGenerator.WATER_MAX), 0.0, 1.0)
		return Color("#A9C791").lerp(Color("#8FB074"), t)
	elif h < TerrainGenerator.HILLS_MAX:
		var t := clampf((h - TerrainGenerator.PLAINS_MAX) / (TerrainGenerator.HILLS_MAX - TerrainGenerator.PLAINS_MAX), 0.0, 1.0)
		return Color("#C3B37B").lerp(Color("#B2925E"), t)
	else:
		var t := clampf((h - TerrainGenerator.HILLS_MAX) / (1.0 - TerrainGenerator.HILLS_MAX), 0.0, 1.0)
		return Color("#8C8279").lerp(Color("#DCD8D2"), t)


func km_to_px(pos_km: Vector2) -> Vector2:
	return pos_km * KM_TO_PX


func px_to_km(pos_px: Vector2) -> Vector2:
	return pos_px / KM_TO_PX


func screen_to_world_px(screen_pos: Vector2) -> Vector2:
	return get_canvas_transform().affine_inverse() * screen_pos


func _process(delta: float) -> void:
	_pulse_time += delta
	_handle_keyboard_pan(delta)
	queue_redraw()


func _handle_keyboard_pan(delta: float) -> void:
	if camera == null:
		return
	var dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		dir.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		dir.x += 1.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		dir.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		dir.y += 1.0
	if dir != Vector2.ZERO:
		var spd := SessionManager.get_settings().camera_pan_speed
		camera.position += dir.normalized() * (spd / camera.zoom.x) * delta


func handle_unhandled_map_input(event: InputEvent) -> void:
	if sim == null or camera == null:
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			camera.zoom = (camera.zoom * 1.12).clamp(Vector2(0.45, 0.45), Vector2(3.5, 3.5))
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			camera.zoom = (camera.zoom / 1.12).clamp(Vector2(0.45, 0.45), Vector2(3.5, 3.5))
			return
		if mb.button_index == MOUSE_BUTTON_MIDDLE:
			_panning = mb.pressed
			_last_pan_screen = mb.position
			return

		if mb.pressed and (mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT):
			var world_px := screen_to_world_px(mb.position)
			var pos_km := px_to_km(world_px)
			var hit_node := _find_node_near(pos_km, 0.72 / clampf(camera.zoom.x, 0.5, 2.0))
			if hit_node != -1:
				node_clicked.emit(hit_node, mb.button_index)
				return
			if mb.button_index == MOUSE_BUTTON_LEFT:
				var hit_road := _find_road_near(pos_km, 0.35 / clampf(camera.zoom.x, 0.5, 2.0))
				if hit_road != -1:
					road_clicked.emit(hit_road)
					return
			terrain_clicked.emit(pos_km, mb.button_index)

	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _panning:
			var delta_screen := mm.position - _last_pan_screen
			_last_pan_screen = mm.position
			camera.position -= delta_screen / camera.zoom.x
			return
		var world_px := screen_to_world_px(mm.position)
		hover_pos_km = px_to_km(world_px)
		_mouse_inside_map = (
			hover_pos_km.x >= 0.0 and hover_pos_km.y >= 0.0
			and hover_pos_km.x <= sim.terrain.map_width_km
			and hover_pos_km.y <= sim.terrain.map_height_km
		)
		var r_hit := 0.72 / clampf(camera.zoom.x, 0.5, 2.0)
		hovered_node_id = _find_node_near(hover_pos_km, r_hit)
		hovered_road_id = -1 if hovered_node_id != -1 else _find_road_near(hover_pos_km, 0.35 / clampf(camera.zoom.x, 0.5, 2.0))
		hover_changed.emit(hovered_node_id, hover_pos_km)


func _find_node_near(pos_km: Vector2, radius_km: float) -> int:
	var best_id := -1
	var best_d := radius_km
	for n in sim.network.nodes:
		var d := n.pos_km.distance_to(pos_km)
		if d <= best_d:
			best_d = d
			best_id = n.id
	return best_id


func _find_road_near(pos_km: Vector2, radius_km: float) -> int:
	var best_id := -1
	var best_d := radius_km
	for r in sim.network.roads:
		for i in range(r.polyline_km.size() - 1):
			var cp := Geometry2D.get_closest_point_to_segment(pos_km, r.polyline_km[i], r.polyline_km[i + 1])
			var d := cp.distance_to(pos_km)
			if d <= best_d:
				best_d = d
				best_id = r.id
	return best_id


func _draw() -> void:
	if sim == null or sim.terrain == null:
		return

	var map_w_px := sim.terrain.map_width_km * KM_TO_PX
	var map_h_px := sim.terrain.map_height_km * KM_TO_PX
	var cfg := SessionManager.get_settings()
	var show_grid := cfg.show_grid
	var show_clusters := cfg.show_clusters
	var show_labels := cfg.show_node_labels
	var show_slopes := cfg.show_slope_hints
	var show_tips := cfg.show_tooltips

	# Map drop shadow & outer frame
	draw_rect(Rect2(Vector2(8.0, 10.0), Vector2(map_w_px, map_h_px)), Color(0.0, 0.0, 0.0, 0.45), true)
	if terrain_texture != null:
		draw_texture_rect(terrain_texture, Rect2(Vector2.ZERO, Vector2(map_w_px, map_h_px)), false)

	# Coordinate km grid (every 4 km)
	if show_grid:
		var step_km := 4.0
		var x_km := step_km
		while x_km < sim.terrain.map_width_km - 0.1:
			var x_px := x_km * KM_TO_PX
			draw_line(Vector2(x_px, 0.0), Vector2(x_px, map_h_px), Color(1.0, 1.0, 1.0, 0.08), 1.0)
			x_km += step_km
		var y_km := step_km
		while y_km < sim.terrain.map_height_km - 0.1:
			var y_px := y_km * KM_TO_PX
			draw_line(Vector2(0.0, y_px), Vector2(map_w_px, y_px), Color(1.0, 1.0, 1.0, 0.08), 1.0)
			y_km += step_km

	draw_rect(Rect2(Vector2.ZERO, Vector2(map_w_px, map_h_px)), Color("#334155"), false, 3.0)

	# Urban clusters
	if show_clusters:
		for c in sim.network.clusters:
			var center_px := km_to_px(c.center_km)
			var r_px := c.radius_km * KM_TO_PX * 1.35
			draw_circle(center_px, r_px, Color(1.0, 0.98, 0.85, 0.12))
			draw_arc(center_px, r_px, 0.0, TAU, 56, Color(0.98, 0.88, 0.55, 0.36), 1.6)
			_draw_pill_label(center_px + Vector2(0.0, -r_px + 12.0), c.name, Color(0.08, 0.12, 0.18, 0.72), Color("#FEF3C7"), 11)

	# Roads
	for road in sim.network.roads:
		_draw_road(road, show_slopes)

	# Routes
	_draw_routes()

	# Draft route
	_draw_draft_route()

	# Road preview
	_draw_road_preview()

	# Nodes
	for node in sim.network.nodes:
		_draw_node(node, show_labels)

	# Vehicles
	for v in sim.vehicle_sys.vehicles:
		if v.state != SimTypes.VehicleState.IDLE_POOL:
			_draw_vehicle(v)

	# Cartographic scale bar in bottom-left inside map
	_draw_scale_bar(Vector2(18.0, map_h_px - 22.0))

	# Floating world tooltip
	if show_tips and _mouse_inside_map and not _panning:
		_draw_hover_tooltip()


func _draw_road(road: SimTypes.RoadData, show_slopes: bool) -> void:
	var is_sel := (road.id == selected_road_id)
	var is_hov := (road.id == hovered_road_id)

	if road.status == SimTypes.RoadStatus.BUILDING:
		var pts := PackedVector2Array()
		for p in road.polyline_km:
			pts.append(km_to_px(p))
		_draw_dashed_polyline(pts, Color("#F59E0B"), 5.0, 10.0, 8.0)
		@warning_ignore("integer_division")
		var mid := pts[pts.size() / 2]
		var pct := int(round(100.0 * (1.0 - float(road.remaining_build_steps) / float(maxi(1, road.total_build_steps)))))
		_draw_pill_label(mid + Vector2(0.0, -14.0), "Стройка %d%%" % pct, Color("#78350FE0"), Color("#FEF3C7"), 10)
		return

	if is_sel or is_hov:
		var hl_pts := PackedVector2Array()
		for p in road.polyline_km:
			hl_pts.append(km_to_px(p))
		var hl_col := Color(1.0, 0.92, 0.25, 0.65) if is_sel else Color(1.0, 1.0, 1.0, 0.35)
		draw_polyline(hl_pts, hl_col, 12.0, true)

	for idx in range(road.segments.size()):
		var seg := road.segments[idx]
		var a := km_to_px(seg.start_km)
		var b := km_to_px(seg.end_km)
		var dir := (b - a).normalized()
		var perp := Vector2(-dir.y, dir.x)

		match seg.type:
			SimTypes.SegmentType.NORMAL:
				var road_col := Color("#334155")
				if seg.terrain_class == SimTypes.TerrainClass.HILLS:
					road_col = Color("#475569")
				elif seg.terrain_class == SimTypes.TerrainClass.MOUNTAINS:
					road_col = Color("#6D5959")
				draw_line(a, b, Color("#0F172A"), 7.6, true)
				draw_line(a, b, road_col, 4.8, true)
				if show_slopes and absf(seg.tan_alpha_ab) > 0.055 and seg.length_km > 0.2:
					var mid_s := (a + b) * 0.5
					var up_dir := dir if seg.tan_alpha_ab > 0.0 else -dir
					var up_perp := Vector2(-up_dir.y, up_dir.x)
					draw_line(mid_s - up_dir * 3.0 + up_perp * 3.0, mid_s + up_dir * 2.0, Color("#FBBF24AA"), 1.3)
					draw_line(mid_s - up_dir * 3.0 - up_perp * 3.0, mid_s + up_dir * 2.0, Color("#FBBF24AA"), 1.3)
			SimTypes.SegmentType.BRIDGE:
				draw_line(a + perp * 4.8, b + perp * 4.8, Color("#0C4A6E"), 2.2, true)
				draw_line(a - perp * 4.8, b - perp * 4.8, Color("#0C4A6E"), 2.2, true)
				draw_line(a, b, Color("#38BDF8"), 5.2, true)
				# Abutment markers at bridge transitions
				if idx == 0 or road.segments[idx - 1].type != SimTypes.SegmentType.BRIDGE:
					draw_line(a - perp * 6.5, a + perp * 6.5, Color("#E0F2FE"), 2.5)
				if idx == road.segments.size() - 1 or road.segments[idx + 1].type != SimTypes.SegmentType.BRIDGE:
					draw_line(b - perp * 6.5, b + perp * 6.5, Color("#E0F2FE"), 2.5)
			SimTypes.SegmentType.TUNNEL:
				draw_line(a, b, Color("#2E1065"), 8.0, true)
				draw_dashed_line(a, b, Color("#C084FC"), 3.4, 7.0)
				if idx == 0 or road.segments[idx - 1].type != SimTypes.SegmentType.TUNNEL:
					draw_circle(a, 5.2, Color("#A855F7"))
				if idx == road.segments.size() - 1 or road.segments[idx + 1].type != SimTypes.SegmentType.TUNNEL:
					draw_circle(b, 5.2, Color("#A855F7"))

		if seg.is_incident:
			var pulse := 0.55 + 0.45 * sin(_pulse_time * 7.5)
			var inc_col := Color(0.95, 0.12, 0.2, 0.78 * pulse) if seg.jam_factor <= 0.0 else Color(0.98, 0.56, 0.12, 0.72 * pulse)
			draw_line(a, b, inc_col, 11.5, true)
			var mid := (a + b) * 0.5
			draw_circle(mid, 6.0, Color("#DC2626") if seg.jam_factor <= 0.0 else Color("#EA580C"))
			draw_string(_font, mid + Vector2(-2.5, 4.0), "!", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)


func _draw_routes() -> void:
	for road in sim.network.roads:
		if road.status != SimTypes.RoadStatus.ACTIVE:
			continue
		var rts := sim.route_mgr.get_routes_on_road(road.node_a, road.node_b)
		if rts.is_empty():
			continue
		var cnt := rts.size()
		for idx in range(cnt):
			var rt := rts[idx]
			var offset_mag := (float(idx) - 0.5 * float(cnt - 1)) * 4.8
			var width := 3.8 if rt.id == active_route_highlight_id else 2.6
			var col := rt.color
			col.a = 0.38 if rt.vehicle_ids.is_empty() else 0.94
			var offset_pts := _offset_polyline(road.polyline_km, offset_mag)
			if offset_pts.size() >= 2:
				draw_polyline(offset_pts, col, width, true)


func _offset_polyline(poly_km: PackedVector2Array, offset_px: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	if poly_km.size() < 2:
		return out
	for i in range(poly_km.size()):
		var p := km_to_px(poly_km[i])
		var tangent := Vector2.ZERO
		if i == 0:
			tangent = (km_to_px(poly_km[1]) - p).normalized()
		elif i == poly_km.size() - 1:
			tangent = (p - km_to_px(poly_km[i - 1])).normalized()
		else:
			var t1 := (p - km_to_px(poly_km[i - 1])).normalized()
			var t2 := (km_to_px(poly_km[i + 1]) - p).normalized()
			tangent = (t1 + t2).normalized()
			if tangent.length_squared() < 0.01:
				tangent = t1
		var perp := Vector2(-tangent.y, tangent.x)
		out.append(p + perp * offset_px)
	return out


func _draw_draft_route() -> void:
	var draft_col := Color("#2DD4BF")
	if active_route_highlight_id != -1 and sim != null:
		var hl_rt := sim.route_mgr.get_route(active_route_highlight_id)
		if hl_rt != null:
			draft_col = hl_rt.color.lightened(0.25)

	if draft_route_nodes.size() >= 2:
		for i in range(draft_route_nodes.size() - 1):
			var u := draft_route_nodes[i]
			var v := draft_route_nodes[i + 1]
			var road := sim.network.get_active_road_between(u, v)
			if road != null:
				var pts := PackedVector2Array()
				for p in road.polyline_km:
					pts.append(km_to_px(p))
				draw_polyline(pts, draft_col, 6.2, true)

	# Hover extension preview along active roads
	if draft_hover_path.size() >= 2:
		for i in range(draft_hover_path.size() - 1):
			var u := draft_hover_path[i]
			var v := draft_hover_path[i + 1]
			var road := sim.network.get_active_road_between(u, v)
			if road != null:
				var pts := PackedVector2Array()
				for p in road.polyline_km:
					pts.append(km_to_px(p))
				_draw_dashed_polyline(pts, Color(draft_col.r, draft_col.g, draft_col.b, 0.85), 4.5, 9.0, 6.0)

	# Highlight direct neighbors of the last stop when editing a route
	if route_edit_mode and not draft_route_nodes.is_empty():
		var tail_id := draft_route_nodes[draft_route_nodes.size() - 1]
		for edge in sim.network.active_adj.get(tail_id, []):
			var to_nid := int(edge["to_node"])
			var n_pos := km_to_px(sim.network.nodes[to_nid].pos_km)
			draw_arc(n_pos, 17.5, 0.0, TAU, 28, Color("#2DD4BFAA"), 2.2)

	# Numbered stop badges for draft_route_nodes
	if route_edit_mode and not draft_route_nodes.is_empty():
		var seen_counts := {}
		for idx in range(draft_route_nodes.size()):
			var nid := draft_route_nodes[idx]
			var cnt: int = int(seen_counts.get(nid, 0))
			seen_counts[nid] = cnt + 1
			var pos := km_to_px(sim.network.nodes[nid].pos_km) + Vector2(-14.0, 14.0 + float(cnt) * 14.0)
			_draw_pill_label(pos, str(idx + 1), Color("#0F766EE8"), Color.WHITE, 10)


func _draw_road_preview() -> void:
	if not preview_active or preview_from_node < 0 or preview_from_node >= sim.network.nodes.size():
		return
	var start_pos := sim.network.nodes[preview_from_node].pos_km
	if preview_proposal != null and not preview_proposal.segments.is_empty():
		for seg in preview_proposal.segments:
			var a := km_to_px(seg.start_km)
			var b := km_to_px(seg.end_km)
			var col := Color("#10B981")
			if not preview_proposal.valid:
				col = Color("#EF4444")
			elif seg.type == SimTypes.SegmentType.BRIDGE:
				col = Color("#38BDF8")
			elif seg.type == SimTypes.SegmentType.TUNNEL:
				col = Color("#C084FC")
			elif seg.terrain_class == SimTypes.TerrainClass.MOUNTAINS:
				col = Color("#F59E0B")
			draw_line(a, b, col, 6.2, true)
	else:
		var poly := PackedVector2Array()
		poly.append(km_to_px(start_pos))
		for wp in preview_waypoints_km:
			poly.append(km_to_px(wp))
		poly.append(km_to_px(hover_pos_km))
		_draw_dashed_polyline(poly, Color("#FBBF24"), 3.5, 8.0, 6.0)

	for wp in preview_waypoints_km:
		draw_circle(km_to_px(wp), 5.0, Color("#FBBF24"))
		draw_arc(km_to_px(wp), 5.0, 0.0, TAU, 16, Color("#0F172A"), 1.5)


func _draw_node(node: SimTypes.NodeData, show_labels: bool) -> void:
	var pos := km_to_px(node.pos_km)
	var base_r := 10.5 if node.cluster_id != -1 else 8.0
	if node.weight >= 3.0:
		base_r = 12.5
	if node.id == hovered_node_id:
		base_r += 1.5

	# Soft drop shadow
	draw_circle(pos + Vector2(1.5, 2.5), base_r + 2.0, Color(0.0, 0.0, 0.0, 0.35))

	if node.id == selected_node_id:
		draw_circle(pos, base_r + 6.5, Color(0.98, 0.85, 0.25, 0.45))
	elif node.id == hovered_node_id:
		draw_circle(pos, base_r + 5.5, Color(1.0, 1.0, 1.0, 0.35))

	if node.queue.size() > sim.params.q_crit:
		var pulse := 0.5 + 0.5 * sin(_pulse_time * 6.5)
		draw_arc(pos, base_r + 7.0 + 3.5 * pulse, 0.0, TAU, 32, Color(0.95, 0.15, 0.2, 0.92), 3.2)

	if node.is_active:
		draw_circle(pos, base_r + 2.2, Color("#0F172A"))
		draw_circle(pos, base_r, Color("#FFFFFF") if node.cluster_id != -1 else Color("#E2E8F0"))
		var q_ratio := clampf(float(node.queue.size()) / float(maxi(1, sim.params.q_crit)), 0.0, 1.0)
		if q_ratio > 0.0:
			var fill_col := Color("#14B8A6").lerp(Color("#EF4444"), q_ratio)
			draw_arc(pos, base_r - 2.3, -PI * 0.5, -PI * 0.5 + TAU * q_ratio, 28, fill_col, 3.2)
	else:
		draw_circle(pos, base_r, Color(0.15, 0.20, 0.28, 0.78))
		draw_arc(pos, base_r, 0.0, TAU, 24, Color("#CBD5E1"), 2.0)

	if show_labels:
		_draw_pill_label(pos + Vector2(0.0, -base_r - 12.0), node.label, Color("#0F172ACC"), Color("#F8FAFC"), 10)

	if not node.queue.is_empty():
		var badge_pos := pos + Vector2(base_r + 4.0, -2.0)
		var q_txt := str(node.queue.size())
		var has_no_path := false
		for item in node.queue:
			if item.no_path:
				has_no_path = true
				break
		var bg_col := Color("#DC2626") if (node.queue.size() > sim.params.q_crit or has_no_path) else Color("#0F172AE8")
		var bw := 12.0 + 6.5 * q_txt.length()
		draw_rect(Rect2(badge_pos - Vector2(2.0, 8.0), Vector2(bw, 15.0)), bg_col, true)
		draw_rect(Rect2(badge_pos - Vector2(2.0, 8.0), Vector2(bw, 15.0)), Color("#475569"), false, 1.0)
		draw_string(_font, badge_pos + Vector2(3.0, 3.0), q_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color.WHITE)


func _draw_vehicle(v: SimTypes.VehicleData) -> void:
	var interp_km := v.prev_pos_km.lerp(v.curr_pos_km, sim.step_alpha)
	var pos := km_to_px(interp_km)
	var dir_vec := (v.curr_pos_km - v.prev_pos_km)
	var angle := dir_vec.angle() if dir_vec.length_squared() > 1e-8 else 0.0

	var rt := sim.route_mgr.get_route(v.route_id)
	var body_col := rt.color if rt != null else Color("#94A3B8")
	if v.state == SimTypes.VehicleState.WAITING_JAM:
		body_col = Color("#EF4444")
	elif v.state == SimTypes.VehicleState.REPOSITIONING:
		body_col = Color("#CBD5E1")

	# Shadow + trailer + cab
	var sh := pos + Vector2(1.5, 2.0)
	var trailer := PackedVector2Array([
		sh + Vector2(-9.0, -5.0).rotated(angle),
		sh + Vector2(4.0, -5.0).rotated(angle),
		sh + Vector2(4.0, 5.0).rotated(angle),
		sh + Vector2(-9.0, 5.0).rotated(angle),
	])
	draw_colored_polygon(trailer, Color(0.0, 0.0, 0.0, 0.35))

	var body := PackedVector2Array([
		pos + Vector2(-9.0, -5.0).rotated(angle),
		pos + Vector2(4.5, -5.0).rotated(angle),
		pos + Vector2(4.5, 5.0).rotated(angle),
		pos + Vector2(-9.0, 5.0).rotated(angle),
	])
	draw_colored_polygon(body, body_col)
	draw_polyline(body + PackedVector2Array([body[0]]), Color("#0F172A"), 1.5)

	var cab := PackedVector2Array([
		pos + Vector2(4.5, -4.2).rotated(angle),
		pos + Vector2(9.2, -3.5).rotated(angle),
		pos + Vector2(9.2, 3.5).rotated(angle),
		pos + Vector2(4.5, 4.2).rotated(angle),
	])
	draw_colored_polygon(cab, body_col.lightened(0.25))
	draw_polyline(cab + PackedVector2Array([cab[0]]), Color("#0F172A"), 1.4)

	# Cargo load bar
	if v.capacity > 0 and not v.cargo.is_empty():
		var fill_frac := clampf(float(v.cargo.size()) / float(v.capacity), 0.0, 1.0)
		var bar_bg := Rect2(pos + Vector2(-7.0, -11.0), Vector2(14.0, 3.5))
		draw_rect(bar_bg, Color("#0F172ACC"), true)
		draw_rect(Rect2(pos + Vector2(-7.0, -11.0), Vector2(14.0 * fill_frac, 3.5)), Color("#FACC15"), true)


func _draw_scale_bar(origin_px: Vector2) -> void:
	var bar_km := 4.0
	var bar_px := bar_km * KM_TO_PX
	draw_rect(Rect2(origin_px - Vector2(6.0, 14.0), Vector2(bar_px + 42.0, 22.0)), Color("#0F172AB8"), true)
	draw_line(origin_px, origin_px + Vector2(bar_px, 0.0), Color("#E2E8F0"), 2.5)
	draw_line(origin_px - Vector2(0.0, 4.0), origin_px + Vector2(0.0, 4.0), Color("#E2E8F0"), 2.0)
	draw_line(origin_px + Vector2(bar_px * 0.5, -3.0), origin_px + Vector2(bar_px * 0.5, 3.0), Color("#E2E8F0"), 1.5)
	draw_line(origin_px + Vector2(bar_px, -4.0), origin_px + Vector2(bar_px, 4.0), Color("#E2E8F0"), 2.0)
	draw_string(_font, origin_px + Vector2(bar_px + 6.0, 3.0), "4 км", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color("#E2E8F0"))


func _draw_hover_tooltip() -> void:
	var tip_lines: Array[String] = []
	var anchor := km_to_px(hover_pos_km) + Vector2(16.0, -14.0)

	if hovered_node_id != -1 and hovered_node_id < sim.network.nodes.size():
		var n := sim.network.nodes[hovered_node_id]
		var cl := sim.network.clusters[n.cluster_id].name if n.cluster_id != -1 else "Фоновый"
		tip_lines.append("%s (%s, w=%.2f)" % [n.label, cl, n.weight])
		tip_lines.append("Статус: %s | Очередь: %d" % [
			"Активен" if n.is_active else ("Транзит (акт. %d мин)" % n.activation_step),
			n.queue.size()
		])
	elif hovered_road_id != -1 and hovered_road_id < sim.network.roads.size():
		var r := sim.network.roads[hovered_road_id]
		tip_lines.append("Дорога #%d (N%d–N%d) · %.2f км" % [r.id, r.node_a, r.node_b, r.length_km])
		tip_lines.append("τ: %.1f / %.1f мин | Ст-ть %.1f" % [
			r.nominal_time_ab_h * 60.0, r.nominal_time_ba_h * 60.0, r.cost_equiv
		])
	elif preview_active and preview_proposal != null:
		var pr := preview_proposal
		if pr.valid:
			tip_lines.append("Трасса %.2f км · %.1f усл.км" % [pr.length_km, pr.cost_equiv])
			tip_lines.append("Время: %.1f / %.1f мин" % [pr.nominal_time_ab_h * 60.0, pr.nominal_time_ba_h * 60.0])
		else:
			tip_lines.append("Недопустимо: " + pr.error_reason)
	else:
		var h := sim.terrain.sample_height(hover_pos_km)
		var cls := TerrainGenerator.classify_height(h)
		var elev_m := int(round(h * sim.params.height_scale_km * 1000.0))
		var cls_s := "Вода"
		match cls:
			SimTypes.TerrainClass.PLAINS: cls_s = "Равнина (k=1.0)"
			SimTypes.TerrainClass.HILLS: cls_s = "Холмы (k=0.7)"
			SimTypes.TerrainClass.MOUNTAINS: cls_s = "Горы (k=0.4 / тоннель 0.8)"
			SimTypes.TerrainClass.WATER: cls_s = "Вода (мост k=0.85)"
		tip_lines.append("%s · %d м (h=%.2f)" % [cls_s, elev_m, h])

	if tip_lines.is_empty():
		return
	var max_chars := 0
	for ln in tip_lines:
		max_chars = maxi(max_chars, ln.length())
	var box_w := maxf(110.0, float(max_chars) * 6.8 + 16.0)
	var box_h := float(tip_lines.size()) * 16.0 + 10.0
	var rect := Rect2(anchor, Vector2(box_w, box_h))
	draw_rect(rect, Color("#0B1120E6"), true)
	draw_rect(rect, Color("#38BDF8AA"), false, 1.0)
	for i in range(tip_lines.size()):
		draw_string(_font, anchor + Vector2(8.0, 15.0 + float(i) * 16.0), tip_lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#F1F5F9"))


func _draw_pill_label(center_px: Vector2, text: String, bg: Color, fg: Color, font_size: int) -> void:
	var w := float(text.length()) * float(font_size) * 0.62 + 10.0
	var h := float(font_size) + 6.0
	var rect := Rect2(center_px - Vector2(w * 0.5, h * 0.5), Vector2(w, h))
	draw_rect(rect, bg, true)
	draw_string(_font, rect.position + Vector2(5.0, h - 5.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, fg)


func _draw_dashed_polyline(pts: PackedVector2Array, col: Color, width: float, dash_len: float, gap_len: float) -> void:
	for i in range(pts.size() - 1):
		_draw_dashed_segment(pts[i], pts[i + 1], col, width, dash_len, gap_len)


func _draw_dashed_segment(a: Vector2, b: Vector2, col: Color, width: float, dash_len: float, gap_len: float) -> void:
	var dist := a.distance_to(b)
	if dist < 1e-3:
		return
	var dir := (b - a) / dist
	var cur := 0.0
	while cur < dist:
		var nxt := minf(dist, cur + dash_len)
		draw_line(a + dir * cur, a + dir * nxt, col, width, true)
		cur += dash_len + gap_len
