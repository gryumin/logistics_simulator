class_name MainMenuController
extends Control

## Polished Main Menu entry screen with live cartographic backdrop,
## New Game / Map Generator, Load Save browser, Settings, and separate Verification Lab link.

var _bg_sim: SimulationController
var _bg_map: MapView

var _map_setup: MapSetupView
var _settings_panel: SettingsPanel
var _saves_modal: PanelContainer
var _saves_vbox: VBoxContainer


func _ready() -> void:
	theme = UITheme.build_theme()
	SessionManager.get_settings().apply_display()

	# Ambient background map preview
	_bg_sim = SimulationController.new()
	var bg_p := ScenarioParams.new()
	bg_p.master_seed = randi_range(1000, 999999)
	bg_p.p0_incident = 0.0
	_bg_sim.new_scenario(bg_p)
	NetworkAgent.build_network_and_routes(_bg_sim, NetworkAgent.Strategy.S1_DIRECT)
	_bg_sim.start_active_phase()
	_bg_sim.set_speed(4.0)

	_bg_map = MapView.new()
	_bg_map.modulate = Color(0.55, 0.62, 0.72, 0.78)
	add_child(_bg_map)
	_bg_map.bind_simulation(_bg_sim)
	_bg_map.camera.position = Vector2(bg_p.map_width_km * MapView.KM_TO_PX * 0.45, bg_p.map_height_km * MapView.KM_TO_PX * 0.5)
	_bg_map.camera.zoom = Vector2(1.15, 1.15)

	_build_ui()


func _process(delta: float) -> void:
	if _bg_sim != null:
		_bg_sim.advance_frame(delta)


func _build_ui() -> void:
	var ui_layer := CanvasLayer.new()
	add_child(ui_layer)

	var root := Control.new()
	root.theme = UITheme.build_theme()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui_layer.add_child(root)

	# Dark atmospheric gradient tint on left
	var tint := ColorRect.new()
	tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tint.color = Color(0.03, 0.06, 0.12, 0.58)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(tint)

	# Menu Card
	var menu_card := UITheme.make_panel(Color("#0F172AF0"), 12, 24)
	menu_card.anchor_left = 0.05
	menu_card.anchor_right = 0.40
	menu_card.anchor_top = 0.12
	menu_card.anchor_bottom = 0.88
	root.add_child(menu_card)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	menu_card.add_child(vbox)

	var title := Label.new()
	title.text = "LogisticSim"
	title.add_theme_font_size_override("font_size", 32)
	title.add_theme_color_override("font_color", Color.WHITE)
	vbox.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "Симулятор грузоперевозок"
	subtitle.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
	vbox.add_child(subtitle)

	vbox.add_child(HSeparator.new())

	var btn_new := Button.new()
	btn_new.text = "Новая партия"
	btn_new.custom_minimum_size = Vector2(0, 42)
	UITheme.style_primary_button(btn_new, Color("#0284C7"))
	btn_new.pressed.connect(func():
		_hide_modals()
		_map_setup.open_with_params(SessionManager.get_pending_params(), true)
		_map_setup.visible = true
	)
	vbox.add_child(btn_new)

	var btn_quick := Button.new()
	btn_quick.text = "Быстрый старт"
	btn_quick.custom_minimum_size = Vector2(0, 38)
	btn_quick.pressed.connect(func():
		var p := ScenarioParams.new()
		p.master_seed = randi_range(1000, 999999)
		SessionManager.start_new_game(get_tree(), p, false)
	)
	vbox.add_child(btn_quick)

	var btn_load := Button.new()
	btn_load.text = "Загрузить партию"
	btn_load.custom_minimum_size = Vector2(0, 38)
	btn_load.pressed.connect(func():
		_hide_modals()
		_refresh_saves_list()
		_saves_modal.visible = true
	)
	vbox.add_child(btn_load)

	var btn_settings := Button.new()
	btn_settings.text = "Настройки"
	btn_settings.custom_minimum_size = Vector2(0, 38)
	btn_settings.pressed.connect(func():
		_hide_modals()
		_settings_panel.sync_from_settings()
		_settings_panel.visible = true
	)
	vbox.add_child(btn_settings)

	vbox.add_child(HSeparator.new())

	var btn_lab := Button.new()
	btn_lab.text = "Лаборатория и тесты"
	btn_lab.custom_minimum_size = Vector2(0, 38)
	btn_lab.pressed.connect(func(): SessionManager.go_to_lab(get_tree()))
	vbox.add_child(btn_lab)

	var sp := Control.new()
	sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(sp)

	var btn_quit := Button.new()
	btn_quit.text = "Выход"
	btn_quit.pressed.connect(func(): get_tree().quit())
	vbox.add_child(btn_quit)

	# Modals
	_map_setup = MapSetupView.new()
	_map_setup.anchor_left = 0.08
	_map_setup.anchor_right = 0.92
	_map_setup.anchor_top = 0.08
	_map_setup.anchor_bottom = 0.92
	_map_setup.visible = false
	_map_setup.cancelled.connect(func(): _map_setup.visible = false)
	_map_setup.launch_requested.connect(func(p, use_ref): SessionManager.start_new_game(get_tree(), p, use_ref))
	root.add_child(_map_setup)

	_settings_panel = SettingsPanel.new()
	_settings_panel.anchor_left = 0.28
	_settings_panel.anchor_right = 0.72
	_settings_panel.anchor_top = 0.18
	_settings_panel.anchor_bottom = 0.82
	_settings_panel.visible = false
	_settings_panel.closed.connect(func(): _settings_panel.visible = false)
	_settings_panel.settings_applied.connect(func(): _bg_map.rebuild_terrain_texture())
	root.add_child(_settings_panel)

	_build_saves_modal(root)


