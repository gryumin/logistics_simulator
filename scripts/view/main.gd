class_name MainController
extends Node

## Polished interactive simulation UI controller.
## Strictly focused on playing/designing transport networks (all tests, verification checks,
## and comparative S1 vs S2 experiments live separately in the Lab scene).

enum ToolMode {
	INSPECT = 0,
	BUILD_ROAD = 1,
	EDIT_ROUTE = 2,
}

var sim: SimulationController
var map_view: MapView

var mode: int = ToolMode.INSPECT
var tunnel_on_mountains: bool = false
var build_start_node: int = -1
var build_waypoints_km: PackedVector2Array = PackedVector2Array()

var editing_route_id: int = -1
var draft_route_nodes: Array[int] = []
var use_window_metrics: bool = false

# UI elements
var _ui_layer: CanvasLayer
var _root_ctrl: Control
var _phase_badge: Label
var _start_btn: Button
var _clock_label: Label
var _budget_bar: ProgressBar
var _budget_label: Label
var _fleet_label: Label
var _speed_buttons: Dictionary = {}

var _mode_buttons: Dictionary = {}
var _tunnel_check: CheckBox

var _bottom_label: Label
var _route_action_bar: HBoxContainer
var _toast_panel: PanelContainer
var _toast_label: Label
var _toast_timer: float = 0.0

var _right_tabs: TabContainer
var _metrics_toggle_btn: Button
var _mini_chart: MiniChart
var _metrics_text: RichTextLabel
var _new_rt_btn: Button
var _route_editor_card: PanelContainer
var _ed_swatch: ColorRect
var _ed_title: Label
var _ed_stops_vbox: VBoxContainer
var _ed_status_lbl: Label
var _ed_bridge_btn: Button
var _ed_auto_assign_chk: CheckBox
var _ed_save_btn: Button
var _ed_delete_btn: Button
var _bottom_delete_rt_btn: Button
var _routes_vbox: VBoxContainer
var _inspector_text: RichTextLabel
var _log_text: RichTextLabel

var _pause_modal: PanelContainer
var _save_name_edit: LineEdit
var _settings_panel: SettingsPanel
var _map_setup: MapSetupView
var _collapse_modal: PanelContainer
var _collapse_summary: Label

var _ui_refresh_accum: float = 0.0
var _chart_accum_steps: int = 0


func _ready() -> void:
	sim = SimulationController.new()
	map_view = MapView.new()
	map_view.name = "MapView"
	add_child(map_view)

	_build_ui()
	_connect_signals()

	var load_path := SessionManager.get_pending_load_path()
	if load_path != "" and sim.load_from_file(load_path):
		map_view.bind_simulation(sim)
		_show_toast("Партия загружена (шаг %d)." % sim.step_count)
	else:
		var p := SessionManager.get_pending_params().duplicate_params() as ScenarioParams
		if not SessionManager.has_explicit_params():
			p.master_seed = randi_range(1000, 999999)
		if SessionManager.get_pending_use_reference():
			var t := TerrainGenerator.new()
			t.build_reference_terrain(p)
			t.actual_seed = p.master_seed
			var n_rng := RandomNumberGenerator.new()
			n_rng.seed = SimulationController._mix_seed(p.master_seed, 2)
			var a_rng := RandomNumberGenerator.new()
			a_rng.seed = SimulationController._mix_seed(p.master_seed, 3)
			var gen := NodeGenerator.generate_network_nodes(t, p, n_rng, a_rng)
			sim.setup_custom_world(p, t, gen["clusters"], gen["nodes"])
		else:
			sim.new_scenario(p)
		map_view.bind_simulation(sim)

	sim.set_speed(SessionManager.get_settings().default_speed)
	_set_mode(ToolMode.INSPECT)
	_refresh_all_ui()


func _process(delta: float) -> void:
	if sim != null:
		sim.advance_frame(delta)
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0:
			_toast_panel.visible = false
	_ui_refresh_accum += delta
	if _ui_refresh_accum >= 0.15:
		_ui_refresh_accum = 0.0
		_refresh_top_bar()
		_refresh_metrics_and_inspector()


func _unhandled_input(event: InputEvent) -> void:
	if _pause_modal.visible or _settings_panel.visible or _map_setup.visible or _collapse_modal.visible:
		if event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).keycode == KEY_ESCAPE:
			_pause_modal.visible = false
			_settings_panel.visible = false
			_map_setup.visible = false
			_collapse_modal.visible = false
		return

	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		match ke.keycode:
			KEY_ESCAPE:
				if build_start_node != -1 or not draft_route_nodes.is_empty():
					_cancel_current_draft()
				else:
					_open_pause_menu()
				return
			KEY_SPACE:
				if not sim.is_design_phase:
					_on_speed_selected(0.0 if not sim.is_paused else sim.speed_steps_per_sec)
				return
			KEY_1:
				_set_mode(ToolMode.INSPECT)
				return
			KEY_2:
				_set_mode(ToolMode.BUILD_ROAD)
				return
			KEY_3:
				_set_mode(ToolMode.EDIT_ROUTE)
				return
			KEY_T:
				_tunnel_check.button_pressed = not _tunnel_check.button_pressed
				return
			KEY_C:
				map_view.center_camera()
				return

	map_view.handle_unhandled_map_input(event)


func _connect_signals() -> void:
	map_view.node_clicked.connect(_on_map_node_clicked)
	map_view.road_clicked.connect(_on_map_road_clicked)
	map_view.terrain_clicked.connect(_on_map_terrain_clicked)
	map_view.hover_changed.connect(_on_map_hover_changed)

	sim.simulation_reset.connect(func():
		_mini_chart.clear_series()
		_chart_accum_steps = 0
		_refresh_all_ui()
	)
	sim.step_completed.connect(_on_step_completed)
	sim.road_confirmed.connect(func(_r): _refresh_all_ui())
	sim.road_commissioned.connect(func(_r): _refresh_all_ui())
	sim.route_changed.connect(func(_rt): _refresh_routes_panel())
	sim.route_deleted.connect(func(rid):
		if editing_route_id == rid:
			_cancel_current_draft()
		_refresh_routes_panel()
		map_view.queue_redraw()
	)
	sim.phase_changed.connect(func(_d): _refresh_all_ui())
	sim.command_rejected.connect(_show_toast)
	sim.collapse_occurred.connect(_on_collapse_occurred)


func _on_step_completed(step: int) -> void:
	_refresh_top_bar()
	if step - _chart_accum_steps >= 5:
		_chart_accum_steps = step
		var cum := sim.stats.get_cumulative_metrics(step, sim.network, sim.cargo_sys, sim.vehicle_sys)
		var v_val := float(cum["v_fact_kmh"]) if bool(cum["has_deliveries"]) else 0.0
		_mini_chart.push_sample(float(cum["current_max_queue"]), v_val, float(sim.params.q_crit))


