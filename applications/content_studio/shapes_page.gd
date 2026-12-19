extends "res://applications/content_studio/studio_page.gd"

const Shape = preload("res://shared/voxel/shape.gd")
const Document = preload("res://applications/content_studio/shape_workspace_document.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Dependencies = preload("res://applications/content_studio/dependency_validation.gd")
const References = preload("res://applications/content_studio/asset_references.gd")
const PageLayout = preload("res://applications/content_studio/studio_page_layout.gd")
const WorkspaceView = preload("res://applications/content_studio/shape_workspace_view.gd")
const StudioPalette = preload("res://applications/client/ui/game_theme.gd")

const DEFAULT_CUBE := "res://content/shapes/cube.json"

var _layout := PageLayout.new()
var _library_panel := PanelContainer.new()
var _inspector_panel := PanelContainer.new()
var _strip_panel := PanelContainer.new()
var _workspace := ""
var _document := Document.new()
var _has_document := false
var _draft := false
var _loaded_id := ""
var _selected_id := ""
var _saved_snapshot := ""
var _validation_state := "Validation: not run"
var _built := false
var _active := false

var _view := WorkspaceView.new()
var _search := LineEdit.new()
var _rows_box := VBoxContainer.new()
var _library_entries: Array[Dictionary] = []
var _new_button := Button.new()
var _duplicate_button := Button.new()
var _delete_button := Button.new()

var _id_edit := LineEdit.new()
var _inspector_polygons := Label.new()
var _inspector_slots := Label.new()
var _inspector_face := Label.new()
var _inspector_validation := Label.new()
var _inspector_message := Label.new()
var _inspector_message_panel := PanelContainer.new()
var _preset_select := OptionButton.new()
var _mode_select := OptionButton.new()
var _depth_spin := SpinBox.new()
var _place_button := Button.new()
var _apply_button := Button.new()
var _cancel_button := Button.new()
var _preview_label := Label.new()
var _status_label := Label.new()
var _toolbar := PanelContainer.new()
var _compact_controls := HBoxContainer.new()
var _compact_library := Button.new()
var _compact_inspector := Button.new()
var _face_on_button := Button.new()

var _selected_face := -1
var _pending_inset: Dictionary = {}
var _preview_candidate: Dictionary = {}
var _confirm_dialog: ConfirmationDialog


func _init() -> void:
	_preset_select.add_item("Rectangle", 0)
	_preset_select.add_item("Triangle", 1)
	_mode_select.add_item("Add material", 0)
	_mode_select.add_item("Remove material", 1)


func page_id() -> String:
	return "shapes"


func page_title() -> String:
	return "Shapes"


func page_group() -> String:
	return "build"


func _ready() -> void:
	_build_ui()
	_built = true
	_update_all()


func _build_ui() -> void:
	if _built:
		return
	add_child(_layout)
	_layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_library()
	_build_inspector()
	_build_workspace()
	_build_strip()
	_layout.configure(_library_panel, _view, _inspector_panel, _strip_panel)
	_layout.drawer_changed.connect(_on_drawer_changed)
	_layout.resized.connect(_update_compact_controls)
	_view.face_picked.connect(_on_face_picked)
	_view.resized.connect(_layout_overlays)
	_view.set_active(false)


func _build_library() -> void:
	_library_panel.name = "ShapeLibrary"
	_library_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_library_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_library_panel.add_child(box)
	var title := Label.new()
	title.text = "SHAPES"
	title.add_theme_color_override("font_color", StudioPalette.ACTIVE)
	title.add_theme_font_size_override("font_size", 14)
	box.add_child(title)
	_new_button.name = "NewShapeButton"
	_new_button.text = "+ New shape"
	_new_button.pressed.connect(_request_new_shape)
	box.add_child(_new_button)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 4)
	box.add_child(actions)
	_duplicate_button.name = "DuplicateShapeButton"
	_duplicate_button.text = "Duplicate"
	_duplicate_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_duplicate_button.pressed.connect(_request_duplicate_shape)
	actions.add_child(_duplicate_button)
	_delete_button.name = "DeleteShapeButton"
	_delete_button.text = "Delete"
	_delete_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_delete_button.pressed.connect(_request_delete_shape)
	actions.add_child(_delete_button)
	_search.name = "ShapeSearch"
	_search.placeholder_text = "Search shapes"
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_text: String) -> void: _refresh_library_rows())
	box.add_child(_search)
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_rows_box.name = "ShapeLibraryRows"
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 4)
	scroll.add_child(_rows_box)


