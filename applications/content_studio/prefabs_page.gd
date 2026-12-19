extends "res://applications/content_studio/studio_page.gd"

const Prefab = preload("res://shared/voxel/prefab.gd")
const Document = preload("res://applications/content_studio/prefab_document.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const TextureAsset = preload("res://shared/voxel/texture.gd")
const Dependencies = preload("res://applications/content_studio/dependency_validation.gd")
const References = preload("res://applications/content_studio/asset_references.gd")
const PageLayout = preload("res://applications/content_studio/studio_page_layout.gd")
const WorkspaceView = preload("res://applications/content_studio/prefab_workspace_view.gd")
const StudioPalette = preload("res://applications/client/ui/game_theme.gd")

const HOTBAR_SIZE := 9
const DEFAULT_BLOCK := "voxels/grass-block.json"
const PREFAB_FORMAT_VERSION := 1

var _layout := PageLayout.new()
var _library_panel := PanelContainer.new()
var _inspector_panel := PanelContainer.new()
var _strip_panel := PanelContainer.new()
var _search := LineEdit.new()
var _library_list := VBoxContainer.new()
var _view := WorkspaceView.new()

var _workspace := ""
var _document := Document.new()
var _draft := false
var _loaded_prefab_id := ""
var _selected_prefab_id := ""
var _saved_snapshot := ""
var _has_document := false
var _validation_state := "Validation: not run"
var _active := false
var _built := false

var _catalog: Array[String] = []
var _hotbar_slots: Array[String] = []
var _hotbar_buttons: Array[Button] = []
var _active_slot := 0
var _active_air := false
var _block_icons: Dictionary = {}
var _valid_blocks: Dictionary = {}

var _library_entries: Array[Dictionary] = []
var _library_rows_box: VBoxContainer
var _new_prefab_button := Button.new()
var _delete_button := Button.new()

var _inspector_id := Label.new()
var _inspector_bounds := Label.new()
var _inspector_anchor := Label.new()
var _inspector_cells := Label.new()
var _inspector_markers := Label.new()
var _inspector_validation := Label.new()
var _inspector_orientation := Label.new()
var _inspector_target := Label.new()
var _inspector_block := Label.new()
var _inspector_slot := Label.new()
var _inspector_message := Label.new()
var _inspector_message_panel := PanelContainer.new()

var _status_label := Label.new()
var _hotbar_panel := PanelContainer.new()
var _air_button := Button.new()
var _compact_controls := HBoxContainer.new()
var _compact_library_button := Button.new()
var _compact_inspector_button := Button.new()
var _workspace_toolbar := PanelContainer.new()
var _reach_spin := SpinBox.new()
var _grid_button := Button.new()
var _axes_button := Button.new()

var _inventory_modal: Control
var _inventory_target_slot := 0
var _inventory_search := LineEdit.new()
var _inventory_list := ItemList.new()


func _init() -> void:
	_hotbar_slots.resize(HOTBAR_SIZE)
	for i in range(HOTBAR_SIZE):
		_hotbar_slots[i] = ""


func page_id() -> String:
	return "prefabs"


func page_title() -> String:
	return "Prefabs"


func page_group() -> String:
	return "build"


func _ready() -> void:
	_build_ui()
	_built = true
	_update_compact_controls()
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
	_view.resized.connect(_layout_workspace_overlays)
	_view.place_requested.connect(_on_place_requested)
	_view.erase_requested.connect(_on_erase_requested)
	_view.pick_requested.connect(_on_pick_requested)
	_view.orientation_changed.connect(_on_orientation_changed)
	_view.target_changed.connect(_on_target_changed)
	_view.hotbar_requested.connect(_on_hotbar_key)
	_view.set_active(false)
	_view.set_input_enabled(false)


func _build_library() -> void:
	_library_panel.name = "PrefabLibrary"
	_library_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_library_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_library_panel.add_child(box)
	var title := Label.new()
	title.text = "PREFABS"
	title.add_theme_color_override("font_color", StudioPalette.ACTIVE)
	title.add_theme_font_size_override("font_size", 14)
	box.add_child(title)
	_new_prefab_button.name = "NewPrefabButton"
	_new_prefab_button.text = "+ New prefab"
	_new_prefab_button.pressed.connect(_request_new_prefab)
	box.add_child(_new_prefab_button)
	_search.name = "PrefabSearch"
	_search.placeholder_text = "Search prefabs"
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_text: String) -> void: _refresh_library_rows())
	box.add_child(_search)
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_library_rows_box = VBoxContainer.new()
	_library_rows_box.name = "PrefabLibraryRows"
	_library_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_library_rows_box.add_theme_constant_override("separation", 4)
	scroll.add_child(_library_rows_box)
	_delete_button.name = "DeletePrefabButton"
	_delete_button.text = "Delete selected prefab"
	_delete_button.pressed.connect(_request_delete_selected)
	box.add_child(_delete_button)


