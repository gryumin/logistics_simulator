class_name TerrainGenerator
extends RefCounted

## Generates FBM Perlin heightmap, classifies terrain, checks bridge-connected land suitability,
## and provides bilinear elevation sampling and reference fallback terrain.

const WATER_MAX := 0.30
const PLAINS_MAX := 0.55
const HILLS_MAX := 0.70

var params: ScenarioParams
var grid_w: int = 128
var grid_h: int = 80
var cell_size_km: float = 0.25
var map_width_km: float = 32.0
var map_height_km: float = 20.0

# Vertex heights: size (grid_w + 1) * (grid_h + 1)
var vertex_heights: PackedFloat32Array = PackedFloat32Array()
# Cell classes: size grid_w * grid_h (TerrainClass)
var cell_classes: PackedInt32Array = PackedInt32Array()
# Valid buildable mask: size grid_w * grid_h (1 = valid land in reachable components, 0 = invalid/water)
var valid_cells: PackedByteArray = PackedByteArray()
# Land component ID per cell (-1 for water)
var component_ids: PackedInt32Array = PackedInt32Array()

var actual_seed: int = 0
var used_fallback: bool = false
var valid_land_count: int = 0
var plains_valid_count: int = 0


func generate(p_params: ScenarioParams, terrain_rng: RandomNumberGenerator) -> void:
	params = p_params
	cell_size_km = params.cell_size_km
	grid_w = maxi(8, int(round(params.map_width_km / cell_size_km)))
	grid_h = maxi(8, int(round(params.map_height_km / cell_size_km)))
	map_width_km = float(grid_w) * cell_size_km
	map_height_km = float(grid_h) * cell_size_km
	used_fallback = false

	var attempt := 0
	var max_attempts := maxi(1, params.max_map_attempts)
	while attempt < max_attempts:
		var cand_seed := params.master_seed if attempt == 0 else terrain_rng.randi()
		_generate_noise_grid(cand_seed)
		_evaluate_suitability()
		if _is_map_suitable():
			actual_seed = cand_seed
			return
		attempt += 1

	# All attempts exhausted -> deterministic analytical reference terrain
	actual_seed = params.master_seed
	used_fallback = true
	build_reference_terrain(params)


func build_reference_terrain(p_params: ScenarioParams) -> void:
	params = p_params
	cell_size_km = params.cell_size_km
	grid_w = maxi(8, int(round(params.map_width_km / cell_size_km)))
	grid_h = maxi(8, int(round(params.map_height_km / cell_size_km)))
	map_width_km = float(grid_w) * cell_size_km
	map_height_km = float(grid_h) * cell_size_km

	var vw := grid_w + 1
	var vh := grid_h + 1
	vertex_heights.resize(vw * vh)

	# Structured map: gentle plains/hills with a river strait (~1.0 km wide) and a central mountain ridge (~2.2 km wide)
	for y in range(vh):
		var py := float(y) * cell_size_km
		for x in range(vw):
			var px := float(x) * cell_size_km
			var base_h := 0.42 + 0.05 * sin(px * 0.22) * cos(py * 0.28)
			# Winding river running vertically around x ~ 10.5 km (width ~ 1.0 km -> bridgeable)
			var river_x := 10.5 + 1.4 * sin(py * 0.32)
			var dist_river := absf(px - river_x)
			if dist_river < 1.1:
				var river_depth := (1.0 - dist_river / 1.1) * 0.28
				base_h -= river_depth
			# Central mountain ridge around x ~ 20.5 km, spanning y in [3.5, 16.5] (leaves north & south plain detours!)
			var ridge_x := 20.5 + 0.8 * cos(py * 0.25)
			var dist_ridge := absf(px - ridge_x)
			var y_mask := 1.0 - clampf((absf(py - map_height_km * 0.5) - 5.0) / 3.0, 0.0, 1.0)
			if dist_ridge < 2.1 and y_mask > 0.0:
				var ridge_h := pow(1.0 - dist_ridge / 2.1, 1.35) * 0.44 * y_mask
				base_h += ridge_h
			# Secondary hills around x ~ 26, y ~ 5
			var dist_hill := Vector2(px - 26.5, py - 5.5).length()
			if dist_hill < 4.0:
				base_h += (1.0 - dist_hill / 4.0) * 0.20
			vertex_heights[y * vw + x] = clampf(base_h, 0.0, 1.0)

	_evaluate_suitability()


