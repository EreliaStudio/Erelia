extends Control

const StudioPage = preload("res://applications/content_studio/studio_page.gd")
const StudioPalette = preload("res://applications/client/ui/game_theme.gd")

signal workspace_create_requested(workspace_id: String)
signal workspace_open_requested(path: String)
signal page_selected(page_id: String)
signal close_requested

const GROUP_ORDER := ["build", "generate", "actors", "other"]
const GROUP_LABELS := {
	"build": "BUILD",
	"generate": "GENERATE",
	"actors": "ACTORS",
	"other": "OTHER",
}

var _pages: Dictionary = {}
var _page_order: Array[String] = []
var _active_page: StudioPage
var _entries: Array[Dictionary] = []
var _current_path := ""
var _pending_action := Callable()
var _active_modal: Control
var _modal_error: Label
var _previous_focus: Control

var _title_label := Label.new()
var _workspace_select := OptionButton.new()
var _new_workspace_button := Button.new()
var _doc_state := Label.new()
var _undo_button := Button.new()
var _redo_button := Button.new()
var _validate_button := Button.new()
var _save_button := Button.new()
var _close_button := Button.new()
var _nav_row := HBoxContainer.new()
var _page_host := Control.new()
var _empty_label := Label.new()
var _status_label := Label.new()
var _modal_layer := Control.new()
var _modal_center := CenterContainer.new()
var _frame := VBoxContainer.new()


func _init() -> void:
	theme = StudioPalette.create_studio()
	mouse_filter = Control.MOUSE_FILTER_PASS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var background := ColorRect.new()
	background.color = StudioPalette.PANEL_DEEP
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_frame.add_theme_constant_override("separation", 8)
	margin.add_child(_frame)
	_build_top_bar()
	_build_body()
	_build_status_bar()
	_build_modal_layer()
	resized.connect(_on_resized)
	_refresh_state()
	_refresh_workspace_select()


func _build_top_bar() -> void:
	var panel := PanelContainer.new()
	_frame.add_child(panel)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 6)
	panel.add_child(rows)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	rows.add_child(row)
	_title_label.text = "ERELIA CONTENT STUDIO"
	_title_label.add_theme_font_size_override("font_size", 20)
	_title_label.add_theme_color_override("font_color", StudioPalette.ACTIVE)
	row.add_child(_title_label)
	_workspace_select.name = "WorkspaceSelect"
	_workspace_select.custom_minimum_size = Vector2(190, 34)
	_workspace_select.item_selected.connect(_workspace_selected)
	row.add_child(_workspace_select)
	_new_workspace_button.name = "NewWorkspaceButton"
	_new_workspace_button.text = "New workspace"
	_new_workspace_button.pressed.connect(_open_new_workspace_modal)
	row.add_child(_new_workspace_button)
	var row_spacer := Control.new()
	row_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(row_spacer)
	_close_button.name = "CloseStudioButton"
	_close_button.text = "Close Studio"
	_close_button.custom_minimum_size.x = 112
	_close_button.theme_type_variation = "DangerButton"
	_close_button.pressed.connect(request_close)
	row.add_child(_close_button)
	var actions_row := HBoxContainer.new()
	actions_row.add_theme_constant_override("separation", 8)
	rows.add_child(actions_row)
	_doc_state.name = "DocumentState"
	_doc_state.custom_minimum_size.x = 140
	_doc_state.add_theme_color_override("font_color", StudioPalette.MUTED)
	actions_row.add_child(_doc_state)
	var actions_spacer := Control.new()
	actions_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions_row.add_child(actions_spacer)
	_action_button(actions_row, _undo_button, "Undo", _undo_pressed)
	_action_button(actions_row, _redo_button, "Redo", _redo_pressed)
	_action_button(actions_row, _validate_button, "Validate", _validate_pressed)
	_action_button(actions_row, _save_button, "Save", _save_pressed)
	_nav_row.add_theme_constant_override("separation", 8)
	_nav_row.visible = false
	rows.add_child(_nav_row)