func _build_inspector() -> void:
	_inspector_panel.name = "PrefabInspector"
	_inspector_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inspector_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_inspector_panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	scroll.add_child(box)
	var title := Label.new()
	title.text = "PREFAB INSPECTOR"
	title.add_theme_color_override("font_color", StudioPalette.ACTIVE)
	title.add_theme_font_size_override("font_size", 14)
	box.add_child(title)
	_inspector_id.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_inspector_id)
	for label in [_inspector_bounds, _inspector_anchor, _inspector_cells, _inspector_markers, _inspector_validation]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(label)
	box.add_child(_make_separator())
	var placement_title := Label.new()
	placement_title.text = "CREATIVE TOOL"
	placement_title.add_theme_color_override("font_color", StudioPalette.MUTED)
	placement_title.add_theme_font_size_override("font_size", 12)
	box.add_child(placement_title)
	for label in [_inspector_block, _inspector_slot, _inspector_orientation, _inspector_target]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(label)
	var action_row := HBoxContainer.new()
	action_row.add_theme_constant_override("separation", 6)
	box.add_child(action_row)
	var rotate := Button.new()
	rotate.name = "RotateOrientationButton"
	rotate.text = "R yaw"
	rotate.tooltip_text = "Rotate placement orientation 90 degrees around Y"
	rotate.pressed.connect(func() -> void: _view.rotate_orientation())
	action_row.add_child(rotate)
	var flip := Button.new()
	flip.name = "FlipOrientationButton"
	flip.text = "T flip"
	flip.tooltip_text = "Toggle vertical flip"
	flip.pressed.connect(func() -> void: _view.flip_orientation())
	action_row.add_child(flip)
	var pick := Button.new()
	pick.name = "PickBlockButton"
	pick.text = "Q pick"
	pick.pressed.connect(func() -> void: _on_pick_requested())
	action_row.add_child(pick)
	_inspector_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_inspector_message.add_theme_color_override("font_color", StudioPalette.MUTED)
	_inspector_message_panel.add_child(_inspector_message)
	box.add_child(_inspector_message_panel)
	var hint := Label.new()
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", StudioPalette.MUTED)
	hint.text = "Place with left click, erase with right click. Air (carve) writes explicit \"air\" and stays distinct from erase. R/T preview the eight placement orientations."
	box.add_child(hint)


func _make_separator() -> HSeparator:
	var separator := HSeparator.new()
	separator.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return separator


func _build_workspace() -> void:
	_view.name = "PrefabCreativeWorkspace"
	_workspace_toolbar.name = "WorkspaceToolbar"
	var toolbar_box := HBoxContainer.new()
	toolbar_box.add_theme_constant_override("separation", 6)
	_workspace_toolbar.add_child(toolbar_box)
	var reset := Button.new()
	reset.name = "ResetCameraButton"
	reset.text = "Reset"
	reset.tooltip_text = "Reset the first-person camera"
	reset.add_theme_font_size_override("font_size", 14)
	reset.pressed.connect(func() -> void: _view.reset_camera())
	toolbar_box.add_child(reset)
	_grid_button.name = "GridButton"
	_grid_button.text = "Grid"
	_grid_button.toggle_mode = true
	_grid_button.button_pressed = true
	_grid_button.add_theme_font_size_override("font_size", 14)
	_grid_button.toggled.connect(func(enabled: bool) -> void: _view.set_grid_visible(enabled))
	toolbar_box.add_child(_grid_button)
	_axes_button.name = "AxesButton"
	_axes_button.text = "Axes"
	_axes_button.toggle_mode = true
	_axes_button.button_pressed = true
	_axes_button.add_theme_font_size_override("font_size", 14)
	_axes_button.toggled.connect(func(enabled: bool) -> void: _view.set_axes_visible(enabled))
	toolbar_box.add_child(_axes_button)
	var reach_label := Label.new()
	reach_label.text = "Reach"
	reach_label.add_theme_font_size_override("font_size", 14)
	toolbar_box.add_child(reach_label)
	_reach_spin.name = "ReachSpin"
	_reach_spin.min_value = 1
	_reach_spin.max_value = 64
	_reach_spin.step = 1
	_reach_spin.value = 8
	_reach_spin.custom_minimum_size.x = 58
	_reach_spin.value_changed.connect(func(value: float) -> void: _view.set_reach(value))
	toolbar_box.add_child(_reach_spin)
	_compact_library_button.name = "OpenLibraryDrawerButton"
	_compact_library_button.text = "Library"
	_compact_library_button.pressed.connect(func() -> void: _toggle_drawer(PageLayout.Drawer.LIBRARY))
	_compact_inspector_button.name = "OpenInspectorDrawerButton"
	_compact_inspector_button.text = "Inspector"
	_compact_inspector_button.pressed.connect(func() -> void: _toggle_drawer(PageLayout.Drawer.INSPECTOR))
	_compact_controls = HBoxContainer.new()
	_compact_controls.add_theme_constant_override("separation", 4)
	_compact_controls.add_child(_compact_library_button)
	_compact_controls.add_child(_compact_inspector_button)
	toolbar_box.add_child(_compact_controls)
	_workspace_toolbar.z_index = 10
	_view.add_child(_workspace_toolbar)
	_workspace_toolbar.position = Vector2(10, 10)
	_workspace_toolbar.call_deferred("reset_size")
	_build_hotbar()
	_layout_workspace_overlays()


