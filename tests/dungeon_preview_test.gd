extends SceneTree

const Room = preload("res://shared/voxel/dungeon_room.gd")
const Composer = preload("res://shared/voxel/site_composer.gd")
const Studio = preload("res://applications/content_studio/studio.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := Studio.new()
	root.add_child(studio)
	var workspace := OS.get_environment("TEST_STUDIO_ROOT")
	if workspace.is_empty():
		workspace = OS.get_user_data_dir().path_join("preview-" + Crypto.new().generate_random_bytes(8).hex_encode())
		DirAccess.make_dir_recursive_absolute(workspace)
	studio._creating = true
	studio._workspace_selected(workspace)
	studio._dungeon_editor.load_asset("composite-demo.json")
	var editor := studio._dungeon_editor
	editor.save()
	if editor.dirty or Composer.new(workspace).dungeon("dungeons/composite-demo.json").has("error"):
		push_error("Dungeon definition round-trip failed: " + studio._status.text)
		quit(1)
		return
	editor.load_asset("composite-demo.json")
	var folder := OS.get_environment("DUNGEON_PREVIEW_OUTPUT")
	if folder.is_empty():
		folder = OS.get_user_data_dir()
	editor._seed.text = "composite-5"
	editor.generate_preview()
	if editor._preview._image == null:
		push_error("Dungeon preview failed: " + studio._status.text)
		quit(1)
		return
	var image: Image = editor._preview._image
	var distinct: Dictionary = {}
	for y in range(0, image.get_height(), 10):
		for x in range(0, image.get_width(), 10):
			distinct[image.get_pixel(x, y)] = true
	if distinct.size() < 5 or editor._preview.export_png(folder.path_join("Erelia-Dungeon-Preview.png")) != OK:
		push_error("Dungeon export is empty or failed")
		quit(1)
		return
	studio._room_editor.load_asset("composite-boss.json")
	studio._room_editor.save()
	var composite := Room.load_file(workspace, "rooms/composite-boss.json")
	if studio._room_editor.dirty or composite.has("error") or composite.composite_variants.size() != 4:
		push_error("Composite editor round-trip failed: " + studio._status.text)
		quit(1)
		return
	studio._room_editor.load_asset("composite-boss.json")
	studio._room_editor._variant.value = 3
	studio._room_editor.preview_room()
	if studio._room_editor._preview.export_png(folder.path_join("Erelia-Composite-Boss.png")) != OK:
		push_error("Composite preview export failed")
		quit(1)
		return
	studio._octotile_editor.load_asset("corridor-stone.json")
	studio._octotile_editor._pattern.select(4)
	studio._octotile_editor.generate_preview()
	if studio._octotile_editor._preview.export_png(folder.path_join("Erelia-Octotile-Cross.png")) != OK:
		push_error("Octotile preview export failed")
		quit(1)
		return
	print("DUNGEON_PREVIEW_TEST_PASSED")
	quit()
