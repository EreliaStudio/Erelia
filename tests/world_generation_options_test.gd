extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Example = preload("res://applications/content_studio/world_example.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Walls = preload("res://applications/server/world/city_walls.gd")

const OUTPUT := "res://build/world-generation-options/"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	root.size = Vector2i(1440, 900)
	var studio := Studio.new()
	root.add_child(studio)
	var panel := studio._world_generation
	var tabs := studio.find_child("Editors", true, false) as TabContainer
	tabs.current_tab = 6
	panel._size_x.value = 16
	panel._size_z.value = 16
	panel._relief.value = 12
	var full := panel._compose_selected()
	if full.has("error") or full["overlay"].parcels.size() != 4 or full["overlay"].wall_modules.is_empty():
		_fail("default town and wall generation")
		return
	if not _wall_reservations(full):
		_fail("walls must reserve their full footprint in neighboring chunk generation")
		return
	var initial_options: Dictionary = full["configuration"]
	if not initial_options["vegetation"] or not initial_options["natural_prefabs"] or not initial_options["city"] or not initial_options["walls"]:
		_fail("feature checkbox defaults")
		return
	panel._walls_enabled.button_pressed = false
	var open_town := panel._compose_selected()
	if open_town.has("error") or not open_town["overlay"].wall_modules.is_empty() or open_town["overlay"].parcels != full["overlay"].parcels or open_town["overlay"].exits.is_empty():
		_fail("wall checkbox preserves city and access routes")
		return
	panel._city_enabled.button_pressed = false
	panel._vegetation.button_pressed = false
	var no_city := panel._compose_selected()
	if no_city.has("error"):
		_fail("cityless world composition: " + str(no_city["error"]))
		return
	var overlay = no_city["overlay"]
	if not overlay.parcels.is_empty() or not overlay.markers.is_empty() or not overlay.wall_modules.is_empty() or not overlay.exits.is_empty() or not overlay.street_links.is_empty():
		_fail("city checkbox removes all town geometry")
		return
	# Exterior roads and prefab reservation masks are independent of the city.
	# With airports inactive, there must be no town columns or prefab cells.
	for patch: Dictionary in overlay.patches.values():
		if not patch["columns"].is_empty() or not patch["cells"].is_empty():
			_fail("city checkbox leaves town terrain or structure cells")
			return
	if no_city["roads"].columns.is_empty() or overlay.exterior_roads != no_city["roads"].columns:
		_fail("disabling the city must preserve exterior roads")
		return
	var proxies := Example.prefab_proxies(no_city["terrain"])
	if proxies.has("prefabs/tree.json") or not proxies.has("prefabs/rock.json"):
		_fail("independent vegetation checkbox")
		return
	panel._natural_prefabs.button_pressed = false
	var bare := panel._compose_selected()
	if bare.has("error") or not Example.prefab_proxies(bare["terrain"]).is_empty():
		_fail("all natural prefabs disabled")
		return
	var full_terrain = full["terrain"]
	var bare_terrain = bare["terrain"]
	if not _road_sampling(bare_terrain):
		_fail("coarse archive must preserve road tiles without changing exact samples")
		return
	var center := Chunk.coordinate(full_terrain.spawn())
	var leaf_code: int = full_terrain.codes["voxels/leaf-block.json"]
	var found_leaf := false
	for z in range(center.z - 2, center.z + 3):
		for x in range(center.x - 2, center.x + 3):
			var coordinate := Vector3i(x, center.y, z)
			var decorated: PackedByteArray = full_terrain.generate(coordinate)
			var plain: PackedByteArray = bare_terrain.generate(coordinate)
			for i in range(0, Chunk.BYTE_COUNT, 2):
				var code := decorated.decode_u16(i)
				if code >= leaf_code and code < leaf_code + 8:
					found_leaf = true
				code = plain.decode_u16(i)
				if code >= leaf_code and code < leaf_code + 8:
					_fail("disabled vegetation present in actual generated chunks")
					return
	if not found_leaf or full_terrain.spawn() != bare_terrain.spawn():
		_fail("actual vegetation or unchanged terrain seed")
		return
	if DisplayServer.get_name() != "headless":
		await panel.render_archive(bare, true, Vector2i(2048, 1152))
		if panel._scenario["decoration_count"] != 0 or panel._images.has("city") or not panel._tabs.is_tab_disabled(3) or panel.export_png("world", OUTPUT + "terrain-only.png") != OK:
			_fail("bare terrain archive")
			return
		panel._vegetation.button_pressed = true
		panel._natural_prefabs.button_pressed = true
		panel._city_enabled.button_pressed = true
		panel._walls_enabled.button_pressed = true
		await panel.render_archive(full, true, Vector2i(2048, 1152))
		if panel._scenario["decoration_count"] <= 0 or panel._tabs.is_tab_disabled(3) or panel.export_png("world", OUTPUT + "all-features.png") != OK or panel.export_png("city", OUTPUT + "city.png") != OK:
			_fail("decorated world archive")
			return
		if panel._images["world"].get_data() == Image.load_from_file(OUTPUT + "terrain-only.png").get_data():
			_fail("feature options must affect archive pixels")
			return
		panel._tabs.current_tab = 0
		await process_frame
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png(OUTPUT + "configuration.png") != OK:
			_fail("configuration screenshot")
			return
	print("WORLD_GENERATION_OPTIONS_PASSED")
	quit(0)


func _wall_reservations(scenario: Dictionary) -> bool:
	var overlay = scenario["overlay"]
	if overlay.wall_metrics.open_perimeter_columns != 0 or overlay.wall_metrics.unframed_road_columns != 0:
		return false
	for span in overlay.wall_spans:
		var point: Vector2i = span.from
		while point != span.to + span.direction:
			var coordinate := Vector3i(point.x / Chunk.SIDE, 0, point.y / Chunk.SIDE)
			if not overlay.patches.get(coordinate, {}).get("reserved", {}).has(point):
				return false
			point += span.direction
	for module in overlay.wall_modules:
		var pivot := Vector2i(int(module.position[0]), int(module.position[1]))
		for column in Walls.module_columns(module.kind, pivot, int(module.turns)):
			var coordinate := Vector3i(column.x / Chunk.SIDE, 0, column.y / Chunk.SIDE)
			var mask: Dictionary = overlay.patches.get(coordinate, {}).get("reserved", {})
			if not mask.has(column):
				return false
	return not overlay.wall_modules.is_empty()


func _road_sampling(terrain: Terrain) -> bool:
	var spawn: Vector3 = terrain.spawn()
	var start := (Vector2i(floori(spawn.x), floori(spawn.z)) / 4) * 4
	var region := Rect2i(start, Vector2i(12, 4))
	var road_code: int = terrain.codes["voxels/stone-block.json"]
	var first := start + Vector2i(1, 2)
	var tie := start + Vector2i(2, 1)
	var edge := start + Vector2i(4, 0)
	var profiles := {
		first: {"height": 31, "base": 28, "code": road_code},
		tie: {"height": 32, "base": 29, "code": road_code},
		edge: {"height": 33, "base": 30, "code": road_code},
	}
	var reversed := {edge: profiles[edge], tie: profiles[tie], first: profiles[first]}
	var priority := Example.archive_road_samples(profiles, 4)
	if priority != Example.archive_road_samples(reversed, 4) or priority.size() != 2:
		return false
	if priority.get(start) != tie or priority.get(start + Vector2i(4, 0)) != edge:
		return false
	var baseline := Example.sample_grid(terrain, region, 4, {})
	var coarse := Example.sample_grid(terrain, region, 4, profiles, priority)
	for grid in [Vector2i.ZERO, Vector2i.RIGHT]:
		var sample: Dictionary = coarse.get(grid, {})
		if not sample.get("archive_road", false) or sample.get("code") != road_code:
			return false
	if coarse[Vector2i.ZERO]["height"] != 32 or coarse[Vector2i.RIGHT]["height"] != 33:
		return false
	if coarse.get(Vector2i(2, 0)) != baseline.get(Vector2i(2, 0)):
		return false
	var adjacent := Example.sample_grid(terrain, Rect2i(start + Vector2i(4, 0), Vector2i(4, 4)), 4, profiles, priority)
	if adjacent.get(Vector2i.ZERO) != coarse.get(Vector2i.RIGHT):
		return false
	# Wild Coast uses a three-voxel sampling stride. Keep an off-center
	# one-column road visible at this stride as well.
	var three_start := (start / 3) * 3
	var off_center := three_start + Vector2i(2, 0)
	var narrow := {off_center: profiles[edge]}
	var three := Example.sample_grid(terrain, Rect2i(three_start, Vector2i(3, 3)), 3, narrow, Example.archive_road_samples(narrow, 3))
	if not three.get(Vector2i.ZERO, {}).get("archive_road", false) or three[Vector2i.ZERO]["height"] != 33:
		return false
	var exact := Example.sample_grid(terrain, region, 1, profiles, priority)
	if not Example.archive_road_samples(profiles, 1).is_empty():
		return false
	if exact != Example.sample_grid(terrain, region, 1, profiles):
		return false
	return exact.get(tie - start, {}).get("height") == 32 and not exact[tie - start].has("archive_road")


func _fail(reason: String) -> void:
	push_error("World generation options: " + reason)
	quit(1)