func _build_hotbar() -> void:
	_hotbar_panel.name = "PrefabHotbar"
	_hotbar_panel.z_index = 10
	var hotbar := HBoxContainer.new()
	hotbar.name = "Hotbar"
	hotbar.add_theme_constant_override("separation", 4)
	_hotbar_panel.add_child(hotbar)
	for i in range(HOTBAR_SIZE):
		var button := Button.new()
		button.name = "HotbarSlot%d" % (i + 1)
		button.toggle_mode = true
		button.custom_minimum_size = Vector2(34, 30)
		button.add_theme_font_size_override("font_size", 12)
		button.tooltip_text = "Slot %d — click to choose a block (press %d to select)" % [i + 1, i + 1]
		button.pressed.connect(_on_hotbar_slot_clicked.bind(i))
		hotbar.add_child(button)
		_hotbar_buttons.append(button)
	_air_button.name = "AirSlot"
	_air_button.text = "Air"
	_air_button.toggle_mode = true
	_air_button.custom_minimum_size = Vector2(42, 30)
	_air_button.add_theme_font_size_override("font_size", 12)
	_air_button.tooltip_text = "Air (carve): writes explicit air and clears terrain"
	_air_button.add_theme_color_override("font_color", Color("#c58cff"))
	_air_button.pressed.connect(_on_air_pressed)
	hotbar.add_child(_air_button)
	_view.add_child(_hotbar_panel)


func _build_strip() -> void:
	_strip_panel.name = "PrefabBottomStrip"
	_status_label.name = "PrefabStatusBar"
	_status_label.clip_text = true
	_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status_label.add_theme_color_override("font_color", StudioPalette.MUTED)
	_strip_panel.add_child(_status_label)


func _layout_workspace_overlays() -> void:
	if _hotbar_panel == null or _view == null:
		return
	var minimum := _hotbar_panel.get_combined_minimum_size()
	var view_size := _view.size
	_hotbar_panel.size = minimum
	_hotbar_panel.position = Vector2(maxf(8.0, (view_size.x - minimum.x) * 0.5), maxf(8.0, view_size.y - minimum.y - 10.0))


func open_workspace(path: String) -> void:
	if not _built:
		await ready
	if _workspace == path and _has_document:
		return
	_workspace = path
	_block_icons.clear()
	_valid_blocks.clear()
	_inventory_modal = null
	_has_document = false
	_saved_snapshot = ""
	_document.load_draft("new-prefab")
	_draft = false
	_loaded_prefab_id = ""
	_selected_prefab_id = ""
	_validation_state = "Validation: not run"
	_view.open_workspace(path)
	_load_catalog()
	_refresh_library()
	if _workspace.is_empty():
		_view.load_cells({}, {}, Vector3i.ZERO, Vector3i.ZERO, false)
		_update_all()
		return
	var first := _first_prefab_id()
	if first.is_empty():
		_new_draft()
	else:
		_open_prefab(first)


func _first_prefab_id() -> String:
	for entry in _library_entries:
		if bool(entry.get("valid", false)):
			return str(entry.get("id", ""))
	return ""


func _load_catalog() -> void:
	_catalog.clear()
	if not _workspace.is_empty() and DirAccess.dir_exists_absolute(_workspace.path_join("voxels")):
		for file in DirAccess.get_files_at(_workspace.path_join("voxels")):
			if file.ends_with(".json"):
				_catalog.append("voxels/" + file)
	_catalog.sort()
	for i in range(HOTBAR_SIZE):
		_hotbar_slots[i] = _catalog[i] if i < _catalog.size() else ""
	_active_slot = 0
	_active_air = false
	var reference := _active_block_reference()
	if reference.is_empty() and not _catalog.is_empty():
		_active_slot = 0
		_hotbar_slots[0] = _catalog[0]
		reference = _hotbar_slots[0]
	if reference.is_empty() and not _workspace.is_empty() and _block_valid(DEFAULT_BLOCK):
		_hotbar_slots[0] = DEFAULT_BLOCK
		reference = DEFAULT_BLOCK
	_view.set_active_block(reference)