func _action_button(parent: Control, button: Button, title: String, action: Callable) -> void:
	button.name = title + "Button"
	button.text = title
	button.custom_minimum_size.x = 68
	button.pressed.connect(action)
	button.disabled = true
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	parent.add_child(button)


func _build_body() -> void:
	var body := PanelContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_frame.add_child(body)
	_page_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_page_host.clip_contents = true
	body.add_child(_page_host)
	_empty_label.text = "Create or open a workspace to begin."
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.add_theme_color_override("font_color", StudioPalette.MUTED)
	_empty_label.add_theme_font_size_override("font_size", 18)
	_page_host.add_child(_empty_label)
	_empty_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _build_status_bar() -> void:
	var panel := PanelContainer.new()
	_frame.add_child(panel)
	_status_label.name = "StatusLabel"
	_status_label.text = "Content Studio ready."
	_status_label.add_theme_color_override("font_color", StudioPalette.MUTED)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(_status_label)


func _build_modal_layer() -> void:
	_modal_layer.name = "ModalLayer"
	_modal_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_layer.visible = false
	_modal_layer.z_index = 100
	add_child(_modal_layer)
	_modal_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var scrim := ColorRect.new()
	scrim.color = Color(0.01, 0.02, 0.04, 0.72)
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_layer.add_child(scrim)
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_modal_layer.add_child(_modal_center)
	_modal_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func configure(entries: Array[Dictionary], current_path: String) -> void:
	update_workspaces(entries, current_path)


func update_workspaces(entries: Array[Dictionary], current_path: String) -> void:
	_entries = entries.duplicate(true)
	_current_path = current_path
	_refresh_workspace_select()
	_refresh_state()


func register_page(page: StudioPage) -> void:
	var id := page.page_id()
	if id.is_empty() or _pages.has(id):
		return
	_pages[id] = page
	_page_order.append(id)
	page.visible = false
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if page.get_parent() != _page_host:
		if page.get_parent() != null:
			page.get_parent().remove_child(page)
		_page_host.add_child(page)
	page.state_changed.connect(_refresh_state)
	page.status_changed.connect(set_status)
	page.modal_requested.connect(show_modal)
	page.modal_close_requested.connect(close_modal)
	if not _current_path.is_empty():
		page.open_workspace(_current_path)
	_rebuild_nav()
	if _active_page == null:
		show_page(id)
	_refresh_state()


func open_workspace(path: String) -> String:
	_current_path = path
	for id in _page_order:
		var page: StudioPage = _pages[id]
		page.open_workspace(path)
	_refresh_workspace_select()
	if _active_page == null and not _page_order.is_empty():
		show_page(_page_order[0])
	else:
		_refresh_state()
	var label := path.get_file() if not path.is_empty() else "workspace"
	set_status("Workspace %s opened." % label)
	return ""


func show_page(page_id: String) -> void:
	if has_modal() or not _pages.has(page_id):
		return
	var next: StudioPage = _pages[page_id]
	if _active_page == next:
		_refresh_state()
		return
	if _active_page != null:
		_active_page.deactivate()
		_active_page.visible = false
	_active_page = next
	next.visible = true
	next.refresh_dependencies()
	next.activate()
	page_selected.emit(page_id)
	_refresh_state()


func current_page() -> StudioPage:
	return _active_page


func refresh_state() -> void:
	_refresh_state()


func set_status(message: String) -> void:
	_status_label.text = message


func show_modal(modal: Control) -> void:
	if _active_modal != null:
		_modal_center.remove_child(_active_modal)
		_active_modal.queue_free()
	_previous_focus = get_viewport().gui_get_focus_owner()
	if _active_page != null:
		_active_page.deactivate()
	_active_modal = modal
	_modal_error = modal.find_child("ModalError", true, false) as Label
	_modal_center.add_child(modal)
	_modal_layer.visible = true


func close_modal() -> void:
	if _active_modal == null:
		return
	_modal_center.remove_child(_active_modal)
	_active_modal.queue_free()
	_active_modal = null
	_modal_error = null
	_modal_layer.visible = false
	if _previous_focus != null and is_instance_valid(_previous_focus):
		_previous_focus.grab_focus()
	_previous_focus = null
	if _active_page != null and _active_page.visible:
		_active_page.activate()


