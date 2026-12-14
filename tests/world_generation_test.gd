extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Example = preload("res://applications/content_studio/world_example.gd")
const WorldConfig = preload("res://shared/world_config.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	root.size = Vector2i(1440, 900)
	var studio := Studio.new()
	root.add_child(studio)
	var panel := studio._world_generation
	var tabs := studio.find_child("Editors", true, false) as TabContainer
	tabs.current_tab = 6
	if panel._size_x.value != 1024 or panel._size_z.value != 1024:
		_fail("default scale")
		return
	await panel._generate_example()
	if panel._scenario.is_empty() or panel._scenario["parcels"].size() != 4 or panel._scenario["world"]["size"][0] != 16384:
		_fail("large world and four buildings: " + panel._description.text)
		return
	if panel._scenario["stride"] != 32:
		_fail("bounded overview sampling")
		return
	if DisplayServer.get_name() != "headless":
		for key in ["world", "city"]:
			var path := "res://build/world-generation-evidence/" + key + ".png"
			if panel.export_png(key, path) != OK:
				_fail("PNG export " + key)
				return
			var image := Image.load_from_file(path)
			var expected := panel.WORLD_RESOLUTION if key == "world" else panel.CITY_RESOLUTION
			if image == null or image.get_size() != expected or image.get_pixelv(image.get_size() / 2) == image.get_pixel(0, 0):
				# The world center can be void for multi-island templates;
				# this test uses the first, single-island template.
				_fail("empty or incorrect PNG " + key)
				return
		tabs.current_tab = 6
		panel._tabs.current_tab = 0
		await process_frame
		await RenderingServer.frame_post_draw
		var capture := root.get_texture().get_image()
		if capture.save_png("res://build/world-generation-evidence/configuration.png") != OK:
			_fail("configuration screenshot")
			return
	var data := WorldConfig.load_file("res://content/worlds/world-1.json")["data"] as Dictionary
	var first := Example.compose("res://content", data, "preview-seed", {"guild-hall": 1})
	var second := Example.compose("res://content", data, "preview-seed", {"guild-hall": 1, "forge": 1})
	if first.has("error") or second.has("error") or first["overlay"].parcels.size() != 1 or second["overlay"].parcels.size() != 2 or first["seed"] != second["seed"]:
		_fail("scenario state updates actual generation")
		return
	for i in range(panel._city_catalog.item_count):
		if panel._city_catalog.get_item_text(i) == "cities/smithing.json":
			panel._city_catalog.select(i)
			panel._refresh_levels()
			break
	if panel._levels["forge"].max_value != 4 or panel._levels["mage-tower"].max_value != 2:
		_fail("catalog-driven scenario levels")
		return
	print("WORLD_GENERATION_TEST_PASSED")
	quit(0)


func _fail(reason: String) -> void:
	push_error("World generation: " + reason)
	quit(1)
