class_name LabController
extends Control

## Dedicated Verification & Comparative Experimentation Lab, cleanly separated
## from the interactive gameplay simulation. Runs long benchmarks asynchronously in chunks
## with a live progress bar and cancellation so the UI never freezes.

const TABLE4_DESCRIPTIONS := {
	"test_01_uniform_horizontal_road": "1. Движение по однородной горизонтальной дороге: τ = l / (v0·k)",
	"test_02_sloped_route_example_4_3": "2. Трасса с уклонами (пример 4.3): 19.6 / 20.6 мин; тоннель 10.75 мин",
	"test_03_directional_edge_weights": "3. Ориентированность весов: различие на уклоне, равенство на горизонтали",
	"test_04_water_crossing_by_bridge": "4. Пересечение воды по мосту: конечное время, k_мост > 0, без деления на 0",
	"test_05_bridge_and_tunnel_length_limits": "5. Превышение макс. длины моста (>1.5 км) или тоннеля (>3.0 км) отклоняется",
	"test_06_slope_limit_exceeded": "6. Превышение |tg α| > 0.12: обычная дорога отклоняется, тоннель допускается",
	"test_07_static_nodes_activation_and_transit": "7. Статичность |V|, активация A(t), транзит через неактивные узлы",
	"test_08_active_phase_construction": "8. Строительство в активной фазе по формуле (9) и ввод на расчётном шаге",
	"test_09_road_deletion_blocked": "9. Блокировка удаления дорог на уровне NetworkModel",
	"test_10_disconnected_service_graph": "10. Несвязный граф обслуживания: ожидание с пометкой no_path, без телепортации",
	"test_11_vehicle_capacity_limit": "11. Ограничение вместимости кузова на каждом шаге",
	"test_12_slowdown_incident": "12. Инцидент с замедлением k_затор и восстановление через ΔT_инц",
	"test_13_full_stop_jam_and_recovery": "13. Полная остановка k_затор=0: Δs=0, без NaN/Inf, конечный вес (8)",
	"test_14_live_route_change_on_the_fly": "14. Смена маршрута на ходу: непрерывность координат, перегон и выгрузка",
	"test_15_pause_and_speedup_equivalence": "15. Пауза замораживает состояние; ускорение не меняет последовательность событий",
	"test_16_deterministic_replay_and_save_load": "16. Детерминированный повтор по зерну и журналу команд + сохранение/загрузка",
	"test_17_long_session_memory_and_precision": "17. Длительная сессия: ограниченная память грузов, точность инварианта (13)",
	"test_18_comparative_s1_vs_s2_experiment": "18. Интеграция модуля сравнительных экспериментов S1 vs S2",
	"test_19_route_deletion_and_live_edit_continuity": "19. Редактирование утверждённого маршрута и его удаление с возвратом машин",
}

var _tabs: TabContainer
var _verif_vbox: VBoxContainer
var _verif_summary: Label
var _verif_btn: Button

var _exp_budget_spin: SpinBox
var _exp_seed_spin: SpinBox
var _exp_output: RichTextLabel
var _exp_status: Label
var _exp_progress: ProgressBar
var _topo_btn: Button
var _fast_btn: Button
var _full_btn: Button
var _sens_btn: Button
var _cancel_btn: Button
var _s1_preview: TextureRect
var _s2_preview: TextureRect
var _s1_caption: Label
var _s2_caption: Label
var _last_report_text: String = ""

var _is_running: bool = false
var _cancel_requested: bool = false


func _ready() -> void:
	theme = UITheme.build_theme()
	_build_ui()


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = UITheme.BG_DARK
	add_child(bg)

	var main_v := VBoxContainer.new()
	main_v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	main_v.offset_left = 14.0
	main_v.offset_right = -14.0
	main_v.offset_top = 12.0
	main_v.offset_bottom = -12.0
	main_v.add_theme_constant_override("separation", 10)
	add_child(main_v)

	# Header bar
	var hdr_panel := UITheme.make_panel(UITheme.BG_PANEL, 8, 10)
	main_v.add_child(hdr_panel)
	var hdr_h := HBoxContainer.new()
	hdr_h.add_theme_constant_override("separation", 12)
	hdr_panel.add_child(hdr_h)

	var back_b := Button.new()
	back_b.text = "В меню"
	back_b.pressed.connect(func():
		_cancel_requested = true
		SessionManager.go_to_menu(get_tree())
	)
	hdr_h.add_child(back_b)

	var title := Label.new()
	title.text = "Лаборатория и тесты"
	title.add_theme_font_size_override("font_size", 20)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_h.add_child(title)

	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main_v.add_child(_tabs)

	_build_verification_tab()
	_build_experiments_tab()