func _refresh_library() -> void:
	_library_entries.clear()
	if not _workspace.is_empty() and DirAccess.dir_exists_absolute(_workspace.path_join("prefabs")):
		var names := DirAccess.get_files_at(_workspace.path_join("prefabs"))
		names.sort()
		for file in names:
			if not file.ends_with(".json"):
				continue
			var id := file.get_basename()
			var loaded := JsonFile.read(_workspace.path_join("prefabs").path_join(file), 0)
			var valid := false
			var dimensions: Array = [0, 0, 0]
			var cells := 0
			var markers := 0
			if not loaded.has("error") and loaded.get("data") is Dictionary:
				var data: Dictionary = loaded["data"]
				var candidate := Prefab.validate(_workspace, data)
				valid = candidate.is_empty() and data.get("id") == id
				if data.get("size") is Array and (data["size"] as Array).size() == 3:
					dimensions = data["size"]
				var cell_value: Variant = data.get("cells", [])
				cells = cell_value.size() if cell_value is Array else 0
				var marker_value: Variant = data.get("markers", {})
				markers = marker_value.size() if marker_value is Dictionary else 0
			_library_entries.append({"id": id, "valid": valid, "size": dimensions, "cells": cells, "markers": markers})
	_refresh_library_rows()


func _refresh_library_rows() -> void:
	if _library_rows_box == null:
		return
	for child in _library_rows_box.get_children():
		_library_rows_box.remove_child(child)
		child.queue_free()
	var filter := _search.text.strip_edges().to_lower()
	for entry in _library_entries:
		var id := str(entry.get("id", ""))
		if not filter.is_empty() and not filter in id.to_lower():
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		_library_rows_box.add_child(row)
		var main := Button.new()
		main.name = "PrefabRow_" + id
		main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		main.toggle_mode = true
		main.button_pressed = id == _selected_prefab_id
		main.alignment = HORIZONTAL_ALIGNMENT_LEFT
		main.clip_text = true
		main.add_theme_font_size_override("font_size", 12)
		var size_parts: Array = entry.get("size", [0, 0, 0])
		var dimensions := "%dx%dx%d" % [int(size_parts[0]), int(size_parts[1]), int(size_parts[2])] if size_parts.size() == 3 else "?"
		main.text = "%s\n%s · %d cells · %d markers%s" % [id, dimensions, int(entry.get("cells", 0)), int(entry.get("markers", 0)), "" if bool(entry.get("valid", false)) else " · INVALID"]
		main.tooltip_text = "Open prefab " + id
		main.pressed.connect(_request_select_prefab.bind(id))
		row.add_child(main)
		var trash := Button.new()
		trash.name = "DeletePrefabRow_" + id
		trash.text = "×"
		trash.tooltip_text = "Delete prefab " + id
		trash.custom_minimum_size.x = 30
		trash.pressed.connect(_request_delete_prefab.bind(id))
		row.add_child(trash)
	_delete_button.disabled = _selected_prefab_id.is_empty()


func _open_prefab(id: String) -> void:
	if _workspace.is_empty():
		return
	var loaded := Prefab.load_file(_workspace, "prefabs/" + id + ".json")
	if loaded.has("error"):
		_set_message("Cannot load prefab: " + str(loaded.get("error", "Invalid prefab.")))
		return
	_document.load_data(loaded["data"])
	_has_document = true
	_draft = false
	_loaded_prefab_id = id
	_selected_prefab_id = id
	_saved_snapshot = _snapshot_text()
	_validation_state = "Validation: valid"
	_inventory_modal = null
	_view.load_cells(_document.cells, _document.markers, _document.anchor, _document.size, true)
	_view.set_orientation(0)
	_view.set_active_block(_active_block_reference())
	_view.reset_camera()
	_refresh_library_rows()
	_set_message("Loaded prefab " + id + ".")
	_update_all()
	state_changed.emit()


func _new_draft() -> void:
	_document.load_draft("new-prefab")
	_has_document = true
	_draft = true
	_loaded_prefab_id = ""
	_selected_prefab_id = ""
	_saved_snapshot = _snapshot_text()
	_validation_state = "Validation: signed draft"
	_inventory_modal = null
	_view.load_cells(_document.cells, _document.markers, _document.anchor, _document.size, false)
	_view.set_orientation(0)
	_view.set_active_block(_active_block_reference())
	_view.reset_camera()
	_refresh_library_rows()
	_set_message("New signed workspace at the fixed origin. Place blocks above or below Y=0, or choose a prefab in the library.")
	_update_all()
	state_changed.emit()


func _snapshot_text() -> String:
	return JSON.stringify(_document.snapshot(), "", true)


func _request_select_prefab(id: String) -> void:
	if not _first_prefab_id().is_empty() and id == _loaded_prefab_id and not is_dirty():
		return
	if is_dirty():
		_show_confirm("Discard unsaved changes?", "Open prefab " + id + " and discard the current draft?", _open_prefab.bind(id))
	else:
		_open_prefab(id)


