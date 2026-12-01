class_name AppSettings
extends RefCounted

## Persistent user preferences for visuals, overlays, camera, and gameplay defaults.

const SETTINGS_PATH := "user://settings.cfg"

var show_contours: bool = true
var show_clusters: bool = true
var show_grid: bool = true
var show_node_labels: bool = true
var show_slope_hints: bool = true
var show_tooltips: bool = true
var default_speed: float = 2.0
var camera_pan_speed: float = 520.0
var autosave_on_exit: bool = true
var window_mode: int = 0 # 0 = Windowed, 1 = Maximized, 2 = Fullscreen


func save_to_disk() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("visuals", "show_contours", show_contours)
	cfg.set_value("visuals", "show_clusters", show_clusters)
	cfg.set_value("visuals", "show_grid", show_grid)
	cfg.set_value("visuals", "show_node_labels", show_node_labels)
	cfg.set_value("visuals", "show_slope_hints", show_slope_hints)
	cfg.set_value("visuals", "show_tooltips", show_tooltips)
	cfg.set_value("gameplay", "default_speed", default_speed)
	cfg.set_value("gameplay", "camera_pan_speed", camera_pan_speed)
	cfg.set_value("gameplay", "autosave_on_exit", autosave_on_exit)
	cfg.set_value("display", "window_mode", window_mode)
	cfg.save(SETTINGS_PATH)


func load_from_disk() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	show_contours = bool(cfg.get_value("visuals", "show_contours", true))
	show_clusters = bool(cfg.get_value("visuals", "show_clusters", true))
	show_grid = bool(cfg.get_value("visuals", "show_grid", true))
	show_node_labels = bool(cfg.get_value("visuals", "show_node_labels", true))
	show_slope_hints = bool(cfg.get_value("visuals", "show_slope_hints", true))
	show_tooltips = bool(cfg.get_value("visuals", "show_tooltips", true))
	default_speed = float(cfg.get_value("gameplay", "default_speed", 2.0))
	camera_pan_speed = float(cfg.get_value("gameplay", "camera_pan_speed", 520.0))
	autosave_on_exit = bool(cfg.get_value("gameplay", "autosave_on_exit", true))
	window_mode = int(cfg.get_value("display", "window_mode", 0))


func apply_display() -> void:
	var win := Engine.get_main_loop() as SceneTree
	if win == null:
		return
	var root_win := win.root
	if root_win == null:
		return
	match window_mode:
		0:
			if root_win.mode == Window.MODE_FULLSCREEN or root_win.mode == Window.MODE_MAXIMIZED:
				root_win.mode = Window.MODE_WINDOWED
		1:
			root_win.mode = Window.MODE_MAXIMIZED
		2:
			root_win.mode = Window.MODE_FULLSCREEN