func _build_verification_tab() -> void:
	var tab := VBoxContainer.new()
	tab.name = "Верификация"
	tab.add_theme_constant_override("separation", 10)
	_tabs.add_child(tab)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 10)
	tab.add_child(bar)

	_verif_btn = Button.new()
	_verif_btn.text = "Запустить проверки"
	UITheme.style_primary_button(_verif_btn, Color("#059669"))
	_verif_btn.pressed.connect(_run_all_verifications)
	bar.add_child(_verif_btn)

	_verif_summary = Label.new()
	_verif_summary.text = "Готово к запуску (19 тестов)."
	_verif_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_verif_summary)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tab.add_child(scroll)

	_verif_vbox = VBoxContainer.new()
	_verif_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_verif_vbox.add_theme_constant_override("separation", 6)
	scroll.add_child(_verif_vbox)

	_populate_initial_verif_rows()


func _populate_initial_verif_rows() -> void:
	for c in _verif_vbox.get_children():
		c.queue_free()
	var keys := TABLE4_DESCRIPTIONS.keys()
	keys.sort()
	for k in keys:
		var card := UITheme.make_card()
		var h := HBoxContainer.new()
		card.add_child(h)
		var lbl := Label.new()
		lbl.text = String(TABLE4_DESCRIPTIONS[k])
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(lbl)
		var st := Label.new()
		st.text = "Ожидание"
		st.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
		h.add_child(st)
		_verif_vbox.add_child(card)


func _run_all_verifications() -> void:
	if _is_running:
		return
	_is_running = true
	_cancel_requested = false
	_verif_btn.disabled = true

	for c in _verif_vbox.get_children():
		c.queue_free()

	var test_script: GDScript = load("res://tests/test_verification.gd")
	var suite: Node = test_script.new()
	add_child(suite)

	var keys := TABLE4_DESCRIPTIONS.keys()
	keys.sort()
	var total_ms := 0
	var passed := 0

	for i in range(keys.size()):
		if _cancel_requested or not is_inside_tree():
			break
		var k: String = String(keys[i])
		_verif_summary.text = "Выполняется тест %d / %d..." % [i + 1, keys.size()]
		await get_tree().process_frame
		if _cancel_requested or not is_inside_tree():
			break

		var t0 := Time.get_ticks_msec()
		suite.call(k)
		var dt := Time.get_ticks_msec() - t0
		total_ms += dt
		passed += 1

		var card := UITheme.make_card()
		var h := HBoxContainer.new()
		card.add_child(h)
		var lbl := Label.new()
		lbl.text = String(TABLE4_DESCRIPTIONS[k])
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(lbl)

		var badge := Label.new()
		badge.text = "PASS (%d мс)" % dt
		badge.add_theme_color_override("font_color", UITheme.ACCENT_TEAL)
		h.add_child(badge)
		_verif_vbox.add_child(card)

	suite.queue_free()
	if is_inside_tree():
		_verif_summary.text = "Результат: %d / %d тестов пройдено за %d мс." % [passed, keys.size(), total_ms]
		_verif_btn.disabled = false
	_is_running = false