func _request_new_prefab() -> void:
	if is_dirty():
		_show_confirm("Discard unsaved changes?", "Start a new signed prefab workspace and discard the current draft?", _new_draft)
	else:
		_new_draft()


func _request_delete_selected() -> void:
	if _selected_prefab_id.is_empty():
		_set_message("Select a prefab to delete.")
		return
	_request_delete_prefab(_selected_prefab_id)


func _request_delete_prefab(id: String) -> void:
	if _workspace.is_empty():
		return
	if is_dirty():
		_set_message("Save or discard changes before deleting a prefab.")
		return
	var reference := "prefabs/" + id + ".json"
	var error := References.removal_error(_workspace, reference)
	if not error.is_empty():
		_set_message(error)
		return
	_show_confirm("Delete prefab?", "Delete unreferenced prefab " + id + "?", _delete_prefab.bind(id))


func _delete_prefab(id: String) -> void:
	var reference := "prefabs/" + id + ".json"
	var error := References.removal_error(_workspace, reference)
	if not error.is_empty():
		_set_message(error)
		return
	if DirAccess.remove_absolute(_workspace.path_join(reference)) != OK:
		_set_message("Cannot delete " + reference + ".")
		return
	_refresh_library()
	if _selected_prefab_id == id:
		var first := _first_prefab_id()
		if first.is_empty():
			_new_draft()
		else:
			_open_prefab(first)
	else:
		_refresh_library_rows()
	_set_message("Deleted " + reference + ".")


func _show_confirm(title: String, message: String, action: Callable) -> void:
	var panel := PanelContainer.new()
	panel.name = "ConfirmModal"
	panel.custom_minimum_size = Vector2(420, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	var heading := Label.new()
	heading.text = title
	heading.add_theme_font_size_override("font_size", 20)
	box.add_child(heading)
	var text := Label.new()
	text.text = message
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(text)
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 8)
	box.add_child(actions)
	var cancel := Button.new()
	cancel.name = "CancelActionButton"
	cancel.text = "Cancel"
	cancel.pressed.connect(func() -> void: modal_close_requested.emit())
	actions.add_child(cancel)
	var confirm := Button.new()
	confirm.name = "ConfirmActionButton"
	confirm.text = "Confirm"
	confirm.theme_type_variation = "PrimaryButton"
	confirm.pressed.connect(func() -> void:
		modal_close_requested.emit()
		action.call())
	actions.add_child(confirm)
	modal_requested.emit(panel)


func _on_place_requested(point: Vector3i) -> void:
	if not _has_document:
		return
	if _document.is_bounded() and not Prefab.in_bounds(point, _document.size):
		_set_message("Out of bounds: cell %s is outside this prefab." % str(point))
		return
	var reference := _active_block_reference()
	if reference.is_empty():
		_set_message("Choose a block in the hotbar before placing.")
		return
	if reference != Prefab.AIR and not _block_valid(reference):
		_set_message("Invalid voxel reference: " + reference)
		return
	var orientation := 0 if reference == Prefab.AIR else _view.orientation()
	if orientation < 0 or orientation > 7:
		_set_message("Invalid orientation.")
		return
	if not _document.put(point, reference, orientation):
		if _document.cells.has(point) and _document.cells[point].get("voxel") == reference and int(_document.cells[point].get("orientation", -1)) == (0 if reference == Prefab.AIR else orientation):
			_set_message("Cell already has " + reference + " at " + str(point) + ".")
		else:
			_set_message("Cannot place at " + str(point) + ".")
		return
	_view.update_cell(point, _document.cells[point])
	_validation_state = "Validation: pending"
	_set_message("%s %s at %s." % ["Carved" if reference == Prefab.AIR else "Placed", reference, str(point)])
	_after_edit()


func _on_erase_requested(point: Vector3i) -> void:
	if not _has_document:
		return
	if _document.is_bounded() and not Prefab.in_bounds(point, _document.size):
		_set_message("Out of bounds: cell %s is outside this prefab." % str(point))
		return
	if not _document.erase(point):
		_set_message("No sparse cell to erase at " + str(point) + ".")
		return
	_view.update_cell(point, null)
	_validation_state = "Validation: pending"
	_set_message("Erased sparse cell at %s (presence removed; terrain preserved)." % str(point))
	_after_edit()


