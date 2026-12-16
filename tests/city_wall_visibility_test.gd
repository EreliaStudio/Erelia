extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Config = preload("res://shared/world_config.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const State = preload("res://applications/server/world/city_state.gd")
const Streets = preload("res://applications/server/world/city_streets.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")

const ROOT := "res://content"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var catalog := Chunk.catalog(ROOT)
	if catalog.has("error"):
		_fail(str(catalog["error"]))
		return
	var cases: Array[Dictionary] = [
		{"world": "world-1", "seed": "wall-forest-a"},
		{"world": "world-1", "seed": "wall-forest-b"},
		{"world": "world-2", "seed": "wall-highlands"},
		{"world": "world-3", "seed": "wall-meadow"}
	]
	for fixture in cases:
		var error := _progression(fixture, catalog)
		if not error.is_empty():
			_fail(str(fixture["seed"]) + ": " + error)
			return
		print("CITY_WALL_VISIBILITY_CASE_PASSED ", fixture["seed"])
	print("CITY_WALL_VISIBILITY_TEST_PASSED")
	quit(0)


func _progression(fixture: Dictionary, catalog: Dictionary) -> String:
	var loaded := Config.load_file(ROOT + "/worlds/" + str(fixture["world"]) + ".json")
	if loaded.has("error"):
		return str(loaded["error"])
	var config: Dictionary = loaded["data"]
	# Keep the fixture local and give every biome room for all four buildings.
	config["size"] = [512, 128, 512]
	config["islands"]["count"] = 1
	var terrain := Terrain.new()
	var error := terrain.configure(ROOT, config, str(fixture["seed"]), catalog)
	if not error.is_empty():
		return error
	var content := Definition.for_world(ROOT, config)
	if content.has("error"):
		return str(content["error"])
	var bounds := Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z)
	var spawn := terrain.spawn()
	var hall := Layout.hall_site(bounds, Vector2i(floori(spawn.x), floori(spawn.z)))
	var state := State.initial()
	var open_state := State.initial()
	var walled := Overlay.new()
	var open_town := Overlay.new()
	var natural_chunks: Dictionary = {}
	var sampler := terrain.column_sampler()
	var stages: Array[Dictionary] = [
		{}, {"id": Definition.HALL, "level": 1},
		{"id": "forge", "level": 1}, {"id": "workshop", "level": 1},
		{"id": "mage-tower", "level": 1}, {"id": Definition.HALL, "level": 2},
		{"id": "forge", "level": 2}, {"id": "workshop", "level": 2},
		{"id": "mage-tower", "level": 2}
	]
	for index in range(stages.size()):
		var stage := stages[index]
		if not stage.is_empty():
			state["road_history"] = walled.growth_history()
			open_state["road_history"] = open_town.growth_history()
			var elevation := clampi(int(spawn.y), 4, terrain.dimensions.y - 1)
			var next := State.set_level(state, content["data"], hall, bounds, stage["id"], stage["level"], walled.placement_cost(terrain, elevation), Streets.TERRACED_GAP)
			var next_open := State.set_level(open_state, content["data"], hall, bounds, stage["id"], stage["level"], open_town.placement_cost(terrain, elevation), Streets.TERRACED_GAP)
			if next.has("error") or next_open.has("error"):
				return "progression fixture could not construct " + str(stage) + ": " + str(next.get("error", next_open.get("error", "")))
			state = next["state"]
			open_state = next_open["state"]
		if state != open_state:
			return "placement or saved road history changed at stage " + str(index)
		walled.compose(terrain, content, state, true, true)
		open_town.compose(terrain, content, open_state, false, true)
		walled.finish_walls({})
		open_town.finish_walls({})
		error = _compare_layout(walled, open_town)
		if not error.is_empty():
			return "stage %d: %s" % [index, error]
		if index < 2 and (not walled.wall_modules.is_empty() or walled.patches != open_town.patches):
			return "cart or solitary Hall unexpectedly changes with wall visibility"
		error = _compare_voxels(terrain, content, walled, open_town, natural_chunks, sampler)
		if not error.is_empty():
			return "stage %d: %s" % [index, error]
	if walled.wall_modules.is_empty():
		return "mature fixture has no walls to test"
	# Reuse the same overlay to detect stale cells, exit data and pending work.
	var expected_patches := walled.patches.duplicate(true)
	var expected_modules := walled.wall_modules.duplicate(true)
	for visible in [false, true, false, true]:
		walled.compose(terrain, content, state, visible, true)
		walled.finish_walls({})
		walled.finish_walls({})
		if visible:
			if walled.patches != expected_patches or walled.wall_modules != expected_modules:
				return "re-enabling walls did not restore identical geometry"
		elif not walled.wall_modules.is_empty() or walled.patches != open_town.patches:
			return "disabling walls left stale geometry"
		error = _compare_layout(walled, open_town)
		if not error.is_empty():
			return "repeated toggle: " + error
	return ""