func set_custom_heights(p_params: ScenarioParams, p_grid_w: int, p_grid_h: int, p_vertex_heights: PackedFloat32Array) -> void:
	params = p_params
	cell_size_km = params.cell_size_km
	grid_w = p_grid_w
	grid_h = p_grid_h
	map_width_km = float(grid_w) * cell_size_km
	map_height_km = float(grid_h) * cell_size_km
	vertex_heights = p_vertex_heights.duplicate()
	_evaluate_suitability()


func _generate_noise_grid(noise_seed: int) -> void:
	var fnl := FastNoiseLite.new()
	fnl.noise_type = FastNoiseLite.TYPE_PERLIN
	fnl.fractal_type = FastNoiseLite.FRACTAL_FBM
	fnl.fractal_octaves = params.noise_octaves
	fnl.fractal_lacunarity = params.noise_lacunarity
	fnl.fractal_gain = params.noise_gain
	fnl.frequency = params.noise_frequency
	fnl.seed = noise_seed

	var vw := grid_w + 1
	var vh := grid_h + 1
	vertex_heights.resize(vw * vh)
	for y in range(vh):
		for x in range(vw):
			var n := fnl.get_noise_2d(float(x), float(y)) * params.noise_amplitude
			vertex_heights[y * vw + x] = clampf((n + 1.0) * 0.5, 0.0, 1.0)


func sample_height(pos_km: Vector2) -> float:
	if vertex_heights.is_empty():
		return 0.4
	var x_c := clampf(pos_km.x / cell_size_km, 0.0, float(grid_w))
	var y_c := clampf(pos_km.y / cell_size_km, 0.0, float(grid_h))
	var ix := mini(int(floor(x_c)), grid_w - 1)
	var iy := mini(int(floor(y_c)), grid_h - 1)
	var tx := clampf(x_c - float(ix), 0.0, 1.0)
	var ty := clampf(y_c - float(iy), 0.0, 1.0)
	var vw := grid_w + 1
	var h00 := vertex_heights[iy * vw + ix]
	var h10 := vertex_heights[iy * vw + ix + 1]
	var h01 := vertex_heights[(iy + 1) * vw + ix]
	var h11 := vertex_heights[(iy + 1) * vw + ix + 1]
	var hx0 := lerpf(h00, h10, tx)
	var hx1 := lerpf(h01, h11, tx)
	return lerpf(hx0, hx1, ty)


static func classify_height(h: float) -> int:
	if h < WATER_MAX:
		return SimTypes.TerrainClass.WATER
	elif h < PLAINS_MAX:
		return SimTypes.TerrainClass.PLAINS
	elif h < HILLS_MAX:
		return SimTypes.TerrainClass.HILLS
	return SimTypes.TerrainClass.MOUNTAINS


func get_cell_coords(pos_km: Vector2) -> Vector2i:
	var cx := clampi(int(floor(pos_km.x / cell_size_km)), 0, grid_w - 1)
	var cy := clampi(int(floor(pos_km.y / cell_size_km)), 0, grid_h - 1)
	return Vector2i(cx, cy)


func is_pos_valid_land(pos_km: Vector2) -> bool:
	if pos_km.x < 0.0 or pos_km.y < 0.0 or pos_km.x > map_width_km or pos_km.y > map_height_km:
		return false
	if sample_height(pos_km) < WATER_MAX:
		return false
	var c := get_cell_coords(pos_km)
	return valid_cells[c.y * grid_w + c.x] == 1


func get_cell_class(cx: int, cy: int) -> int:
	return cell_classes[cy * grid_w + cx]


