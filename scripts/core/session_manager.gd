class_name SessionManager
extends RefCounted

## Cross-scene session state, persistent AppSettings accessor, save listing, and navigation helpers.

const SAVES_DIR := "user://saves"
const META_KEY := &"logistic_sim_session_state"


static func _state() -> Dictionary:
	if not Engine.has_meta(META_KEY):
		var s := AppSettings.new()
		s.load_from_disk()
		if not DirAccess.dir_exists_absolute(SAVES_DIR):
			DirAccess.make_dir_recursive_absolute(SAVES_DIR)
		var init_params := ScenarioParams.new()
		init_params.master_seed = randi_range(1000, 999999)
		Engine.set_meta(META_KEY, {
			"settings": s,
			"pending_params": init_params,
			"pending_use_reference": false,
			"pending_load_path": "",
			"has_explicit_params": false,
		})
	return Engine.get_meta(META_KEY) as Dictionary


static func has_explicit_params() -> bool:
	return bool(_state().get("has_explicit_params", false))


static func get_settings() -> AppSettings:
	return _state()["settings"] as AppSettings


static func get_pending_params() -> ScenarioParams:
	return _state()["pending_params"] as ScenarioParams


static func get_pending_use_reference() -> bool:
	return bool(_state()["pending_use_reference"])


static func get_pending_load_path() -> String:
	return String(_state()["pending_load_path"])


static func start_new_game(tree: SceneTree, p_params: ScenarioParams, use_reference: bool = false) -> void:
	var st := _state()
	st["pending_params"] = p_params.duplicate_params() as ScenarioParams
	st["pending_use_reference"] = use_reference
	st["pending_load_path"] = ""
	st["has_explicit_params"] = true
	tree.change_scene_to_file("res://scenes/main.tscn")


static func load_saved_game(tree: SceneTree, path: String) -> void:
	var st := _state()
	st["pending_load_path"] = path
	st["pending_use_reference"] = false
	st["has_explicit_params"] = true
	tree.change_scene_to_file("res://scenes/main.tscn")


static func go_to_menu(tree: SceneTree) -> void:
	tree.change_scene_to_file("res://scenes/menu.tscn")


static func go_to_lab(tree: SceneTree) -> void:
	tree.change_scene_to_file("res://scenes/lab.tscn")


static func list_save_files() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(SAVES_DIR):
		return out
	var dir := DirAccess.open(SAVES_DIR)
	if dir == null:
		return out
	dir.list_dir_begin()
	var fname := dir.get_next()
	while fname != "":
		if not dir.current_is_dir() and fname.ends_with(".json"):
			var full := SAVES_DIR.path_join(fname)
			out.append(_peek_save_metadata(full, fname))
		fname = dir.get_next()
	dir.list_dir_end()
	out.sort_custom(func(a, b): return int(a.get("modified", 0)) > int(b.get("modified", 0)))
	return out


static func _peek_save_metadata(full_path: String, fname: String) -> Dictionary:
	var mtime := FileAccess.get_modified_time(full_path)
	var meta := {
		"file": fname,
		"path": full_path,
		"modified": mtime,
		"step": 0,
		"seed": 0,
		"delivered": 0,
		"nodes": 0,
		"valid": false,
	}
	var f := FileAccess.open(full_path, FileAccess.READ)
	if f == null:
		return meta
	var txt := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		return meta
	var d: Dictionary = parsed
	meta["valid"] = true
	meta["step"] = int(d.get("step_count", 0))
	var p: Dictionary = d.get("params", {})
	meta["seed"] = int(p.get("master_seed", 0))
	var c: Dictionary = d.get("cargo", {})
	meta["delivered"] = int(c.get("n_delivered", 0))
	var net: Dictionary = d.get("network", {})
	meta["nodes"] = (net.get("nodes", []) as Array).size()
	return meta