func _compare_layout(walled: Overlay, open_town: Overlay) -> String:
	if not open_town.wall_modules.is_empty():
		return "disabled walls emitted modules"
	if walled.parcels != open_town.parcels or walled.markers != open_town.markers or walled.spawn != open_town.spawn:
		return "buildings, markers or spawn changed"
	if walled.street_links != open_town.street_links or walled.exits != open_town.exits or walled.unconnected_lots != open_town.unconnected_lots:
		return "street connectivity or access changed"
	if walled.road_footprint() != open_town.road_footprint() or walled.growth_history() != open_town.growth_history():
		return "road profiles or saved history changed"
	if walled.wall_metrics != open_town.wall_metrics:
		return "wall diagnostics depend on visibility"
	var gates: Dictionary = {}
	for module in walled.wall_modules:
		if module.kind == "gate":
			gates[Vector2i(module.position[0], module.position[1])] = true
	var planned: Dictionary = {}
	for exit in walled.exits:
		if exit.get("gate_planned", false):
			planned[Vector2i(exit.position[0], exit.position[2])] = true
	if planned.size() != int(walled.wall_metrics.get("gates", 0)):
		return "gate diagnostics disagree with the planned prefabs"
	# Visibility may be toggled off during the repeated-toggle test.
	# In that case the planned gates remain, but no prefab is emitted.
	if not walled.wall_modules.is_empty() and gates != planned:
		return "visible gate metadata claims a missing prefab"
	return ""


func _compare_voxels(terrain: Terrain, content: Dictionary, walled: Overlay, open_town: Overlay, natural_chunks: Dictionary, sampler: Callable) -> String:
	# Derive the permitted edit coordinates from authored modules, not from
	# the observed diff. Check every foundation from below the authored base to the local terrain.
	var allowed: Dictionary = {}
	for module in walled.wall_modules:
		var origin := Vector3i(int(module["position"][0]), int(module["elevation"]), int(module["position"][1]))
		for cell in Prefab.placement(content["prefabs"][module["prefab"]], origin, int(module["turns"])):
			var point := Prefab.coordinate(cell["position"])
			_allow_cell(allowed, point, terrain.dimensions)
			if cell["voxel"] == Prefab.AIR or point.y != origin.y:
				continue
			var sample: Dictionary = sampler.call(point.x, point.z)
			var ground := open_town.surface_at(point.x, point.z, int(sample.height))
			if ground <= 0:
				ground = maxi(0, origin.y - 4)
			elif sample.has("transition") and not open_town._columns.has(Vector2i(point.x, point.z)):
				ground -= 1
			for y in range(ground, origin.y):
				var support := Vector3i(point.x, y, point.z)
				_allow_cell(allowed, support, terrain.dimensions)
				var chunk := Chunk.coordinate(Vector3(support))
				var index := Chunk.index(support - chunk * Chunk.SIDE)
				var cells: Dictionary = walled.patches.get(chunk, {}).get("cells", {})
				if cells.get(index, 0) == 0:
					return "unsupported wall base at " + str(support)
	var coordinates := walled.patches.duplicate()
	coordinates.merge(open_town.patches)
	for coordinate: Vector3i in coordinates:
		var closed_patch: Dictionary = walled.patches.get(coordinate, {})
		var open_patch: Dictionary = open_town.patches.get(coordinate, {})
		if closed_patch.get("columns", {}) != open_patch.get("columns", {}) or closed_patch.get("reserved", {}) != open_patch.get("reserved", {}) or closed_patch.get("road", {}) != open_patch.get("road", {}):
			return "non-wall chunk profiles changed at " + str(coordinate)
		var closed_cells: Dictionary = closed_patch.get("cells", {})
		var open_cells: Dictionary = open_patch.get("cells", {})
		if closed_cells == open_cells:
			continue
		var permitted: Dictionary = allowed.get(coordinate, {})
		var edited := closed_cells.duplicate()
		edited.merge(open_cells)
		for index in edited:
			if not permitted.has(index) and (closed_cells.has(index) != open_cells.has(index) or closed_cells.get(index) != open_cells.get(index)):
				return "unexpected explicit voxel edit at %s, index %d" % [coordinate, int(index)]
		if not natural_chunks.has(coordinate):
			natural_chunks[coordinate] = terrain.generate(coordinate, sampler)
		var natural: PackedByteArray = natural_chunks[coordinate]
		var closed_bytes := Overlay.apply(natural.duplicate(), coordinate, closed_patch)
		var open_bytes := Overlay.apply(natural.duplicate(), coordinate, open_patch)
		if closed_bytes.size() != Chunk.BYTE_COUNT or open_bytes.size() != Chunk.BYTE_COUNT:
			return "invalid generated chunk at " + str(coordinate)
		for index in range(Chunk.CELL_COUNT):
			if closed_bytes.decode_u16(index * 2) != open_bytes.decode_u16(index * 2) and not permitted.has(index):
				return "unexpected generated voxel at %s, index %d" % [coordinate, index]
	return ""


func _allow_cell(allowed: Dictionary, point: Vector3i, dimensions: Vector3i) -> void:
	if not Prefab.in_bounds(point, dimensions):
		return
	var coordinate := Chunk.coordinate(Vector3(point))
	if not allowed.has(coordinate):
		allowed[coordinate] = {}
	allowed[coordinate][Chunk.index(point - coordinate * Chunk.SIDE)] = true


func _fail(reason: String) -> void:
	push_error("City wall visibility: " + reason)
	quit(1)