func _on_collapse_occurred(step: int, nid: int) -> void:
	var cum := sim.stats.get_cumulative_metrics(step, sim.network, sim.cargo_sys, sim.vehicle_sys)
	@warning_ignore("integer_division")
	var hrs := step / 60
	var mins := step % 60
	var v_str := ("%.2f км/ч" % float(cum["v_fact_kmh"])) if bool(cum["has_deliveries"]) else "—"
	_collapse_summary.text = (
		"Очередь на узле N%d превышала порог %d ед. непрерывно в течение %d мин.\n\n" +
		"Время устойчивой работы: %d ч %02d мин (шаг %d)\n" +
		"Доставлено грузов: %d из %d (%.1f%%)\n" +
		"Средняя фактическая скорость Vфакт: %s\n" +
		"Инфраструктурные затраты Cинф: %.1f усл.км\n" +
		"Удельная эффективность ηинф: %.3f ед./усл.км"
	) % [
		nid, sim.params.q_crit, sim.params.t_crit_steps,
		hrs, mins, step,
		int(cum["n_delivered"]), int(cum["n_created"]), float(cum["completion_ratio"]) * 100.0,
		v_str, float(cum["c_inf_km"]), float(cum["eta_inf"])
	]
	_collapse_modal.visible = true
	_refresh_all_ui()


func _set_mode(new_mode: int) -> void:
	mode = new_mode
	_cancel_current_draft()
	for m_key in _mode_buttons.keys():
		(_mode_buttons[m_key] as Button).button_pressed = (int(m_key) == mode)
	map_view.route_edit_mode = (mode == ToolMode.EDIT_ROUTE)
	_route_action_bar.visible = (mode == ToolMode.EDIT_ROUTE)
	if mode == ToolMode.EDIT_ROUTE and _right_tabs != null:
		_right_tabs.current_tab = 1
	_refresh_route_editor()
	_update_bottom_hint()
	map_view.queue_redraw()


func _cancel_current_draft() -> void:
	build_start_node = -1
	build_waypoints_km.clear()
	map_view.preview_active = false
	map_view.preview_from_node = -1
	map_view.preview_waypoints_km.clear()
	map_view.preview_proposal = null
	editing_route_id = -1
	draft_route_nodes.clear()
	map_view.draft_route_nodes.clear()
	map_view.draft_hover_path.clear()
	map_view.active_route_highlight_id = -1
	_refresh_route_editor()
	_update_bottom_hint()
	map_view.queue_redraw()


func _begin_edit_route(route_id: int) -> void:
	var rt := sim.route_mgr.get_route(route_id)
	if rt == null:
		return
	if mode != ToolMode.EDIT_ROUTE:
		_set_mode(ToolMode.EDIT_ROUTE)
	editing_route_id = rt.id
	draft_route_nodes = rt.node_ids.duplicate()
	map_view.draft_route_nodes = draft_route_nodes.duplicate()
	map_view.draft_hover_path.clear()
	map_view.active_route_highlight_id = rt.id
	if _right_tabs != null:
		_right_tabs.current_tab = 1
	_refresh_route_editor()
	_update_bottom_hint()
	map_view.queue_redraw()


func _exit_route_editor() -> void:
	var keep_tab := _right_tabs.current_tab if _right_tabs != null else 1
	_set_mode(ToolMode.INSPECT)
	if _right_tabs != null:
		_right_tabs.current_tab = keep_tab


func _on_map_node_clicked(node_id: int, button_index: int) -> void:
	if mode == ToolMode.INSPECT:
		map_view.selected_node_id = node_id
		map_view.selected_road_id = -1
		_right_tabs.current_tab = 2
		_refresh_metrics_and_inspector()
		map_view.queue_redraw()
		return

	if mode == ToolMode.BUILD_ROAD:
		if button_index == MOUSE_BUTTON_RIGHT:
			if not build_waypoints_km.is_empty():
				build_waypoints_km.remove_at(build_waypoints_km.size() - 1)
				_recompute_road_preview(map_view.hovered_node_id, map_view.hover_pos_km)
			else:
				_cancel_current_draft()
			return

		if build_start_node == -1:
			build_start_node = node_id
			build_waypoints_km.clear()
			map_view.preview_active = true
			map_view.preview_from_node = node_id
			_update_bottom_hint()
		elif node_id == build_start_node:
			_cancel_current_draft()
		else:
			var prop := sim.network.preview_road(build_start_node, node_id, build_waypoints_km, tunnel_on_mountains)
			if prop.valid:
				sim.build_road_cmd(build_start_node, node_id, build_waypoints_km, tunnel_on_mountains)
				_cancel_current_draft()
			else:
				_show_toast(prop.error_reason)
		return

	if mode == ToolMode.EDIT_ROUTE:
		if button_index == MOUSE_BUTTON_RIGHT:
			_pop_last_draft_stop()
			return

		if draft_route_nodes.is_empty():
			draft_route_nodes.append(node_id)
		else:
			var prev := draft_route_nodes[draft_route_nodes.size() - 1]
			if prev == node_id:
				return
			if sim.network.get_active_road_between(prev, node_id) != null:
				draft_route_nodes.append(node_id)
			else:
				var path: Array[int] = sim.route_mgr.find_active_road_path(prev, node_id, sim.network)
				if path.size() >= 2:
					for k in range(1, path.size()):
						draft_route_nodes.append(path[k])
				else:
					_show_toast("Узел N%d не соединён действующими дорогами с N%d." % [node_id, prev])
					return
		_sync_draft_route_visuals()


func _pop_last_draft_stop() -> void:
	if not draft_route_nodes.is_empty():
		draft_route_nodes.pop_back()
		_sync_draft_route_visuals()
	elif editing_route_id != -1:
		_cancel_current_draft()


func _sync_draft_route_visuals() -> void:
	map_view.draft_route_nodes = draft_route_nodes.duplicate()
	_recompute_route_hover_preview(map_view.hovered_node_id)
	_refresh_route_editor()
	_update_bottom_hint()
	map_view.queue_redraw()


func _on_map_road_clicked(road_id: int) -> void:
	if mode == ToolMode.INSPECT:
		map_view.selected_road_id = road_id
		map_view.selected_node_id = -1
		_right_tabs.current_tab = 2
		_refresh_metrics_and_inspector()
		map_view.queue_redraw()
	elif mode == ToolMode.EDIT_ROUTE and draft_route_nodes.is_empty() and road_id >= 0 and road_id < sim.network.roads.size():
		var r := sim.network.roads[road_id]
		var rts := sim.route_mgr.get_routes_on_road(r.node_a, r.node_b)
		if not rts.is_empty():
			_begin_edit_route(rts[0].id)


func _on_map_terrain_clicked(pos_km: Vector2, button_index: int) -> void:
	if mode == ToolMode.BUILD_ROAD and build_start_node != -1:
		if button_index == MOUSE_BUTTON_RIGHT:
			if not build_waypoints_km.is_empty():
				build_waypoints_km.remove_at(build_waypoints_km.size() - 1)
				_recompute_road_preview(map_view.hovered_node_id, pos_km)
			else:
				_cancel_current_draft()
			return
		if pos_km.x >= 0.0 and pos_km.y >= 0.0 and pos_km.x <= sim.terrain.map_width_km and pos_km.y <= sim.terrain.map_height_km:
			build_waypoints_km.append(pos_km)
			_recompute_road_preview(-1, pos_km)
	elif mode == ToolMode.EDIT_ROUTE and button_index == MOUSE_BUTTON_RIGHT:
		_pop_last_draft_stop()
	elif mode == ToolMode.INSPECT and button_index == MOUSE_BUTTON_LEFT:
		map_view.selected_node_id = -1
		map_view.selected_road_id = -1
		_refresh_metrics_and_inspector()
		map_view.queue_redraw()


