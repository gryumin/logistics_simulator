class_name MapSetupView
extends PanelContainer

## Interactive Map Generator & Scenario Configurator with live topographic + node preview.

signal launch_requested(params: ScenarioParams, use_reference: bool)
signal cancelled()

var _preset_opt: OptionButton
var _seed_spin: SpinBox
var _clusters_spin: SpinBox
var _nodes_spin: SpinBox
var _freq_spin: SpinBox
var _height_spin: SpinBox
var _budget_spin: SpinBox
var _fleet_spin: SpinBox
var _p0_spin: SpinBox
var _gamma_spin: SpinBox
var _qcrit_spin: SpinBox
var _use_ref_check: CheckBox

var _preview_tex: TextureRect
var _preview_overlay: Control
var _stats_lbl: Label

var _preview_terrain: TerrainGenerator
var _preview_clusters: Array[SimTypes.ClusterData] = []
var _preview_nodes: Array[SimTypes.NodeData] = []
var _preview_params: ScenarioParams = ScenarioParams.new()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_theme_stylebox_override("panel", UITheme.make_box(Color("#0F172AF5"), UITheme.BORDER_ACCENT, 10, 1, 16, 14))
	_build()


func open_with_params(base: ScenarioParams = null, randomize_seed: bool = true) -> void:
	_preview_params = base.duplicate_params() as ScenarioParams if base != null else ScenarioParams.new()
	if randomize_seed:
		_preview_params.master_seed = randi_range(1000, 999999)
	_sync_controls_from_params()
	_regenerate_preview()


func _build() -> void:
	var root_v := VBoxContainer.new()
	root_v.add_theme_constant_override("separation", 10)
	add_child(root_v)

	var hdr := HBoxContainer.new()
	var title := Label.new()
	title.text = "Параметры карты"
	title.add_theme_font_size_override("font_size", 18)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)
	var close_b := Button.new()
	close_b.text = "Закрыть"
	close_b.pressed.connect(func(): cancelled.emit())
	hdr.add_child(close_b)
	root_v.add_child(hdr)
	root_v.add_child(HSeparator.new())

	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", 16)
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_v.add_child(split)

	# Left column: Parameters
	var form_scroll := ScrollContainer.new()
	form_scroll.custom_minimum_size = Vector2(360, 420)
	split.add_child(form_scroll)

	var form := VBoxContainer.new()
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.add_theme_constant_override("separation", 7)
	form_scroll.add_child(form)

	var pr_row := HBoxContainer.new()
	var pr_l := Label.new()
	pr_l.text = "Пресет:"
	pr_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pr_row.add_child(pr_l)
	_preset_opt = OptionButton.new()
	_preset_opt.add_item("Сбалансированный")
	_preset_opt.add_item("Горный перевал")
	_preset_opt.add_item("Речной архипелаг")
	_preset_opt.add_item("Песочница (без лимита)")
	_preset_opt.item_selected.connect(_on_preset_selected)
	pr_row.add_child(_preset_opt)
	form.add_child(pr_row)

	var seed_row := HBoxContainer.new()
	var sl := Label.new()
	sl.text = "Зерно:"
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_row.add_child(sl)
	_seed_spin = SpinBox.new()
	_seed_spin.min_value = 1
	_seed_spin.max_value = 999999
	_seed_spin.value_changed.connect(func(_v): _on_param_changed())
	seed_row.add_child(_seed_spin)
	var rnd_b := Button.new()
	rnd_b.text = "Случ."
	rnd_b.pressed.connect(func():
		_seed_spin.value = randi_range(1000, 999999)
	)
	seed_row.add_child(rnd_b)
	form.add_child(seed_row)

	_use_ref_check = CheckBox.new()
	_use_ref_check.text = "Эталонная карта"
	_use_ref_check.toggled.connect(func(_b): _on_param_changed())
	form.add_child(_use_ref_check)

	_clusters_spin = _add_spin_row(form, "Кластеры:", 2, 8, 1)
	_nodes_spin = _add_spin_row(form, "Узлы:", 8, 32, 1)
	_freq_spin = _add_spin_row(form, "Частота рельефа:", 0.012, 0.045, 0.002)
	_height_spin = _add_spin_row(form, "Высота рельефа H (км):", 0.35, 1.20, 0.05)

	form.add_child(HSeparator.new())
	_budget_spin = _add_spin_row(form, "Лимит бюджета (0 = ∞):", 0, 500, 5)
	_fleet_spin = _add_spin_row(form, "Стартовый парк:", 2, 20, 1)
	_gamma_spin = _add_spin_row(form, "Рост спроса γ (1/ч):", 0.0, 0.10, 0.005)
	_qcrit_spin = _add_spin_row(form, "Порог коллапса Qкрит:", 15, 100, 5)

	_p0_spin = _add_spin_row(form, "Вероятность инцидента p0:", 0.0, 0.05, 0.0001)
	_p0_spin.custom_arrow_step = 0.0005

	# Right column: Live Terrain Preview
	var right_v := VBoxContainer.new()
	right_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_v.add_theme_constant_override("separation", 8)
	split.add_child(right_v)

	var prev_box := PanelContainer.new()
	prev_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	prev_box.add_theme_stylebox_override("panel", UITheme.make_box(Color("#090E1A"), UITheme.BORDER_SUBTLE, 6, 1, 4, 4))
	right_v.add_child(prev_box)

	var prev_holder := Control.new()
	prev_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prev_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	prev_box.add_child(prev_holder)

	_preview_tex = TextureRect.new()
	_preview_tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_preview_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	prev_holder.add_child(_preview_tex)

	_preview_overlay = Control.new()
	_preview_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_preview_overlay.draw.connect(_draw_preview_nodes)
	prev_holder.add_child(_preview_overlay)

	_stats_lbl = Label.new()
	_stats_lbl.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
	_stats_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right_v.add_child(_stats_lbl)

	# Bottom buttons
	var bot := HBoxContainer.new()
	bot.add_theme_constant_override("separation", 10)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bot.add_child(sp)

	var cancel_b := Button.new()
	cancel_b.text = "Назад"
	cancel_b.pressed.connect(func(): cancelled.emit())
	bot.add_child(cancel_b)

	var play_b := Button.new()
	play_b.text = "Начать партию"
	UITheme.style_primary_button(play_b, Color("#059669"))
	play_b.pressed.connect(func():
		_collect_params_from_controls()
		launch_requested.emit(_preview_params.duplicate_params(), _use_ref_check.button_pressed)
	)
	bot.add_child(play_b)
	root_v.add_child(bot)