func _build_inspector() -> void:
	_inspector_panel.name = "ShapeInspector"
	_inspector_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inspector_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_inspector_panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 7)
	scroll.add_child(box)
	var title := Label.new()
	title.text = "SHAPE INSPECTOR"
	title.add_theme_color_override("font_color", StudioPalette.ACTIVE)
	title.add_theme_font_size_override("font_size", 14)
	box.add_child(title)
	box.add_child(_caption("Stable shape ID"))
	_id_edit.name = "ShapeIdInput"
	_id_edit.placeholder_text = "new-shape"
	_id_edit.text_changed.connect(_on_id_changed)
	box.add_child(_id_edit)
	for label in [_inspector_polygons, _inspector_slots, _inspector_face, _inspector_validation]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(label)
	box.add_child(HSeparator.new())
	var tools := Label.new()
	tools.text = "VISUAL TOOLS"
	tools.add_theme_color_override("font_color", StudioPalette.MUTED)
	tools.add_theme_font_size_override("font_size", 12)
	box.add_child(tools)
	box.add_child(_caption("Polygon preset"))
	_preset_select.name = "PresetSelect"
	_preset_select.item_selected.connect(func(_index: int) -> void:
		if not _pending_inset.is_empty():
			_preview_extrusion())
	box.add_child(_preset_select)
	_place_button.name = "PlacePolygonButton"
	_place_button.text = "Place polygon on selected face"
	_place_button.pressed.connect(_place_polygon)
	box.add_child(_place_button)
	box.add_child(_caption("Extrude direction"))
	_mode_select.name = "ExtrudeModeSelect"
	_mode_select.item_selected.connect(func(_index: int) -> void: _preview_extrusion())
	box.add_child(_mode_select)
	box.add_child(_caption("Depth"))
	_depth_spin.name = "ExtrudeDepth"
	_depth_spin.min_value = 0.01
	_depth_spin.max_value = 1.0
	_depth_spin.step = 0.05
	_depth_spin.value = 0.25
	_depth_spin.value_changed.connect(func(_value: float) -> void: _preview_extrusion())
	box.add_child(_depth_spin)
	_preview_label.name = "ExtrudePreviewLabel"
	_preview_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview_label.add_theme_color_override("font_color", StudioPalette.MUTED)
	_preview_label.text = "Select a face in the viewport, then place a polygon to preview an extrusion."
	box.add_child(_preview_label)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	box.add_child(actions)
	_cancel_button.name = "CancelExtrudeButton"
	_cancel_button.text = "Cancel"
	_cancel_button.pressed.connect(_cancel_pending)
	actions.add_child(_cancel_button)
	_apply_button.name = "ApplyExtrudeButton"
	_apply_button.text = "Apply"
	_apply_button.theme_type_variation = "PrimaryButton"
	_apply_button.disabled = true
	_apply_button.pressed.connect(_apply_extrusion)
	actions.add_child(_apply_button)
	_inspector_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_inspector_message.add_theme_color_override("font_color", StudioPalette.MUTED)
	_inspector_message_panel.add_child(_inspector_message)
	box.add_child(_inspector_message_panel)
	var hint := Label.new()
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", StudioPalette.MUTED)
	hint.text = "Face selection and extrusion stay inside the 1x1x1 bounding cube. Orbit or zoom with the viewport controls; geometry tools never move the camera."
	box.add_child(hint)