func _on_map_hover_changed(hovered_nid: int, pos_km: Vector2) -> void:
	if mode == ToolMode.BUILD_ROAD and build_start_node != -1:
		_recompute_road_preview(hovered_nid, pos_km)
	elif mode == ToolMode.EDIT_ROUTE:
		_recompute_route_hover_preview(hovered_nid)
		map_view.queue_redraw()


func _recompute_route_hover_preview(hovered_nid: int) -> void:
	map_view.draft_hover_path.clear()
	if mode != ToolMode.EDIT_ROUTE or draft_route_nodes.is_empty() or hovered_nid == -1:
		return
	var tail := draft_route_nodes[draft_route_nodes.size() - 1]
	if hovered_nid == tail:
		return
	if sim.network.get_active_road_between(tail, hovered_nid) != null:
		map_view.draft_hover_path = [tail, hovered_nid]
	else:
		var path: Array[int] = sim.route_mgr.find_active_road_path(tail, hovered_nid, sim.network)
		if path.size() >= 2:
			map_view.draft_hover_path = path


func _recompute_road_preview(hovered_nid: int, pos_km: Vector2) -> void:
	map_view.preview_waypoints_km = build_waypoints_km.duplicate()
	if hovered_nid != -1 and hovered_nid != build_start_node:
		map_view.preview_proposal = sim.network.preview_road(build_start_node, hovered_nid, build_waypoints_km, tunnel_on_mountains)
	else:
		map_view.preview_proposal = null
		var h := sim.terrain.sample_height(pos_km)
		var cls := TerrainGenerator.classify_height(h)
		_bottom_label.text = "От N%d · %s (%.1f, %.1f км)" % [
			build_start_node, _terrain_name(cls), pos_km.x, pos_km.y
		]
	_update_bottom_hint()
	map_view.queue_redraw()


func _update_bottom_hint() -> void:
	if mode == ToolMode.INSPECT:
		_bottom_label.text = "Обзор · выберите узел или дорогу"
		return
	if mode == ToolMode.BUILD_ROAD:
		if build_start_node == -1:
			_bottom_label.text = "Дорога · %s" % ("тоннель в горах" if tunnel_on_mountains else "обычная в горах")
			return
		var prop := map_view.preview_proposal
		if prop != null:
			var struct_txt := ""
			if prop.has_bridge:
				struct_txt += " · мост %.2f/%.2f км" % [prop.max_bridge_run_km, sim.params.max_bridge_km]
			if prop.has_tunnel:
				struct_txt += " · тоннель %.2f/%.2f км" % [prop.max_tunnel_run_km, sim.params.max_tunnel_km]
			if prop.valid:
				var build_str := "мгновенно" if sim.is_design_phase else ("%d мин" % prop.build_steps)
				_bottom_label.text = "N%d–N%d · %.2f км · %.1f усл.км · %.1f / %.1f мин · стройка %s%s" % [
					prop.node_a, prop.node_b, prop.length_km, prop.cost_equiv,
					prop.nominal_time_ab_h * 60.0, prop.nominal_time_ba_h * 60.0, build_str, struct_txt
				]
			else:
				_bottom_label.text = "Недопустимо: %s" % prop.error_reason
		return
	if mode == ToolMode.EDIT_ROUTE:
		var stops_str := " → ".join(draft_route_nodes.map(func(id): return "N%d" % id))
		var prefix := ("Маршрут #%d: " % editing_route_id) if editing_route_id != -1 else "Новый маршрут: "
		_bottom_label.text = prefix + (stops_str if stops_str != "" else "выберите узлы или кликните по маршруту")


func _on_save_route_pressed() -> void:
	if draft_route_nodes.size() < 2:
		_show_toast("Выберите не менее 2 узлов для маршрута.")
		return
	var creating := (editing_route_id == -1)
	var res: Dictionary
	if creating:
		res = sim.create_route_cmd(draft_route_nodes)
	else:
		res = sim.update_route_cmd(editing_route_id, draft_route_nodes)
	if bool(res.get("ok", false)):
		if creating and _ed_auto_assign_chk != null and _ed_auto_assign_chk.button_pressed:
			var created_rt: SimTypes.RouteData = res.get("route", null)
			if created_rt != null:
				var idle := sim.vehicle_sys.get_idle_vehicles()
				if not idle.is_empty():
					sim.assign_vehicle_cmd(idle[0].id, created_rt.id)
		_cancel_current_draft()
		_refresh_routes_panel()
	else:
		_show_toast(String(res.get("error", "Ошибка сохранения маршрута.")))


func _on_delete_route_pressed(route_id: int) -> void:
	var res := sim.delete_route_cmd(route_id)
	if not bool(res.get("ok", false)):
		_show_toast(String(res.get("error", "Не удалось удалить маршрут.")))
		return
	if editing_route_id == route_id:
		_cancel_current_draft()
	_refresh_routes_panel()
	map_view.queue_redraw()


func _on_speed_selected(speed: float) -> void:
	if speed <= 0.0:
		sim.set_paused(true)
	else:
		if sim.is_design_phase:
			sim.start_active_phase()
		sim.set_paused(false)
		sim.set_speed(speed)
	_refresh_top_bar()


func _open_pause_menu() -> void:
	if not sim.is_design_phase:
		sim.set_paused(true)
		_refresh_top_bar()
	_save_name_edit.text = "save_seed_%d_step_%d" % [sim.terrain.actual_seed, sim.step_count]
	_pause_modal.visible = true


func _refresh_all_ui() -> void:
	_refresh_top_bar()
	_refresh_routes_panel()
	_refresh_metrics_and_inspector()
	_update_bottom_hint()


func _refresh_top_bar() -> void:
	if sim == null:
		return
	if sim.stats.collapsed:
		_phase_badge.text = " КОЛЛАПС "
		_phase_badge.add_theme_color_override("font_color", UITheme.ACCENT_RED)
	elif sim.is_design_phase:
		_phase_badge.text = " ПРОЕКТИРОВАНИЕ "
		_phase_badge.add_theme_color_override("font_color", UITheme.ACCENT_AMBER)
	else:
		_phase_badge.text = " АКТИВНАЯ ФАЗА "
		_phase_badge.add_theme_color_override("font_color", UITheme.ACCENT_TEAL)

	_start_btn.visible = sim.is_design_phase
	@warning_ignore("integer_division")
	var day := (sim.step_count / 1440) + 1
	@warning_ignore("integer_division")
	var hour := (sim.step_count % 1440) / 60
	var minute := sim.step_count % 60
	_clock_label.text = "День %d · %02d:%02d (%d мин)" % [day, hour, minute, sim.step_count]

	var lim := sim.params.budget_limit_km
	if lim > 0.0:
		_budget_bar.max_value = lim
		_budget_bar.value = minf(lim, sim.network.used_budget_km)
		_budget_bar.visible = true
		_budget_label.text = "%.1f / %.1f усл.км" % [sim.network.used_budget_km, lim]
	else:
		_budget_bar.visible = false
		_budget_label.text = "%.1f усл.км (∞)" % sim.network.used_budget_km

	var idle_cnt := sim.vehicle_sys.get_idle_vehicles().size()
	var total_cnt := sim.vehicle_sys.vehicles.size()
	_fleet_label.text = "Парк: %d / %d" % [idle_cnt, total_cnt]

	for spd_key in _speed_buttons.keys():
		var btn: Button = _speed_buttons[spd_key]
		var spd := float(spd_key)
		if spd <= 0.0:
			btn.button_pressed = sim.is_paused
		else:
			btn.button_pressed = (not sim.is_paused and is_equal_approx(sim.speed_steps_per_sec, spd))


