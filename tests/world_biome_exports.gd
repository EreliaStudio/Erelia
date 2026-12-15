extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Example = preload("res://applications/content_studio/world_example.gd")
const Config = preload("res://shared/world_config.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")

const OUTPUT := "res://build/world-biome-exports/"
const SEED := "preview-seed"
const LEVELS := {"guild-hall": 2, "forge": 2, "workshop": 2, "mage-tower": 2}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var metadata_only := "--metadata-only" in OS.get_cmdline_user_args()
	if not metadata_only and DisplayServer.get_name() == "headless":
		_fail("Graphical rendering is required.")
		return
	var chunks := 1024
	var selected_biome := ""
	var decorated := false
	var independent_seeds := false
	var city_closeup := false
	var base_seed := SEED
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--chunks="):
			var value := argument.get_slice("=", 1)
			if not value.is_valid_int() or int(value) < 16 or int(value) > 4096:
				_fail("Expected 16–4096 chunks per side for complete town archives.")
				return
			chunks = int(value)
		elif argument.begins_with("--biome="):
			selected_biome = argument.get_slice("=", 1)
		elif argument.begins_with("--seed="):
			base_seed = argument.substr(7)
		elif argument == "--decorated":
			decorated = true
		elif argument == "--independent-seeds":
			independent_seeds = true
		elif argument == "--city-closeup":
			city_closeup = true
		elif argument == "--metadata-only":
			continue
		else:
			_fail("Unknown archive argument: " + argument)
			return
	root.size = Vector2i(1440, 900)
	var studio := Studio.new()
	root.add_child(studio)
	var panel := studio._world_generation
	var tabs := studio.find_child("Editors", true, false) as TabContainer
	tabs.current_tab = 6
	var template := Config.load_file("res://content/worlds/world-1.json")
	if template.has("error"):
		_fail(str(template["error"]))
		return
	var names := DirAccess.get_files_at("res://content/biomes")
	names.sort()
	var count := 0
	var manifest: Array = []
	for file in names:
		if not file.ends_with(".json") or (not selected_biome.is_empty() and file.get_basename() != selected_biome):
			continue
		var data := Example.preview_config(template["data"], chunks, chunks)
		var world_seed := base_seed + ":" + file.get_basename() if independent_seeds else base_seed
		# Shared seeds preserve a baseline comparison; independent seeds
		# exercise distinct coastlines and terrain layouts.
		data["biomes"] = ["biomes/" + file]
		if chunks == 300:
			data["islands"]["outline"] = "coastal"
		var options := {"role": 0, "portals": true, "roads": true, "vegetation": decorated, "natural_prefabs": decorated, "city": true, "walls": true}
		var scenario := Example.compose("res://content", data, world_seed, LEVELS, options)
		if scenario.has("error"):
			_fail(file + ": " + str(scenario["error"]))
			return
		scenario["world"] = data
		scenario["configuration"] = options.duplicate(true)
		scenario["configuration"]["levels"] = LEVELS
		if metadata_only:
			var terrain: Terrain = scenario["terrain"]
			var spawn := terrain.spawn()
			if terrain.dimensions != Vector3i(chunks * Chunk.SIDE, Example.PREVIEW_HEIGHT, chunks * Chunk.SIDE) or scenario["overlay"].parcels.size() != 4 or spawn.y <= 0:
				_fail("Incomplete world metadata " + file)
				return
			count += 1
			print("BIOME_METADATA ", file)
			continue
		await panel.render_archive(scenario, city_closeup)
		var filename := file.get_basename() + ".png"
		var path := OUTPUT + filename
		if panel.export_png("world", path) != OK:
			_fail("PNG export " + file)
			return
		var city_file := ""
		if city_closeup:
			city_file = file.get_basename() + "-city.png"
			if panel.export_png("city", OUTPUT + city_file) != OK:
				_fail("City PNG export " + file)
				return
		var image := Image.load_from_file(path)
		if image == null or image.get_size() != panel.WORLD_RESOLUTION or panel._scenario["parcels"].size() != 4:
			_fail("Incomplete export " + file)
			return
		var colors: Dictionary = {}
		for y in range(0, image.get_height(), 32):
			for x in range(0, image.get_width(), 32):
				colors[image.get_pixel(x, y).to_html()] = true
		if colors.size() < 5:
			_fail("Empty or invalid terrain rendering " + file)
			return
		if decorated and int(panel._scenario["decoration_count"]) <= 0:
			_fail("Decorated archive has no natural prefabs: " + file)
			return
		manifest.append({"resolution": [image.get_width(), image.get_height()], "file": filename, "city_file": city_file, "biome": data["biomes"][0], "world": data, "server_seed": world_seed, "world_seed": scenario["seed"], "building_levels": LEVELS, "options": options, "sample_stride": panel._scenario["stride"], "decoration_count": panel._scenario["decoration_count"], "street_links": scenario["overlay"].street_links, "unconnected_lots": scenario["overlay"].unconnected_lots, "wall_metrics": scenario["overlay"].wall_metrics, "sha256": FileAccess.get_sha256(path)})
		count += 1
		print("BIOME_EXPORT ", filename)
		await process_frame
	if count != (6 if selected_biome.is_empty() else 1):
		_fail("Expected requested biome definitions.")
		return
	if metadata_only:
		print("WORLD_BIOME_METADATA_PASSED")
		quit(0)
		return
	var manifest_name := "manifest.json" if selected_biome.is_empty() else selected_biome + "-manifest.json"
	var output := FileAccess.open(OUTPUT + manifest_name, FileAccess.WRITE)
	if output == null:
		_fail("Cannot write export manifest.")
		return
	output.store_string(JSON.stringify(manifest, "  ", true) + "\n")
	output.close()
	print("WORLD_BIOME_EXPORTS_PASSED")
	quit(0)


func _fail(reason: String) -> void:
	push_error("Biome archive: " + reason)
	quit(1)
