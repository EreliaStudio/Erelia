extends SceneTree

const Output := "/tmp/opencode/ere86-evidence/"


func _initialize() -> void:
	call_deferred("_run")


func _fail(message: String) -> void:
	push_error("ERE-86 capture: " + message)
	quit(1)


func _shot(filename: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty() or image.save_png(Output + filename + ".png") != OK:
		_fail("capture " + filename)


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		_fail("a graphical display is required")
		return
	DirAccess.make_dir_recursive_absolute(Output)
	root.size = Vector2i(1600, 1000)
	var bootstrap: Node = load("res://applications/bootstrap.tscn").instantiate()
	root.add_child(bootstrap)
	await process_frame
	await process_frame
	if bootstrap._menu == null or not bootstrap._menu.visible:
		_fail("menu not created")
		return
	await _shot("01-menu-entry")
	var studio_button: Button
	for candidate in bootstrap._menu.find_children("*", "Button", true, false):
		if candidate is Button and candidate.text == "Content Studio":
			studio_button = candidate
			break
	if studio_button == null:
		_fail("Content Studio button missing")
		return
	studio_button.pressed.emit()
	await process_frame
	await process_frame
	if bootstrap._studio == null or bootstrap._menu.visible:
		_fail("Studio not opened from menu")
		return
	var app = bootstrap._studio
	var shell = app._shell
	await _shot("02-studio-no-workspace")
	shell._new_workspace_button.pressed.emit()
	await process_frame
	var input := shell.find_child("WorkspaceIdInput", true, false) as LineEdit
	if input == null:
		_fail("workspace modal missing")
		return
	input.text = "evidence-shell"
	await _shot("03-new-workspace-modal")
	var create := shell.find_child("CreateButton", true, false) as Button
	create.pressed.emit()
	await process_frame
	await process_frame
	var workspace_path: String = str(shell._current_path)
	if workspace_path.is_empty() or not FileAccess.file_exists(workspace_path.path_join("shapes/cube.json")):
		_fail("workspace not created from UI")
		return
	await _shot("04-studio-workspace-open")
	root.size = Vector2i(1280, 720)
	await process_frame
	await process_frame
	await _shot("05-studio-1280x720")
	root.size = Vector2i(1920, 1080)
	await process_frame
	await process_frame
	await _shot("06-studio-1920x1080")
	root.size = Vector2i(960, 640)
	await process_frame
	await process_frame
	if not shell.is_compact():
		_fail("shell did not enter compact width")
		return
	await _shot("07-studio-compact-960x640")
	root.size = Vector2i(1600, 1000)
	await process_frame
	await process_frame
	var close_button := shell.find_child("CloseStudioButton", true, false) as Button
	close_button.pressed.emit()
	await process_frame
	await process_frame
	if bootstrap._studio != null or not bootstrap._menu.visible:
		_fail("Studio did not return to menu")
		return
	await _shot("08-menu-returned")
	studio_button.pressed.emit()
	await process_frame
	await process_frame
	if bootstrap._studio == null:
		_fail("Studio did not reopen from menu")
		return
	var reopened_app = bootstrap._studio
	var reopened_shell = reopened_app._shell
	var reopened_select := reopened_shell.find_child("WorkspaceSelect", true, false) as OptionButton
	var reopen_index := -1
	for index in range(reopened_select.item_count):
		if str(reopened_select.get_item_metadata(index)) == workspace_path:
			reopen_index = index
			break
	if reopen_index <= 0:
		_fail("persisted workspace missing after reopening Studio")
		return
	reopened_select.select(reopen_index)
	reopened_select.item_selected.emit(reopen_index)
	await process_frame
	await process_frame
	if str(reopened_shell._current_path) != workspace_path:
		_fail("workspace did not reopen")
		return
	await _shot("09-workspace-reopened")
	var close_again := reopened_shell.find_child("CloseStudioButton", true, false) as Button
	close_again.pressed.emit()
	await process_frame
	await process_frame
	if bootstrap._studio != null or not bootstrap._menu.visible:
		_fail("Studio did not close after reopen")
		return
	print("STUDIO_SHELL_CAPTURE_PASSED")
	quit()