func _refresh_routes_panel() -> void:
	for child in _routes_vbox.get_children():
		child.queue_free()

	var routes := sim.route_mgr.get_routes_sorted()
	if routes.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "Маршрутов нет."
		empty_lbl.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
		_routes_vbox.add_child(empty_lbl)
		return

	for rt in routes:
		var card := UITheme.make_card()
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 5)
		card.add_child(box)

		var header := HBoxContainer.new()
		var swatch := ColorRect.new()
		swatch.custom_minimum_size = Vector2(14, 14)
		swatch.color = rt.color
		header.add_child(swatch)

		var title := Label.new()
		title.text = "%s (v%d) · Машин: %d" % [rt.name, rt.version, rt.vehicle_ids.size()]
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header.add_child(title)
		box.add_child(header)

		var total_km := 0.0
		for i in range(rt.node_ids.size() - 1):
			var rd := sim.network.get_active_road_between(rt.node_ids[i], rt.node_ids[i + 1])
			if rd != null:
				total_km += rd.length_km

		var stops_lbl := Label.new()
		stops_lbl.text = "%s · %.1f км" % [" → ".join(rt.node_ids.map(func(id): return "N%d" % id)), total_km]
		stops_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		stops_lbl.add_theme_font_size_override("font_size", 12)
		stops_lbl.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
		box.add_child(stops_lbl)

		var btns := HBoxContainer.new()
		btns.add_theme_constant_override("separation", 5)
		var add_v := Button.new()
		add_v.text = "+ Машина"
		add_v.pressed.connect(func():
			var idle := sim.vehicle_sys.get_idle_vehicles()
			if idle.is_empty():
				_show_toast("Нет свободных грузовиков в парке.")
				return
			sim.assign_vehicle_cmd(idle[0].id, rt.id)
		)
		btns.add_child(add_v)

		var rem_v := Button.new()
		rem_v.text = "−"
		rem_v.disabled = rt.vehicle_ids.is_empty()
		rem_v.pressed.connect(func():
			if not rt.vehicle_ids.is_empty():
				sim.unassign_vehicle_cmd(rt.vehicle_ids[rt.vehicle_ids.size() - 1])
		)
		btns.add_child(rem_v)

		var edit_btn := Button.new()
		edit_btn.text = "Изменить"
		edit_btn.pressed.connect(func(): _begin_edit_route(rt.id))
		btns.add_child(edit_btn)

		var del_btn := Button.new()
		del_btn.text = "Удалить"
		del_btn.pressed.connect(func(): _on_delete_route_pressed(rt.id))
		btns.add_child(del_btn)
		box.add_child(btns)
		_routes_vbox.add_child(card)


func _refresh_route_editor() -> void:
	if _route_editor_card == null:
		return
	var active := (mode == ToolMode.EDIT_ROUTE)
	_route_editor_card.visible = active
	if _new_rt_btn != null:
		_new_rt_btn.visible = not active
	if _bottom_delete_rt_btn != null:
		_bottom_delete_rt_btn.visible = (editing_route_id != -1)
	if not active:
		return

	if editing_route_id != -1:
		var rt := sim.route_mgr.get_route(editing_route_id)
		if rt != null:
			_ed_swatch.color = rt.color
			_ed_title.text = "%s (v%d)" % [rt.name, rt.version]
		_ed_save_btn.text = "Сохранить"
		_ed_delete_btn.visible = true
		_ed_auto_assign_chk.visible = false
	else:
		_ed_swatch.color = Color("#2DD4BF")
		_ed_title.text = "Новый маршрут"
		_ed_save_btn.text = "Создать"
		_ed_delete_btn.visible = false
		_ed_auto_assign_chk.visible = true

	for child in _ed_stops_vbox.get_children():
		child.queue_free()

	if draft_route_nodes.is_empty():
		var hint := Label.new()
		hint.text = "Кликните узлы на карте (или по маршруту для редактирования)"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.add_theme_font_size_override("font_size", 11)
		hint.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
		_ed_stops_vbox.add_child(hint)
	else:
		for i in range(draft_route_nodes.size()):
			var nid := draft_route_nodes[i]
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 4)
			var n := sim.network.nodes[nid]
			var cl := (" · " + sim.network.clusters[n.cluster_id].name) if n.cluster_id != -1 else ""
			var lbl := Label.new()
			lbl.text = "%d. %s%s" % [i + 1, n.label, cl]
			lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			lbl.add_theme_font_size_override("font_size", 12)
			row.add_child(lbl)

			var idx := i
			var up_b := Button.new()
			up_b.text = "↑"
			up_b.disabled = (i == 0)
			up_b.pressed.connect(func():
				var tmp := draft_route_nodes[idx - 1]
				draft_route_nodes[idx - 1] = draft_route_nodes[idx]
				draft_route_nodes[idx] = tmp
				_sync_draft_route_visuals()
			)
			row.add_child(up_b)

			var dn_b := Button.new()
			dn_b.text = "↓"
			dn_b.disabled = (i == draft_route_nodes.size() - 1)
			dn_b.pressed.connect(func():
				var tmp := draft_route_nodes[idx + 1]
				draft_route_nodes[idx + 1] = draft_route_nodes[idx]
				draft_route_nodes[idx] = tmp
				_sync_draft_route_visuals()
			)
			row.add_child(dn_b)

			var rm_b := Button.new()
			rm_b.text = "×"
			rm_b.pressed.connect(func():
				_remove_draft_stop(idx)
			)
			row.add_child(rm_b)
			_ed_stops_vbox.add_child(row)

	var err := sim.route_mgr.validate_route_nodes(draft_route_nodes, sim.network)
	if err == "":
		var len_km := 0.0
		var time_min := 0.0
		for i in range(draft_route_nodes.size() - 1):
			var rd := sim.network.get_active_road_between(draft_route_nodes[i], draft_route_nodes[i + 1])
			if rd != null:
				len_km += rd.length_km
				time_min += (rd.nominal_time_ab_h if rd.node_a == draft_route_nodes[i] else rd.nominal_time_ba_h) * 60.0
		_ed_status_lbl.text = "Готово · %.1f км · ~%.1f мин" % [len_km, time_min]
		_ed_status_lbl.add_theme_color_override("font_color", UITheme.ACCENT_TEAL)
		_ed_save_btn.disabled = false
		_ed_bridge_btn.visible = false
	else:
		_ed_status_lbl.text = err
		_ed_status_lbl.add_theme_color_override("font_color", UITheme.ACCENT_AMBER if draft_route_nodes.size() < 2 else UITheme.ACCENT_RED)
		_ed_save_btn.disabled = true
		_ed_bridge_btn.visible = (draft_route_nodes.size() >= 2)