func _on_pick_requested() -> void:
	if not _has_document:
		return
	var info := _view.target_info()
	if not info.get("hit", false) or info.get("plane", false):
		_set_message("Pick needs a targeted solid voxel.")
		return
	var point: Vector3i = info["cell"]
	if not _document.cells.has(point):
		_set_message("No authored cell to pick at " + str(point) + ".")
		return
	var cell: Dictionary = _document.cells[point]
	var voxel := str(cell.get("voxel", ""))
	if voxel == Prefab.AIR:
		_active_air = true
		_view.set_orientation(0)
		_view.set_active_block(Prefab.AIR)
		_set_message("Picked Air at " + str(point) + ".")
	else:
		var found := -1
		for i in range(HOTBAR_SIZE):
			if _hotbar_slots[i] == voxel:
				found = i
				break
		if found < 0:
			found = _active_slot
			_hotbar_slots[found] = voxel
		_active_slot = found
		_active_air = false
		_view.set_orientation(int(cell.get("orientation", 0)))
		_view.set_active_block(_active_block_reference())
		_set_message("Picked %s into slot %d (orientation %d)." % [voxel, _active_slot + 1, _view.orientation()])
	_refresh_hotbar_buttons()
	_update_all()


func _after_edit() -> void:
	_refresh_hotbar_buttons()
	_update_all()
	state_changed.emit()


func _block_valid(reference: String) -> bool:
	if reference == Prefab.AIR:
		return true
	if _valid_blocks.has(reference):
		return bool(_valid_blocks[reference])
	var valid := false
	if JsonFile.valid_reference(reference, "voxels") and not _workspace.is_empty():
		var loaded := JsonFile.read(_workspace.path_join(reference), 0)
		if not loaded.has("error") and loaded.get("data") is Dictionary and loaded["data"].get("id") == reference.get_file().get_basename():
			var resolved := Definition.resolve(_workspace, loaded["data"])
			valid = not resolved.has("error")
	_valid_blocks[reference] = valid
	return valid


func _active_block_reference() -> String:
	if _active_air:
		return Prefab.AIR
	if _active_slot < 0 or _active_slot >= _hotbar_slots.size():
		return ""
	return _hotbar_slots[_active_slot]


func _icon_for_reference(reference: String) -> Texture2D:
	if reference.is_empty() or reference == Prefab.AIR or _workspace.is_empty():
		return null
	if _block_icons.has(reference):
		return _block_icons[reference]
	var icon: Texture2D
	var loaded := JsonFile.read(_workspace.path_join(reference), 0)
	if not loaded.has("error") and loaded.get("data") is Dictionary:
		var resolved := Definition.resolve(_workspace, loaded["data"])
		if not resolved.has("error"):
			var materials: Dictionary = resolved["materials"]
			if not materials.is_empty():
				var slot: String = "top" if materials.has("top") else str(materials.keys()[0])
				var image := TextureAsset.crop(_workspace, materials[slot]["texture"])
				if image != null:
					icon = ImageTexture.create_from_image(image)
	_block_icons[reference] = icon
	return icon


func _refresh_hotbar_buttons() -> void:
	for i in range(_hotbar_buttons.size()):
		var button := _hotbar_buttons[i]
		var reference := _hotbar_slots[i]
		button.text = str(i + 1)
		button.icon = _icon_for_reference(reference)
		button.set_pressed_no_signal(not _active_air and _active_slot == i)
		button.tooltip_text = ("Slot %d: %s\nClick to choose a block (press %d to select)" % [i + 1, reference if not reference.is_empty() else "empty", i + 1])
	_air_button.set_pressed_no_signal(_active_air)


func _select_slot(slot: int, open_picker: bool) -> void:
	if slot < 0 or slot >= HOTBAR_SIZE:
		return
	_active_slot = slot
	_active_air = false
	_view.set_active_block(_active_block_reference())
	_refresh_hotbar_buttons()
	_update_all()
	if open_picker:
		_open_inventory(slot)


func _on_hotbar_slot_clicked(slot: int) -> void:
	_select_slot(slot, true)


func _on_hotbar_key(slot: int) -> void:
	_select_slot(slot, false)


func _on_air_pressed() -> void:
	_active_air = true
	_view.set_active_block(Prefab.AIR)
	_refresh_hotbar_buttons()
	_update_all()
	_set_message("Air (carve) selected: left click writes explicit air with orientation 0.")


func _open_inventory(slot: int) -> void:
	if _workspace.is_empty() or _catalog.is_empty():
		_set_message("No voxel catalog is available in this workspace.")
		return
	_inventory_target_slot = slot
	var panel := PanelContainer.new()
	panel.name = "BlockInventoryModal"
	panel.custom_minimum_size = Vector2(500, 520)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	var heading := Label.new()
	heading.text = "Select block for slot %d" % (slot + 1)
	heading.add_theme_font_size_override("font_size", 20)
	box.add_child(heading)
	_inventory_search = LineEdit.new()
	_inventory_search.name = "InventorySearch"
	_inventory_search.placeholder_text = "Search blocks"
	_inventory_search.clear_button_enabled = true
	_inventory_search.text_changed.connect(func(_text: String) -> void: _refresh_inventory_list(_inventory_search.text))
	box.add_child(_inventory_search)
	_inventory_list = ItemList.new()
	_inventory_list.name = "InventoryList"
	_inventory_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_inventory_list.fixed_icon_size = Vector2i(32, 32)
	_inventory_list.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_inventory_list.item_activated.connect(func(index: int) -> void: _assign_inventory_index(index))
	box.add_child(_inventory_list)
	_refresh_inventory_list("")
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 8)
	box.add_child(actions)
	var cancel := Button.new()
	cancel.name = "InventoryCancelButton"
	cancel.text = "Cancel"
	cancel.pressed.connect(func() -> void: _inventory_modal = null; modal_close_requested.emit())
	actions.add_child(cancel)
	var assign := Button.new()
	assign.name = "InventoryAssignButton"
	assign.text = "Assign"
	assign.theme_type_variation = "PrimaryButton"
	assign.pressed.connect(func() -> void:
		var selected := _inventory_list.get_selected_items()
		if not selected.is_empty():
			_assign_inventory_index(selected[0]))
	actions.add_child(assign)
	_inventory_modal = panel
	modal_requested.emit(panel)
	if is_instance_valid(_inventory_search) and _inventory_search.is_inside_tree():
		_inventory_search.grab_focus()


