extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Example = preload("res://applications/content_studio/world_example.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const RoadChecks = preload("res://tests/road_network_checks.gd")
const OUTPUT := "res://build/small-world-exports/"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var metadata_only := "--metadata-only" in OS.get_cmdline_user_args()
	if not metadata_only and DisplayServer.get_name() == "headless":
		_fail("Graphical rendering is required for PNG exports.")
		return
	root.size = Vector2i(1440, 900)
	var studio := Studio.new()
	root.add_child(studio)
	var panel := studio._world_generation
	var tabs := studio.find_child("Editors", true, false) as TabContainer
	tabs.current_tab = 6
	if panel._selected_resolution() != panel.WORLD_RESOLUTION:
		_fail("HD default changed")
		return
	var cases: Array[Dictionary] = [
		{"id": "08x08-forest", "size": Vector2i(8, 8), "seed": "small-forest-01", "template": 0, "city": false, "relief": 36},
		{"id": "16x16-forest-city", "size": Vector2i(16, 16), "seed": "small-forest-02", "template": 0, "city": true, "relief": 48},
		{"id": "16x32-highlands", "size": Vector2i(16, 32), "seed": "small-highlands-01", "template": 1, "city": false, "relief": 90},
		{"id": "32x32-meadow-city", "size": Vector2i(32, 32), "seed": "small-meadow-01", "template": 2, "city": true, "relief": 60},
		{"id": "32x32-meadow-other-seed", "size": Vector2i(32, 32), "seed": "small-meadow-02", "template": 2, "city": true, "relief": 60},
		{"id": "64x64-highlands", "size": Vector2i(64, 64), "seed": "small-highlands-02", "template": 1, "city": true, "relief": 120}
	]
	var manifest: Array = []
	var previous_meadow := ""
	var previous_heights: Array[int] = []
	for item in cases:
		var size: Vector2i = item["size"]
		var index := panel._size_preset.get_item_index(size.x)
		if size.x == size.y:
			panel._apply_size_preset(index)
		else:
			panel._size_x.value = size.x
			panel._size_z.value = size.y
			if panel._size_preset.get_selected_id() != 0:
				_fail("rectangular dimensions must select Custom")
				return
		if panel._selected_resolution() != panel.QUICK_RESOLUTION:
			_fail("small preset did not select quick PNG")
			return
		panel._templates.select(item["template"])
		panel._refresh_levels()
		panel._seed.text = item["seed"]
		panel._relief.value = item["relief"]
		panel._city_enabled.button_pressed = item["city"]
		# The smallest preview has no room for a 64-wide parcel outside spawn.
		panel._grand_dungeon.button_pressed = size.x > 8
		panel._dungeons.value = 0 if size.x == 8 else 1
		var scenario := panel._compose_selected()
		if scenario.has("error"):
			_fail(str(item["id"]) + ": " + str(scenario["error"]))
			return
		var terrain: Terrain = scenario["terrain"]
		if terrain.dimensions != Vector3i(size.x * 16, 256, size.y * 16):
			_fail("generated dimensions differ from requested dimensions")
			return
		# Cityless worlds may still have camp roads and prefab reservations.
		# Check the actual city geometry, not the shared chunk patch container.
		var overlay = scenario["overlay"]
		if overlay.parcels.is_empty() == bool(item["city"]):
			_fail(str(item["id"]) + ": city option mismatch")
			return
		if not bool(item["city"]) and (not overlay.wall_modules.is_empty() or not overlay.exits.is_empty() or not overlay.street_links.is_empty() or not overlay.markers.is_empty() or not Example.columns(overlay).is_empty()):
			_fail(str(item["id"]) + ": city geometry present with city disabled")
			return
		if item["id"] == "16x32-highlands":
			var approach_error := _check_highland_approaches(terrain)
			if not approach_error.is_empty():
				_fail(str(item["id"]) + ": " + approach_error)
				return
		if metadata_only:
			var sampler := terrain.column_sampler(false)
			var heights: Array[int] = []
			for z in range(1, 16):
				for x in range(1, 16):
					var column: Dictionary = sampler.call(int(terrain.dimensions.x * x / 16), int(terrain.dimensions.z * z / 16))
					heights.append(int(column["height"]))
			if heights.max() <= 0:
				_fail("empty world terrain metadata")
				return
			if item["id"] == "32x32-meadow-city":
				previous_heights = heights
			elif item["id"] == "32x32-meadow-other-seed" and heights == previous_heights:
				_fail("independent seeds produced identical terrain metadata")
				return
			print("SMALL_WORLD_METADATA ", item["id"])
			continue
		var start := Time.get_ticks_msec()
		await panel.render_archive(scenario, false, panel._selected_resolution())
		var filename: String = item["id"] + ".png"
		if panel.export_png("world", OUTPUT + filename) != OK:
			_fail("export " + filename)
			return
		var image: Image = panel._images["world"]
		if image.get_size() != panel.QUICK_RESOLUTION or panel._scenario["stride"] != 1:
			_fail("quick image dimensions or voxel-resolution terrain sampling")
			return
		var background := image.get_pixel(0, 0)
		var land := 0
		for y in range(0, image.get_height(), 16):
			for x in range(0, image.get_width(), 16):
				if image.get_pixel(x, y) != background:
					land += 1
		if land < 100:
			_fail("empty world export")
			return
		var hash := FileAccess.get_sha256(OUTPUT + filename)
		if item["id"] == "32x32-meadow-city":
			previous_meadow = hash
		elif item["id"] == "32x32-meadow-other-seed" and hash == previous_meadow:
			_fail("independent seeds produced identical images")
			return
		manifest.append({"file": filename, "chunks": [size.x, size.y], "world": scenario["world"], "server_seed": item["seed"], "world_seed": scenario["seed"], "configuration": scenario["configuration"], "sample_stride": panel._scenario["stride"], "duration_ms": Time.get_ticks_msec() - start, "sha256": hash})
		print("SMALL_WORLD_EXPORT ", filename)
		await process_frame
	if metadata_only:
		print("SMALL_WORLD_METADATA_PASSED")
		quit(0)
		return
	var file := FileAccess.open(OUTPUT + "manifest.json", FileAccess.WRITE)
	if file == null:
		_fail("manifest")
		return
	file.store_string(JSON.stringify(manifest, "  ", true) + "\n")
	file.close()
	panel._tabs.current_tab = 0
	await process_frame
	await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png(OUTPUT + "configuration.png") != OK:
		_fail("configuration screenshot")
		return
	print("SMALL_WORLD_EXPORTS_PASSED")
	quit(0)


func _check_highland_approaches(terrain: Terrain) -> String:
	# The default first-world preview requires a forward portal and its
	# complete five-wide ground approach, not just successful composition.
	if terrain.portals.size() != 1 or terrain.portals[0]["id"] != "forward":
		return "missing forward progression portal"
	var portal: Dictionary = terrain.portals[0]
	var access: Vector2i = portal["access"]
	var direction: Vector2i = portal["direction"]
	var height: int = portal["origin"].y
	var columns := terrain.portal_approach_columns
	for z in range(-2, 3):
		for x in range(-2, 3):
			var profile: Dictionary = columns.get(access + Vector2i(x, z), {})
			if profile.get("height", -1) != height or profile.get("orientation", -2) != -1:
				return "incomplete highland portal landing"
	var connected := false
	for route: Dictionary in terrain.portal_approach_routes:
		if route["width"] != 5 or not RoadChecks.route_geometry(route, columns):
			return "invalid highland portal approach geometry"
		var centers: Array = route["centers"]
		if centers.front() == access and centers[1] - access == direction:
			connected = true
		elif centers.back() == access and centers[centers.size() - 2] - access == direction:
			connected = true
	return "" if connected else "missing road connection at the portal entrance"


func _fail(reason: String) -> void:
	push_error("Small world exports: " + reason)
	quit(1)
