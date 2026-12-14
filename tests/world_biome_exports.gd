extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Example = preload("res://applications/content_studio/world_example.gd")
const Config = preload("res://shared/world_config.gd")

const OUTPUT := "res://build/world-biome-exports/"
const SEED := "preview-seed"
const LEVELS := {"guild-hall": 2, "forge": 2, "workshop": 2, "mage-tower": 2}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		_fail("Graphical rendering is required.")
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
		if not file.ends_with(".json"):
			continue
		var data := Example.preview_config(template["data"], 1024, 1024)
		# Preserve the same world ID, seed and island settings so the
		# authored biome is the only changed input in this comparison.
		data["biomes"] = ["biomes/" + file]
		var options := {"vegetation": false, "natural_prefabs": false, "city": true, "walls": true}
		var scenario := Example.compose("res://content", data, SEED, LEVELS, options)
		if scenario.has("error"):
			_fail(file + ": " + str(scenario["error"]))
			return
		scenario["world"] = data
		scenario["configuration"] = {"levels": LEVELS, "vegetation": false, "natural_prefabs": false, "city": true, "walls": true}
		await panel.render_archive(scenario, false)
		var filename := file.get_basename() + ".png"
		var path := OUTPUT + filename
		if panel.export_png("world", path) != OK:
			_fail("PNG export " + file)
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
		manifest.append({"resolution": [image.get_width(), image.get_height()], "file": filename, "biome": data["biomes"][0], "world": data, "server_seed": SEED, "world_seed": scenario["seed"], "building_levels": LEVELS, "options": options, "sample_stride": panel._scenario["stride"]})
		count += 1
		print("BIOME_EXPORT ", filename)
		await process_frame
	if count != 6:
		_fail("Expected all six bundled biome definitions.")
		return
	var output := FileAccess.open(OUTPUT + "manifest.json", FileAccess.WRITE)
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