func _remove_draft_stop(idx: int) -> void:
	if idx < 0 or idx >= draft_route_nodes.size():
		return
	var prev_id := draft_route_nodes[idx - 1] if idx > 0 else -1
	var next_id := draft_route_nodes[idx + 1] if idx + 1 < draft_route_nodes.size() else -1
	draft_route_nodes.remove_at(idx)
	if prev_id != -1 and next_id != -1:
		if prev_id == next_id:
			draft_route_nodes.remove_at(idx)
		elif sim.network.get_active_road_between(prev_id, next_id) == null:
			var bridge: Array[int] = sim.route_mgr.find_active_road_path(prev_id, next_id, sim.network)
			if bridge.size() >= 3:
				for k in range(1, bridge.size() - 1):
					draft_route_nodes.insert(idx + k - 1, bridge[k])
	_sync_draft_route_visuals()


func _auto_bridge_draft_stops() -> void:
	if draft_route_nodes.size() < 2:
		return
	var rebuilt: Array[int] = [draft_route_nodes[0]]
	for i in range(1, draft_route_nodes.size()):
		var u := rebuilt[rebuilt.size() - 1]
		var v := draft_route_nodes[i]
		if u == v:
			continue
		if sim.network.get_active_road_between(u, v) != null:
			rebuilt.append(v)
		else:
			var path: Array[int] = sim.route_mgr.find_active_road_path(u, v, sim.network)
			if path.size() >= 2:
				for k in range(1, path.size()):
					rebuilt.append(path[k])
			else:
				_show_toast("Нет пути по дорогам между N%d и N%d." % [u, v])
				return
	draft_route_nodes = rebuilt
	_sync_draft_route_visuals()


func _refresh_metrics_and_inspector() -> void:
	if sim == null:
		return
	var cum := sim.stats.get_cumulative_metrics(sim.step_count, sim.network, sim.cargo_sys, sim.vehicle_sys)
	var win := sim.stats.get_window_metrics(sim.network)
	var src: Dictionary = win if use_window_metrics else cum

	var v_str := ("%.2f км/ч" % float(src["v_fact_kmh"])) if bool(src["has_deliveries"]) else "Нет заверш. перевозок"
	var th_str := ("%.2f мин/км" % float(src["theta_ud_min_km"])) if bool(src["has_deliveries"]) else "—"
	var mean_str := ("%.1f мин" % float(src["mean_delivery_min"])) if bool(src["has_deliveries"]) else "—"
	var p95_str := ("%.1f мин" % float(src["p95_delivery_min"])) if bool(src["has_deliveries"]) else "—"

	_metrics_text.text = (
		"[b]%s[/b]\n" +
		"Создано грузов: [b]%d[/b]\n" +
		"Доставлено: [b]%d[/b] (%.1f%%)\n" +
		"В очередях / в пути: %d / %d (без пути: %d)\n\n" +
		"Скорость доставки Vфакт: [b]%s[/b]\n" +
		"Уд. время θуд: [b]%s[/b]\n" +
		"Доставка (ср / P95): %s / %s\n\n" +
		"Очередь (тек. макс / пик): %d / %d (порог %d)\n" +
		"Макс. ожидание в сети: %d мин\n" +
		"Загрузка парка: %.1f%%\n" +
		"Инцидентов / потери: %d / %.2f маш.-ч\n\n" +
		"Затраты Cинф: %.2f усл.км\n" +
		"Уд. эффективность ηинф: %.3f ед./усл.км"
	) % [
		"Скользящее окно (3 ч)" if use_window_metrics else "Нарастающий итог",
		int(cum["n_created"]),
		int(src["n_delivered"]) if use_window_metrics else int(cum["n_delivered"]),
		float(cum["completion_ratio"]) * 100.0,
		int(cum["n_queued"]),
		int(cum["n_in_vehicles"]),
		int(cum["n_no_path"]),
		v_str,
		th_str,
		mean_str,
		p95_str,
		int(cum["current_max_queue"]),
		int(cum["max_queue_ever"]),
		sim.params.q_crit,
		int(cum["max_waiting_min"]),
		float(cum["fleet_utilization"]) * 100.0,
		int(cum["total_incidents"]),
		float(cum["jam_vehicle_hours"]),
		float(cum["c_inf_km"]),
		float(src["eta_inf"])
	]

	# Inspector tab
	if map_view.selected_node_id != -1 and map_view.selected_node_id < sim.network.nodes.size():
		var n := sim.network.nodes[map_view.selected_node_id]
		var cl_name := sim.network.clusters[n.cluster_id].name if n.cluster_id != -1 else "Фоновый"
		var dirs := ", ".join(n.main_directions.map(func(id): return "N%d" % id))
		var no_path_cnt := 0
		for it in n.queue:
			if it.no_path:
				no_path_cnt += 1
		_inspector_text.text = (
			"[b]Узел %s[/b]\n" +
			"Координаты: (%.2f, %.2f) км\n" +
			"Кластер: %s | Вес: %.2f\n" +
			"Статус: %s\n" +
			"Интенсивность спроса λi(t): %.2f ед./ч\n" +
			"Магистральные направления: %s\n" +
			"Грузов в очереди: %d (без пути: %d)\n" +
			"Длительность перегрузки: %d / %d мин"
		) % [
			n.label, n.pos_km.x, n.pos_km.y, cl_name, n.weight,
			"Активный (с %d мин)" % n.activation_step if n.is_active else "Транзитный (акт. на %d мин)" % n.activation_step,
			n.current_demand_rate,
			dirs if dirs != "" else "—",
			n.queue.size(), no_path_cnt,
			n.critical_exceed_steps, sim.params.t_crit_steps
		]
	elif map_view.selected_road_id != -1 and map_view.selected_road_id < sim.network.roads.size():
		var r := sim.network.roads[map_view.selected_road_id]
		var inc_cnt := 0
		for seg in r.segments:
			if seg.is_incident:
				inc_cnt += 1
		var status_s := "Действует" if r.status == SimTypes.RoadStatus.ACTIVE else ("Строится (ост. %d мин)" % r.remaining_build_steps)
		var rts_on := sim.route_mgr.get_routes_on_road(r.node_a, r.node_b)
		var rts_str := ", ".join(rts_on.map(func(rt): return rt.name)) if not rts_on.is_empty() else "—"
		_inspector_text.text = (
			"[b]Дорога #%d (N%d – N%d)[/b]\n" +
			"Статус: %s (неразрушимая)\n" +
			"Длина: %.2f км | Сегментов: %d\n" +
			"Приведённая стоимость: %.2f усл.км\n" +
			"Время A→B / B→A: %.2f / %.2f мин\n" +
			"Текущий вес A→B / B→A: %.2f / %.2f мин\n" +
			"Мост: %s\n" +
			"Тоннель: %s\n" +
			"Маршруты: %s\n" +
			"Активных инцидентов: %d"
		) % [
			r.id, r.node_a, r.node_b, status_s, r.length_km, r.segments.size(), r.cost_equiv,
			r.nominal_time_ab_h * 60.0, r.nominal_time_ba_h * 60.0,
			NetworkModel.compute_directed_weight(r, r.node_a, sim.params) * 60.0,
			NetworkModel.compute_directed_weight(r, r.node_b, sim.params) * 60.0,
			"Да (%.2f км)" % r.max_bridge_run_km if r.has_bridge else "Нет",
			"Да (%.2f км)" % r.max_tunnel_run_km if r.has_tunnel else "Нет",
			rts_str,
			inc_cnt
		]
	else:
		_inspector_text.text = (
			"[b]Сводка сети[/b]\n" +
			"Узлы: %d (активных: %d)\n" +
			"Построенных дорог: %d\n" +
			"Маршрутов: %d\n" +
			"Зерно карты: %d %s\n\n" +
			"Кликните по любому узлу или дороге на карте для просмотра деталей."
		) % [
			sim.network.nodes.size(),
			sim.network.nodes.filter(func(x): return x.is_active).size(),
			sim.network.roads.size(),
			sim.route_mgr.routes.size(),
			sim.terrain.actual_seed,
			"(эталон)" if sim.terrain.used_fallback else ""
		]

	_log_text.text = "\n".join(sim.stats.event_log)


