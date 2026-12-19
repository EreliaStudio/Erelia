extends SceneTree

const App = preload("res://applications/content_studio/studio_app.gd")
const PageLayout = preload("res://applications/content_studio/studio_page_layout.gd")

const Output := "/tmp/opencode/ere88-evidence/"
const FramesDir := Output + "frames/"

var _sequence := 0


func _initialize() -> void:
	call_deferred("_run")


func _fail(message: String) -> void:
	push_error("ERE-88 capture: " + message)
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


func _scroll_inspector(page) -> void:
	var bar: VScrollBar = page._inspector_scroll.get_v_scroll_bar()
	if bar != null:
		page._inspector_scroll.scroll_vertical = int(bar.max_value)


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
	page._slots_uv_toggle.pressed.emit()
	page._select_face(0, false)
	await process_frame
	_scroll_inspector(page)
	await process_frame
	await _seq_frame()
	await _shot("01-slots-uv-panel")

	page._select_face(1, true)
	await process_frame
	await _seq_frame()
	for i in range(page._slot_select.item_count):
		if page._slot_select.get_item_text(i) == "top":
			page._slot_select.select(i)
			break
	page._assign_slot()
	await process_frame
	_scroll_inspector(page)
	await process_frame
	await _seq_frame()
	await _shot("02-shared-slot-assigned")

	page._select_face(0, false)
	page._slots_uv_panel.visible = true
	page._uv_editor.size = Vector2(210, 210)
	var uv_before: Array = page._document.data["polygons"][0]["vertices"][0]["uv"]
	var start: Vector2 = page._uv_editor._point_for(Vector2(float(uv_before[0]), float(uv_before[1])))
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = start
	page._uv_editor._gui_input(press)
	var motion := InputEventMouseMotion.new()
	motion.position = start + Vector2(28, -18)
	page._uv_editor._gui_input(motion)
	await process_frame
	await _seq_frame()
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = motion.position
	page._uv_editor._gui_input(release)
	await process_frame
	_scroll_inspector(page)
	await process_frame
	await _shot("03-uv-edited")

	page._select_face(1, false)
	page._slot_new_edit.text = "accent"
	page._add_slot()
	await process_frame
	_scroll_inspector(page)
	await process_frame
	await _seq_frame()
	await _shot("04-slot-binding-error")

	page._orientation_preview.select(3)
	page._orientation_preview.item_selected.emit(3)
	await process_frame
	await _seq_frame()
	await _shot("05-orientation-preview")
	page._orientation_preview.select(0)
	page._orientation_preview.item_selected.emit(0)
	await process_frame

	root.size = Vector2i(960, 640)
	await process_frame
	await process_frame
	await process_frame
	if not page._layout.is_compact():
		_fail("layout did not enter compact mode at 960x640")
		return
	page._toggle_drawer(PageLayout.Drawer.INSPECTOR)
	await process_frame
	_scroll_inspector(page)
	await process_frame
	await process_frame
	await _shot("06-compact-uv-inspector")
	page._toggle_drawer(PageLayout.Drawer.INSPECTOR)
	print("SHAPES_UV_CAPTURE_PASSED frames=" + str(_sequence))
	quit()