func _build_saves_modal(root: Control) -> void:
	_saves_modal = UITheme.make_panel(Color("#0F172AF5"), 10, 16)
	_saves_modal.anchor_left = 0.25
	_saves_modal.anchor_right = 0.75
	_saves_modal.anchor_top = 0.16
	_saves_modal.anchor_bottom = 0.84
	_saves_modal.visible = false
	root.add_child(_saves_modal)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	_saves_modal.add_child(vbox)

	var hdr := HBoxContainer.new()
	var title := Label.new()
	title.text = "Сохранения"
	title.add_theme_font_size_override("font_size", 18)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)
	var close_b := Button.new()
	close_b.text = "Закрыть"
	close_b.pressed.connect(func(): _saves_modal.visible = false)
	hdr.add_child(close_b)
	vbox.add_child(hdr)
	vbox.add_child(HSeparator.new())

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(scroll)

	_saves_vbox = VBoxContainer.new()
	_saves_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_saves_vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(_saves_vbox)


func _refresh_saves_list() -> void:
	for c in _saves_vbox.get_children():
		c.queue_free()
	var saves := SessionManager.list_save_files()
	if saves.is_empty():
		var empty := Label.new()
		empty.text = "Нет сохранённых партий."
		empty.add_theme_color_override("font_color", UITheme.TEXT_MUTED)
		_saves_vbox.add_child(empty)
		return

	for s in saves:
		var card := UITheme.make_card()
		var hbox := HBoxContainer.new()
		card.add_child(hbox)

		var info := Label.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var step := int(s["step"])
		@warning_ignore("integer_division")
		var hrs := step / 60
		var mins := step % 60
		info.text = "%s\nШаг %d (%02d:%02d) · Зерно %d · Узлов %d · Доставлено %d" % [
			String(s["file"]), step, hrs, mins, int(s["seed"]), int(s["nodes"]), int(s["delivered"])
		]
		hbox.add_child(info)

		var load_b := Button.new()
		load_b.text = "Загрузить"
		UITheme.style_primary_button(load_b)
		var fpath := String(s["path"])
		load_b.pressed.connect(func(): SessionManager.load_saved_game(get_tree(), fpath))
		hbox.add_child(load_b)

		var del_b := Button.new()
		del_b.text = "Удалить"
		del_b.pressed.connect(func():
			DirAccess.remove_absolute(fpath)
			_refresh_saves_list()
		)
		hbox.add_child(del_b)
		_saves_vbox.add_child(card)


func _hide_modals() -> void:
	_map_setup.visible = false
	_settings_panel.visible = false
	_saves_modal.visible = false