func _refresh_inventory_list(filter: String) -> void:
	if _inventory_list == null:
		return
	_inventory_list.clear()
	var needle := filter.strip_edges().to_lower()
	for reference in _catalog:
		var id := reference.get_file().get_basename()
		if not needle.is_empty() and not needle in id.to_lower():
			continue
		var icon := _icon_for_reference(reference)
		_inventory_list.add_item(id, icon)
		_inventory_list.set_item_metadata(_inventory_list.item_count - 1, reference)
	if _inventory_list.item_count > 0:
		_inventory_list.select(0)


func _assign_inventory_index(index: int) -> void:
	if _inventory_list == null or index < 0 or index >= _inventory_list.item_count:
		return
	var reference := str(_inventory_list.get_item_metadata(index))
	if reference.is_empty():
		return
	_hotbar_slots[_inventory_target_slot] = reference
	_active_slot = _inventory_target_slot
	_active_air = false
	_view.set_active_block(reference)
	_inventory_modal = null
	modal_close_requested.emit()
	_refresh_hotbar_buttons()
	_update_all()
	_set_message("Slot %d assigned %s." % [_active_slot + 1, reference])


func _toggle_drawer(drawer: int) -> void:
	if not _layout.is_compact():
		return
	if int(_layout.active_drawer()) == drawer:
		_layout.close_drawers()
	else:
		_layout.open_drawer(drawer)


func _on_drawer_changed(_drawer: int) -> void:
	_view.set_input_enabled(_active and _layout.active_drawer() == PageLayout.Drawer.NONE)
	_update_compact_controls()


func _update_compact_controls() -> void:
	if _compact_controls == null:
		return
	var compact := _layout.is_compact()
	_compact_controls.visible = compact
	if compact:
		var active_drawer := _layout.active_drawer()
		_compact_library_button.text = "Library" if active_drawer != PageLayout.Drawer.LIBRARY else "Close"
		_compact_inspector_button.text = "Inspector" if active_drawer != PageLayout.Drawer.INSPECTOR else "Close"


func _on_orientation_changed(orientation: int) -> void:
	_inspector_orientation.text = _orientation_text(orientation)
	_set_message("Placement orientation: yaw %d°%s." % [(orientation % 4) * 90, " flipped" if orientation >= 4 else ""])


func _orientation_text(orientation: int) -> String:
	return "Orientation: %d — yaw %d°, %s" % [orientation, (orientation % 4) * 90, "vertical flip" if orientation >= 4 else "normal"]


func _on_target_changed(info: Dictionary) -> void:
	if info.get("hit", false):
		if info.get("plane", false):
			_inspector_target.text = "Target: reference plane at %s\nPlacement: %s" % [str(info["cell"]), str(info["placement"])]
		else:
			_inspector_target.text = "Target: %s (%s)\nPlacement: %s · face %s" % [str(info["cell"]), str(info["voxel"]), str(info["placement"]), str(info["normal"])]
	else:
		_inspector_target.text = "Target: — (aim at a block or the Y=0 plane)"