func _add_spin_row(parent: Control, label_txt: String, min_v: float, max_v: float, step_v: float) -> SpinBox:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = label_txt
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	var sb := SpinBox.new()
	sb.min_value = min_v
	sb.max_value = max_v
	sb.step = step_v
	sb.custom_minimum_size = Vector2(96, 0)
	sb.value_changed.connect(func(_v): _on_param_changed())
	row.add_child(sb)
	parent.add_child(row)
	return sb


func _on_preset_selected(idx: int) -> void:
	match idx:
		0: # Balanced
			_preview_params = ScenarioParams.new()
			_use_ref_check.button_pressed = false
		1: # Mountain pass
			_preview_params = ScenarioParams.new()
			_preview_params.height_scale_km = 0.90
			_preview_params.noise_frequency = 0.024
			_preview_params.budget_limit_km = 115.0
			_use_ref_check.button_pressed = false
		2: # Archipelago
			_preview_params = ScenarioParams.new()
			_preview_params.noise_frequency = 0.028
			_preview_params.noise_amplitude = 2.55
			_preview_params.budget_limit_km = 125.0
			_use_ref_check.button_pressed = false
		3: # Sandbox
			_preview_params = ScenarioParams.new()
			_preview_params.budget_limit_km = 0.0
			_preview_params.starting_fleet = 10
			_preview_params.p0_incident = 0.0
			_use_ref_check.button_pressed = false
	_preview_params.master_seed = int(_seed_spin.value)
	_sync_controls_from_params()
	_regenerate_preview()


func _sync_controls_from_params() -> void:
	_seed_spin.set_value_no_signal(_preview_params.master_seed)
	_clusters_spin.set_value_no_signal(_preview_params.cluster_count)
	_nodes_spin.set_value_no_signal(_preview_params.target_node_count)
	_freq_spin.set_value_no_signal(_preview_params.noise_frequency)
	_height_spin.set_value_no_signal(_preview_params.height_scale_km)
	_budget_spin.set_value_no_signal(_preview_params.budget_limit_km)
	_fleet_spin.set_value_no_signal(_preview_params.starting_fleet)
	_gamma_spin.set_value_no_signal(_preview_params.demand_gamma)
	_qcrit_spin.set_value_no_signal(_preview_params.q_crit)
	_p0_spin.set_value_no_signal(_preview_params.p0_incident)


func _collect_params_from_controls() -> void:
	_preview_params.master_seed = int(_seed_spin.value)
	_preview_params.cluster_count = int(_clusters_spin.value)
	_preview_params.target_node_count = int(_nodes_spin.value)
	_preview_params.noise_frequency = float(_freq_spin.value)
	_preview_params.height_scale_km = float(_height_spin.value)
	_preview_params.budget_limit_km = float(_budget_spin.value)
	_preview_params.starting_fleet = int(_fleet_spin.value)
	_preview_params.demand_gamma = float(_gamma_spin.value)
	_preview_params.q_crit = int(_qcrit_spin.value)
	_preview_params.p0_incident = float(_p0_spin.value)


