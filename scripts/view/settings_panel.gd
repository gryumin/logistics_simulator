class_name SettingsPanel
extends PanelContainer

## Reusable Settings UI panel used in both Main Menu and in-game Pause/Settings overlay.

signal closed()
signal settings_applied()

var _chk_contours: CheckBox
var _chk_clusters: CheckBox
var _chk_grid: CheckBox
var _chk_labels: CheckBox
var _chk_slopes: CheckBox
var _chk_tips: CheckBox
var _opt_speed: OptionButton
var _spin_cam: SpinBox
var _opt_win: OptionButton


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_theme_stylebox_override("panel", UITheme.make_box(Color("#0F172AF5"), UITheme.BORDER_ACCENT, 10, 1, 16, 14))
	_build()


func _build() -> void:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	add_child(vbox)

	var hdr := HBoxContainer.new()
	var title := Label.new()
	title.text = "Настройки"
	title.add_theme_font_size_override("font_size", 18)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	var close_btn := Button.new()
	close_btn.text = "Закрыть"
	close_btn.pressed.connect(func(): closed.emit())
	hdr.add_child(close_btn)
	vbox.add_child(hdr)
	vbox.add_child(HSeparator.new())

	var vis_lbl := Label.new()
	vis_lbl.text = "Отображение карты"
	vis_lbl.add_theme_color_override("font_color", UITheme.ACCENT_BLUE)
	vbox.add_child(vis_lbl)

	var grid_checks := GridContainer.new()
	grid_checks.columns = 2
	grid_checks.add_theme_constant_override("h_separation", 16)
	grid_checks.add_theme_constant_override("v_separation", 6)
	vbox.add_child(grid_checks)

	_chk_contours = CheckBox.new()
	_chk_contours.text = "Изолинии высот"
	grid_checks.add_child(_chk_contours)

	_chk_clusters = CheckBox.new()
	_chk_clusters.text = "Границы городских кластеров"
	grid_checks.add_child(_chk_clusters)

	_chk_grid = CheckBox.new()
	_chk_grid.text = "Километровая сетка (4 км)"
	grid_checks.add_child(_chk_grid)

	_chk_labels = CheckBox.new()
	_chk_labels.text = "Подписи узлов"
	grid_checks.add_child(_chk_labels)

	_chk_slopes = CheckBox.new()
	_chk_slopes.text = "Стрелки уклонов дорог"
	grid_checks.add_child(_chk_slopes)

	_chk_tips = CheckBox.new()
	_chk_tips.text = "Всплывающие подсказки"
	grid_checks.add_child(_chk_tips)

	vbox.add_child(HSeparator.new())

	var gp_lbl := Label.new()
	gp_lbl.text = "Управление и экран"
	gp_lbl.add_theme_color_override("font_color", UITheme.ACCENT_BLUE)
	vbox.add_child(gp_lbl)

	var spd_row := HBoxContainer.new()
	var sl := Label.new()
	sl.text = "Скорость запуска по умолчанию:"
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spd_row.add_child(sl)
	_opt_speed = OptionButton.new()
	for sp in [["1×", 1.0], ["2×", 2.0], ["5×", 5.0], ["15×", 15.0], ["60×", 60.0]]:
		_opt_speed.add_item(String(sp[0]))
		_opt_speed.set_item_metadata(_opt_speed.item_count - 1, float(sp[1]))
	spd_row.add_child(_opt_speed)
	vbox.add_child(spd_row)

	var cam_row := HBoxContainer.new()
	var cl := Label.new()
	cl.text = "Скорость панорамирования камеры (WASD):"
	cl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cam_row.add_child(cl)
	_spin_cam = SpinBox.new()
	_spin_cam.min_value = 200
	_spin_cam.max_value = 1200
	_spin_cam.step = 40
	cam_row.add_child(_spin_cam)
	vbox.add_child(cam_row)

	var win_row := HBoxContainer.new()
	var wl := Label.new()
	wl.text = "Режим окна:"
	wl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	win_row.add_child(wl)
	_opt_win = OptionButton.new()
	_opt_win.add_item("Оконный")
	_opt_win.add_item("Развёрнутый")
	_opt_win.add_item("Полный экран")
	win_row.add_child(_opt_win)
	vbox.add_child(win_row)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 10)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_row.add_child(spacer)

	var cancel_b := Button.new()
	cancel_b.text = "Отмена"
	cancel_b.pressed.connect(func(): closed.emit())
	btn_row.add_child(cancel_b)

	var apply_b := Button.new()
	apply_b.text = "Применить и сохранить"
	UITheme.style_primary_button(apply_b)
	apply_b.pressed.connect(_apply)
	btn_row.add_child(apply_b)
	vbox.add_child(btn_row)


func sync_from_settings() -> void:
	var s := SessionManager.get_settings()
	_chk_contours.button_pressed = s.show_contours
	_chk_clusters.button_pressed = s.show_clusters
	_chk_grid.button_pressed = s.show_grid
	_chk_labels.button_pressed = s.show_node_labels
	_chk_slopes.button_pressed = s.show_slope_hints
	_chk_tips.button_pressed = s.show_tooltips
	_spin_cam.value = s.camera_pan_speed
	_opt_win.selected = clampi(s.window_mode, 0, 2)
	for i in range(_opt_speed.item_count):
		if is_equal_approx(float(_opt_speed.get_item_metadata(i)), s.default_speed):
			_opt_speed.selected = i
			break


func _apply() -> void:
	var s := SessionManager.get_settings()
	s.show_contours = _chk_contours.button_pressed
	s.show_clusters = _chk_clusters.button_pressed
	s.show_grid = _chk_grid.button_pressed
	s.show_node_labels = _chk_labels.button_pressed
	s.show_slope_hints = _chk_slopes.button_pressed
	s.show_tooltips = _chk_tips.button_pressed
	s.camera_pan_speed = float(_spin_cam.value)
	s.window_mode = _opt_win.selected
	s.default_speed = float(_opt_speed.get_item_metadata(_opt_speed.selected))
	s.save_to_disk()
	s.apply_display()
	settings_applied.emit()
	closed.emit()
