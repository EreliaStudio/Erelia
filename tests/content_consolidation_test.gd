extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Behavior = preload("res://shared/entities/monster_behavior.gd")
const Fixtures = preload("res://shared/entities/fixture_catalog.gd")
const City = preload("res://applications/server/world/city_definition.gd")
const Camp = preload("res://shared/voxel/camp_definition.gd")
const Dependencies = preload("res://applications/content_studio/dependency_validation.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Stream = preload("res://applications/server/world/exploration_stream.gd")


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> bool:
	if not condition:
		push_error("CONSOLIDATION: " + message)
		quit(1)
	return condition


func _run() -> void:
	var start := Time.get_ticks_usec()
	var studio := Studio.new()
	root.add_child(studio)
	var startup_ms := float(Time.get_ticks_usec() - start) / 1000.0
	var workspace := OS.get_environment("TEST_STUDIO_ROOT")
	if workspace.is_empty():
		_fail("TEST_STUDIO_ROOT required")
		return
	studio._creating = true
	start = Time.get_ticks_usec()
	studio._workspace_selected(workspace)
	var workspace_ms := float(Time.get_ticks_usec() - start) / 1000.0
	if not _check(studio._workspace.text == workspace, "workspace creation"):
		return
	var world_editor := studio._world_editor
	world_editor.duplicate_world()
	world_editor._world_id.text = "test-world-copy"
	world_editor._save_world()
	if not _check(world_editor._world_file == "test-world-copy.json", "world copy saved"):
		return
	world_editor.rename_world("renamed-world")
	if not _check(FileAccess.file_exists(workspace.path_join("worlds/renamed-world.json")) and not FileAccess.file_exists(workspace.path_join("worlds/test-world-copy.json")), "world rename"):
		return
	world_editor.delete_world()
	if not _check(not FileAccess.file_exists(workspace.path_join("worlds/renamed-world.json")), "world delete"):
		return
	# Multiple authored root biomes must reach the native terrain graph.
	world_editor._load_world("world-1.json")
	world_editor.duplicate_world()
	world_editor._world_id.text = "multi-biome"
	world_editor._references.biomes.text = "biomes/forest.json, biomes/meadow.json"
	world_editor._save_world()
	if not _check(world_editor._world_file == "multi-biome.json", "multi-biome world saves: " + studio._status.text):
		return
	var multi: Dictionary = JsonFile.read(workspace.path_join("worlds/multi-biome.json")).data
	var terrain := Terrain.new()
	var terrain_error := terrain.configure(workspace, multi, "multi-seed", Chunk.catalog(workspace))
	if not _check(terrain_error.is_empty() and terrain.prepared.graph.definitions.has("meadow") and terrain.prepared.graph.order.size() == 2, "native multi-biome composition: " + terrain_error):
		return
	# Simulate a damaged external World dependency. An otherwise valid
	# upstream biome edit must fail closed instead of persisting blindly.
	var broken_world := multi.duplicate(true)
	broken_world.minor_dungeons = ["dungeons/nonexistent.json"]
	JsonFile.write(workspace.path_join("worlds/multi-biome.json"), broken_world)
	var biome_path := "biomes/forest.json"
	var initial_biome: Dictionary = JsonFile.read(workspace.path_join(biome_path)).data
	var candidate_biome := initial_biome.duplicate(true)
	candidate_biome.height.maximum += 1
	var dependency_error := Dependencies.check(workspace, biome_path, candidate_biome)
	if not _check("worlds/multi-biome.json" in dependency_error and JsonFile.read(workspace.path_join(biome_path)).data == initial_biome, "invalid World dependency blocks upstream write: " + dependency_error):
		return
	JsonFile.write(workspace.path_join("worlds/multi-biome.json"), multi)
	if not _check(Dependencies.check(workspace, biome_path, candidate_biome).is_empty(), "valid multi-biome dependency transaction"):
		return
	world_editor._load_world("multi-biome.json")
	world_editor.delete_world()
	var creature := studio._creature_editor
	creature.duplicate_creature()
	creature._id.text = "test-creature"
	creature._save()
	if not _check(FileAccess.file_exists(workspace.path_join("creatures/test-creature.json")), "creature copy"):
		return
	creature.rename_creature("renamed-creature")
	if not _check(FileAccess.file_exists(workspace.path_join("creatures/renamed-creature.json")) and not FileAccess.file_exists(workspace.path_join("creatures/test-creature.json")), "creature rename"):
		return
	creature.delete_creature()
	if not _check(not FileAccess.file_exists(workspace.path_join("creatures/renamed-creature.json")), "creature delete"):
		return
	var tabs := studio.find_child("Editors", true, false) as TabContainer
	tabs.current_tab = 2
	var texture := studio._texture_editor
	texture.duplicate_draft()
	texture.asset_id.text = "test-region"
	await process_frame
	texture._atlas.size = Vector2(320, 320)
	var bounds := texture._atlas_bounds()
	var pixel_scale := bounds.size / Vector2(texture._atlas_image.get_size())
	var begin := InputEventMouseButton.new()
	begin.button_index = MOUSE_BUTTON_LEFT
	begin.pressed = true
	begin.position = bounds.position + Vector2(2.5, 3.5) * pixel_scale
	texture._atlas_input(begin)
	var end := InputEventMouseButton.new()
	end.button_index = MOUSE_BUTTON_LEFT
	end.position = bounds.position + Vector2(6.5, 7.5) * pixel_scale
	texture._atlas_input(end)
	texture.save()
	if not _check(JsonFile.read(workspace.path_join("textures/test-region.json")).get("data", {}).get("rect") == [2.0, 3.0, 5.0, 5.0], "drag selects exact image pixels"):
		return
	var city := studio._city_editor
	city.load_asset("default.json")
	city.duplicate_draft()
	city.asset_id.text = "test-city"
	city.form.value.roads[1].width = 5
	city.save()
	var city_config := City.load_file(workspace, {}, "cities/test-city.json")
	if not _check(not city_config.has("error") and city_config.data.roads[1].width == 5, "city road style reaches runtime loader"):
		return
	city.form.value.roads[0].material = "voxels/missing.json"
	city.save()
	if not _check(city.status.text.begins_with("Road material") and City.load_file(workspace, {}, "cities/test-city.json").data.roads[1].width == 5, "invalid city not persisted"):
		return
	city.load_asset("test-city.json")
	city.rename_asset("renamed-city")
	if not _check(FileAccess.file_exists(workspace.path_join("cities/renamed-city.json")) and not FileAccess.file_exists(workspace.path_join("cities/test-city.json")), "unreferenced rename"):
		return
	city.delete_asset()
	if not _check(not FileAccess.file_exists(workspace.path_join("cities/renamed-city.json")), "unreferenced deletion"):
		return
	var camp := studio._camp_editor
	camp.load_asset("default.json")
	camp.duplicate_draft()
	camp.asset_id.text = "test-camp"
	camp.form.value.candidates[0].weight = 5
	camp.save()
	var kit := Camp.load_file(workspace, "camps/test-camp.json")
	if not _check(not kit.has("error"), "camp validator and saved definition"):
		return
	var composed := Camp.compose(kit, Vector3i.ZERO, "seed-a")
	if not _check(not composed.has("error") and composed.placements.size() == 4 and composed == Camp.compose(kit, Vector3i.ZERO, "seed-a"), "runtime camp reproducible"):
		return
	camp.seed_input.text = "seed-a"
	start = Time.get_ticks_usec()
	camp.generate_preview()
	var camp_ms := float(Time.get_ticks_usec() - start) / 1000.0
	if not _check(camp.preview._image != null and camp.preview._placements == composed.placements, "preview uses same WFC placements"):
		return
	camp.form.value.grid = [1, 1]
	camp.save()
	if not _check(Camp.load_file(workspace, "camps/test-camp.json").grid == Vector2i(2, 2), "impossible camp cannot overwrite valid data"):
		return
	var tent_path := "prefabs/camp-tent.json"
	var original: Dictionary = JsonFile.read(workspace.path_join(tent_path), 0).data
	var invalid := original.duplicate(true)
	invalid.size[0] = 5
	var rejected := Dependencies.check(workspace, tent_path, invalid)
	if not _check("camps/" in rejected and JsonFile.read(workspace.path_join(tent_path), 0).data == original, "dependent WFC constraints reject upstream change without writing"):
		return
	var behavior := studio._behavior_editor
	behavior.load_asset("monster.json")
	behavior.duplicate_draft()
	behavior.asset_id.text = "test-behavior"
	# Drive the actual SpinBox and signal, not only the data model.
	var distance := behavior.form.find_children("*", "SpinBox", true, false)[0] as SpinBox
	distance.value = 18.0
	behavior.save()
	var authored := Behavior.load_config(workspace, "behaviors/test-behavior.json")
	if not _check(not authored.has("error") and authored.vision_distance == 18.0, "graphical behavior save"):
		return
	var entities := studio._entity_editor
	entities.form.value.monster_behavior = "behaviors/test-behavior.json"
	entities.form.value.monster_profile.radius = 0.31
	entities.form.value.monster.model_id = "npc"
	entities.save_catalog()
	var loaded := Fixtures.load_config(workspace)
	if not _check(not loaded.has("error") and loaded.monster.model_id == "npc", "fixture model binding persisted"):
		return
	var stream := Stream.new()
	if not _check(stream.configure(workspace).is_empty() and stream._monster_config.vision_distance == 18.0 and is_equal_approx(stream._monster_profile.radius, 0.31) and Fixtures.definition(stream._fixture_catalog, "monster").model_id == "npc", "actual server config consumes behavior and profile"):
		return
	stream.navigation.close()
	behavior.delete_asset()
	if not _check(FileAccess.file_exists(workspace.path_join("behaviors/test-behavior.json")) and "referenced by" in behavior.status.text, "referenced behavior deletion rejected"):
		return
	entities.form.value.monster_profile.height = 0.2
	entities.save_catalog()
	if not _check(is_equal_approx(Fixtures.load_config(workspace).monster_profile.height, 1.8), "invalid physical profile cannot overwrite"):
		return
	tabs.current_tab = 13
	if not _check(behavior.sandbox.clip_contents and behavior._diagram.clip_contents and studio._texture_editor._atlas.clip_contents, "custom-drawn editor preview bounds"):
		return
	behavior._start_sandbox()
	for i in range(120):
		await physics_frame
		if behavior.sandbox.controller != null and behavior.sandbox.controller.state == 3 and behavior.sandbox.monster.position.distance_to(behavior.sandbox.controller.home) > 0.3:
			break
	if not _check(behavior.sandbox.controller != null and behavior.sandbox.controller.state == 3 and behavior.sandbox.monster.position.distance_to(behavior.sandbox.controller.home) > 0.3, "sandbox runs real authoritative chase"):
		return
	behavior.sandbox.stop()
	print("CONSOLIDATION_METRICS startup_ms=%.2f workspace_ms=%.2f camp_preview_ms=%.2f" % [startup_ms, workspace_ms, camp_ms])
	print("CONTENT_CONSOLIDATION_PASSED")
	quit()


func _fail(message: String) -> void:
	_check(false, message)
