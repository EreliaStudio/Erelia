extends SceneTree

const Workspace = preload("res://applications/content_studio/studio_workspace.gd")
const Shell = preload("res://applications/content_studio/studio_shell.gd")
const App = preload("res://applications/content_studio/studio_app.gd")
const MockPage = preload("res://tests/studio_mock_page.gd")
const MenuScene = preload("res://applications/client/account_menu.gd")


func _initialize() -> void:
	call_deferred("_run")


func _fail(message: String) -> void:
	push_error("ERE-86 shell test: " + message)
	quit(1)


func _check(condition: bool, message: String) -> bool:
	if not condition:
		_fail(message)
	return condition


func _run() -> void:
	var temp := "/tmp/opencode/ere86-" + Crypto.new().generate_random_bytes(6).hex_encode()
	var store_root := temp.path_join("workspaces")
	DirAccess.make_dir_recursive_absolute(store_root)

	var bundled_before := FileAccess.get_sha256("res://content/shapes/cube.json")
	var store := Workspace.new()
	store.configure(store_root)
	_check(store.create("Bad ID").has("error"), "invalid workspace ID accepted")
	_check(store.list().is_empty(), "failed create left workspace")
	var blocked_path := store_root.path_join("blocked")
	var blocked_file := FileAccess.open(blocked_path, FileAccess.WRITE)
	blocked_file.store_string("keep me")
	blocked_file.close()
	_check(store.create("blocked").has("error"), "target path conflict accepted")
	_check(FileAccess.get_file_as_string(blocked_path) == "keep me", "failed create overwrote conflicting path")
	DirAccess.remove_absolute(blocked_path)
	var created := store.create("sample")
	_check(not created.has("error"), "sample workspace not created: " + str(created.get("error", "")))
	var sample_path := str(created.get("path", ""))
	_check(FileAccess.file_exists(sample_path.path_join("shapes/cube.json")), "bundled shape not copied")
	_check(FileAccess.file_exists(sample_path.path_join("textures/images/sample.png")), "bundled atlas not copied")
	_check(FileAccess.file_exists(sample_path.path_join("prefabs/cottage.json")), "bundled prefab not copied")
	for folder in ["servers", "worlds", "shapes", "textures", "textures/images", "voxels", "prefabs", "biomes", "cities", "dungeons", "rooms", "camps", "octotiles", "creatures", "behaviors", "entities"]:
		_check(DirAccess.dir_exists_absolute(sample_path.path_join(folder)), "missing workspace folder " + folder)
	var listed := store.list()
	_check(listed.size() == 1 and listed[0]["id"] == "sample" and listed[0]["path"] == sample_path, "workspace list wrong")
	var original := FileAccess.get_file_as_string(sample_path.path_join("shapes/cube.json"))
	var duplicate := store.create("sample")
	_check(duplicate.has("error"), "duplicate workspace accepted")
	_check(FileAccess.get_file_as_string(sample_path.path_join("shapes/cube.json")) == original, "duplicate create modified existing workspace")
	_check(store.open(sample_path).is_empty(), "managed workspace rejected")
	_check(not store.open(store_root.path_join("missing")).is_empty(), "missing workspace accepted")
	_check(not store.open(temp).is_empty(), "outside directory accepted as workspace")
	var directories := DirAccess.get_directories_at(store_root)
	var staging_found := false
	for directory in directories:
		if directory.begins_with("."):
			staging_found = true
	_check(not staging_found, "staging directory left behind")
	_check(FileAccess.get_sha256("res://content/shapes/cube.json") == bundled_before, "workspace creation modified bundled content")

	var shell := Shell.new()
	root.add_child(shell)
	shell.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	shell.configure(listed, sample_path)
	var page_a := MockPage.new()
	page_a.mock_id = "a"
	page_a.mock_title = "Alpha"
	page_a.mock_group = "build"
	var page_b := MockPage.new()
	page_b.mock_id = "b"
	page_b.mock_title = "Beta"
	page_b.mock_group = "build"
	shell.register_page(page_a)
	shell.register_page(page_b)
	await process_frame
	_check(shell.current_page() == page_a, "first registered page not active")
	_check(page_a.workspace == sample_path and page_b.workspace == sample_path, "workspace not opened on pages")
	_check(page_a.open_count == 1 and page_b.open_count == 1, "workspace open count wrong")
	var undo_button := shell.find_child("UndoButton", true, false) as Button
	var redo_button := shell.find_child("RedoButton", true, false) as Button
	var validate_button := shell.find_child("ValidateButton", true, false) as Button
	var save_button := shell.find_child("SaveButton", true, false) as Button
	_check(undo_button != null and redo_button != null and validate_button != null and save_button != null, "top bar actions missing")
	_check(not undo_button.disabled and not save_button.disabled, "top bar actions not enabled")
	undo_button.pressed.emit()
	redo_button.pressed.emit()
	_check(page_a.undo_calls == 1 and page_a.redo_calls == 1, "undo/redo not delegated")
	page_a.validate_error = "shape broken"
	validate_button.pressed.emit()
	_check(page_a.validate_calls == 1 and shell.find_child("StatusLabel", true, false).text == "shape broken", "validate not delegated")
	page_a.save_error = "save refused"
	page_a.set_draft("A draft")
	save_button.pressed.emit()
	_check(page_a.save_calls == 1 and page_a.is_dirty() and shell.find_child("StatusLabel", true, false).text == "save refused", "failed save lost dirty state")
	page_a.save_error = ""
	save_button.pressed.emit()
	_check(page_a.save_calls == 2 and not page_a.is_dirty() and shell.find_child("StatusLabel", true, false).text == "Saved.", "save result wrong")

	page_a.set_draft("A draft")
	page_a.save_error = ""
	page_b.set_draft("B draft")
	var deactivated_before := page_a.deactivate_calls
	var library_ref := page_a.library
	shell.show_page("b")
	await process_frame
	_check(shell.current_page() == page_b and not page_a.visible and page_b.visible, "page switch visibility wrong")
	_check(page_a.deactivate_calls == deactivated_before + 1 and page_b.activate_calls == 1 and page_b.active, "activation lifecycle wrong")
	_check(page_a.open_count == 1 and page_b.open_count == 1, "page switch reopened workspace")
	_check(page_a.draft == "A draft" and page_b.draft == "B draft", "drafts lost on tab switch")
	_check(page_b.refresh_count == 1, "dependencies not refreshed on activation")
	shell.show_page("a")
	await process_frame
	_check(page_a.draft == "A draft" and page_a.library == library_ref, "page state not preserved")
	_check(page_a.activate_calls >= 2, "second activation missing")

	var layout := page_a.layout
	layout.set_compact(false)
	_check(page_a.library.visible and page_a.canvas.visible and page_a.inspector.visible, "wide layout visibility wrong")
	_check(layout.active_drawer() == layout.Drawer.NONE, "wide layout drawer active")
	layout.set_compact(true)
	_check(page_a.library.visible == false and page_a.inspector.visible == false and page_a.canvas.visible, "compact layout should start with drawers closed")
	layout.open_drawer(layout.Drawer.LIBRARY)
	_check(layout.active_drawer() == layout.Drawer.LIBRARY and page_a.library.visible and not page_a.inspector.visible and page_a.canvas.visible, "library drawer wrong")
	layout.open_drawer(layout.Drawer.INSPECTOR)
	_check(layout.active_drawer() == layout.Drawer.INSPECTOR and page_a.inspector.visible and not page_a.library.visible, "inspector drawer not exclusive")
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	layout._unhandled_input(escape)
	_check(layout.active_drawer() == layout.Drawer.NONE and not page_a.inspector.visible, "Escape did not close drawer")
	layout.open_drawer(layout.Drawer.LIBRARY)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	layout._scrim_input(click)
	_check(layout.active_drawer() == layout.Drawer.NONE, "scrim click did not close drawer")
	_check(page_a.library == library_ref and page_a.canvas.get_parent() == layout, "layout recreated child controls")

	var modal := PanelContainer.new()
	shell.show_modal(modal)
	_check(shell.has_modal(), "modal not visible")
	var deactivated_for_modal := page_a.deactivate_calls
	shell.show_page("b")
	_check(shell.current_page() == page_a, "page switched while modal open")
	_check(not page_a.active and not layout.is_processing_unhandled_input(), "active page or layout not deactivated for modal")
	shell.close_modal()
	_check(not shell.has_modal() and page_a.active and layout.is_processing_unhandled_input() and page_a.deactivate_calls == deactivated_for_modal, "modal close lifecycle wrong")

	var close_events := [0]
	shell.close_requested.connect(func() -> void: close_events[0] += 1)
	shell.request_close()
	_check(shell.has_modal() and close_events[0] == 0, "dirty close emitted without confirmation")
	var cancel := shell.find_child("CancelDiscardButton", true, false) as Button
	_check(cancel != null, "discard cancel button missing")
	cancel.pressed.emit()
	_check(not shell.has_modal() and close_events[0] == 0 and page_a.is_dirty(), "cancel discarded draft")
	shell.request_close()
	var discard := shell.find_child("ConfirmDiscardButton", true, false) as Button
	_check(discard != null, "discard confirm button missing")
	discard.pressed.emit()
	_check(not shell.has_modal() and close_events[0] == 1, "confirmed close not emitted")
	root.remove_child(shell)
	shell.queue_free()

	var app := App.new()
	app.configure(temp.path_join("app-workspaces"))
	root.add_child(app)
	app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	var app_shell := app._shell as Shell
	app_shell.find_child("NewWorkspaceButton", true, false).pressed.emit()
	var input := app_shell.find_child("WorkspaceIdInput", true, false) as LineEdit
	_check(input != null and app_shell.has_modal(), "new workspace modal missing")
	input.text = "Bad ID"
	var create_button := app_shell.find_child("CreateButton", true, false) as Button
	create_button.pressed.emit()
	var modal_error := app_shell.find_child("ModalError", true, false) as Label
	_check(app_shell.has_modal() and modal_error.visible and not modal_error.text.is_empty(), "invalid create error not shown in modal")
	var app_page := MockPage.new()
	app_page.mock_id = "app-page"
	app_page.mock_title = "App Page"
	app.register_page(app_page)
	await process_frame
	input = app_shell.find_child("WorkspaceIdInput", true, false) as LineEdit
	input.text = "first"
	create_button.pressed.emit()
	await process_frame
	_check(not app_shell.has_modal(), "successful create did not close modal")
	var first_path := temp.path_join("app-workspaces").path_join("first")
	_check(DirAccess.dir_exists_absolute(first_path), "app workspace not created")
	_check(app_page.workspace == first_path, "registered page not opened on created workspace")
	_check(str(app_shell.find_child("DocumentState", true, false).text).begins_with("first"), "document state not updated")
	var closed_events := [0]
	app.closed.connect(func() -> void: closed_events[0] += 1)
	app_page.set_draft("dirty app draft")
	app_shell.find_child("NewWorkspaceButton", true, false).pressed.emit()
	_check(app_shell.has_modal() and app_shell.find_child("ConfirmDiscardModal", true, false) != null, "new workspace skipped dirty guard")
	var new_ws_cancel := app_shell.find_child("CancelDiscardButton", true, false) as Button
	new_ws_cancel.pressed.emit()
	_check(not app_shell.has_modal() and app_page.draft == "dirty app draft", "workspace guard cancel lost draft")
	app.request_close()
	_check(app_shell.has_modal() and closed_events[0] == 0, "dirty app closed without guard")
	var app_cancel := app_shell.find_child("CancelDiscardButton", true, false) as Button
	app_cancel.pressed.emit()
	_check(not app_shell.has_modal() and closed_events[0] == 0 and app_page.draft == "dirty app draft", "app cancel lost draft")
	app.request_close()
	var app_discard := app_shell.find_child("ConfirmDiscardButton", true, false) as Button
	app_discard.pressed.emit()
	_check(closed_events[0] == 1 and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "app close lifecycle wrong")
	root.remove_child(app)
	app.queue_free()

	var app2 := App.new()
	app2.configure(temp.path_join("app-workspaces"))
	root.add_child(app2)
	app2.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	var app2_shell := app2._shell as Shell
	var reopen_page := MockPage.new()
	reopen_page.mock_id = "reopen"
	reopen_page.mock_title = "Reopen"
	app2.register_page(reopen_page)
	await process_frame
	var select := app2_shell.find_child("WorkspaceSelect", true, false) as OptionButton
	_check(select != null and select.item_count == 2, "persisted workspace missing from selector")
	var selected_index := -1
	for index in range(select.item_count):
		if str(select.get_item_metadata(index)) == first_path:
			selected_index = index
			break
	_check(selected_index > 0, "persisted workspace path missing")
	select.select(selected_index)
	select.item_selected.emit(selected_index)
	await process_frame
	_check(app2_shell._current_path == first_path and reopen_page.workspace == first_path, "workspace reopen failed")
	app2.request_close()
	await process_frame
	_check(not app2_shell.has_modal(), "clean close prompted")
	root.remove_child(app2)
	app2.queue_free()

	var menu := MenuScene.new()
	root.add_child(menu)
	await process_frame
	var studio_requests := [0]
	menu.studio_requested.connect(func() -> void: studio_requests[0] += 1)
	var studio_button: Button
	for candidate in menu.find_children("*", "Button", true, false):
		if candidate is Button and candidate.text == "Content Studio":
			studio_button = candidate
			break
	_check(studio_button != null, "Content Studio button missing from login menu")
	studio_button.pressed.emit()
	_check(studio_requests[0] == 1, "Content Studio signal not emitted")
	menu.suspend_for_studio()
	_check(not menu.visible, "menu not suspended")
	menu.resume_from_studio()
	_check(menu.visible, "menu not resumed")
	root.remove_child(menu)
	menu.queue_free()

	_remove_tree(temp)
	print("STUDIO_SHELL_PASSED")
	quit()


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for filename in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(filename))
	for directory in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(directory))
	DirAccess.remove_absolute(path)
