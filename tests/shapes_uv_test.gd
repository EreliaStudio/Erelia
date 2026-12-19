extends SceneTree

const App = preload("res://applications/content_studio/studio_app.gd")
const Shape = preload("res://shared/voxel/shape.gd")

var _failed := false


func _initialize() -> void:
	call_deferred("_run")


func _fail(message: String) -> void:
	_failed = true
	push_error("ERE-88 test: " + message)
	quit(1)


func _check(condition: bool, message: String) -> bool:
	if not condition:
		_fail(message)
	return condition


func _run() -> void:
	var temp := OS.get_environment("TEST_SHAPE_WORKSPACE")
	if temp.is_empty():
		temp = "/tmp/opencode/ere88-workspace-" + Crypto.new().generate_random_bytes(6).hex_encode()
	DirAccess.make_dir_recursive_absolute(temp)
	var app := App.new()
	app.configure(temp.path_join("workspaces"))
	root.add_child(app)
	app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	var error := app.create_workspace("uv-test")
	if not _check(error.is_empty(), "workspace creation failed: " + error):
		return
	await process_frame
	var page = app._shell.current_page()
	if not _check(page != null and page.page_id() == "shapes", "Shapes page not active"):
		return
	_check(not page._slots_uv_panel.visible, "Slots & UV panel should start collapsed")
	page._slots_uv_toggle.pressed.emit()
	_check(page._slots_uv_panel.visible, "Slots & UV panel did not expand")
	page._slots_uv_toggle.pressed.emit()
	_check(not page._slots_uv_panel.visible, "Slots & UV panel did not collapse")

	# Multiple face selection and shared slot assignment.
	page._select_face(0, false)
	page._select_face(1, true)
	_check(page._selected_faces.size() == 2 and page._selected_face == 1, "multi-face selection failed")
	_check(page._selected_faces_label.text.contains("1") and page._selected_faces_label.text.contains("2"), "selected faces label missing")
	_check(page._view._vertex_labels.get_child_count() > 0, "3D numbered handles missing")
	var original: Dictionary = page._document.snapshot()
	var target_slot_index := -1
	for i in range(page._slot_select.item_count):
		if page._slot_select.get_item_text(i) == "top":
			target_slot_index = i
			break
	_check(target_slot_index >= 0, "top slot missing")
	page._slot_select.select(target_slot_index)
	page._assign_slot()
	_check(page._document.data["polygons"][0]["slot"] == "top" and page._document.data["polygons"][1]["slot"] == "top", "shared slot assignment failed")
	_check(page.validate().is_empty(), "shared slot shape invalid: " + page._inspector_message.text)
	page.undo()
	_check(page._document.snapshot() == original, "undo slot assignment failed")
	page.redo()
	_check(page._document.data["polygons"][0]["slot"] == "top" and page._document.data["polygons"][1]["slot"] == "top", "redo slot assignment failed")

	# Bundled shape with referenced voxels must refuse a new slot with affected blocks.
	page._add_slot()
	page._slot_new_edit.text = "new-slot"
	page._add_slot()
	_check(page._document.data["slots"].has("new-slot") == false, "referenced shape accepted a new slot")
	_check(page._slot_error_label.visible and page._slot_error_label.text.contains("invalidate"), "slot binding error missing")
	_check(page._slot_affected_label.text.contains("grass-block") or page._slot_affected_label.text.contains("Affected blocks"), "affected blocks not shown")

	# UV drag through the real UV editor input path, undo/redo and validation.
	page._new_shape()
	page._id_edit.text = "uv-shape"
	page._on_id_changed("uv-shape")
	page._select_face(0, false)
	page._slots_uv_panel.visible = true
	page._uv_editor.size = Vector2(210, 210)
	page._uv_editor.set_vertices(page._document.data["polygons"][0]["vertices"])
	var before_uv: Array = page._document.data["polygons"][0]["vertices"][0]["uv"].duplicate()
	var uv_before: Dictionary = page._document.snapshot()
	var start: Vector2 = page._uv_editor._point_for(Vector2(float(before_uv[0]), float(before_uv[1])))
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = start
	page._uv_editor._gui_input(press)
	var motion := InputEventMouseMotion.new()
	motion.position = start + Vector2(30, -20)
	page._uv_editor._gui_input(motion)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = motion.position
	page._uv_editor._gui_input(release)
	var moved_uv: Array = page._document.data["polygons"][0]["vertices"][0]["uv"]
	_check(not is_equal_approx(float(moved_uv[0]), float(before_uv[0])) or not is_equal_approx(float(moved_uv[1]), float(before_uv[1])), "UV drag did not change vertex UV")
	_check(float(moved_uv[0]) >= 0.0 and float(moved_uv[0]) <= 1.0 and float(moved_uv[1]) >= 0.0 and float(moved_uv[1]) <= 1.0, "UV drag left 0-1")
	page.undo()
	_check(page._document.snapshot() == uv_before, "undo UV edit failed")
	page.redo()
	_check(page._document.data["polygons"][0]["vertices"][0]["uv"] == moved_uv, "redo UV edit failed")

	# Adding a slot on an unreferenced new shape succeeds and persists.
	page._slot_new_edit.text = "accent"
	page._add_slot()
	_check(page._document.data["slots"].has("accent"), "new slot missing on unreferenced shape")
	page._select_face(0, false)
	for i in range(page._slot_select.item_count):
		if page._slot_select.get_item_text(i) == "accent":
			page._slot_select.select(i)
			break
	page._assign_slot()
	_check(page._document.data["polygons"][0]["slot"] == "accent", "slot assignment to new slot failed")
	_check(page.save().is_empty(), "UV shape save failed: " + page._inspector_message.text)
	var saved := FileAccess.get_file_as_string(page._workspace.path_join("shapes/uv-shape.json"))
	page._open_shape("uv-shape")
	_check(page._document.data["polygons"][0]["slot"] == "accent", "saved slot did not reopen")
	var reopened_uv: Array = page._document.data["polygons"][0]["vertices"][0]["uv"]
	_check(is_equal_approx(float(reopened_uv[0]), float(moved_uv[0])) and is_equal_approx(float(reopened_uv[1]), float(moved_uv[1])), "saved UV did not reopen")
	moved_uv = reopened_uv

	# Invalid UV and missing slot binding produce diagnostics and do not overwrite the file.
	page._document.data["polygons"][0]["vertices"][0]["uv"] = [1.5, 0.0]
	_check(not page.save().is_empty(), "out-of-range UV save accepted")
	_check(FileAccess.get_file_as_string(page._workspace.path_join("shapes/uv-shape.json")) == saved, "invalid UV save modified file")
	page._document.data["polygons"][0]["vertices"][0]["uv"] = moved_uv
	page._document.data["slots"].erase("accent")
	_check(not page.validate().is_empty(), "missing slot binding accepted")
	_check(not page.save().is_empty(), "missing slot binding save accepted")
	_check(FileAccess.get_file_as_string(page._workspace.path_join("shapes/uv-shape.json")) == saved, "missing slot save modified file")

	# Secondary orientation and collision previews do not mutate the document.
	page._open_shape("cube")
	var snapshot: Dictionary = page._document.snapshot()
	page._orientation_preview.select(3)
	page._orientation_preview.item_selected.emit(3)
	_check(page._view._orientation == 3, "orientation preview not applied")
	_check(page._document.snapshot() == snapshot, "orientation preview mutated document")
	page._orientation_preview.select(0)
	page._orientation_preview.item_selected.emit(0)
	page._collision_preview.button_pressed = true
	page._collision_preview.toggled.emit(true)
	_check(page._document.snapshot() == snapshot, "collision preview mutated document")
	page._collision_preview.button_pressed = false
	page._collision_preview.toggled.emit(false)

	if _failed:
		quit(1)
		return
	print("SHAPES_UV_PASSED")
	quit()