func _evaluate_suitability() -> void:
	var total := grid_w * grid_h
	cell_classes.resize(total)
	component_ids.resize(total)
	valid_cells.resize(total)
	component_ids.fill(-1)
	valid_cells.fill(0)

	for cy in range(grid_h):
		for cx in range(grid_w):
			var center_km := Vector2((float(cx) + 0.5) * cell_size_km, (float(cy) + 0.5) * cell_size_km)
			var h := sample_height(center_km)
			cell_classes[cy * grid_w + cx] = classify_height(h)

	# BFS connected land components (4-connected neighborhood)
	var components: Array[Array] = []
	var shore_cells: Array[Array] = []
	var queue := PackedInt32Array()
	queue.resize(total)

	for start_idx in range(total):
		if cell_classes[start_idx] == SimTypes.TerrainClass.WATER or component_ids[start_idx] != -1:
			continue
		var comp_id := components.size()
		var comp_cells: Array[int] = []
		var comp_shore: Array[int] = []
		var q_head := 0
		var q_tail := 0
		queue[q_tail] = start_idx
		q_tail += 1
		component_ids[start_idx] = comp_id

		while q_head < q_tail:
			var idx := queue[q_head]
			q_head += 1
			comp_cells.append(idx)
			var cx := idx % grid_w
			@warning_ignore("integer_division")
			var cy := idx / grid_w
			var touches_water := false

			var neighbors: Array[int] = []
			if cx > 0:
				neighbors.append(idx - 1)
			if cx + 1 < grid_w:
				neighbors.append(idx + 1)
			if cy > 0:
				neighbors.append(idx - grid_w)
			if cy + 1 < grid_h:
				neighbors.append(idx + grid_w)

			for n_idx in neighbors:
				if cell_classes[n_idx] == SimTypes.TerrainClass.WATER:
					touches_water = true
				elif component_ids[n_idx] == -1:
					component_ids[n_idx] = comp_id
					queue[q_tail] = n_idx
					q_tail += 1
			if touches_water:
				comp_shore.append(idx)

		components.append(comp_cells)
		shore_cells.append(comp_shore)

	valid_land_count = 0
	plains_valid_count = 0
	if components.is_empty():
		return

	# Find largest component
	var largest_id := 0
	var largest_size := components[0].size()
	for cid in range(1, components.size()):
		if components[cid].size() > largest_size:
			largest_size = components[cid].size()
			largest_id = cid

	# Expand reachable components via bridge crossings <= max_bridge_km
	var reachable: Array[bool] = []
	reachable.resize(components.size())
	reachable.fill(false)
	reachable[largest_id] = true

	var max_bridge_sq := maxf(0.0, params.max_bridge_km - cell_size_km * 0.5)
	max_bridge_sq = max_bridge_sq * max_bridge_sq
	var added := true
	while added:
		added = false
		for cid in range(components.size()):
			if reachable[cid] or components[cid].size() < 4:
				continue
			if _can_bridge_to_reachable(cid, shore_cells, reachable, max_bridge_sq):
				reachable[cid] = true
				added = true

	for cid in range(components.size()):
		if not reachable[cid]:
			continue
		for idx in components[cid]:
			valid_cells[idx] = 1
			valid_land_count += 1
			if cell_classes[idx] == SimTypes.TerrainClass.PLAINS:
				plains_valid_count += 1


func _can_bridge_to_reachable(cid: int, shore_cells: Array[Array], reachable: Array[bool], max_dist_sq: float) -> bool:
	var c_shore: Array = shore_cells[cid]
	if c_shore.is_empty():
		return false
	for other_id in range(shore_cells.size()):
		if not reachable[other_id]:
			continue
		var o_shore: Array = shore_cells[other_id]
		for a_idx in c_shore:
			var ax := (float(a_idx % grid_w) + 0.5) * cell_size_km
			var ay := (float(a_idx / grid_w) + 0.5) * cell_size_km
			for b_idx in o_shore:
				var bx := (float(b_idx % grid_w) + 0.5) * cell_size_km
				var by := (float(b_idx / grid_w) + 0.5) * cell_size_km
				var dx := ax - bx
				var dy := ay - by
				if dx * dx + dy * dy <= max_dist_sq:
					return true
	return false


func _is_map_suitable() -> bool:
	var total := grid_w * grid_h
	if valid_land_count < int(float(total) * params.min_valid_land_ratio):
		return false
	var min_plains := maxi(params.cluster_count * 10, params.target_node_count * 2)
	if plains_valid_count < min_plains:
		return false
	return true


func to_dict() -> Dictionary:
	return {
		"grid_w": grid_w,
		"grid_h": grid_h,
		"cell_size_km": cell_size_km,
		"map_width_km": map_width_km,
		"map_height_km": map_height_km,
		"actual_seed": actual_seed,
		"used_fallback": used_fallback,
		"vertex_heights": Array(vertex_heights),
	}


func from_dict(d: Dictionary, p_params: ScenarioParams) -> void:
	params = p_params
	grid_w = int(d["grid_w"])
	grid_h = int(d["grid_h"])
	cell_size_km = float(d["cell_size_km"])
	map_width_km = float(d["map_width_km"])
	map_height_km = float(d["map_height_km"])
	actual_seed = int(d["actual_seed"])
	used_fallback = bool(d["used_fallback"])
	var arr: Array = d["vertex_heights"]
	vertex_heights.resize(arr.size())
	for i in range(arr.size()):
		vertex_heights[i] = float(arr[i])
	_evaluate_suitability()
