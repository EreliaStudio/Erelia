extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Sandbox = preload("res://applications/content_studio/behavior_sandbox.gd")
const Behavior = preload("res://shared/entities/monster_behavior.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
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


# Render the real sandbox in an isolated viewport with a static background.
# The hidden baseline proves no pixels outside the control are changed.
# The unclipped positive control proves that the selected ranges actually
# would overflow, rather than passing on a scene with nothing to clip.
func _clip_regression(workspace: String, profile: Profile) -> bool:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1100, 1100)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var background := ColorRect.new()
	background.color = Color("#451652")
	background.size = Vector2(viewport.size)
	viewport.add_child(background)
	var sandbox := Sandbox.new()
	viewport.add_child(sandbox)
	sandbox.position = Vector2(350, 350)
	for index in range(2):
		sandbox.size = Vector2(320, 320) if index == 0 else Vector2(460, 400)
		var config := Behavior.defaults()
		if index == 1:
			config.leash_radius = 48.0
			config.vision_distance = 32.0
			config.vision_angle = 300.0
		if not sandbox.clip_contents or not sandbox.start(workspace, config, profile).is_empty():
			viewport.queue_free()
			return false
		for tick in range(120):
			await physics_frame
			if sandbox.controller != null:
				break
		if sandbox.controller == null or sandbox._config != config:
			viewport.queue_free()
			return false
		sandbox.set_physics_process(false)
		sandbox.hide()
		var baseline := await _viewport_image(viewport)
		sandbox.show()
		sandbox.queue_redraw()
		var clipped := await _viewport_image(viewport)
		sandbox.clip_contents = false
		sandbox.queue_redraw()
		var unclipped := await _viewport_image(viewport)
		sandbox.clip_contents = true
		var bounds := Rect2i(Vector2i(sandbox.position), Vector2i(sandbox.size))
		var strips: Array[Rect2i] = [
			Rect2i(0, 0, viewport.size.x, bounds.position.y),
			Rect2i(0, bounds.end.y, viewport.size.x, viewport.size.y - bounds.end.y),
			Rect2i(0, bounds.position.y, bounds.position.x, bounds.size.y),
			Rect2i(bounds.end.x, bounds.position.y, viewport.size.x - bounds.end.x, bounds.size.y)]
		var overflow := false
		for strip in strips:
			var reference := baseline.get_region(strip).get_data()
			if clipped.get_region(strip).get_data() != reference:
				print("SANDBOX_CLIP_LEAK ", index, " ", strip)
				viewport.queue_free()
				return false
			overflow = overflow or unclipped.get_region(strip).get_data() != reference
		var inside := bounds.grow(-2)
		if not overflow or clipped.get_region(inside).get_data() != unclipped.get_region(inside).get_data() or clipped.get_region(inside).get_data() == baseline.get_region(inside).get_data():
			print("SANDBOX_CLIP_INVALID_CONTROL ", index, " overflow=", overflow)
			viewport.queue_free()
			return false
		sandbox.stop()
		print("SANDBOX_CLIP_PIXELS_PASSED size=", bounds.size, " leash=", config.leash_radius)
	viewport.queue_free()
	return true


func _viewport_image(viewport: SubViewport) -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()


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
	await _shot("behavior-sandbox-clipped")
	var profile: Profile = behavior.sandbox._profile
	behavior.sandbox.stop()
	if not _dry_run and not await _clip_regression(workspace, profile):
		_fail("sandbox overflow pixel regression")
		return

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