func show_modal_error(message: String) -> void:
	if _modal_error != null:
		_modal_error.text = message
		_modal_error.visible = true
	else:
		set_status(message)


func has_modal() -> bool:
	return _modal_layer.visible and _active_modal != null


func is_compact() -> bool:
	var window := get_window()
	var width := float(window.size.x) if window != null else size.x
	return width < 1280.0


func is_dirty() -> bool:
	return _pages_dirty()


func request_close() -> void:
	if has_modal():
		close_modal()
		return
	if _pages_dirty():
		_confirm_discard(func() -> void: close_requested.emit())
	else:
		close_requested.emit()


func _pages_dirty() -> bool:
	for id in _page_order:
		var page: StudioPage = _pages[id]
		if page.is_dirty():
			return true
	return false


func _workspace_selected(index: int) -> void:
	var path := str(_workspace_select.get_item_metadata(index))
	if path.is_empty() or path == _current_path:
		_refresh_workspace_select()
		return
	if _pages_dirty():
		_confirm_discard(func() -> void: workspace_open_requested.emit(path))
	else:
		workspace_open_requested.emit(path)
	_refresh_workspace_select()


func _refresh_workspace_select() -> void:
	_workspace_select.clear()
	if _entries.is_empty():
		_workspace_select.add_item("No workspace")
		_workspace_select.disabled = true
		_workspace_select.select(0)
		return
	_workspace_select.disabled = false
	_workspace_select.add_item("Select workspace…")
	_workspace_select.set_item_metadata(0, "")
	var selected := 0
	for entry in _entries:
		_workspace_select.add_item(str(entry.get("id", "workspace")))
		var index := _workspace_select.item_count - 1
		var path := str(entry.get("path", ""))
		_workspace_select.set_item_metadata(index, path)
		if path == _current_path:
			selected = index
	_workspace_select.select(selected)


func _open_new_workspace_modal() -> void:
	if has_modal():
		return
	if _pages_dirty():
		_confirm_discard(_show_new_workspace_modal)
		return
	_show_new_workspace_modal()


func _show_new_workspace_modal() -> void:
	var panel := PanelContainer.new()
	panel.name = "NewWorkspaceModal"
	panel.custom_minimum_size = Vector2(430, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	var heading := Label.new()
	heading.text = "New isolated workspace"
	heading.add_theme_font_size_override("font_size", 20)
	box.add_child(heading)
	var hint := Label.new()
	hint.text = "Workspace ID: lowercase letters, digits, underscores or hyphens (maximum 24 characters)."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", StudioPalette.MUTED)
	box.add_child(hint)
	var input := LineEdit.new()
	input.name = "WorkspaceIdInput"
	input.placeholder_text = "my-workspace"
	input.max_length = 24
	input.custom_minimum_size.y = 36
	box.add_child(input)
	var error := Label.new()
	error.name = "ModalError"
	error.visible = false
	error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error.add_theme_color_override("font_color", StudioPalette.DANGER)
	box.add_child(error)
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 8)
	box.add_child(actions)
	var cancel := Button.new()
	cancel.name = "CancelButton"
	cancel.text = "Cancel"
	cancel.pressed.connect(close_modal)
	actions.add_child(cancel)
	var create := Button.new()
	create.name = "CreateButton"
	create.text = "Create"
	create.theme_type_variation = "PrimaryButton"
	create.pressed.connect(func() -> void:
		var id := input.text.strip_edges().to_lower()
		if id.is_empty():
			show_modal_error("Enter a workspace ID.")
			return
		workspace_create_requested.emit(id))
	actions.add_child(create)
	input.text_submitted.connect(func(_text: String) -> void: create.pressed.emit())
	show_modal(panel)
	input.grab_focus()


