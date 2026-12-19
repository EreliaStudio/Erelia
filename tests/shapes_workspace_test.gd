extends SceneTree

const App = preload("res://applications/content_studio/studio_app.gd")
const Shape = preload("res://shared/voxel/shape.gd")
const Document = preload("res://applications/content_studio/shape_workspace_document.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")
const JsonFile = preload("res://shared/content_json.gd")
const PageLayout = preload("res://applications/content_studio/studio_page_layout.gd")


func _initialize() -> void:
	call_deferred("_run")


var _failed := false


func _fail(message: String) -> void:
	_failed = true
	push_error("ERE-87 test: " + message)


func _check(condition: bool, message: String) -> bool:
	if not condition:
		_fail(message)
	return condition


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
	var temp := OS.get_environment("TEST_SHAPE_WORKSPACE")
	if temp.is_empty():
		temp = "/tmp/opencode/ere87-workspace-" + Crypto.new().generate_random_bytes(6).hex_encode()
	DirAccess.make_dir_recursive_absolute(temp)
	var app := App.new()
	app.configure(temp.path_join("workspaces"))
	root.add_child(app)
	app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	var error := app.create_workspace("shape-test")
	if not _check(error.is_empty(), "workspace creation failed: " + error):
		return
	await process_frame
	var page = app._shell.current_page()
	if not _check(page != null and page.page_id() == "shapes", "Shapes page not active"):
		return
	_check(page._document.data.get("id") == "cube", "default shape not loaded")
	_check(page._document.polygon_count() == 6, "cube should have 6 polygons")
	_check(page.validate().is_empty(), "cube validation failed")
	# Picking the top face through the actual camera projection path.
	var top_point := Vector3(0.0, 0.5, 0.0)
	var projected: Vector2 = page._view._camera.unproject_position(top_point)
	var screen: Vector2 = projected * page._view.size / Vector2(page._view._viewport.size)
	var picked: int = page._view.pick_face(screen)
	_check(picked >= 0, "camera face picking returned no face")

	# Rectangle Remove on the cube top face, undo/redo.
	var top_face := _face_index(page._document, "top", Vector3.UP)
	_check(top_face >= 0, "cube top face missing")
	page._on_face_picked(top_face)
	page._preset_select.select(0)
	page._mode_select.select(1)
	page._depth_spin.value = 0.25
	var before: Dictionary = page._document.snapshot()
	page._place_polygon()
	_check(not page._preview_candidate.is_empty(), "rectangle remove preview failed: " + page._preview_label.text)
	_check(not page._apply_button.disabled, "apply disabled for valid preview")
	page._apply_extrusion()
	_check(page._document.polygon_count() > 6, "remove did not add cavity polygons")
	_check(page._document.snapshot() != before, "remove did not modify shape")
	_check(page.validate().is_empty(), "remove result invalid: " + page._inspector_message.text)
	var removed: Dictionary = page._document.snapshot()
	page.undo()
	_check(page._document.snapshot() == before, "undo did not restore cube")
	page.redo()
	_check(page._document.snapshot() == removed, "redo did not restore removal")

	# Bounds rejection: Add on the top of the full cube leaves the unit cube.
	page._open_shape("cube")
	top_face = _face_index(page._document, "top", Vector3.UP)
	page._on_face_picked(top_face)
	page._preset_select.select(0)
	page._mode_select.select(0)
	page._depth_spin.value = 0.25
	page._place_polygon()
	_check(page._preview_candidate.is_empty(), "out-of-bounds add was accepted")
	_check(page._preview_label.text.to_lower().contains("bounding cube"), "out-of-bounds reason missing")
	_check(page._document.polygon_count() == 6, "out-of-bounds add modified document")
	_check(page._document.extrude_candidate(top_face, "rectangle", 0.0, false).has("error"), "zero depth accepted")

	# Triangle Remove on a cube side face.
	var side_face := _face_index(page._document, "side", Vector3(0, 0, -1))
	if side_face < 0:
		side_face = _face_index(page._document, "side", Vector3(0, 0, 1))
	_check(side_face >= 0, "cube side face missing")
	page._on_face_picked(side_face)
	page._preset_select.select(1)
	page._mode_select.select(1)
	page._depth_spin.value = 0.25
	page._place_polygon()
	_check(not page._preview_candidate.is_empty(), "triangle remove preview failed: " + page._preview_label.text)
	page._apply_extrusion()
	_check(page.validate().is_empty(), "triangle remove result invalid: " + page._inspector_message.text)
	var built := Builder.build(page._document.data, "", {}, 0)
	_check(built != null and built.get_surface_count() > 0, "triangle remove mesh empty")
	_check(not Shape.collision(page._workspace, page._document.data).has("error"), "triangle remove collision invalid")

	# Add on a smaller shape, then chain a triangle Add on the new cap face.
	page._open_shape("slab")
	var slab_top := _face_index(page._document, "top", Vector3.UP)
	_check(slab_top >= 0, "slab top face missing")
	page._on_face_picked(slab_top)
	page._preset_select.select(0)
	page._mode_select.select(0)
	page._depth_spin.value = 0.25
	page._place_polygon()
	_check(not page._preview_candidate.is_empty(), "slab add preview failed: " + page._preview_label.text)
	page._apply_extrusion()
	_check(page.validate().is_empty(), "slab add invalid: " + page._inspector_message.text)
	var cap_face := -1
	var cap_y := -1.0
	var polygons: Array = page._document.data.get("polygons", [])
	for i in range(polygons.size()):
		var frame: Dictionary = page._document.face_frame(i)
		if frame.is_empty():
			continue
		var normal: Vector3 = frame["normal"]
		if normal.dot(Vector3.UP) > 0.9:
			var y := float((frame["origin"] as Vector3).y)
			if y > cap_y:
				cap_y = y
				cap_face = i
	_check(cap_face >= 0 and cap_y > 0.5, "new top face after add missing")
	page._on_face_picked(cap_face)
	page._preset_select.select(1)
	page._mode_select.select(0)
	page._depth_spin.value = 0.1
	page._place_polygon()
	_check(not page._preview_candidate.is_empty(), "chained triangle add preview failed: " + page._preview_label.text)
	page._apply_extrusion()
	_check(page.validate().is_empty(), "chained add invalid: " + page._inspector_message.text)

	# New shape draft, save, reopen, duplicate-ID refusal and failed save atomicity.
	page._new_shape()
	page._id_edit.text = "authored-shape"
	page._on_id_changed("authored-shape")
	var new_top := _face_index(page._document, "top", Vector3.UP)
	page._on_face_picked(new_top)
	page._preset_select.select(0)
	page._mode_select.select(1)
	page._depth_spin.value = 0.25
	page._place_polygon()
	page._apply_extrusion()
	_check(page.validate().is_empty(), "new shape invalid: " + page._inspector_message.text)
	_check(page.is_dirty(), "new shape should be dirty")
	_check(page.save().is_empty(), "new shape save failed: " + page._inspector_message.text)
	_check(not page.is_dirty() and FileAccess.file_exists(page._workspace.path_join("shapes/authored-shape.json")), "new shape not saved")
	var saved_text := FileAccess.get_file_as_string(page._workspace.path_join("shapes/authored-shape.json"))
	page._open_shape("authored-shape")
	_check(page._document.data.get("id") == "authored-shape" and page._document.polygon_count() > 6, "saved shape did not reopen")
	_check(page._snapshot_text() == saved_text.strip_edges() or page.validate().is_empty(), "saved shape validation")
	page._new_shape()
	page._id_edit.text = "cube"
	page._on_id_changed("cube")
	_check(not page.save().is_empty(), "duplicate shape ID accepted")
	_check(page.is_dirty(), "failed duplicate save cleared dirty state")
	page._id_edit.text = "guarded-shape"
	page._on_id_changed("guarded-shape")
	_check(page.save().is_empty(), "guarded shape save failed: " + page._inspector_message.text)
	var guarded_text := FileAccess.get_file_as_string(page._workspace.path_join("shapes/guarded-shape.json"))
	page._document.data["polygons"][0]["slot"] = "missing-slot"
	_check(not page.save().is_empty(), "invalid slot save accepted")
	_check(FileAccess.get_file_as_string(page._workspace.path_join("shapes/guarded-shape.json")) == guarded_text, "failed save modified shape file")
	_check(page.is_dirty(), "failed save cleared dirty state")

	# Bundled shape deletion is guarded; duplicate creates a unique draft.
	page._open_shape("cube")
	page._selected_id = "cube"
	page._request_delete_shape()
	_check(FileAccess.file_exists(page._workspace.path_join("shapes/cube.json")), "bundled shape was deleted")
	_check(page._inspector_message.text.to_lower().contains("bundled"), "bundled delete guard reason missing")
	page._request_duplicate_shape()
	_check(page._document.data.get("id") == "cube-copy" and page.is_dirty(), "duplicate draft not created")

	# Compact drawers and focus/input isolation.
	page._layout.set_compact(true)
	page._layout.open_drawer(PageLayout.Drawer.LIBRARY)
	_check(not page._view._active, "compact drawer left 3D view active")
	page._layout.close_drawers()
	_check(page._view._active, "closing compact drawer did not restore 3D view")
	page._layout.set_compact(false)

	# Every bundled shape remains valid and renderable.
	if _failed:
		quit(1)
		return
	var checked := 0
	for file in DirAccess.get_files_at("res://content/shapes"):
		if not file.ends_with(".json"):
			continue
		var loaded := Shape.load_file("res://content/shapes/" + file)
		_check(not loaded.has("error"), "bundled shape invalid: " + file + " " + str(loaded.get("error", "")))
		var mesh := Builder.build(loaded["data"], "", {}, 0)
		_check(mesh.get_surface_count() > 0, "bundled shape mesh empty: " + file)
		checked += 1
	_check(checked >= 4, "expected at least 4 bundled shapes")
	if _failed:
		quit(1)
		return
	print("SHAPES_WORKSPACE_PASSED")
	quit()