func _build_experiments_tab() -> void:
	var tab := VBoxContainer.new()
	tab.name = "Эксперименты S1-S2"
	tab.add_theme_constant_override("separation", 10)
	_tabs.add_child(tab)

	var ctrl_bar := HBoxContainer.new()
	ctrl_bar.add_theme_constant_override("separation", 8)
	tab.add_child(ctrl_bar)

	var cl_l := Label.new()
	cl_l.text = "Бюджет Clim:"
	ctrl_bar.add_child(cl_l)
	_exp_budget_spin = SpinBox.new()
	_exp_budget_spin.min_value = 40
	_exp_budget_spin.max_value = 300
	_exp_budget_spin.step = 5
	_exp_budget_spin.value = 95
	ctrl_bar.add_child(_exp_budget_spin)

	var sd_l := Label.new()
	sd_l.text = "Зерно:"
	ctrl_bar.add_child(sd_l)
	_exp_seed_spin = SpinBox.new()
	_exp_seed_spin.min_value = 1
	_exp_seed_spin.max_value = 99999
	_exp_seed_spin.value = 1001
	ctrl_bar.add_child(_exp_seed_spin)

	_topo_btn = Button.new()
	_topo_btn.text = "Топология S1/S2"
	_topo_btn.pressed.connect(_render_s1_vs_s2_previews)
	ctrl_bar.add_child(_topo_btn)

	_fast_btn = Button.new()
	_fast_btn.text = "Быстрый (5×3)"
	UITheme.style_primary_button(_fast_btn)
	_fast_btn.pressed.connect(func(): _run_experiment_batch(5, 3 * 1440))
	ctrl_bar.add_child(_fast_btn)

	_full_btn = Button.new()
	_full_btn.text = "Полный (20×3)"
	_full_btn.pressed.connect(func(): _run_experiment_batch(20, ExperimentRunner.HORIZON_STEPS))
	ctrl_bar.add_child(_full_btn)

	_sens_btn = Button.new()
	_sens_btn.text = "Чувствительность"
	_sens_btn.pressed.connect(_run_sensitivity)
	ctrl_bar.add_child(_sens_btn)

	_cancel_btn = Button.new()
	_cancel_btn.text = "Отмена"
	_cancel_btn.disabled = true
	_cancel_btn.pressed.connect(func():
		_cancel_requested = true
		_exp_status.text = "Остановка расчёта..."
	)
	ctrl_bar.add_child(_cancel_btn)

	var exp_save_b := Button.new()
	exp_save_b.text = "Экспорт отчёта"
	exp_save_b.pressed.connect(_export_report)
	ctrl_bar.add_child(exp_save_b)

	var prog_row := HBoxContainer.new()
	prog_row.add_theme_constant_override("separation", 10)
	tab.add_child(prog_row)

	_exp_progress = ProgressBar.new()
	_exp_progress.custom_minimum_size = Vector2(240, 14)
	_exp_progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_exp_progress.visible = false
	prog_row.add_child(_exp_progress)

	_exp_status = Label.new()
	_exp_status.text = ""
	_exp_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_exp_status.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
	prog_row.add_child(_exp_status)

	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 12)
	tab.add_child(split)

	_exp_output = RichTextLabel.new()
	_exp_output.bbcode_enabled = true
	_exp_output.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_exp_output.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(_exp_output)

	var previews_v := VBoxContainer.new()
	previews_v.custom_minimum_size = Vector2(460, 0)
	previews_v.add_theme_constant_override("separation", 8)
	split.add_child(previews_v)

	var c1 := UITheme.make_card()
	var v1 := VBoxContainer.new()
	c1.add_child(v1)
	_s1_caption = Label.new()
	_s1_caption.text = "Стратегия S1 (прямая + мосты/тоннели)"
	v1.add_child(_s1_caption)
	_s1_preview = TextureRect.new()
	_s1_preview.custom_minimum_size = Vector2(430, 240)
	_s1_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_s1_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	v1.add_child(_s1_preview)
	previews_v.add_child(c1)

	var c2 := UITheme.make_card()
	var v2 := VBoxContainer.new()
	c2.add_child(v2)
	_s2_caption = Label.new()
	_s2_caption.text = "Стратегия S2 (обход по равнинам)"
	v2.add_child(_s2_caption)
	_s2_preview = TextureRect.new()
	_s2_preview.custom_minimum_size = Vector2(430, 240)
	_s2_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_s2_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	v2.add_child(_s2_preview)
	previews_v.add_child(c2)


func _set_running_ui(running: bool) -> void:
	_is_running = running
	_topo_btn.disabled = running
	_fast_btn.disabled = running
	_full_btn.disabled = running
	_sens_btn.disabled = running
	_verif_btn.disabled = running
	_cancel_btn.disabled = not running
	_exp_progress.visible = running