func _caption(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", StudioPalette.MUTED)
	label.add_theme_font_size_override("font_size", 12)
	return label


func _build_workspace() -> void:
	_view.name = "ShapeWorkspace"
	_toolbar.name = "ShapeToolbar"
	_toolbar.z_index = 10
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	_toolbar.add_child(bar)
	var frame := Button.new()
	frame.name = "FrameShapeButton"
	frame.text = "Frame"
	frame.add_theme_font_size_override("font_size", 14)
	frame.pressed.connect(func() -> void: _view.frame_view())
	bar.add_child(frame)
	_face_on_button.name = "FaceOnButton"
	_face_on_button.text = "Face-on"
	_face_on_button.add_theme_font_size_override("font_size", 14)
	_face_on_button.disabled = true
	_face_on_button.pressed.connect(func() -> void:
		if _selected_face >= 0:
			_view.face_on(_selected_face))
	bar.add_child(_face_on_button)
	_compact_library.name = "OpenLibraryDrawerButton"
	_compact_library.text = "Library"
	_compact_library.add_theme_font_size_override("font_size", 14)
	_compact_library.pressed.connect(func() -> void: _toggle_drawer(PageLayout.Drawer.LIBRARY))
	_compact_inspector.name = "OpenInspectorDrawerButton"
	_compact_inspector.text = "Inspector"
	_compact_inspector.add_theme_font_size_override("font_size", 14)
	_compact_inspector.pressed.connect(func() -> void: _toggle_drawer(PageLayout.Drawer.INSPECTOR))
	_compact_controls.add_theme_constant_override("separation", 4)
	_compact_controls.add_child(_compact_library)
	_compact_controls.add_child(_compact_inspector)
	bar.add_child(_compact_controls)
	_view.add_child(_toolbar)
	_toolbar.position = Vector2(10, 10)
	_toolbar.call_deferred("reset_size")


func _build_strip() -> void:
	_strip_panel.name = "ShapeBottomStrip"
	_status_label.name = "ShapeStatusBar"
	_status_label.clip_text = true
	_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status_label.add_theme_color_override("font_color", StudioPalette.MUTED)
	_strip_panel.add_child(_status_label)


func _layout_overlays() -> void:
	pass


func open_workspace(path: String) -> void:
	if not _built:
		await ready
	if _workspace == path and _has_document:
		return
	_workspace = path
	_has_document = false
	_saved_snapshot = ""
	_draft = false
	_loaded_id = ""
	_selected_id = ""
	_validation_state = "Validation: not run"
	_selected_face = -1
	_pending_inset = {}
	_preview_candidate = {}
	_view.show_shape({})
	_refresh_library()
	if _workspace.is_empty():
		_update_all()
		return
	var first := _first_shape_id()
	if first.is_empty():
		_new_shape()
	else:
		_open_shape(first)


func _first_shape_id() -> String:
	for entry in _library_entries:
		if bool(entry.get("valid", false)):
			return str(entry.get("id", ""))
	return ""


func _refresh_library() -> void:
	_library_entries.clear()
	if not _workspace.is_empty() and DirAccess.dir_exists_absolute(_workspace.path_join("shapes")):
		var names := DirAccess.get_files_at(_workspace.path_join("shapes"))
		names.sort()
		for file in names:
			if not file.ends_with(".json"):
				continue
			var id := file.get_basename()
			var loaded := JsonFile.read(_workspace.path_join("shapes").path_join(file), 0)
			var valid := false
			var polygons := 0
			var slots := 0
			if not loaded.has("error") and loaded.get("data") is Dictionary:
				var data: Dictionary = loaded["data"]
				valid = Shape.validate(data).is_empty() and data.get("id") == id
				var polygon_value: Variant = data.get("polygons", [])
				polygons = polygon_value.size() if polygon_value is Array else 0
				var slot_value: Variant = data.get("slots", {})
				slots = slot_value.size() if slot_value is Dictionary else 0
			_library_entries.append({"id": id, "valid": valid, "polygons": polygons, "slots": slots})
	_refresh_library_rows()


func _refresh_library_rows() -> void:
	if _rows_box == null:
		return
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.queue_free()
	var filter := _search.text.strip_edges().to_lower()
	for entry in _library_entries:
		var id := str(entry.get("id", ""))
		if not filter.is_empty() and not filter in id.to_lower():
			continue
		var button := Button.new()
		button.name = "ShapeRow_" + id
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.toggle_mode = true
		button.button_pressed = id == _selected_id
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.clip_text = true
		button.add_theme_font_size_override("font_size", 13)
		button.text = "%s\n%d polygons · %d slots%s" % [id, int(entry.get("polygons", 0)), int(entry.get("slots", 0)), "" if bool(entry.get("valid", false)) else " · INVALID"]
		button.tooltip_text = "Open shape " + id
		button.pressed.connect(_request_open_shape.bind(id))
		_rows_box.add_child(button)
	_delete_button.disabled = _selected_id.is_empty()


func _on_id_changed(text: String) -> void:
	if not _draft:
		return
	_document.data["id"] = text.strip_edges()
	_validation_state = "Validation: pending"
	_update_all()
	state_changed.emit()


func _open_shape(id: String) -> void:
	if _workspace.is_empty():
		return
	var loaded := Shape.load_file(_workspace.path_join("shapes/" + id + ".json"))
	if loaded.has("error"):
		_set_message("Cannot load shape: " + str(loaded.get("error", "Invalid shape.")))
		return
	_document.load_data(loaded["data"])
	_has_document = true
	_draft = false
	_loaded_id = id
	_selected_id = id
	_saved_snapshot = _snapshot_text()
	_validation_state = "Validation: valid"
	_selected_face = -1
	_pending_inset = {}
	_preview_candidate = {}
	_view.show_shape(_document.data, -1)
	_view.frame_view()
	_refresh_library_rows()
	_id_edit.editable = false
	_id_edit.text = id
	_set_message("Loaded shape " + id + ".")
	_update_all()
	state_changed.emit()


func _new_shape() -> void:
	var source_path := _workspace.path_join("shapes/cube.json") if not _workspace.is_empty() else DEFAULT_CUBE
	var loaded := Shape.load_file(source_path)
	var data: Dictionary = loaded["data"].duplicate(true) if not loaded.has("error") else {"id": "new-shape", "slots": {"side": 1, "top": 1, "bottom": 1}, "polygons": []}
	data["id"] = "new-shape"
	_document.load_data(data)
	_has_document = true
	_draft = true
	_loaded_id = ""
	_selected_id = ""
	_saved_snapshot = ""
	_validation_state = "Validation: pending"
	_selected_face = -1
	_pending_inset = {}
	_preview_candidate = {}
	_view.show_shape(_document.data, -1)
	_view.frame_view()
	_refresh_library_rows()
	_id_edit.editable = true
	_id_edit.text = "new-shape"
	_set_message("New shape draft from the unit cube. Select a face and place a polygon.")
	_update_all()
	state_changed.emit()


func _snapshot_text() -> String:
	return JSON.stringify(_document.data, "", true)


func _request_open_shape(id: String) -> void:
	if id == _loaded_id and not is_dirty():
		return
	if is_dirty():
		_confirm("Discard unsaved shape changes and open " + id + "?", _open_shape.bind(id))
	else:
		_open_shape(id)


func _request_new_shape() -> void:
	if is_dirty():
		_confirm("Discard unsaved shape changes and start a new shape?", _new_shape)
	else:
		_new_shape()


func _request_duplicate_shape() -> void:
	if not _has_document:
		return
	var base := str(_document.data.get("id", "shape")).substr(0, 16)
	var candidate := base + "-copy"
	var suffix := 2
	while FileAccess.file_exists(_workspace.path_join("shapes").path_join(candidate + ".json")):
		candidate = base + "-" + str(suffix)
		suffix += 1
	var copy: Dictionary = _document.data.duplicate(true)
	copy["id"] = candidate
	_document.load_data(copy)
	_has_document = true
	_draft = true
	_loaded_id = ""
	_selected_id = ""
	_saved_snapshot = ""
	_validation_state = "Validation: pending"
	_selected_face = -1
	_pending_inset = {}
	_preview_candidate = {}
	_view.show_shape(_document.data, -1)
	_refresh_library_rows()
	_id_edit.editable = true
	_id_edit.text = candidate
	_set_message("Shape copied as a new draft. Save it with a unique ID.")
	_update_all()
	state_changed.emit()


func _request_delete_shape() -> void:
	if _selected_id.is_empty():
		_set_message("Select a saved shape to delete.")
		return
	if is_dirty():
		_set_message("Save or discard changes before deleting a shape.")
		return
	var reference := "shapes/" + _selected_id + ".json"
	var error := References.removal_error(_workspace, reference)
	if not error.is_empty():
		_set_message(error)
		return
	_confirm("Delete unreferenced shape " + _selected_id + "?", _delete_shape.bind(_selected_id))


func _delete_shape(id: String) -> void:
	var reference := "shapes/" + id + ".json"
	var error := References.removal_error(_workspace, reference)
	if not error.is_empty():
		_set_message(error)
		return
	if DirAccess.remove_absolute(_workspace.path_join(reference)) != OK:
		_set_message("Cannot delete " + reference + ".")
		return
	_refresh_library()
	var first := _first_shape_id()
	if first.is_empty():
		_new_shape()
	else:
		_open_shape(first)
	_set_message("Deleted " + reference + ".")


func _confirm(message: String, action: Callable) -> void:
	if _confirm_dialog != null and is_instance_valid(_confirm_dialog):
		_confirm_dialog.queue_free()
	_confirm_dialog = ConfirmationDialog.new()
	_confirm_dialog.dialog_text = message
	_confirm_dialog.title = "Confirm"
	add_child(_confirm_dialog)
	_view.set_active(false)
	_confirm_dialog.confirmed.connect(func() -> void:
		_restore_view_input()
		action.call())
	_confirm_dialog.canceled.connect(_restore_view_input)
	_confirm_dialog.confirmed.connect(_confirm_dialog.queue_free)
	_confirm_dialog.canceled.connect(_confirm_dialog.queue_free)
	_confirm_dialog.popup_centered(Vector2i(420, 120))


func _restore_view_input() -> void:
	_view.set_active(_active and _layout.active_drawer() == PageLayout.Drawer.NONE)


func _on_face_picked(face_index: int) -> void:
	if face_index < 0:
		return
	_selected_face = face_index
	_pending_inset = {}
	_preview_candidate = {}
	_apply_button.disabled = true
	_face_on_button.disabled = false
	_view.show_shape(_document.data, _selected_face)
	_preview_label.text = "Face %d selected. Choose a preset and place a polygon." % (face_index + 1)
	_set_message("Selected face %d." % (face_index + 1))
	_update_all()


func _place_polygon() -> void:
	if not _has_document:
		return
	if _selected_face < 0:
		_set_message("Select a face in the 3D viewport first.")
		_preview_label.text = "Select a face in the viewport first."
		return
	var preset := "rectangle" if _preset_select.selected <= 0 else "triangle"
	var inset := _document.inset_for_face(_selected_face, preset)
	if inset.has("error"):
		_set_message(str(inset["error"]))
		_preview_label.text = str(inset["error"])
		return
	_pending_inset = inset
	_preview_candidate = {}
	_view.show_shape(_document.data, _selected_face, _pending_inset)
	_preview_extrusion()


func _preview_extrusion() -> void:
	if _pending_inset.is_empty() or _selected_face < 0:
		_apply_button.disabled = true
		return
	var preset := "rectangle" if _preset_select.selected <= 0 else "triangle"
	if str(_pending_inset.get("preset", "")) != preset:
		var renewed := _document.inset_for_face(_selected_face, preset)
		if renewed.has("error"):
			_preview_candidate = {}
			_apply_button.disabled = true
			_preview_label.text = str(renewed["error"])
			_set_message(str(renewed["error"]))
			return
		_pending_inset = renewed
	var add_mode := _mode_select.selected <= 0
	var result := _document.extrude_candidate(_selected_face, preset, _depth_spin.value, add_mode)
	if result.has("error"):
		_preview_candidate = {}
		_apply_button.disabled = true
		_view.show_shape(_document.data, _selected_face, _pending_inset)
		_preview_label.text = str(result["error"])
		_set_message(str(result["error"]))
		_update_all()
		return
	_preview_candidate = result["data"]
	_apply_button.disabled = false
	_view.show_shape(_preview_candidate, -1)
	_preview_label.text = "Preview: %s %s at depth %.2f — Apply commits one undoable operation." % [
		"Add" if add_mode else "Remove", preset, _depth_spin.value]
	_set_message(_preview_label.text)
	_update_all()


func _apply_extrusion() -> void:
	if _preview_candidate.is_empty():
		_set_message("No valid extrusion preview to apply.")
		return
	_document.apply(_preview_candidate)
	_pending_inset = {}
	_preview_candidate = {}
	_selected_face = -1
	_face_on_button.disabled = true
	_apply_button.disabled = true
	_validation_state = "Validation: pending"
	_view.show_shape(_document.data, -1)
	_preview_label.text = "Extrusion applied. Undo restores the prior geometry in one step."
	_set_message("Extrusion applied.")
	_update_all()
	state_changed.emit()


func _cancel_pending() -> void:
	_pending_inset = {}
	_preview_candidate = {}
	_apply_button.disabled = true
	_view.show_shape(_document.data, _selected_face)
	_preview_label.text = "Cancelled. Select a face or place another polygon."
	_set_message("Extrusion cancelled.")
	_update_all()


func _toggle_drawer(drawer: int) -> void:
	if not _layout.is_compact():
		return
	if int(_layout.active_drawer()) == drawer:
		_layout.close_drawers()
	else:
		_layout.open_drawer(drawer)


func _on_drawer_changed(_drawer: int) -> void:
	_view.set_active(_active and _layout.active_drawer() == PageLayout.Drawer.NONE)
	_update_compact_controls()


func _update_compact_controls() -> void:
	if _compact_controls == null:
		return
	var compact := _layout.is_compact()
	_compact_controls.visible = compact
	if compact:
		var active_drawer := _layout.active_drawer()
		_compact_library.text = "Library" if active_drawer != PageLayout.Drawer.LIBRARY else "Close"
		_compact_inspector.text = "Inspector" if active_drawer != PageLayout.Drawer.INSPECTOR else "Close"


func _update_all() -> void:
	if not _built and _status_label == null:
		return
	if not _has_document:
		_inspector_polygons.text = "No shape loaded."
		_inspector_slots.text = ""
		_inspector_face.text = ""
		_inspector_validation.text = ""
		_status_label.text = "Validation: not run · polygons: 0"
		return
	var slot_count: int = (_document.data.get("slots", {}) as Dictionary).size()
	_inspector_polygons.text = "Polygons: %d" % _document.polygon_count()
	_inspector_slots.text = "Slots: " + ", ".join((_document.data.get("slots", {}) as Dictionary).keys())
	_inspector_face.text = "Selected face: %s" % ("none" if _selected_face < 0 else str(_selected_face + 1))
	_inspector_validation.text = _validation_state
	_status_label.text = "%s · polygons: %d · slots: %d · selected face: %s" % [_validation_state, _document.polygon_count(), slot_count, "—" if _selected_face < 0 else str(_selected_face + 1)]
	if _id_edit != null and _id_edit.text != str(_document.data.get("id", "")):
		_id_edit.text = str(_document.data.get("id", ""))
	_refresh_library_rows()
	_layout_overlays()


func _set_message(message: String) -> void:
	if _inspector_message != null:
		_inspector_message.text = message
	status_changed.emit(message)


func is_dirty() -> bool:
	return _has_document and _snapshot_text() != _saved_snapshot


func can_undo() -> bool:
	return _has_document and _document.can_undo()


func can_redo() -> bool:
	return _has_document and _document.can_redo()


func undo() -> void:
	if not can_undo() or not _document.undo():
		return
	_after_history()


func redo() -> void:
	if not can_redo() or not _document.redo():
		return
	_after_history()


func _after_history() -> void:
	_selected_face = -1
	_pending_inset = {}
	_preview_candidate = {}
	_apply_button.disabled = true
	_face_on_button.disabled = true
	_validation_state = "Validation: pending"
	_view.show_shape(_document.data, -1)
	_set_message("Shape history updated.")
	_update_all()
	state_changed.emit()


func can_validate() -> bool:
	return _has_document and not _workspace.is_empty()


func _validate_candidate(candidate: Dictionary) -> String:
	var error := Shape.validate(candidate)
	if not error.is_empty():
		return error
	var collision := Shape.collision(_workspace, candidate)
	if collision.has("error"):
		return str(collision["error"])
	if candidate.has("collision_shape"):
		for file in DirAccess.get_files_at(_workspace.path_join("shapes")):
			if not file.ends_with(".json") or file == str(candidate.get("id", "")) + ".json":
				continue
			var existing := Shape.load_file(_workspace.path_join("shapes").path_join(file))
			if not existing.has("error") and existing["data"].get("collision_shape") == "shapes/" + str(candidate.get("id", "")) + ".json":
				return "Shape is already referenced as direct collision geometry by " + file
	for file in DirAccess.get_files_at(_workspace.path_join("voxels")):
		if not file.ends_with(".json"):
			continue
		var loaded := JsonFile.read(_workspace.path_join("voxels").path_join(file), 0)
		if loaded.has("error") or not loaded["data"] is Dictionary:
			continue
		var voxel: Dictionary = loaded["data"]
		if voxel.get("shape") != "shapes/" + str(candidate.get("id", "")) + ".json":
			continue
		var slots: Variant = voxel.get("slots")
		var candidate_slots: Variant = candidate.get("slots", {})
		if not slots is Dictionary or not candidate_slots is Dictionary or slots.size() != candidate_slots.size():
			return "Slot change would invalidate " + file
		for slot in candidate_slots:
			if not slots.has(slot):
				return "Slot change would invalidate " + file
	return ""


func validate() -> String:
	if not _has_document:
		return "No shape is loaded."
	var candidate := _document.data.duplicate(true)
	var error := _validate_candidate(candidate)
	if error.is_empty():
		_validation_state = "Validation: valid"
		_inspector_message.text = "Validation passed."
	else:
		_validation_state = "Validation: invalid"
		_inspector_message.text = error
	_update_all()
	return error


func can_save() -> bool:
	return _has_document and not _workspace.is_empty()


func save() -> String:
	if not can_save():
		return "No writable shape is loaded."
	var candidate := _document.data.duplicate(true)
	candidate["id"] = _id_edit.text.strip_edges() if _draft else str(candidate.get("id", ""))
	if not JsonFile.valid_id(candidate.get("id")):
		var invalid := "Use a valid shape ID."
		_inspector_message.text = invalid
		return invalid
	var error := _validate_candidate(candidate)
	if not error.is_empty():
		_validation_state = "Validation: invalid"
		_inspector_message.text = error
		_update_all()
		return error
	var target := "shapes/" + str(candidate["id"]) + ".json"
	if _draft and FileAccess.file_exists(_workspace.path_join(target)):
		var duplicate := "Shape ID already exists."
		_inspector_message.text = duplicate
		return duplicate
	error = Dependencies.check(_workspace, target, candidate)
	if not error.is_empty():
		_inspector_message.text = error
		_update_all()
		return error
	error = JsonFile.write(_workspace.path_join(target), candidate, "  ", 262144)
	if not error.is_empty():
		_inspector_message.text = error
		_update_all()
		return error
	_document.load_data(candidate)
	_saved_snapshot = _snapshot_text()
	_draft = false
	_loaded_id = str(candidate["id"])
	_selected_id = _loaded_id
	_validation_state = "Validation: valid"
	_id_edit.editable = false
	_refresh_library()
	_set_message("Saved " + target + ".")
	_update_all()
	state_changed.emit()
	return ""


func activate() -> void:
	_active = true
	_view.set_active(_layout.active_drawer() == PageLayout.Drawer.NONE)
	_layout.set_input_enabled(true)
	_update_compact_controls()
	_update_all()


func deactivate() -> void:
	_active = false
	_view.set_active(false)
	_layout.set_input_enabled(false)


func refresh_dependencies() -> void:
	if _workspace.is_empty() or not _built:
		return
	_refresh_library()
	if _has_document:
		_update_all()
