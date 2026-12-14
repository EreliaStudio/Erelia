extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Example = preload("res://applications/content_studio/world_example.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")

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
	if no_city.has("error") or not no_city["overlay"].patches.is_empty() or not no_city["overlay"].parcels.is_empty() or not no_city["overlay"].markers.is_empty():
		_fail("city checkbox removes all town geometry")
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


func _fail(reason: String) -> void:
	push_error("World generation options: " + reason)
	quit(1)