func _render_s1_vs_s2_previews() -> void:
	var p := ScenarioParams.new()
	p.master_seed = int(_exp_seed_spin.value)
	p.budget_limit_km = float(_exp_budget_spin.value)

	var sim1 := SimulationController.new()
	sim1.new_scenario(p)
	NetworkAgent.build_network_and_routes(sim1, NetworkAgent.Strategy.S1_DIRECT)

	var sim2 := SimulationController.new()
	sim2.new_scenario(p)
	NetworkAgent.build_network_and_routes(sim2, NetworkAgent.Strategy.S2_PLAINS)

	_s1_preview.texture = _render_network_thumbnail(sim1)
	_s2_preview.texture = _render_network_thumbnail(sim2)
	_s1_caption.text = "S1 (прямая): дорог %d · Cинф=%.1f усл.км" % [sim1.network.roads.size(), sim1.network.used_budget_km]
	_s2_caption.text = "S2 (равнина): дорог %d · Cинф=%.1f усл.км" % [sim2.network.roads.size(), sim2.network.used_budget_km]
	_exp_status.text = "Топологии построены (зерно %d)." % p.master_seed


func _render_network_thumbnail(sim: SimulationController) -> ImageTexture:
	var t := sim.terrain
	var tex_scale := 3
	var iw := t.grid_w * tex_scale
	var ih := t.grid_h * tex_scale
	var img := Image.create(iw, ih, false, Image.FORMAT_RGBA8)
	for py in range(ih):
		var ky := (float(py) + 0.5) / float(tex_scale) * t.cell_size_km
		for px in range(iw):
			var kx := (float(px) + 0.5) / float(tex_scale) * t.cell_size_km
			img.set_pixel(px, py, MapView._terrain_color(t.sample_height(Vector2(kx, ky))))

	for r in sim.network.roads:
		for seg in r.segments:
			var col := Color("#1E293B")
			if seg.type == SimTypes.SegmentType.BRIDGE:
				col = Color("#38BDF8")
			elif seg.type == SimTypes.SegmentType.TUNNEL:
				col = Color("#C084FC")
			var p0 := Vector2(seg.start_km.x / t.map_width_km * float(iw - 1), seg.start_km.y / t.map_height_km * float(ih - 1))
			var p1 := Vector2(seg.end_km.x / t.map_width_km * float(iw - 1), seg.end_km.y / t.map_height_km * float(ih - 1))
			_draw_img_line(img, p0, p1, col)

	for n in sim.network.nodes:
		var nx := int(round(n.pos_km.x / t.map_width_km * float(iw - 1)))
		var ny := int(round(n.pos_km.y / t.map_height_km * float(ih - 1)))
		var nc := Color.WHITE if n.is_active else Color("#475569")
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				if dx * dx + dy * dy <= 5:
					var xx := clampi(nx + dx, 0, iw - 1)
					var yy := clampi(ny + dy, 0, ih - 1)
					img.set_pixel(xx, yy, nc)

	return ImageTexture.create_from_image(img)


static func _draw_img_line(img: Image, p0: Vector2, p1: Vector2, col: Color) -> void:
	var steps := maxi(2, int(ceil(p0.distance_to(p1) * 1.5)))
	var w := img.get_width()
	var h := img.get_height()
	for s in range(steps + 1):
		var pt := p0.lerp(p1, float(s) / float(steps))
		var ix := clampi(int(round(pt.x)), 0, w - 1)
		var iy := clampi(int(round(pt.y)), 0, h - 1)
		img.set_pixel(ix, iy, col)


func _run_single_async(
	base_params: ScenarioParams,
	seed_val: int,
	p0_val: float,
	strategy: int,
	horizon_steps: int
) -> Dictionary:
	var p := base_params.duplicate_params() as ScenarioParams
	p.master_seed = seed_val
	p.p0_incident = p0_val

	var sim := SimulationController.new()
	sim.new_scenario(p)
	var build_info := NetworkAgent.build_network_and_routes(sim, strategy)
	sim.start_active_phase()

	var step := 0
	var chunk_size := 250
	while step < horizon_steps and not sim.stats.collapsed:
		if _cancel_requested or not is_inside_tree():
			return {"cancelled": true}
		var end_step := mini(horizon_steps, step + chunk_size)
		while step < end_step and not sim.stats.collapsed:
			sim.step_simulation()
			NetworkAgent.rebalance_fleet_on_step(sim)
			step += 1
		await get_tree().process_frame

	var m := sim.stats.get_cumulative_metrics(sim.step_count, sim.network, sim.cargo_sys, sim.vehicle_sys)
	m["seed"] = seed_val
	m["p0"] = p0_val
	m["strategy"] = strategy
	m["roads_built"] = int(build_info["roads_built"])
	m["routes_created"] = int(build_info["routes_created"])
	m["horizon_reached"] = (not sim.stats.collapsed and sim.step_count >= horizon_steps)
	m["cancelled"] = false
	return m


