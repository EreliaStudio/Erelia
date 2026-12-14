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
	await panel._visualize()
	if panel._tabs.current_tab != 1 or panel._flight._terrain == null:
		_fail("interactive world preview")
		return
	var flight := panel._flight
	var initial := flight._camera.position
	flight.move_camera(Vector3(0, 1, -1), 0.5)
	if flight._camera.position.y <= initial.y or flight._camera.position.distance_to(initial) < 1:
		_fail("free flight movement")
		return
	flight.reset_camera()
	if not await _wait_for_chunks(flight):
		_fail("actual voxel chunks streamed to the flight panel")
		return
	var preview_seed: String = panel._composed["seed"]
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png("res://build/world-generation-evidence/flight.png") != OK:
			_fail("flight screenshot")
			return
	var before_export := flight._camera.position
	await panel._generate_example()
	if flight._camera.position != before_export or panel._scenario.get("seed") != preview_seed:
		_fail("independent archive camera and shared world")
		return
	if panel._scenario.is_empty() or panel._scenario["parcels"].size() != 4 or panel._scenario["world"]["size"][0] != 16384:
		_fail("large world and four buildings: " + panel._description.text)
		return
	if panel._scenario["stride"] != 8 or panel._scenario["world"]["size"][1] != 256:
		_fail("bounded overview sampling")
		return
	if DisplayServer.get_name() != "headless":
		for key: String in ["world", "city"]:
			var path := "res://build/world-generation-evidence/" + key + ".png"
			if panel.export_png(key, path) != OK:
				_fail("PNG export " + key)
				return
			var image := Image.load_from_file(path)
			var expected := panel.WORLD_RESOLUTION if key == "world" else panel.CITY_RESOLUTION
			if key == "world" and (panel._world_image.texture.get_width() != 2048 or expected != Vector2i(16384, 9216)):
				_fail("high-resolution archive and bounded GPU preview")
				return
			if image == null or image.get_size() != expected or not _has_scene(image):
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


func _has_scene(image: Image) -> bool:
	var background := image.get_pixel(0, 0)
	var count := 0
	for y in range(0, image.get_height(), maxi(1, image.get_height() / 64)):
		for x in range(0, image.get_width(), maxi(1, image.get_width() / 64)):
			if image.get_pixel(x, y) != background:
				count += 1
	return count >= 64


func _wait_for_chunks(flight: Control) -> bool:
	var deadline := Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < deadline:
		var visible_meshes := 0
		for node in flight._nodes.values():
			if node.has_node("VisualMesh"):
				visible_meshes += 1
		if visible_meshes >= 12 and flight._pending.is_empty() and flight._dirty.is_empty() and flight._bytes.size() == flight._wanted.size():
			var coordinate: Vector3i = flight._bytes.keys()[0]
			var expected: PackedByteArray = flight._terrain.generate(coordinate)
			expected = flight._overlay.apply(expected, coordinate, flight._overlay.patches.get(coordinate, {}))
			return flight._bytes[coordinate] == expected
		await process_frame
	return false


func _fail(reason: String) -> void:
	push_error("World generation: " + reason)
	quit(1)
