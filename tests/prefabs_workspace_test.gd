extends SceneTree

const App = preload("res://applications/content_studio/studio_app.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")
const PageLayout = preload("res://applications/content_studio/studio_page_layout.gd")

var _failed := false


func _initialize() -> void:
	call_deferred("_run")


func _fail(message: String) -> void:
	_failed = true
	push_error("ERE-91 test: " + message)
	quit(1)


func _check(condition: bool, message: String) -> bool:
	if not condition:
		_fail(message)
	return condition


func _run() -> void:
	var temp := OS.get_environment("TEST_PREFAB_WORKSPACE")
	if temp.is_empty():
		temp = "/tmp/opencode/ere91-workspace-" + Crypto.new().generate_random_bytes(6).hex_encode()
	DirAccess.make_dir_recursive_absolute(temp)
	var app := App.new()
	app.configure(temp.path_join("workspaces"))
	root.add_child(app)
	app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	var create_error := app.create_workspace("prefab-test")
	if not _check(create_error.is_empty(), "workspace creation failed: " + create_error):
		return
	await process_frame
	var page = app._shell.current_page()
	if not _check(page != null and page.page_id() == "prefabs", "Prefabs page not active after workspace open"):
		return
	_check(not page._catalog.is_empty(), "catalog not loaded")
	_check(page._library_entries.size() >= 70, "prefab library incomplete")
	_check(page._document.is_bounded() and page._document.id != "", "default prefab not loaded")

	# Signed new workspace: first block on either side of Y=0 through the plane raycast.
	page._new_draft()
	_check(not page._document.is_bounded(), "new draft should be unbounded")
	page._view.reset_camera()
	# Real input path: capture mouse, mouse look, R/T, digit and Escape release.
	page._view.set_mouse_captured(true)
	_check(page._view.is_mouse_captured(), "viewport did not capture mouse")
	var look_yaw: float = page._view._yaw
	var look := InputEventMouseMotion.new()
	look.relative = Vector2(40, 0)
	page._view._input(look)
	_check(not is_equal_approx(page._view._yaw, look_yaw), "mouse look did not rotate camera")
	var orient_before: int = page._view.orientation()
	var rotate_key := InputEventKey.new()
	rotate_key.keycode = KEY_R
	rotate_key.pressed = true
	page._view._input(rotate_key)
	_check(page._view.orientation() != orient_before, "R key did not rotate orientation")
	var escape_key := InputEventKey.new()
	escape_key.keycode = KEY_ESCAPE
	escape_key.pressed = true
	page._view._input(escape_key)
	_check(not page._view.is_mouse_captured(), "Escape did not release mouse")
	page._view.set_orientation(0)
	page._view.set_camera_pose(Vector3(4.8, 3.6, 8.0), Vector3(0.0, 0.4, 0.0))
	page._active_slot = 0
	page._active_air = false
	page._hotbar_slots[0] = "voxels/grass-block.json"
	page._view.set_active_block("voxels/grass-block.json")
	page._view.set_camera_pose(Vector3(0.5, 3.0, 0.5), Vector3(0.5, 0.0, 0.5))
	page._view._update_target()
	_check(page._view.place_at_target(), "plane target above Y=0")
	page._view.set_camera_pose(Vector3(0.5, -3.0, 0.5), Vector3(0.5, 0.0, 0.5))
	page._view._update_target()
	_check(page._view.place_at_target(), "plane target below Y=0")
	_check(page._document.cells.has(Vector3i(0, 0, 0)), "above-plane cell missing at (0,0,0)")
	_check(page._document.cells.has(Vector3i(0, -1, 0)), "below-plane cell missing at (0,-1,0)")
	_check(page._view.chunk_count() == 2, "signed cells should occupy two Y chunks")
	_check(page._status_label.text.contains("cells: 2") and page._status_label.text.contains("anchor: —"), "signed status bar wrong")

	# Replace, erase, and explicit air are distinct.
	page._hotbar_slots[0] = "voxels/stone-block.json"
	page._active_slot = 0
	page._active_air = false
	page._view.set_active_block("voxels/stone-block.json")
	page._view.set_orientation(5)
	page._on_place_requested(Vector3i(0, 0, 0))
	_check(page._document.cells[Vector3i(0, 0, 0)]["voxel"] == "voxels/stone-block.json", "replace voxel failed")
	_check(int(page._document.cells[Vector3i(0, 0, 0)]["orientation"]) == 5, "replace orientation failed")
	page._on_erase_requested(Vector3i(0, 0, 0))
	_check(not page._document.cells.has(Vector3i(0, 0, 0)), "erase should remove sparse cell")
	page._active_air = true
	page._view.set_active_block(Prefab.AIR)
	page._on_place_requested(Vector3i(0, 0, 0))
	_check(page._document.cells[Vector3i(0, 0, 0)]["voxel"] == Prefab.AIR, "air carve missing")
	_check(int(page._document.cells[Vector3i(0, 0, 0)]["orientation"]) == 0, "air orientation must be zero")
	page._on_erase_requested(Vector3i(0, 0, 0))
	_check(not page._document.cells.has(Vector3i(0, 0, 0)), "erase should remove air cell too")
	page._active_air = false
	page._active_slot = 0
	page._hotbar_slots[0] = "voxels/missing.json"
	page._view.set_active_block("voxels/missing.json")
	page._on_place_requested(Vector3i(4, 0, 4))
	_check(not page._document.cells.has(Vector3i(4, 0, 4)), "invalid voxel reference was accepted")
	_check(page._inspector_message.text.contains("Invalid voxel reference"), "invalid voxel reference reason missing")

	# All eight placement orientations through R/T, plus ghost mesh availability.
	page._active_air = false
	page._hotbar_slots[0] = "voxels/grass-block.json"
	page._view.set_active_block("voxels/grass-block.json")
	page._view.set_orientation(0)
	var seen: Dictionary = {}
	for turn in range(4):
		seen[page._view.orientation()] = true
		page._view.rotate_orientation()
	page._view.flip_orientation()
	for turn in range(4):
		seen[page._view.orientation()] = true
		page._view.rotate_orientation()
	_check(seen.size() == 8, "R/T did not cover all eight orientations")
	for orientation in range(8):
		page._view.set_orientation(orientation)
		page._view.set_camera_pose(Vector3(12.5, 0.5, 12.5), Vector3(11.5, 0.5, 11.5))
		page._on_place_requested(Vector3i(11, 0, 11))
		_check(page._document.cells[Vector3i(11, 0, 11)]["orientation"] == orientation, "orientation round trip failed")
		page._on_erase_requested(Vector3i(11, 0, 11))

	# Pick targeted block with Q, including orientation.
	page._hotbar_slots[1] = "voxels/dirt-block.json"
	page._active_slot = 1
	page._active_air = false
	page._view.set_active_block("voxels/dirt-block.json")
	page._view.set_orientation(2)
	page._on_place_requested(Vector3i(0, 2, 0))
	page._hotbar_slots[1] = "voxels/stone-block.json"
	page._view.set_active_block("voxels/stone-block.json")
	page._view.set_camera_pose(Vector3(0.5, 2.5, 3.6), Vector3(0.5, 2.5, 0.5))
	page._view._update_target()
	page._on_pick_requested()
	_check(page._hotbar_slots[page._active_slot] == "voxels/dirt-block.json", "Q pick did not select targeted block")
	_check(page._view.orientation() == 2, "Q pick did not copy orientation")

	# Undo/redo bounds and atomic cell edits.
	page._new_draft()
	page._hotbar_slots[0] = "voxels/grass-block.json"
	page._active_slot = 0
	page._active_air = false
	page._view.set_active_block("voxels/grass-block.json")
	page._on_place_requested(Vector3i(0, 0, 0))
	page._on_place_requested(Vector3i(1, 0, 0))
	page._on_place_requested(Vector3i(1, 0, 0))
	page._on_erase_requested(Vector3i(0, 0, 0))
	_check(page._document.cells.size() == 1, "initial undo setup wrong")
	page.undo()
	_check(page._document.cells.has(Vector3i(0, 0, 0)), "undo erase failed")
	page.redo()
	_check(not page._document.cells.has(Vector3i(0, 0, 0)), "redo erase failed")
	for i in range(80):
		page._on_place_requested(Vector3i(i, 2, 2))
	var undo_count := 0
	while page.can_undo():
		page.undo()
		undo_count += 1
		if undo_count > 100:
			break
	_check(undo_count == 64, "history should be bounded to 64 entries")

	# Inventory search and assignment, and modal input isolation.
	page._new_draft()
	page._on_hotbar_slot_clicked(0)
	_check(app._shell.has_modal(), "inventory modal did not open")
	_check(not page._view.is_input_enabled(), "inventory modal did not disable view input")
	var before_yaw: float = page._view._yaw
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(120, 0)
	page._view._input(motion)
	_check(is_equal_approx(page._view._yaw, before_yaw), "mouse motion leaked behind modal")
	page._inventory_search.text = "stone-block"
	page._refresh_inventory_list(page._inventory_search.text)
	_check(page._inventory_list.item_count >= 1, "inventory search found no stone block")
	page._assign_inventory_index(0)
	_check(not app._shell.has_modal(), "inventory modal did not close after assign")
	_check(page._hotbar_slots[0] == "voxels/stone-block.json", "inventory did not assign selected slot")
	_check(page._view.is_input_enabled(), "view input not restored after modal close")

	# Compact drawers are exclusive and block input; resizing preserves draft and camera.
	page._layout.set_compact(true)
	page._layout.open_drawer(PageLayout.Drawer.LIBRARY)
	_check(not page._view.is_input_enabled(), "compact drawer did not block view input")
	page._layout.open_drawer(PageLayout.Drawer.INSPECTOR)
	_check(page._layout.active_drawer() == PageLayout.Drawer.INSPECTOR and page._compact_inspector_button.text == "Close", "compact inspector state wrong")
	page._layout.close_drawers()
	_check(page._view.is_input_enabled(), "closing compact drawer did not restore view input")
	page._layout.set_compact(false)

	# Loaded prefab bounds, anchor, markers and round trip.
	page._open_prefab("cottage")
	var loaded_snapshot: Dictionary = page._document.snapshot()
	_check(page._document.anchor == Vector3i(3, 2, 3), "loaded anchor changed")
	page._on_place_requested(Vector3i(-1, 0, 0))
	_check(page._document.snapshot() == loaded_snapshot, "out-of-bounds edit modified loaded prefab")
	_check(page._inspector_message.text.contains("Out of bounds"), "out-of-bounds reason missing")
	var free_point := Vector3i(1, 5, 1)
	while page._document.cells.has(free_point) and free_point.x < 7:
		free_point.x += 1
	_check(Prefab.in_bounds(free_point, page._document.size), "no free in-bounds cell in cottage")
	page._hotbar_slots[0] = "voxels/stone-block.json"
	page._active_air = false
	page._view.set_active_block("voxels/stone-block.json")
	page._view.set_orientation(3)
	page._on_place_requested(free_point)
	page._active_air = true
	page._view.set_active_block(Prefab.AIR)
	page._on_place_requested(Vector3i(2, 5, 2))
	page._active_air = false
	page._view.set_active_block("voxels/stone-block.json")
	_check(page.save().is_empty(), "save failed: " + page._inspector_message.text)
	_check(not page.is_dirty(), "save left draft dirty")
	var saved_file := FileAccess.get_file_as_string(page._workspace.path_join("prefabs/cottage.json"))
	page._open_prefab("cottage")
	_check(page._document.cells[free_point]["voxel"] == "voxels/stone-block.json", "saved cell missing after reopen")
	_check(page._document.cells[Vector3i(2, 5, 2)]["voxel"] == Prefab.AIR, "saved air missing after reopen")
	_check(page._document.markers == loaded_snapshot.get("markers", {}), "markers changed after save/reopen")
	_check(page._document.size == Vector3i(8, 10, 8) and page._document.anchor == Vector3i(3, 2, 3), "dimensions or anchor changed after reopen")

	# Failed save leaves the draft dirty and the saved file untouched.
	page._document.cells[Vector3i(1, 6, 1)] = {"voxel": "voxels/missing.json", "orientation": 0}
	_check(not page.is_dirty() == false, "fixture should be dirty before failed save")
	var error := page.save()
	_check(not error.is_empty(), "missing voxel reference should fail validation")
	_check(page.is_dirty(), "failed save cleared dirty state")
	_check(FileAccess.get_file_as_string(page._workspace.path_join("prefabs/cottage.json")) == saved_file, "failed save modified the saved file")
	page._open_prefab("cottage")

	# Every bundled prefab loads and validates without changing its v1 data.
	var root_content := "res://content"
	var prefab_files := DirAccess.get_files_at(root_content.path_join("prefabs"))
	var checked := 0
	for file in prefab_files:
		if not file.ends_with(".json"):
			continue
		var id := file.get_basename()
		var loaded := Prefab.load_file(root_content, "prefabs/" + file)
		_check(not loaded.has("error"), "bundled prefab invalid: " + id + " " + str(loaded.get("error", "")))
		var document = page._document
		document.load_data(loaded["data"])
		_check(document.bounded and document.id == id, "bundled prefab load mismatch: " + id)
		_check(Prefab.validate(root_content, document.snapshot()).is_empty(), "bundled prefab snapshot invalid: " + id)
		checked += 1
	_check(checked >= 71, "expected at least 71 prefabs, checked " + str(checked))

	# Chunked renderer benchmark on a representative 64x64 structure.
	page._new_draft()
	var cells: Dictionary = {}
	for z in range(64):
		for x in range(64):
			cells[Vector3i(x, 0, z)] = {"voxel": "voxels/stone-block.json", "orientation": 0}
	var start := Time.get_ticks_usec()
	page._view.load_cells(cells, {}, Vector3i.ZERO, Vector3i.ZERO, false)
	var build_usec := Time.get_ticks_usec() - start
	_check(page._view.chunk_count() == 16, "64x64 structure should be 16 chunks, got " + str(page._view.chunk_count()))
	_check(page._view.chunk_node_count() == 16, "renderer created one node per voxel")
	var edit_start := Time.get_ticks_usec()
	page._view.update_cell(Vector3i(10, 0, 10), {"voxel": "voxels/grass-block.json", "orientation": 0})
	var edit_usec := Time.get_ticks_usec() - edit_start
	_check(page._view.chunk_count() == 16, "single edit changed chunk count")
	print("PREFAB_BENCHMARK cpu=%s cores=%d cells=4096 build_ms=%.2f edit_ms=%.2f chunks=16" % [
		OS.get_processor_name(), OS.get_processor_count(), build_usec / 1000.0, edit_usec / 1000.0])
	_check(build_usec < 5_000_000 and edit_usec < 1_000_000, "chunked renderer exceeded responsiveness budget")

	app.request_close()
	await process_frame
	root.remove_child(app)
	app.queue_free()
	if _failed:
		return
	print("PREFABS_WORKSPACE_PASSED")
	quit()