func _show_toast(msg: String) -> void:
	_toast_label.text = msg
	_toast_panel.visible = true
	_toast_timer = 4.0


static func _terrain_name(cls: int) -> String:
	match cls:
		SimTypes.TerrainClass.WATER: return "Вода"
		SimTypes.TerrainClass.PLAINS: return "Равнина"
		SimTypes.TerrainClass.HILLS: return "Холмы"
		SimTypes.TerrainClass.MOUNTAINS: return "Горы"
	return "?"


func _build_ui() -> void:
	_ui_layer = CanvasLayer.new()
	_ui_layer.name = "UI"
	add_child(_ui_layer)

	_root_ctrl = Control.new()
	_root_ctrl.theme = UITheme.build_theme()
	_root_ctrl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root_ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui_layer.add_child(_root_ctrl)

	# 1. Top HUD Bar
	var top_bar := UITheme.make_panel(Color("#0F172AF2"), 0, 8)
	top_bar.anchor_left = 0.0
	top_bar.anchor_right = 1.0
	top_bar.anchor_top = 0.0
	top_bar.anchor_bottom = 0.0
	top_bar.offset_bottom = 52.0
	_root_ctrl.add_child(top_bar)

	var top_h := HBoxContainer.new()
	top_h.add_theme_constant_override("separation", 10)
	top_bar.add_child(top_h)

	var menu_btn := Button.new()
	menu_btn.text = "Меню"
	menu_btn.pressed.connect(_open_pause_menu)
	top_h.add_child(menu_btn)

	var cfg_btn := Button.new()
	cfg_btn.text = "Настройки"
	cfg_btn.pressed.connect(func():
		_settings_panel.sync_from_settings()
		_settings_panel.visible = true
	)
	top_h.add_child(cfg_btn)

	_phase_badge = Label.new()
	_phase_badge.text = "ПРОЕКТИРОВАНИЕ"
	top_h.add_child(_phase_badge)

	_start_btn = Button.new()
	_start_btn.text = "Старт"
	UITheme.style_primary_button(_start_btn, Color("#059669"))
	_start_btn.pressed.connect(func(): sim.start_active_phase())
	top_h.add_child(_start_btn)

	_clock_label = Label.new()
	_clock_label.text = "День 1 · 00:00"
	top_h.add_child(_clock_label)

	for pair in [["Пауза", 0.0], ["1×", 1.0], ["2×", 2.0], ["5×", 5.0], ["15×", 15.0], ["60×", 60.0]]:
		var b := Button.new()
		b.text = String(pair[0])
		b.toggle_mode = true
		var spd := float(pair[1])
		b.pressed.connect(func(): _on_speed_selected(spd))
		top_h.add_child(b)
		_speed_buttons[spd] = b

	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_h.add_child(sp)

	_budget_bar = ProgressBar.new()
	_budget_bar.custom_minimum_size = Vector2(110, 14)
	_budget_bar.show_percentage = false
	_budget_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_h.add_child(_budget_bar)

	_budget_label = Label.new()
	top_h.add_child(_budget_label)

	_fleet_label = Label.new()
	top_h.add_child(_fleet_label)

	var add_truck_btn := Button.new()
	add_truck_btn.text = "+1 машина"
	add_truck_btn.pressed.connect(func():
		sim.add_fleet_vehicle_cmd()
		_refresh_top_bar()
	)
	top_h.add_child(add_truck_btn)

	# 2. Left Dock (Compact tools only; layer toggles live in Settings)
	var left_panel := UITheme.make_panel(UITheme.BG_PANEL, 8, 10)
	left_panel.anchor_left = 0.0
	left_panel.anchor_top = 0.0
	left_panel.offset_left = 10.0
	left_panel.offset_top = 62.0
	left_panel.offset_right = 196.0
	left_panel.offset_bottom = 286.0
	_root_ctrl.add_child(left_panel)

	var left_v := VBoxContainer.new()
	left_v.add_theme_constant_override("separation", 6)
	left_panel.add_child(left_v)

	for m_pair in [
		[ToolMode.INSPECT, "Обзор"],
		[ToolMode.BUILD_ROAD, "Дорога"],
		[ToolMode.EDIT_ROUTE, "Маршрут"],
	]:
		var mb := Button.new()
		mb.text = String(m_pair[1])
		mb.toggle_mode = true
		mb.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var m_val := int(m_pair[0])
		mb.pressed.connect(func(): _set_mode(m_val))
		left_v.add_child(mb)
		_mode_buttons[m_val] = mb

	_tunnel_check = CheckBox.new()
	_tunnel_check.text = "Тоннель в горах"
	_tunnel_check.toggled.connect(func(on):
		tunnel_on_mountains = on
		_update_bottom_hint()
	)
	left_v.add_child(_tunnel_check)

	left_v.add_child(HSeparator.new())

	var cam_btn := Button.new()
	cam_btn.text = "Центр карты"
	cam_btn.pressed.connect(func(): map_view.center_camera())
	left_v.add_child(cam_btn)

	# 3. Right Tabbed Drawer
	var right_panel := UITheme.make_panel(UITheme.BG_PANEL, 8, 8)
	right_panel.anchor_left = 1.0
	right_panel.anchor_right = 1.0
	right_panel.anchor_top = 0.0
	right_panel.anchor_bottom = 1.0
	right_panel.offset_left = -408.0
	right_panel.offset_top = 58.0
	right_panel.offset_right = -8.0
	right_panel.offset_bottom = -50.0
	_root_ctrl.add_child(right_panel)

	_right_tabs = TabContainer.new()
	_right_tabs.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	right_panel.add_child(_right_tabs)

	# Tab 1: Metrics + MiniChart
	var metrics_tab := VBoxContainer.new()
	metrics_tab.name = "Метрики"
	metrics_tab.add_theme_constant_override("separation", 6)
	_right_tabs.add_child(metrics_tab)

	_metrics_toggle_btn = Button.new()
	_metrics_toggle_btn.text = "Режим: Нарастающий итог (сменить)"
	_metrics_toggle_btn.pressed.connect(func():
		use_window_metrics = not use_window_metrics
		_metrics_toggle_btn.text = "Режим: Окно 3 ч (сменить)" if use_window_metrics else "Режим: Нарастающий итог (сменить)"
		_refresh_metrics_and_inspector()
	)
	metrics_tab.add_child(_metrics_toggle_btn)

	_mini_chart = MiniChart.new()
	metrics_tab.add_child(_mini_chart)

	_metrics_text = RichTextLabel.new()
	_metrics_text.bbcode_enabled = true
	_metrics_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	metrics_tab.add_child(_metrics_text)

	# Tab 2: Routes
	var routes_tab := VBoxContainer.new()
	routes_tab.name = "Маршруты"
	routes_tab.add_theme_constant_override("separation", 8)
	_right_tabs.add_child(routes_tab)

	_new_rt_btn = Button.new()
	_new_rt_btn.text = "+ Новый маршрут"
	UITheme.style_primary_button(_new_rt_btn)
	_new_rt_btn.pressed.connect(func():
		_set_mode(ToolMode.EDIT_ROUTE)
	)
	routes_tab.add_child(_new_rt_btn)

	_route_editor_card = UITheme.make_panel(Color("#0F172AE8"), 6, 8)
	_route_editor_card.visible = false
	routes_tab.add_child(_route_editor_card)

	var ed_v := VBoxContainer.new()
	ed_v.add_theme_constant_override("separation", 6)
	_route_editor_card.add_child(ed_v)

	var ed_hdr := HBoxContainer.new()
	ed_hdr.add_theme_constant_override("separation", 6)
	_ed_swatch = ColorRect.new()
	_ed_swatch.custom_minimum_size = Vector2(12, 12)
	_ed_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ed_hdr.add_child(_ed_swatch)

	_ed_title = Label.new()
	_ed_title.text = "Новый маршрут"
	_ed_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ed_hdr.add_child(_ed_title)

	var ed_cancel_b := Button.new()
	ed_cancel_b.text = "Отмена"
	ed_cancel_b.pressed.connect(_exit_route_editor)
	ed_hdr.add_child(ed_cancel_b)
	ed_v.add_child(ed_hdr)

	var stops_scroll := ScrollContainer.new()
	stops_scroll.custom_minimum_size = Vector2(0, 110)
	ed_v.add_child(stops_scroll)

	_ed_stops_vbox = VBoxContainer.new()
	_ed_stops_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ed_stops_vbox.add_theme_constant_override("separation", 3)
	stops_scroll.add_child(_ed_stops_vbox)

	var ed_tools := HBoxContainer.new()
	ed_tools.add_theme_constant_override("separation", 5)
	var rev_b := Button.new()
	rev_b.text = "Развернуть"
	rev_b.pressed.connect(func():
		if draft_route_nodes.size() >= 2:
			draft_route_nodes.reverse()
			_sync_draft_route_visuals()
	)
	ed_tools.add_child(rev_b)

	var clr_b := Button.new()
	clr_b.text = "Очистить"
	clr_b.pressed.connect(func():
		draft_route_nodes.clear()
		_sync_draft_route_visuals()
	)
	ed_tools.add_child(clr_b)

	_ed_bridge_btn = Button.new()
	_ed_bridge_btn.text = "Соединить"
	_ed_bridge_btn.visible = false
	_ed_bridge_btn.pressed.connect(_auto_bridge_draft_stops)
	ed_tools.add_child(_ed_bridge_btn)
	ed_v.add_child(ed_tools)

	_ed_auto_assign_chk = CheckBox.new()
	_ed_auto_assign_chk.text = "Сразу назначить свободную машину"
	_ed_auto_assign_chk.button_pressed = true
	ed_v.add_child(_ed_auto_assign_chk)

	_ed_status_lbl = Label.new()
	_ed_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ed_status_lbl.add_theme_font_size_override("font_size", 11)
	ed_v.add_child(_ed_status_lbl)

	var ed_actions := HBoxContainer.new()
	ed_actions.add_theme_constant_override("separation", 6)
	_ed_save_btn = Button.new()
	_ed_save_btn.text = "Создать"
	_ed_save_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UITheme.style_primary_button(_ed_save_btn, Color("#059669"))
	_ed_save_btn.pressed.connect(_on_save_route_pressed)
	ed_actions.add_child(_ed_save_btn)

	_ed_delete_btn = Button.new()
	_ed_delete_btn.text = "Удалить"
	_ed_delete_btn.visible = false
	UITheme.style_primary_button(_ed_delete_btn, Color("#B91C1C"))
	_ed_delete_btn.pressed.connect(func():
		if editing_route_id != -1:
			_on_delete_route_pressed(editing_route_id)
	)
	ed_actions.add_child(_ed_delete_btn)
	ed_v.add_child(ed_actions)

	var rt_scroll := ScrollContainer.new()
	rt_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	routes_tab.add_child(rt_scroll)

	_routes_vbox = VBoxContainer.new()
	_routes_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_routes_vbox.add_theme_constant_override("separation", 6)
	rt_scroll.add_child(_routes_vbox)

	# Tab 3: Inspector
	var insp_tab := VBoxContainer.new()
	insp_tab.name = "Объект"
	_right_tabs.add_child(insp_tab)

	_inspector_text = RichTextLabel.new()
	_inspector_text.bbcode_enabled = true
	_inspector_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	insp_tab.add_child(_inspector_text)

	# Tab 4: Log
	var log_tab := VBoxContainer.new()
	log_tab.name = "Журнал"
	_right_tabs.add_child(log_tab)

	_log_text = RichTextLabel.new()
	_log_text.scroll_following = true
	_log_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_tab.add_child(_log_text)

	# 4. Bottom Bar
	var bottom_bar := UITheme.make_panel(Color("#0F172AF2"), 0, 8)
	bottom_bar.anchor_left = 0.0
	bottom_bar.anchor_right = 1.0
	bottom_bar.anchor_top = 1.0
	bottom_bar.anchor_bottom = 1.0
	bottom_bar.offset_top = -44.0
	_root_ctrl.add_child(bottom_bar)

	var bot_h := HBoxContainer.new()
	bottom_bar.add_child(bot_h)

	_bottom_label = Label.new()
	_bottom_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bot_h.add_child(_bottom_label)

	_route_action_bar = HBoxContainer.new()
	_route_action_bar.visible = false
	_route_action_bar.add_theme_constant_override("separation", 6)
	bot_h.add_child(_route_action_bar)

	var save_rt := Button.new()
	save_rt.text = "Сохранить"
	UITheme.style_primary_button(save_rt, Color("#059669"))
	save_rt.pressed.connect(_on_save_route_pressed)
	_route_action_bar.add_child(save_rt)

	var undo_rt := Button.new()
	undo_rt.text = "Шаг назад"
	undo_rt.pressed.connect(_pop_last_draft_stop)
	_route_action_bar.add_child(undo_rt)

	_bottom_delete_rt_btn = Button.new()
	_bottom_delete_rt_btn.text = "Удалить"
	_bottom_delete_rt_btn.visible = false
	UITheme.style_primary_button(_bottom_delete_rt_btn, Color("#B91C1C"))
	_bottom_delete_rt_btn.pressed.connect(func():
		if editing_route_id != -1:
			_on_delete_route_pressed(editing_route_id)
	)
	_route_action_bar.add_child(_bottom_delete_rt_btn)

	var clear_rt := Button.new()
	clear_rt.text = "Отмена"
	clear_rt.pressed.connect(_exit_route_editor)
	_route_action_bar.add_child(clear_rt)

	# 5. Toast Banner
	_toast_panel = UITheme.make_panel(Color("#1E293BF2"), 8, 8)
	_toast_panel.anchor_left = 0.25
	_toast_panel.anchor_right = 0.72
	_toast_panel.anchor_top = 0.0
	_toast_panel.offset_top = 60.0
	_toast_panel.visible = false
	_root_ctrl.add_child(_toast_panel)

	_toast_label = Label.new()
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.add_theme_color_override("font_color", UITheme.ACCENT_AMBER)
	_toast_panel.add_child(_toast_label)

	# 6. Overlays (Pause Menu, Settings, Map Generator, Collapse Summary)
	_build_pause_modal()
	_build_collapse_modal()

	_settings_panel = SettingsPanel.new()
	_settings_panel.anchor_left = 0.28
	_settings_panel.anchor_right = 0.72
	_settings_panel.anchor_top = 0.16
	_settings_panel.anchor_bottom = 0.84
	_settings_panel.visible = false
	_settings_panel.closed.connect(func(): _settings_panel.visible = false)
	_settings_panel.settings_applied.connect(func():
		map_view.rebuild_terrain_texture()
		map_view.queue_redraw()
	)
	_root_ctrl.add_child(_settings_panel)

	_map_setup = MapSetupView.new()
	_map_setup.anchor_left = 0.08
	_map_setup.anchor_right = 0.92
	_map_setup.anchor_top = 0.08
	_map_setup.anchor_bottom = 0.92
	_map_setup.visible = false
	_map_setup.cancelled.connect(func(): _map_setup.visible = false)
	_map_setup.launch_requested.connect(func(p, use_ref):
		_map_setup.visible = false
		_pause_modal.visible = false
		SessionManager.start_new_game(get_tree(), p, use_ref)
	)
	_root_ctrl.add_child(_map_setup)


