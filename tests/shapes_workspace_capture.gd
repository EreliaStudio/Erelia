extends SceneTree

const App = preload("res://applications/content_studio/studio_app.gd")
const PageLayout = preload("res://applications/content_studio/studio_page_layout.gd")

const Output := "/tmp/opencode/ere87-evidence/"
const FramesDir := Output + "frames/"

var _sequence := 0


func _initialize() -> void:
	call_deferred("_run")


func _fail(message: String) -> void:
	push_error("ERE-87 capture: " + message)
	quit(1)


func _capture(path: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty() or image.save_png(path) != OK:
		_fail("capture " + path)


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


func _face_index(document, slot: String, normal_direction: Vector3) -> int:
	var polygons: Array = document.data.get("polygons", [])
	for i in range(polygons.size()):
		var frame: Dictionary = document.face_frame(i)
		if frame.is_empty():
			continue
		var normal: Vector3 = frame["normal"]
		if str(polygons[i].get("slot", "")) == slot and normal.dot(normal_direction) > 0.9:
			return i
	return -1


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
	if page == null or page.page_id() != "shapes":
		_fail("Shapes page not active")
		return
	await _shot("01-shapes-loaded")

	var top := _face_index(page._document, "top", Vector3.UP)
	page._on_face_picked(top)
	await _seq_frame()
	await _shot("02-face-selected")
	page._preset_select.select(0)
	page._mode_select.select(1)
	page._depth_spin.value = 0.25
	await _seq_frame()
	page._place_polygon()
	await _seq_frame()
	await _shot("03-extrusion-preview")
	page._apply_extrusion()
	await _seq_frame()
	await _shot("04-extrusion-applied")
	page.undo()
	await _seq_frame()
	page.redo()
	await _seq_frame()

	# Error state: adding material on the full cube top leaves the bounding cube.
	page._open_shape("cube")
	top = _face_index(page._document, "top", Vector3.UP)
	page._on_face_picked(top)
	page._preset_select.select(0)
	page._mode_select.select(0)
	page._depth_spin.value = 0.25
	page._place_polygon()
	await _seq_frame()
	await _shot("05-error-bounds")

	# Triangle Remove on a side face.
	page._open_shape("cube")
	var side := _face_index(page._document, "side", Vector3(0, 0, -1))
	if side < 0:
		side = _face_index(page._document, "side", Vector3(0, 0, 1))
	page._on_face_picked(side)
	page._preset_select.select(1)
	page._mode_select.select(1)
	page._depth_spin.value = 0.25
	page._place_polygon()
	page._apply_extrusion()
	await _seq_frame()
	await _shot("06-triangle-remove")

	# Chain an Add on the new top face of a slab.
	page._open_shape("slab")
	var slab_top := _face_index(page._document, "top", Vector3.UP)
	page._on_face_picked(slab_top)
	page._preset_select.select(0)
	page._mode_select.select(0)
	page._depth_spin.value = 0.25
	page._place_polygon()
	page._apply_extrusion()
	await _seq_frame()
	var cap := -1
	var cap_y := -1.0
	var polygons: Array = page._document.data.get("polygons", [])
	for i in range(polygons.size()):
		var frame: Dictionary = page._document.face_frame(i)
		if frame.is_empty():
			continue
		var normal: Vector3 = frame["normal"]
		if normal.dot(Vector3.UP) > 0.9 and float((frame["origin"] as Vector3).y) > cap_y:
			cap_y = float((frame["origin"] as Vector3).y)
			cap = i
	page._on_face_picked(cap)
	page._preset_select.select(1)
	page._mode_select.select(0)
	page._depth_spin.value = 0.1
	page._place_polygon()
	await _seq_frame()
	page._apply_extrusion()
	await _seq_frame()
	await _shot("07-chained-add")

	root.size = Vector2i(960, 640)
	await process_frame
	await process_frame
	await process_frame
	if not page._layout.is_compact():
		_fail("layout did not enter compact mode at 960x640")
		return
	await _shot("08-compact-workspace")
	page._toggle_drawer(PageLayout.Drawer.LIBRARY)
	await process_frame
	await process_frame
	await _shot("09-compact-library-drawer")
	page._toggle_drawer(PageLayout.Drawer.LIBRARY)
	await process_frame
	page._toggle_drawer(PageLayout.Drawer.INSPECTOR)
	await process_frame
	await process_frame
	await _shot("10-compact-inspector-drawer")
	page._toggle_drawer(PageLayout.Drawer.INSPECTOR)
	await process_frame
	root.size = Vector2i(1600, 1000)
	await process_frame
	await process_frame
	page._open_shape("cube")
	page._request_duplicate_shape()
	await process_frame
	await _shot("11-duplicate-draft")
	print("SHAPES_WORKSPACE_CAPTURE_PASSED frames=" + str(_sequence))
	quit()
