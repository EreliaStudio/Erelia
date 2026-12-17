extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := Studio.new()
	root.add_child(studio)
	var workspace := OS.get_environment("TEST_STUDIO_ROOT")
	studio._creating = true
	studio._workspace_selected(workspace)
	var editor := studio._prefab_editor
	var prefab_files := DirAccess.get_files_at("res://content/prefabs")
	var voxel_files := DirAccess.get_files_at("res://content/voxels")
	var prefabs := 0
	var voxels := 0
	for file in prefab_files:
		if file.ends_with(".json"):
			prefabs += 1
			if not FileAccess.file_exists(workspace.path_join("prefabs").path_join(file)):
				_fail("missing copied prefab: " + file)
				return
	for file in voxel_files:
		if file.ends_with(".json"):
			voxels += 1
			if not FileAccess.file_exists(workspace.path_join("voxels").path_join(file)):
				_fail("missing copied voxel: " + file)
				return
	if editor.files.item_count != prefabs or editor._palette.item_count != voxels + 1:
		_fail("sample workspace catalog and explicit air entry")
		return
	for id in ["cottage", "tree", "rock"]:
		var loaded := Prefab.load_file(workspace, "prefabs/" + id + ".json")
		if loaded.has("error"):
			_fail(str(loaded["error"]))
			return
	editor.new_asset()
	editor.asset_id.text = "test-prefab"
	editor._palette.select(0)
	editor._orientation.select(5)
	var point := editor._view.pick_ray(Vector3(2.5, 6, 3.5), Vector3.DOWN)
	if point != Vector3i(2, 0, 3):
		_fail("grid ray")
		return
	editor._view.cell_requested.emit(point, false)
	if editor._document.cells.size() != 1 or editor._document.cells[point]["orientation"] != 5:
		_fail("place oriented cell")
		return
	editor._orientation.select(2)
	editor._view.cell_requested.emit(point, false)
	if editor._document.cells[point]["orientation"] != 2:
		_fail("replace")
		return
	editor._view.cell_requested.emit(point, true)
	if not editor._document.cells.is_empty():
		_fail("erase")
		return
	editor._undo()
	if editor._document.cells[point]["orientation"] != 2:
		_fail("undo erase")
		return
	editor._undo()
	if editor._document.cells[point]["orientation"] != 5:
		_fail("undo replace")
		return
	editor._redo()
	if editor._document.cells[point]["orientation"] != 2:
		_fail("redo")
		return
	editor._layer.value = 2
	var second := editor._view.pick_ray(Vector3(3.5, 8, 3.5), Vector3.DOWN)
	editor._orientation.select(7)
	editor._view.cell_requested.emit(second, false)
	if second != Vector3i(3, 2, 3) or editor._document.cells.size() != 2:
		_fail("upper layer")
		return
	editor._anchor_fields[0].value = 2
	editor._anchor_fields[2].value = 3
	editor._apply_prefab_anchor()
	if editor._document.anchor != point or editor._document.resize(Vector3i(1, 1, 1)):
		_fail("anchor and safe resize")
		return
	editor._hide_upper.button_pressed = true
	editor._layer.value = 0
	if editor._view._instances.size() != 1:
		_fail("hide upper layers")
		return
	editor._hide_upper.button_pressed = false
	if editor._view._instances.size() != 2:
		_fail("show all layers")
		return
	# Picking a visible voxel sets the anchor independently of the active layer.
	var selected_anchor := editor._view.pick_anchor_ray(Vector3(3.5, 6, 3.5), Vector3.DOWN)
	if selected_anchor != second:
		_fail("pick visible anchor voxel")
		return
	editor._anchor_mode(true)
	editor._view.anchor_requested.emit(selected_anchor)
	if editor._document.anchor != second or not editor.dirty or editor._view.anchor_mode:
		_fail("anchor selection")
		return
	var underground := Prefab.placement(editor.collect(), Vector3i(10, 20, 30), 1)
	if Prefab.coordinate(underground[0]["position"]) != Vector3i(10, 18, 31) or Prefab.coordinate(underground[1]["position"]) != Vector3i(10, 20, 30):
		_fail("below-ground anchor placement")
		return
	editor._undo()
	if editor._document.anchor != point:
		_fail("undo anchor")
		return
	editor._redo()
	if editor._document.anchor != second:
		_fail("redo anchor")
		return
	editor._undo()
	editor._palette.select(editor._palette.item_count - 1)
	var carve := Vector3i(3, 0, 4)
	editor._view.cell_requested.emit(carve, false)
	if editor._document.cells[carve]["voxel"] != Prefab.AIR or editor._document.cells[carve]["orientation"] != 0:
		_fail("explicit carving cell")
		return
	var carved := editor.collect()
	if not Prefab.validate(workspace, carved).is_empty():
		_fail("validate explicit air")
		return
	var carved_placement := Prefab.placement(carved, Vector3i(10, 20, 30), 1)
	var found_air := false
	for cell in carved_placement:
		if cell["voxel"] == Prefab.AIR:
			found_air = cell["position"] == [11, 20, 29] and cell["orientation"] == 0
	if not found_air:
		_fail("carving placement and rotation")
		return
	editor._view.anchor_requested.emit(carve)
	if editor._document.anchor != point:
		_fail("air must not be selectable as anchor")
		return
	editor._undo()
	editor._palette.select(0)
	var current := editor.collect()
	var placed := Prefab.placement(current, Vector3i(10, 20, 30), 1)
	if Prefab.coordinate(placed[0]["position"]) != Vector3i(10, 20, 30) or int(placed[0]["orientation"]) != 3:
		_fail("anchor pivot")
		return
	if Prefab.coordinate(placed[1]["position"]) != Vector3i(10, 22, 29) or int(placed[1]["orientation"]) != 4:
		_fail("rotate cell and reflected orientation")
		return
	editor._rotation.select(1)
	editor._update_view()
	if editor._view.pick_ray(Vector3(2.5, 6, 3.5), Vector3.DOWN) != Vector3i(-1, -1, -1):
		_fail("rotated view is read only")
		return
	editor._rotation.select(0)
	editor.save()
	if editor.dirty or editor.filename != "test-prefab.json":
		_fail("save")
		return
	editor.load_asset("test-prefab.json")
	if editor._document.anchor != point or editor._document.cells.size() != 2:
		_fail("reload")
		return
	var broken := editor.collect()
	broken["cells"].append(broken["cells"][0].duplicate(true))
	if Prefab.validate(workspace, broken).is_empty():
		_fail("duplicate cell")
		return
	broken = editor.collect()
	broken["cells"][0]["voxel"] = "voxels/missing.json"
	if Prefab.validate(workspace, broken).is_empty():
		_fail("missing voxel")
		return
	broken = editor.collect()
	broken["cells"][0]["orientation"] = 8
	if Prefab.validate(workspace, broken).is_empty():
		_fail("invalid orientation")
		return
	# Bulk editing shares the sparse document and is one atomic undo step.
	var baseline := editor.collect()
	editor._palette.select(0)
	editor._orientation.select(6)
	for axis in range(3):
		editor._brush_first[axis].value = 1
		editor._brush_last[axis].value = 0
	editor._apply_brush(false)
	if editor._document.cells.size() != 10 or editor._document.cells[Vector3i.ONE].orientation != 6:
		_fail("inclusive reversed brush corners")
		return
	editor._undo()
	if editor.collect() != baseline:
		_fail("single undo restores brush")
		return
	editor._redo()
	editor._palette.select(editor._palette.item_count - 1)
	editor._apply_brush(false)
	if editor._document.cells[Vector3i.ONE].voxel != Prefab.AIR or editor._document.cells[Vector3i.ONE].orientation != 0:
		_fail("volume carving")
		return
	editor._apply_brush(true)
	if editor.collect() != baseline:
		_fail("volume erasure preserves surrounding cells")
		return
	editor._undo()
	if editor._document.cells[Vector3i.ONE].voxel != Prefab.AIR:
		_fail("undo volume erasure")
		return
	editor._undo()
	editor._undo()
	if editor.collect() != baseline or editor._document.edit_volume(Vector3i.ZERO, Vector3i(-1, 0, 0), Prefab.AIR, 0, false).is_empty():
		_fail("invalid volume leaves document unchanged")
		return
	# Round-trip a large volume exceeding both old authoring and JSON limits.
	var maximum := Prefab.create("large-volume")
	maximum["size"] = [128, 64, 128]
	for i in range(12000):
		maximum["cells"].append({"position": [i % 128, int(i / 16384), int(i / 128) % 128], "voxel": "voxels/grass-block.json", "orientation": i % 8})
	if not Prefab.validate(workspace, maximum).is_empty() or not JsonFile.write(workspace.path_join("prefabs/large-volume.json"), maximum, "", 0).is_empty() or Prefab.load_file(workspace, "prefabs/large-volume.json").has("error"):
		_fail("large prefab round trip")
		return
	if FileAccess.get_file_as_string(workspace.path_join("prefabs/large-volume.json")).length() <= 262144:
		_fail("large prefab fixture must exceed the old file limit")
		return
	editor.load_asset("large-volume.json")
	if editor._document.size != Vector3i(128, 64, 128) or editor._document.cells.size() != 12000:
		_fail("large editor load")
		return
	var large_before := editor._document.cells.size()
	if editor._document.edit_volume(Vector3i.ZERO, Vector3i(127, 63, 127), Prefab.AIR, 0, false).is_empty() or editor._document.cells.size() != large_before:
		_fail("oversized brush must not modify the document")
		return
	editor._size_fields[0].value = 256
	editor._size_fields[1].value = 128
	editor._size_fields[2].value = 256
	editor._resize()
	var distant := Vector3i(255, 127, 255)
	if not editor._document.put(distant, "voxels/grass-block.json", 7):
		_fail("large configurable volume")
		return
	if not editor._document.undo() or editor._document.cells.has(distant) or not editor._document.redo() or not editor._document.cells.has(distant):
		_fail("large delta history")
		return
	editor.save()
	var reopened := Prefab.load_file(workspace, "prefabs/large-volume.json")
	if editor.dirty or reopened.has("error") or Prefab.coordinate(reopened["data"]["size"]) != Vector3i(256, 128, 256) or reopened["data"]["cells"].size() != 12001:
		_fail("large editor save and reopen")
		return
	editor.load_asset("cottage.json")
	if DisplayServer.get_name() != "headless":
		var tabs := studio.find_child("Editors", true, false) as TabContainer
		tabs.current_tab = 4
		await process_frame
		await RenderingServer.frame_post_draw
		if not Rect2(Vector2.ZERO, Vector2(root.size)).encloses(editor._view.get_global_rect()):
			_fail("viewport clipped at default window size")
			return
		for id in ["cottage", "tree", "rock"]:
			editor.load_asset(id + ".json")
			studio._status.text = "Prefab: " + id
			if not await _capture("prefab-" + id):
				return
		editor.load_asset("cottage.json")
		editor._rotation.select(1)
		editor._update_view()
		editor._view.frame()
		if not await _capture("prefab-cottage-rotated"):
			return
		editor.new_asset()
		editor._palette.select(0)
		await process_frame
		await RenderingServer.frame_post_draw
		var view := editor._view
		var mouse := InputEventMouseButton.new()
		mouse.button_index = MOUSE_BUTTON_LEFT
		mouse.pressed = true
		mouse.position = view._camera.unproject_position(Vector3(3.5, 0, 3.5)) * view.size / Vector2(view._viewport.size)
		view._gui_input(mouse)
		if not editor._document.cells.has(Vector3i(3, 0, 3)):
			_fail("actual camera mouse picking")
			return
		editor._view.cell_requested.emit(Vector3i(4, 0, 3), false)
		editor._layer.value = 1
		editor._view.cell_requested.emit(Vector3i(3, 1, 3), false)
		# Select a visible voxel through the actual camera input path.
		editor._pick_anchor.button_pressed = true
		mouse.position = view._camera.unproject_position(Vector3(3.5, 1.5, 3.5)) * view.size / Vector2(view._viewport.size)
		view._gui_input(mouse)
		if editor._document.anchor != Vector3i(3, 1, 3):
			_fail("actual camera anchor picking")
			return
		if not await _capture("studio-prefabs"):
			return
	print("PREFABS_PASSED")
	quit()


func _capture(name: String) -> bool:
	await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png("res://build/evidence/" + name + ".png") != OK:
		_fail("capture " + name)
		return false
	return true


func _fail(reason: String) -> void:
	push_error("Prefab test: " + reason)
	quit(1)
