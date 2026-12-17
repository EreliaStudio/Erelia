extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Output := "res://build/evidence/studio/"
var _dry_run := "--dry-run" in OS.get_cmdline_user_args()
var _failed := false


func _initialize() -> void:
	create_timer(180.0).timeout.connect(func() -> void: _fail("capture timeout"))
	call_deferred("_run")


func _fail(reason: String) -> void:
	_failed = true
	push_error("STUDIO_EVIDENCE: " + reason)
	quit(1)


func _shot(filename: String) -> void:
	await process_frame
	if _dry_run:
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty() or image.save_png(Output + filename + ".png") != OK:
		_fail("capture " + filename)


func _run() -> void:
	if not _dry_run and DisplayServer.get_name() == "headless":
		_fail("a graphical display is required")
		return
	var workspace := OS.get_environment("TEST_STUDIO_ROOT")
	if workspace.is_empty():
		_fail("TEST_STUDIO_ROOT required")
		return
	DirAccess.make_dir_recursive_absolute(Output)
	root.size = Vector2i(1600, 1000)
	var studio := Studio.new()
	root.add_child(studio)
	studio._creating = true
	studio._workspace_selected(workspace)
	if studio._workspace.text != workspace:
		_fail("create workspace")
		return
	var tabs := studio.find_child("Editors", true, false) as TabContainer
	var names := ["worlds", "shapes", "textures", "voxels", "prefabs", "biomes", "world-generation", "rooms", "octotiles", "dungeons", "creatures", "cities", "camps", "behaviors", "entities"]
	if tabs.get_tab_count() != names.size():
		_fail("editor count")
		return
	for i in range(names.size()):
		tabs.current_tab = i
		if i == 7:
			studio._room_editor.preview_room()
		elif i == 8:
			studio._octotile_editor.generate_preview()
		elif i == 12:
			studio._camp_editor.generate_preview()
		await _shot("editor-" + names[i])
		if _failed:
			return

	tabs.current_tab = 4
	var prefab := studio._prefab_editor
	prefab.new_asset()
	prefab.asset_id.text = "evidence-prefab"
	prefab._palette.select(0)
	for i in range(12):
		prefab._edit_cell(Vector3i(i % 4, int(i / 8), int(i / 4) % 2), false)
		await _shot("prefab-%03d" % i)
	prefab.save()
	if prefab.dirty:
		_fail("prefab save: " + studio._status.text)
		return

	tabs.current_tab = 10
	var creature := studio._creature_editor
	for i in range(creature._files.item_count):
		if creature._files.get_item_text(i) == "monster":
			creature._load_selected(i)
			break
	for i in range(creature._parts.item_count):
		if creature._parts.get_item_text(i) == "Torso/Head":
			creature._parts.select(i)
			creature._select_part(i)
			break
	if creature._parts.selected < 0:
		_fail("missing articulated head")
		return
	creature._creature.play_state("walk")
	for i in range(16):
		creature._scale[0].value = 1.35 + i * 0.05
		await create_timer(0.10).timeout
		await _shot("creature-%03d" % i)
	creature._save()
	if creature.is_dirty():
		_fail("creature save")
		return

	tabs.current_tab = 13
	var behavior := studio._behavior_editor
	var distance := behavior.form.find_children("*", "SpinBox", true, false)[0] as SpinBox
	distance.value = 16.0
	behavior.save()
	if behavior.dirty:
		_fail("behavior save")
		return
	behavior._start_sandbox()
	for i in range(36):
		await create_timer(0.12).timeout
		if i == 16 and behavior.sandbox.controller != null:
			var click := InputEventMouseButton.new()
			click.button_index = MOUSE_BUTTON_LEFT
			click.pressed = true
			click.position = behavior.sandbox._origin() + Vector2(22, 23) * behavior.sandbox._scale()
			behavior.sandbox._gui_input(click)
		await _shot("behavior-%03d" % i)
	if behavior.sandbox.controller == null:
		_fail("behavior sandbox")
		return
	behavior.sandbox.stop()

	tabs.current_tab = 9
	var dungeon := studio._dungeon_editor
	dungeon.load_asset("composite-demo.json")
	dungeon.duplicate_draft()
	dungeon.asset_id.text = "evidence-dungeon"
	dungeon._numbers.room_count.value = 9
	dungeon._seed.text = "composite-5"
	for i in range(4):
		await _shot("dungeon-%03d" % i)
	dungeon.save()
	if dungeon.dirty:
		_fail("dungeon save: " + studio._status.text)
		return
	dungeon.generate_preview()
	if dungeon._preview._image == null:
		_fail("custom dungeon generation: " + studio._status.text)
		return
	for i in range(4, 12):
		if i == 8:
			dungeon._preview._cutaway.button_pressed = false
		await _shot("dungeon-%03d" % i)
	if not _dry_run and dungeon._preview.export_png(Output + "custom-dungeon.png") != OK:
		_fail("custom dungeon PNG")
		return

	tabs.current_tab = 0
	var authored_world := studio._world_editor
	authored_world._load_world("world-1.json")
	authored_world.duplicate_world()
	authored_world._world_id.text = "evidence-world"
	authored_world._world_name.text = "Studio Evidence World"
	authored_world._references.minor_dungeons.text = "dungeons/evidence-dungeon.json"
	authored_world._save_world()
	if authored_world._world_file != "evidence-world.json":
		_fail("authored world save: " + studio._status.text)
		return
	tabs.current_tab = 6
	var world := studio._world_generation
	for i in range(world._templates.item_count):
		if world._templates.get_item_text(i) == "evidence-world.json":
			world._templates.select(i)
			world._template_changed(i)
			break
	world._size_x.value = 16
	world._size_z.value = 16
	world._relief.value = 48
	world._seed.text = "small-forest-02"
	world._city_enabled.button_pressed = true
	world._dungeons.value = 1
	world._grand_dungeon.button_pressed = true
	var scenario := world._compose_selected()
	if scenario.has("error"):
		_fail("world composition: " + scenario.error)
		return
	if not _dry_run:
		await world.render_archive(scenario, false, Vector2i(1600, 900))
		if world.export_png("world", Output + "world-isometric.png") != OK:
			_fail("isometric PNG")
			return
		var viewport: SubViewport = world._viewport
		var camera: Camera3D = world._camera
		viewport.size = Vector2i(1400, 1400)
		camera.size = float(maxi(scenario.terrain.dimensions.x, scenario.terrain.dimensions.z)) * 1.05
		camera.position = Vector3(0, 1000, 0)
		camera.far = 3000
		camera.look_at(Vector3.ZERO, Vector3.FORWARD)
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		if viewport.get_texture().get_image().save_png(Output + "world-top-down.png") != OK:
			_fail("top-down PNG")
			return
		world._tabs.current_tab = 2
		await _shot("world-generated")
	if not _failed:
		print("STUDIO_CONSOLIDATION_CAPTURE_PASSED")
		quit()