func _build_pause_modal() -> void:
	_pause_modal = UITheme.make_panel(Color("#0F172AF5"), 12, 20)
	_pause_modal.anchor_left = 0.33
	_pause_modal.anchor_right = 0.67
	_pause_modal.anchor_top = 0.20
	_pause_modal.anchor_bottom = 0.80
	_pause_modal.visible = false
	_root_ctrl.add_child(_pause_modal)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_pause_modal.add_child(v)

	var title := Label.new()
	title.text = "Пауза"
	title.add_theme_font_size_override("font_size", 20)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(title)
	v.add_child(HSeparator.new())

	var resume_b := Button.new()
	resume_b.text = "Продолжить"
	UITheme.style_primary_button(resume_b)
	resume_b.pressed.connect(func(): _pause_modal.visible = false)
	v.add_child(resume_b)

	var save_row := HBoxContainer.new()
	save_row.add_theme_constant_override("separation", 6)
	_save_name_edit = LineEdit.new()
	_save_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_save_name_edit.placeholder_text = "Имя сохранения"
	save_row.add_child(_save_name_edit)

	var save_b := Button.new()
	save_b.text = "Сохранить"
	save_b.pressed.connect(func():
		var clean := _save_name_edit.text.strip_edges().replace(" ", "_")
		if clean == "":
			clean = "save_%d" % sim.step_count
		if not clean.ends_with(".json"):
			clean += ".json"
		var path := SessionManager.SAVES_DIR.path_join(clean)
		var err := sim.save_to_file(path)
		_show_toast("Сохранено: %s" % clean if err == OK else "Ошибка сохранения: %s" % error_string(err))
		_pause_modal.visible = false
	)
	save_row.add_child(save_b)
	v.add_child(save_row)

	var rnd_map_b := Button.new()
	rnd_map_b.text = "Новая случайная карта"
	rnd_map_b.pressed.connect(func():
		_pause_modal.visible = false
		var np := sim.params.duplicate_params() as ScenarioParams
		np.master_seed = randi_range(1000, 999999)
		SessionManager.start_new_game(get_tree(), np, false)
	)
	v.add_child(rnd_map_b)

	var new_map_b := Button.new()
	new_map_b.text = "Генератор карты..."
	new_map_b.pressed.connect(func():
		_pause_modal.visible = false
		_map_setup.open_with_params(sim.params, true)
		_map_setup.visible = true
	)
	v.add_child(new_map_b)

	var set_b := Button.new()
	set_b.text = "Настройки"
	set_b.pressed.connect(func():
		_pause_modal.visible = false
		_settings_panel.sync_from_settings()
		_settings_panel.visible = true
	)
	v.add_child(set_b)

	v.add_child(HSeparator.new())

	var menu_b := Button.new()
	menu_b.text = "Главное меню"
	menu_b.pressed.connect(func(): SessionManager.go_to_menu(get_tree()))
	v.add_child(menu_b)