func _update_all() -> void:
	if not _built and _status_label == null:
		return
	if not _has_document:
		_inspector_id.text = "No prefab loaded"
		_inspector_bounds.text = "Open a workspace to begin."
		_inspector_anchor.text = ""
		_inspector_cells.text = ""
		_inspector_markers.text = ""
		_inspector_validation.text = ""
		_inspector_block.text = ""
		_inspector_slot.text = ""
		_inspector_orientation.text = ""
		_inspector_target.text = ""
		_status_label.text = "Validation: not run · cells: 0 · markers: 0 · anchor: —"
		return
	var anchor_text := str(_document.anchor) if _document.is_bounded() else "—"
	var bounds_text := "Size: %s" % str(_document.size) if _document.is_bounded() else "Bounds: unbounded signed draft (origin fixed)"
	_inspector_id.text = "ID: " + (_document.id if not _draft else "new signed draft")
	_inspector_bounds.text = bounds_text
	_inspector_anchor.text = "Anchor: " + anchor_text
	_inspector_cells.text = "Cells: %d" % _document.cell_count()
	_inspector_markers.text = "Markers: %d" % _document.marker_count()
	_inspector_validation.text = _validation_state
	var block_text := "Air (carve)" if _active_air else (_active_block_reference() if not _active_block_reference().is_empty() else "—")
	_inspector_block.text = "Active block: " + block_text
	_inspector_slot.text = "Hotbar slot: %s" % ("Air" if _active_air else str(_active_slot + 1))
	_inspector_orientation.text = _orientation_text(_view.orientation())
	_status_label.text = "%s · cells: %d · markers: %d · anchor: %s" % [_validation_state, _document.cell_count(), _document.marker_count(), anchor_text]
	_refresh_hotbar_buttons()
	_layout_workspace_overlays()


func _set_message(message: String) -> void:
	if _inspector_message == null:
		return
	_inspector_message.text = message
	status_changed.emit(message)


func is_dirty() -> bool:
	return _has_document and _snapshot_text() != _saved_snapshot


func can_undo() -> bool:
	return _has_document and _document.can_undo()


func can_redo() -> bool:
	return _has_document and _document.can_redo()


func undo() -> void:
	if not can_undo():
		return
	if not _document.undo():
		return
	_reload_view_from_document()
	_after_history()


func redo() -> void:
	if not can_redo():
		return
	if not _document.redo():
		return
	_reload_view_from_document()
	_after_history()


func _reload_view_from_document() -> void:
	_view.load_cells(_document.cells, _document.markers, _document.anchor, _document.size, _document.is_bounded())


func _after_history() -> void:
	_validation_state = "Validation: pending"
	_set_message("Document history updated.")
	_update_all()
	state_changed.emit()


func can_validate() -> bool:
	return _has_document and not _draft and not _workspace.is_empty()


func validate() -> String:
	if not can_validate():
		var blocked := "New signed workspace is not a saved v1 prefab yet. Select a region and capture it to create a prefab."
		_inspector_message.text = blocked
		return blocked
	var candidate := _document.snapshot()
	var error := Prefab.validate(_workspace, candidate)
	if error.is_empty():
		_validation_state = "Validation: valid"
		_inspector_message.text = "Validation passed."
	else:
		_validation_state = "Validation: invalid"
		_inspector_message.text = error
	_update_all()
	return error


func can_save() -> bool:
	return _has_document and not _draft and not _workspace.is_empty()


func save() -> String:
	if _draft:
		var blocked := "New signed workspace has no v1 prefab bounds. Capture a selection to create a prefab."
		_inspector_message.text = blocked
		return blocked
	if not can_save():
		return "No writable prefab is loaded."
	var candidate := _document.snapshot()
	candidate["id"] = _document.id
	var error := Prefab.validate(_workspace, candidate)
	if not error.is_empty():
		_validation_state = "Validation: invalid"
		_inspector_message.text = error
		_update_all()
		return error
	var target := "prefabs/" + str(_document.id) + ".json"
	if not FileAccess.file_exists(_workspace.path_join(target)) and _loaded_prefab_id != _document.id:
		pass
	elif _loaded_prefab_id != _document.id and FileAccess.file_exists(_workspace.path_join(target)):
		var duplicate := "Prefab ID already exists: " + str(_document.id)
		_inspector_message.text = duplicate
		return duplicate
	error = Dependencies.check(_workspace, target, candidate)
	if not error.is_empty():
		_inspector_message.text = error
		_update_all()
		return error
	error = JsonFile.write(_workspace.path_join(target), candidate, "", 0)
	if not error.is_empty():
		_inspector_message.text = error
		_update_all()
		return error
	_saved_snapshot = _snapshot_text()
	_loaded_prefab_id = str(_document.id)
	_selected_prefab_id = str(_document.id)
	_validation_state = "Validation: valid"
	_refresh_library()
	_set_message("Saved " + target + ".")
	_update_all()
	state_changed.emit()
	return ""


func activate() -> void:
	_active = true
	_view.set_active(true)
	_layout.set_input_enabled(true)
	_view.set_input_enabled(_layout.active_drawer() == PageLayout.Drawer.NONE)
	_update_compact_controls()
	_update_all()


func deactivate() -> void:
	_active = false
	_view.set_active(false)
	_view.set_input_enabled(false)
	_layout.set_input_enabled(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func refresh_dependencies() -> void:
	if _workspace.is_empty() or not _built:
		return
	_block_icons.clear()
	_valid_blocks.clear()
	_refresh_library()
	if _has_document:
		_view.open_workspace(_workspace)
		_view.set_active_block(_active_block_reference())
		_update_all()