func _on_param_changed() -> void:
	_collect_params_from_controls()
	_regenerate_preview()


func _regenerate_preview() -> void:
	var t_rng := RandomNumberGenerator.new()
	t_rng.seed = SimulationController._mix_seed(_preview_params.master_seed, 1)
	var n_rng := RandomNumberGenerator.new()
	n_rng.seed = SimulationController._mix_seed(_preview_params.master_seed, 2)
	var a_rng := RandomNumberGenerator.new()
	a_rng.seed = SimulationController._mix_seed(_preview_params.master_seed, 3)

	_preview_terrain = TerrainGenerator.new()
	if _use_ref_check.button_pressed:
		_preview_terrain.build_reference_terrain(_preview_params)
		_preview_terrain.actual_seed = _preview_params.master_seed
	else:
		_preview_terrain.generate(_preview_params, t_rng)

	var gen := NodeGenerator.generate_network_nodes(_preview_terrain, _preview_params, n_rng, a_rng)
	_preview_clusters = gen["clusters"]
	_preview_nodes = gen["nodes"]

	# Build compact thumbnail texture
	var w := _preview_terrain.grid_w * 2
	var h := _preview_terrain.grid_h * 2
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var w_cnt := 0; var p_cnt := 0; var hi_cnt := 0; var m_cnt := 0
	for py in range(h):
		var ky := (float(py) + 0.5) * 0.5 * _preview_terrain.cell_size_km
		for px in range(w):
			var kx := (float(px) + 0.5) * 0.5 * _preview_terrain.cell_size_km
			var hv := _preview_terrain.sample_height(Vector2(kx, ky))
			var c := MapView._terrain_color(hv)
			if hv >= TerrainGenerator.WATER_MAX and fmod(hv, 0.08) < 0.005:
				c = c.darkened(0.14)
			img.set_pixel(px, py, c)
	for cls in _preview_terrain.cell_classes:
		match cls:
			SimTypes.TerrainClass.WATER: w_cnt += 1
			SimTypes.TerrainClass.PLAINS: p_cnt += 1
			SimTypes.TerrainClass.HILLS: hi_cnt += 1
			SimTypes.TerrainClass.MOUNTAINS: m_cnt += 1

	var total := maxi(1, _preview_terrain.cell_classes.size())
	_preview_tex.texture = ImageTexture.create_from_image(img)
	_stats_lbl.text = "Зерно: %d %s | Кластеров: %d | Узлов: %d | Вода %.0f%% · Равнина %.0f%% · Холмы %.0f%% · Горы %.0f%%" % [
		_preview_terrain.actual_seed,
		"(эталон)" if _preview_terrain.used_fallback or _use_ref_check.button_pressed else "",
		_preview_clusters.size(),
		_preview_nodes.size(),
		w_cnt * 100.0 / float(total),
		p_cnt * 100.0 / float(total),
		hi_cnt * 100.0 / float(total),
		m_cnt * 100.0 / float(total),
	]
	_preview_overlay.queue_redraw()


func _draw_preview_nodes() -> void:
	if _preview_terrain == null or _preview_tex.texture == null:
		return
	var sz := _preview_overlay.size
	var tex_w := float(_preview_tex.texture.get_width())
	var tex_h := float(_preview_tex.texture.get_height())
	var sc := minf(sz.x / tex_w, sz.y / tex_h)
	var draw_w := tex_w * sc
	var draw_h := tex_h * sc
	var off := (sz - Vector2(draw_w, draw_h)) * 0.5

	for cl in _preview_clusters:
		var cp := off + Vector2(cl.center_km.x / _preview_terrain.map_width_km * draw_w, cl.center_km.y / _preview_terrain.map_height_km * draw_h)
		var rp := (cl.radius_km * 1.35 / _preview_terrain.map_width_km) * draw_w
		_preview_overlay.draw_arc(cp, rp, 0.0, TAU, 36, Color(1.0, 0.92, 0.55, 0.55), 1.4)

	for n in _preview_nodes:
		var np := off + Vector2(n.pos_km.x / _preview_terrain.map_width_km * draw_w, n.pos_km.y / _preview_terrain.map_height_km * draw_h)
		if n.is_active:
			_preview_overlay.draw_circle(np, 5.2, Color("#0F172A"))
			_preview_overlay.draw_circle(np, 3.8, Color.WHITE)
		else:
			_preview_overlay.draw_circle(np, 3.4, Color("#64748B"))