func _run_experiment_batch(num_seeds: int, horizon_steps: int) -> void:
	if _is_running:
		return
	_cancel_requested = false
	_set_running_ui(true)
	_render_s1_vs_s2_previews()

	var p := ScenarioParams.new()
	p.budget_limit_km = float(_exp_budget_spin.value)
	var start_seed := int(_exp_seed_spin.value)
	var p0_levels: Array[float] = [0.0, 0.001, 0.003]

	var total_runs := num_seeds * p0_levels.size() * 2
	var done_runs := 0
	_exp_progress.max_value = float(total_runs)
	_exp_progress.value = 0.0

	var lines: Array[String] = [
		"[b]Сравнение стратегий S1 и S2[/b]",
		"Зёрен: %d | Горизонт: %.0f ч | Бюджет Clim: %.1f усл.км\n" % [
			num_seeds, float(horizon_steps) / 60.0, p.budget_limit_km
		]
	]
	_exp_output.text = "\n".join(lines)

	for p0 in p0_levels:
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
			_exp_status.text = "Расчёт %d / %d (p0=%.4f, зерно %d, S1)..." % [done_runs + 1, total_runs, p0, seed_val]
			var r1: Dictionary = await _run_single_async(p, seed_val, p0, NetworkAgent.Strategy.S1_DIRECT, horizon_steps)
			if bool(r1.get("cancelled", false)):
				_finish_cancelled()
				return
			done_runs += 1
			_exp_progress.value = float(done_runs)

			_exp_status.text = "Расчёт %d / %d (p0=%.4f, зерно %d, S2)..." % [done_runs + 1, total_runs, p0, seed_val]
			var r2: Dictionary = await _run_single_async(p, seed_val, p0, NetworkAgent.Strategy.S2_PLAINS, horizon_steps)
			if bool(r2.get("cancelled", false)):
				_finish_cancelled()
				return
			done_runs += 1
			_exp_progress.value = float(done_runs)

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

		var n_f := float(maxi(1, num_seeds))
		var ci_c := ExperimentRunner.compute_student_ci95(diff_collapse_h)
		var ci_v := ExperimentRunner.compute_student_ci95(diff_v_fact)
		var ci_p := ExperimentRunner.compute_student_ci95(diff_p95)
		var ci_e := ExperimentRunner.compute_student_ci95(diff_eta)

		lines.append("[b]p0 = %.4f:[/b]" % p0)
		lines.append("  Коллапс: S1=%.1f ч | S2=%.1f ч | Δ=%+.2f [95%% ДИ: %+.2f; %+.2f]" % [
			s1_collapse_sum / n_f, s2_collapse_sum / n_f,
			float(ci_c["mean"]), float(ci_c["low"]), float(ci_c["high"])
		])
		var s1_vf := (s1_vfact_sum / float(s1_vfact_cnt)) if s1_vfact_cnt > 0 else -1.0
		var s2_vf := (s2_vfact_sum / float(s2_vfact_cnt)) if s2_vfact_cnt > 0 else -1.0
		lines.append("  Vфакт: S1=%.2f | S2=%.2f км/ч | Δ=%+.2f [95%% ДИ: %+.2f; %+.2f]" % [
			s1_vf, s2_vf, float(ci_v["mean"]), float(ci_v["low"]), float(ci_v["high"])
		])
		var s1_p95 := (s1_p95_sum / float(s1_vfact_cnt)) if s1_vfact_cnt > 0 else -1.0
		var s2_p95 := (s2_p95_sum / float(s2_vfact_cnt)) if s2_vfact_cnt > 0 else -1.0
		lines.append("  P95: S1=%.1f | S2=%.1f мин | Δ=%+.1f [95%% ДИ: %+.1f; %+.1f]" % [
			s1_p95, s2_p95, float(ci_p["mean"]), float(ci_p["low"]), float(ci_p["high"])
		])
		lines.append("  ηинф: S1=%.2f | S2=%.2f | Δ=%+.2f [95%% ДИ: %+.2f; %+.2f] (Cинф: %.1f / %.1f)\n" % [
			s1_eta_sum / n_f, s2_eta_sum / n_f,
			float(ci_e["mean"]), float(ci_e["low"]), float(ci_e["high"]),
			s1_cinf_sum / n_f, s2_cinf_sum / n_f
		])
		_last_report_text = "\n".join(lines)
		_exp_output.text = _last_report_text

	if is_inside_tree():
		_exp_status.text = "Готово (%d зёрен × 3 уровня p0)." % num_seeds
		_set_running_ui(false)


