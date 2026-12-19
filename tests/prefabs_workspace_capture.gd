extends SceneTree

const App = preload("res://applications/content_studio/studio_app.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const PageLayout = preload("res://applications/content_studio/studio_page_layout.gd")

const Output := "/tmp/opencode/ere91-evidence/"
const FramesDir := Output + "frames/"

var _sequence := 0


func _initialize() -> void:
	call_deferred("_run")


func _fail(message: String) -> void:
	push_error("ERE-91 capture: " + message)
	quit(1)


func _capture(path: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty() or image.save_png(path) != OK:
		_fail("capture " + path)
		quit(1)


func _shot(name: String) -> void:
	await _capture(Output + name + ".png")


func _seq_frame() -> void:
	await _capture(FramesDir + "seq-%03d.png" % _sequence)
	_sequence += 1


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for filename in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(filename))
	for directory in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(directory))
	DirAccess.remove_absolute(path)


func _aim_and_place(page, from: Vector3, look_at: Vector3) -> bool:
	page._view.set_camera_pose(from, look_at)
	page._view._update_target()
	return page._view.place_at_target()


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		_fail("a graphical display is required")
		return
	_remove_tree(Output)
	DirAccess.make_dir_recursive_absolute(FramesDir)
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(1600, 1000)
	var app := App.new()
	app.configure(Output + "workspaces")
	root.add_child(app)
	app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	var error := app.create_workspace("review")
	if not error.is_empty():
		_fail("workspace creation: " + error)
		return
	await process_frame
	await process_frame
	var page = app._shell.current_page()
	if page == null or page.page_id() != "prefabs":
		_fail("Prefabs page not active")
		return

	page._open_prefab("city-forge-1")
	await process_frame
	await process_frame
	await _shot("01-prefab-loaded")

	page._new_draft()
	page._active_slot = 0
	page._active_air = false
	page._hotbar_slots[0] = "voxels/grass-block.json"
	page._view.set_active_block("voxels/grass-block.json")
	page._view.set_orientation(0)
	if not _aim_and_place(page, Vector3(0.5, 2.7, 4.4), Vector3(0.5, 0.0, 0.5)):
		_fail("first above-plane placement failed")
		return
	await _seq_frame()
	if not _aim_and_place(page, Vector3(0.5, 2.7, 4.4), Vector3(0.5, 0.0, 0.5)):
		_fail("stacked above-plane placement failed")
		return
	await _seq_frame()
	if not _aim_and_place(page, Vector3(0.5, -2.7, 4.4), Vector3(0.5, 0.0, 0.5)):
		_fail("below-plane placement failed")
		return
	await _seq_frame()
	page._hotbar_slots[0] = "voxels/stone-block.json"
	page._view.set_active_block("voxels/stone-block.json")
	page._view.set_orientation(2)
	if not _aim_and_place(page, Vector3(1.5, 2.7, 4.4), Vector3(1.5, 0.0, 0.5)):
		_fail("second block placement failed")
		return
	await _seq_frame()
	page._view.set_camera_pose(Vector3(4.0, 3.0, 5.4), Vector3(0.6, -0.1, 0.6))
	page._view._update_target()
	await _shot("02-signed-workspace-placement")

	page._view.set_camera_pose(Vector3(4.8, 3.5, 7.0), Vector3(0.6, 0.1, 0.6))
	page._view._update_target()
	page._view.rotate_orientation()
	await _seq_frame()
	page._view.set_orientation(5)
	page._view._update_target()
	await _seq_frame()
	page._view.place_at_target()
	await _seq_frame()
	page._view.flip_orientation()
	await _seq_frame()
	page._view.rotate_orientation()
	await _seq_frame()
	page._view.set_camera_pose(Vector3(-2.5, 3.0, 6.5), Vector3(0.8, 0.2, 0.8))
	page._view._update_target()
	await _seq_frame()
	page._view.rotate_orientation()
	await _seq_frame()
	page._view.pick_at_target()
	await _seq_frame()
	page._active_air = true
	page._view.set_active_block(Prefab.AIR)
	page._view._update_target()
	await _seq_frame()
	page._view.place_at_target()
	await _seq_frame()
	page.undo()
	await _seq_frame()
	page.redo()
	await _seq_frame()
	page._on_hotbar_slot_clicked(0)
	await process_frame
	await process_frame
	page._inventory_search.text = "stone"
	page._refresh_inventory_list("stone")
	await process_frame
	await _shot("03-inventory-search")
	await _seq_frame()
	page._assign_inventory_index(0)
	await process_frame
	await _seq_frame()

	page._open_prefab("world-portal")
	await process_frame
	await process_frame
	await _shot("04-loaded-prefab-markers")

	root.size = Vector2i(960, 640)
	await process_frame
	await process_frame
	await process_frame
	if not page._layout.is_compact():
		_fail("layout did not enter compact mode at 960x640")
		return
	await _shot("05-compact-workspace")
	page._toggle_drawer(PageLayout.Drawer.LIBRARY)
	await process_frame
	await process_frame
	await _shot("06-compact-library-drawer")
	page._toggle_drawer(PageLayout.Drawer.LIBRARY)
	await process_frame
	page._toggle_drawer(PageLayout.Drawer.INSPECTOR)
	await process_frame
	await process_frame
	await _shot("07-compact-inspector-drawer")
	page._toggle_drawer(PageLayout.Drawer.INSPECTOR)
	await process_frame

	root.size = Vector2i(1600, 1000)
	await process_frame
	await process_frame
	page._open_prefab("cottage")
	page._hotbar_slots[0] = "voxels/stone-block.json"
	page._active_slot = 0
	page._active_air = false
	page._view.set_active_block("voxels/stone-block.json")
	page._on_place_requested(Vector3i(2, 5, 2))
	await process_frame
	if not page._document.cells.is_empty():
		page._on_erase_requested(page._document.cells.keys()[0])
	await process_frame
	await _shot("08-loaded-prefab-dirty")
	var save_error := page.save()
	if not save_error.is_empty():
		_fail("save failed: " + save_error)
		return
	await process_frame
	await _shot("09-loaded-prefab-saved")
	print("PREFABS_WORKSPACE_CAPTURE_PASSED frames=" + str(_sequence))
	quit()
