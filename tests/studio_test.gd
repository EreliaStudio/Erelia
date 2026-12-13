extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const ServerConfig = preload("res://shared/server_config.gd")
const WorldConfig = preload("res://shared/world_config.gd")
const Registry = preload("res://applications/server/world/world_registry.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := Studio.new()
	root.add_child(studio)
	var workspace := OS.get_environment("TEST_STUDIO_ROOT")
	studio._creating = true
	studio._workspace_selected(workspace)
	if studio._server_editor._server.get("floors", []).size() != 3 or studio._world_editor._world_files.item_count != 3:
		_fail("create workspace")
		return
	studio._world_editor._new_world()
	studio._world_editor._world_id.text = "greenhaven"
	studio._world_editor._world_name.text = "Greenhaven"
	studio._world_editor._world_seed.text = "fixed-terrain"
	studio._world_editor._generator.select(1)
	studio._world_editor._references["biomes"].text = "biomes/forest.json"
	studio._world_editor._references["city"].text = "cities/greenhaven.json"
	studio._world_editor._prefabs.text = '{"biomes/forest.json":["prefabs/oak.json"]}'
	studio._world_editor._save_world()
	if studio._world_editor._world_file != "greenhaven.json" or studio._world_editor._world_dirty:
		_fail("save independent World")
		return
	studio._server_editor._new_floor()
	studio._server_editor._floor_id.text = "floor-four"
	for index in range(studio._server_editor._world_ref.item_count):
		if studio._server_editor._world_ref.get_item_text(index) == "worlds/greenhaven.json":
			studio._server_editor._world_ref.select(index)
	studio._server_editor._flags["city"].set_pressed_no_signal(true)
	studio._server_editor._apply_floor()
	if studio._server_editor._server["floors"].size() != 4:
		_fail("add floor")
		return
	studio._server_editor._move_floor(-1)
	if studio._server_editor._server["floors"][2]["id"] != "floor-four":
		_fail("move floor")
		return
	studio._server_editor._new_floor()
	studio._server_editor._floor_id.text = "floor-five"
	for index in range(studio._server_editor._world_ref.item_count):
		if studio._server_editor._world_ref.get_item_text(index) == "worlds/greenhaven.json":
			studio._server_editor._world_ref.select(index)
	studio._server_editor._flags["city"].set_pressed_no_signal(false)
	studio._server_editor._flags["grand_dungeon"].set_pressed_no_signal(false)
	studio._server_editor._apply_floor()
	studio._server_editor._save_server()
	var path := workspace.path_join("servers/official.json")
	var result := ServerConfig.load_file(path)
	if result.has("error") or result["worlds"].size() != 5 or studio._server_editor._server_dirty:
		_fail("save Server")
		return
	if result["worlds"][2]["definition"]["id"] != "greenhaven" or result["worlds"][4]["definition"]["id"] != "greenhaven":
		_fail("reuse world definition")
		return
	var original := FileAccess.get_file_as_string(path)
	var broken: Dictionary = result["data"].duplicate(true)
	broken["floors"][0]["world"] = "worlds/missing.json"
	if ServerConfig.save_file(path, broken).is_empty() or FileAccess.get_file_as_string(path) != original:
		_fail("reject dangling world without replacing saved file")
		return
	broken = result["data"].duplicate(true)
	broken["floors"][0]["id"] = broken["floors"][1]["id"]
	if ServerConfig.save_file(path, broken).is_empty():
		_fail("duplicate floor")
		return
	var registry := Registry.new()
	if registry.initialize(path, workspace.path_join("studio-test.sqlite3"), "studio", "seed") != OK:
		_fail("runtime load")
		return
	if registry.seed_for("floor-four") != registry.seed_for("floor-five"):
		_fail("fixed seed reuse")
		return
	for id in ["world-1", "world-2", "floor-four", "world-3"]:
		var unlocked := await registry.complete_grand_dungeon(id)
		if not unlocked.has("unlocked"):
			_fail("unlock floor chain")
			return
	if (await registry.complete_grand_dungeon("floor-five")).get("error") != "grand_dungeon_disabled":
		_fail("feature flag")
		return
	var state_path := workspace.path_join("studio-test.sqlite3")
	var renamed: Dictionary = result["worlds"][2]["definition"].duplicate(true)
	renamed["name"] = "Greenhaven Renamed"
	var world_path := workspace.path_join("worlds/greenhaven.json")
	if WorldConfig.save_file(world_path, renamed) != "":
		_fail("rename")
		return
	var restored := Registry.new()
	if restored.initialize(path, state_path, "studio", "seed") != OK:
		_fail("presentation rename must preserve save")
		return
	renamed["seed"] = "incompatible"
	if WorldConfig.save_file(world_path, renamed) != "":
		_fail("changed seed fixture")
		return
	var incompatible := Registry.new()
	if incompatible.initialize(path, state_path, "studio", "seed") == OK:
		_fail("reject changed unlocked generation")
		return
	renamed["seed"] = "fixed-terrain"
	if WorldConfig.save_file(world_path, renamed) != "":
		_fail("restore fixture")
		return
	if DisplayServer.get_name() != "headless":
		studio._server_editor._select_floor(2)
		await _capture("studio-servers")
		var tabs := studio.find_child("Editors", true, false) as TabContainer
		tabs.current_tab = 1
		studio._world_editor._load_world("greenhaven.json")
		await _capture("studio-worlds")
	print("STUDIO_TESTS_PASSED")
	quit()


func _capture(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png("res://build/evidence/" + name + ".png") != OK:
		_fail("capture " + name)


func _fail(reason: String) -> void:
	push_error("Studio test: " + reason)
	quit(1)