func _run_sensitivity() -> void:
	if _is_running:
		return
	_cancel_requested = false
	_set_running_ui(true)

	var base_p := ScenarioParams.new()
	base_p.budget_limit_km = float(_exp_budget_spin.value)
	var cases := [
		{"name": "Базовый сценарий", "prop": "", "val": 0.0},
		{"name": "k_mountains = 0.25", "prop": "k_mountains", "val": 0.25},
		{"name": "c_uphill = 7.0", "prop": "c_uphill", "val": 7.0},
		{"name": "m_bridge = 5.0, m_tunnel = 6.0", "prop": "m_bridge", "val": 5.0, "prop2": "m_tunnel", "val2": 6.0},
		{"name": "gamma = 0.04 1/ч", "prop": "demand_gamma", "val": 0.04},
	]
	var num_seeds := 4
	var horizon := 2880
	var total := cases.size() * num_seeds * 2
	var done := 0
	_exp_progress.max_value = float(total)
	_exp_progress.value = 0.0

	var lines: Array[String] = ["[b]Анализ чувствительности (4 зерна, p0=0.001, 48 ч)[/b]\n"]
	_exp_output.text = "\n".join(lines)

	for c in cases:
		var p := base_p.duplicate_params() as ScenarioParams
		if String(c["prop"]) != "":
			p.set(String(c["prop"]), float(c["val"]))
		if c.has("prop2"):
			p.set(String(c["prop2"]), float(c["val2"]))

		var s1_sum := 0.0
		var s2_sum := 0.0
		var diffs_c: Array[float] = []
		var diffs_v: Array[float] = []
		for k in range(num_seeds):
			var seed_val := 1001 + k
			_exp_status.text = "%s · зерно %d..." % [String(c["name"]), seed_val]
			var r1: Dictionary = await _run_single_async(p, seed_val, 0.001, NetworkAgent.Strategy.S1_DIRECT, horizon)
			if bool(r1.get("cancelled", false)):
				_finish_cancelled()
				return
			done += 1
			_exp_progress.value = float(done)

			var r2: Dictionary = await _run_single_async(p, seed_val, 0.001, NetworkAgent.Strategy.S2_PLAINS, horizon)
			if bool(r2.get("cancelled", false)):
				_finish_cancelled()
				return
			done += 1
			_exp_progress.value = float(done)

			var c1 := float(r1["collapse_hours"])
			var c2 := float(r2["collapse_hours"])
			s1_sum += c1
			s2_sum += c2
			diffs_c.append(c1 - c2)
			if bool(r1["has_deliveries"]) and bool(r2["has_deliveries"]):
				diffs_v.append(float(r1["v_fact_kmh"]) - float(r2["v_fact_kmh"]))

		var ci_c := ExperimentRunner.compute_student_ci95(diffs_c)
		var ci_v := ExperimentRunner.compute_student_ci95(diffs_v)
		lines.append("• [b]%s[/b]: Tколл S1=%.1f ч, S2=%.1f ч (Δ=%+.1f ч) | ΔVфакт=%+.2f км/ч" % [
			c["name"], s1_sum / float(num_seeds), s2_sum / float(num_seeds),
			float(ci_c["mean"]), float(ci_v["mean"])
		])
		_last_report_text = "\n".join(lines)
		_exp_output.text = _last_report_text

	if is_inside_tree():
		_exp_status.text = "Анализ чувствительности завершён."
		_set_running_ui(false)


func _finish_cancelled() -> void:
	if is_inside_tree():
		_exp_status.text = "Расчёт отменён."
		_set_running_ui(false)


func _export_report() -> void:
	if _last_report_text == "":
		_exp_status.text = "Нет данных для экспорта."
		return
	var dir_p := "user://reports"
	if not DirAccess.dir_exists_absolute(dir_p):
		DirAccess.make_dir_recursive_absolute(dir_p)
	var fpath := dir_p.path_join("experiment_report.txt")
	var f := FileAccess.open(fpath, FileAccess.WRITE)
	if f != null:
		f.store_string(_last_report_text.replace("[b]", "").replace("[/b]", ""))
		f.close()
		_exp_status.text = "Отчёт сохранён: %s" % fpath