func _build_collapse_modal() -> void:
	_collapse_modal = UITheme.make_panel(Color("#1A0B14F5"), 12, 20)
	_collapse_modal.anchor_left = 0.28
	_collapse_modal.anchor_right = 0.72
	_collapse_modal.anchor_top = 0.22
	_collapse_modal.anchor_bottom = 0.78
	_collapse_modal.visible = false
	_root_ctrl.add_child(_collapse_modal)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	_collapse_modal.add_child(v)

	var title := Label.new()
	title.text = "ТРАНСПОРТНЫЙ КОЛЛАПС"
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", UITheme.ACCENT_RED)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(title)
	v.add_child(HSeparator.new())

	_collapse_summary = Label.new()
	_collapse_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_collapse_summary.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_collapse_summary)

	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 10)
	var inspect_b := Button.new()
	inspect_b.text = "Осмотреть карту"
	inspect_b.pressed.connect(func(): _collapse_modal.visible = false)
	btns.add_child(inspect_b)

	var new_b := Button.new()
	new_b.text = "Новая карта"
	UITheme.style_primary_button(new_b)
	new_b.pressed.connect(func():
		_collapse_modal.visible = false
		_map_setup.open_with_params(sim.params, true)
		_map_setup.visible = true
	)
	btns.add_child(new_b)

	var menu_b := Button.new()
	menu_b.text = "В главное меню"
	menu_b.pressed.connect(func(): SessionManager.go_to_menu(get_tree()))
	btns.add_child(menu_b)
	v.add_child(btns)
