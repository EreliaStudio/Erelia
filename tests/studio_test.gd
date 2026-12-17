extends SceneTree

const Behavior = preload("res://shared/entities/monster_behavior.gd")
const Studio = preload("res://applications/content_studio/studio.gd")
const ServerConfig = preload("res://shared/server_config.gd")
const WorldConfig = preload("res://shared/world_config.gd")
const Registry = preload("res://applications/server/world/world_registry.gd")
const JsonFile = preload("res://shared/content_json.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := Studio.new()
	root.add_child(studio)
	var workspace := OS.get_environment("TEST_STUDIO_ROOT")
	studio._creating = true
	studio._workspace_selected(workspace)
	var behavior_editor := studio._behavior_editor
	var behavior := Behavior.load_config(workspace)
	if behavior.has("error") or not FileAccess.file_exists(workspace.path_join("behaviors/monster.json")):
		_fail("create behavior workspace")
		return
	behavior.vision_distance = 15.0
	behavior_editor.form.value = behavior.duplicate(true)
	behavior_editor.asset_id.text = "monster"
	behavior_editor.save()
	if Behavior.load_config(workspace).vision_distance != 15.0:
		_fail("behavior save and reload")
		return
	behavior.vision_distance = -1.0
	behavior_editor.form.value = behavior.duplicate(true)
	behavior_editor.asset_id.text = "monster"
	behavior_editor.save()
	if Behavior.load_config(workspace).vision_distance != 15.0:
		_fail("invalid behavior overwrote valid configuration")
		return
	behavior_editor.open_workspace(workspace)
	var editor := studio._world_editor
	if editor._world_files.item_count != 4 or not FileAccess.file_exists(workspace.path_join("creatures/hero.gltf.txt")) or not FileAccess.file_exists(workspace.path_join("dungeons/citadel.json")) or not FileAccess.file_exists(workspace.path_join("prefabs/city-guild-hall-2.json")) or not FileAccess.file_exists(workspace.path_join("cities/default.json")) or studio._workspace.text != workspace:
		_fail("create workspace")
		return
	var tabs := studio.find_child("Editors", true, false) as TabContainer
	if tabs.get_tab_count() != 15 or tabs.get_tab_title(10) != "Creatures" or tabs.get_tab_title(8) != "Octotiles" or tabs.get_tab_title(9) != "Dungeon Definitions" or tabs.get_tab_title(7) != "Dungeon Rooms" or tabs.get_tab_title(0) != "Worlds":
		_fail("Worlds and asset tabs")
		return
	editor._load_world("world-4.json")
	if editor._collect_world().get("islands", {}).get("outline") != "coastal":
		_fail("coastline round trip")
		return
	var generation := studio._world_generation
	generation._templates.select(3)
	generation._template_changed(3)
	if generation._size_preset.get_selected_id() != 150 or generation._camps.value != 12 or generation._dungeons.value != 4:
		_fail("coastal generation defaults")
		return
	print("STUDIO_WORLD_PREVIEW_START")
	editor._load_world("world-2.json")
	if editor._generator.selected != 2 or int(editor._island_fields["count"].value) != 3:
		_fail("floating island authoring fields")
		return
	editor._preview_world()
	print("STUDIO_WORLD_PREVIEW_BUILT: " + studio._status.text)
	if editor._overview._preview._model.mesh == null:
		_fail("world overview geometry")
		return
	if DisplayServer.get_name() != "headless":
		await process_frame
		await RenderingServer.frame_post_draw
		await process_frame
		await RenderingServer.frame_post_draw
		var preview_image := editor._preview_dialog.get_texture().get_image()
		if preview_image == null or preview_image.save_png("res://build/evidence/studio-world-overview.png") != OK:
			_fail("world overview capture")
			return
	editor._preview_dialog.hide()
	print("STUDIO_WORLD_PREVIEW_DONE")
	editor._new_world()
	editor._world_id.text = "greenhaven"
	editor._world_name.text = "Greenhaven"
	editor._world_seed.text = "fixed-terrain"
	editor._generator.select(2)
	editor._island_fields["count"].value = 2
	editor._references["biomes"].text = "biomes/forest.json"
	editor._prefabs.text = '{"biomes/forest.json":["prefabs/oak.json"]}'
	editor._save_world()
	if FileAccess.file_exists(workspace.path_join("worlds/greenhaven.json")):
		_fail("missing prefab must be rejected")
		return
	editor._prefabs.text = '{"biomes/forest.json":["prefabs/tree.json"]}'
	editor._save_world()
	if editor._world_file != "greenhaven.json" or editor._world_dirty or editor._world.get("islands", {}).get("count") != 2:
		_fail("save independent World: " + studio._status.text)
		return
	editor._city_interval.value = 2
	editor._save_policy()
	var path := workspace.path_join("servers/official.json")
	var policy := ServerConfig.load_file(path)
	if policy.has("error") or policy["data"]["worlds_between_cities"] != 2:
		_fail("save cadence")
		return
	# Seven floors are sufficient to verify two full intervals.
	policy["data"]["floor_count"] = 7
	if ServerConfig.save_file(path, policy["data"]) != "":
		_fail("seven floor policy")
		return
	var result := ServerConfig.compose(path, "seed", {})
	if result.has("error") or result["worlds"].size() != 7:
		_fail("compose automatic plan")
		return
	for i in range(7):
		var item: Dictionary = result["worlds"][i]
		if item["id"] != "world-%d" % (i + 1) or item["features"]["city"] != (i % 3 == 0):
			_fail("city interval")
			return
	if ServerConfig.compose(path, "seed", {}) != result:
		_fail("deterministic selection")
		return
	var specialized: Dictionary = policy["data"].duplicate(true)
	specialized["city_definitions"] = {"world-1": "cities/smithing.json", "world-4": "cities/arcane.json"}
	if ServerConfig.save_file(path, specialized) != "" or not FileAccess.file_exists(workspace.path_join("cities/smithing.json")):
		_fail("specialized policy authoring")
		return
	var special := ServerConfig.compose(path, "seed", {})
	if special.has("error") or special["worlds"][0]["definition"].get("city_definition") != "cities/smithing.json" or special["worlds"][3]["definition"].get("city_definition") != "cities/arcane.json":
		_fail("floor-specific city catalogs")
		return
	for i in range(7):
		if special["worlds"][i]["definition"]["id"] != result["worlds"][i]["definition"]["id"]:
			_fail("city specialization changes terrain selection")
			return
	specialized["city_definitions"]["world-2"] = "cities/arcane.json"
	if ServerConfig.validate(specialized).is_empty() or ServerConfig.save_file(path, policy["data"]) != "":
		_fail("reject non-city floor and restore policy")
		return
	var state_path := workspace.path_join("studio-test.sqlite3")
	var registry := Registry.new()
	if registry.initialize(path, state_path, "studio", "seed") != OK:
		_fail("runtime load")
		return
	if not (await registry.complete_grand_dungeon("world-1")).has("unlocked"):
		_fail("unlock next floor")
		return
	var arrival := Vector3(12.5, 8.0, 15.5)
	if await registry.join("test-player", "Test") != OK or await registry.travel("test-player", "world-2", arrival) != "":
		_fail("player travel")
		return
	var added := WorldConfig.create("new-template", "New template")
	if WorldConfig.save_file(workspace.path_join("worlds/new-template.json"), added) != "":
		_fail("add candidate")
		return
	var restored := Registry.new()
	if restored.initialize(path, state_path, "studio", "seed") != OK or restored.catalog() != registry.catalog():
		_fail("saved plan must not reroll")
		return
	if await restored.join("test-player", "Test") != OK or restored.player("test-player").world_id != "world-2" or restored.player("test-player").saved_position != arrival:
		_fail("restore membership")
		return
	for item in result["worlds"]:
		if restored.seed_for(item["id"]) != registry.seed_for(item["id"]):
			_fail("restore seed")
			return
	var changed: Dictionary = policy["data"].duplicate(true)
	changed["worlds_between_cities"] = 0
	if ServerConfig.save_file(path, changed) != "":
		_fail("change cadence fixture")
		return
	var all_cities := ServerConfig.compose(path, "seed", {})
	if all_cities.has("error"):
		_fail("zero interval")
		return
	# Changing the city cadence must not change the terrain-template draw.
	# Compose against the original pool for this comparison.
	if DirAccess.remove_absolute(workspace.path_join("worlds/new-template.json")) != OK:
		_fail("remove added candidate")
		return
	all_cities = ServerConfig.compose(path, "seed", {})
	if all_cities.has("error"):
		_fail("compose with all cities")
		return
	for i in range(all_cities["worlds"].size()):
		var item: Dictionary = all_cities["worlds"][i]
		if not item["features"]["city"] or item["definition"] != result["worlds"][i]["definition"]:
			_fail("city cadence must not constrain terrain selection")
			return
	# A single reusable terrain can host alternating city and wilderness floors.
	var single_root := workspace.path_join("single-template")
	for folder in ["servers", "worlds"]:
		if DirAccess.make_dir_recursive_absolute(single_root.path_join(folder)) != OK:
			_fail("single-template workspace")
			return
	var single := WorldConfig.create("only-world", "Only World")
	if WorldConfig.save_file(single_root.path_join("worlds/only-world.json"), single) != "":
		_fail("single terrain save")
		return
	var single_path := single_root.path_join("servers/official.json")
	if ServerConfig.save_file(single_path, policy["data"]) != "":
		_fail("single policy save")
		return
	var loaded_single := WorldConfig.load_file(single_root.path_join("worlds/only-world.json"))
	if loaded_single.has("error"):
		_fail("single terrain round trip")
		return
	var single_plan := ServerConfig.compose(single_path, "seed", {})
	if single_plan.has("error"):
		_fail("single reusable terrain")
		return
	for i in range(7):
		var item: Dictionary = single_plan["worlds"][i]
		if item["definition"] != loaded_single["data"] or item["features"]["city"] != (i % 3 == 0):
			_fail("same terrain with and without city")
			return
	var incompatible := Registry.new()
	if incompatible.initialize(path, state_path, "studio", "seed") == OK:
		_fail("reject changed policy for existing server")
		return
	if ServerConfig.save_file(path, policy["data"]) != "":
		_fail("restore policy")
		return
	if DisplayServer.get_name() != "headless":
		editor._load_world("greenhaven.json")
		await process_frame
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if image == null or image.save_png("res://build/evidence/studio-worlds.png") != OK:
			_fail("capture")
			return
	print("STUDIO_TESTS_PASSED")
	quit()


func _fail(reason: String) -> void:
	push_error("Studio test: " + reason)
	quit(1)