func _confirm_discard(action: Callable) -> void:
	_pending_action = action
	var panel := PanelContainer.new()
	panel.name = "ConfirmDiscardModal"
	panel.custom_minimum_size = Vector2(430, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	var heading := Label.new()
	heading.text = "Unsaved changes"
	heading.add_theme_font_size_override("font_size", 20)
	box.add_child(heading)
	var message := Label.new()
	message.text = "Discard unsaved changes? This cannot be undone."
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(message)
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 8)
	box.add_child(actions)
	var cancel := Button.new()
	cancel.name = "CancelDiscardButton"
	cancel.text = "Cancel"
	cancel.pressed.connect(func() -> void:
		_pending_action = Callable()
		close_modal())
	actions.add_child(cancel)
	var discard := Button.new()
	discard.name = "ConfirmDiscardButton"
	discard.text = "Discard"
	discard.theme_type_variation = "DangerButton"
	discard.pressed.connect(func() -> void:
		var pending := _pending_action
		_pending_action = Callable()
		close_modal()
		if pending.is_valid():
			pending.call())
	actions.add_child(discard)
	show_modal(panel)


func _rebuild_nav() -> void:
	for child in _nav_row.get_children():
		_nav_row.remove_child(child)
		child.queue_free()
	var grouped: Dictionary = {}
	for id in _page_order:
		var page: StudioPage = _pages[id]
		var group := page.page_group()
		if not grouped.has(group):
			grouped[group] = []
		grouped[group].append(page)
	_nav_row.visible = not grouped.is_empty()
	for group in GROUP_ORDER + ["other"]:
		if not grouped.has(group):
			continue
		if group in GROUP_ORDER and _nav_row.get_child_count() > 0:
			var separator := VSeparator.new()
			_nav_row.add_child(separator)
		var label := Label.new()
		label.text = str(GROUP_LABELS.get(group, group.to_upper()))
		label.add_theme_color_override("font_color", StudioPalette.MUTED)
		_nav_row.add_child(label)
		for page in grouped[group]:
			var button := Button.new()
			button.name = "PageButton_" + page.page_id()
			button.text = page.page_title()
			button.toggle_mode = true
			button.pressed.connect(show_page.bind(page.page_id()))
			button.set_meta("page_id", page.page_id())
			_nav_row.add_child(button)
	_refresh_nav()


func _refresh_nav() -> void:
	for child in _nav_row.get_children():
		if child is Button:
			var id := str(child.get_meta("page_id", ""))
			child.set_pressed_no_signal(_active_page != null and _active_page.page_id() == id)
			child.focus_mode = Control.FOCUS_ALL


func _refresh_state() -> void:
	var page := _active_page
	if page == null:
		_undo_button.disabled = true
		_redo_button.disabled = true
		_validate_button.disabled = true
		_save_button.disabled = true
	else:
		_undo_button.disabled = not page.can_undo()
		_redo_button.disabled = not page.can_redo()
		_validate_button.disabled = not page.can_validate()
		_save_button.disabled = not page.can_save()
	if _current_path.is_empty():
		_doc_state.text = "No workspace"
	else:
		var workspace_name := _current_path.get_file()
		if page == null:
			_doc_state.text = workspace_name + " • No document"
		else:
			_doc_state.text = "%s • %s%s" % [workspace_name, page.page_title(), " • Edited" if page.is_dirty() else ""]
	_empty_label.visible = _page_order.is_empty()
	if _page_order.is_empty():
		_empty_label.text = "Create or open a workspace to begin." if _current_path.is_empty() else "Workspace %s is ready. Authoring pages are added by their Stories." % _current_path.get_file()
	_refresh_nav()


func _undo_pressed() -> void:
	if _active_page != null and _active_page.can_undo():
		_active_page.undo()
		_refresh_state()


func _redo_pressed() -> void:
	if _active_page != null and _active_page.can_redo():
		_active_page.redo()
		_refresh_state()


func _validate_pressed() -> void:
	if _active_page == null or not _active_page.can_validate():
		return
	var error := _active_page.validate()
	set_status(error if not error.is_empty() else "Valid.")
	_refresh_state()


func _save_pressed() -> void:
	if _active_page == null or not _active_page.can_save():
		return
	var error := _active_page.save()
	set_status(error if not error.is_empty() else "Saved.")
	_refresh_state()


func _on_resized() -> void:
	_title_label.visible = true
