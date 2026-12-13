extends Control

const Document = preload("res://applications/content_studio/world_document.gd")
const Catalog = preload("res://shared/world_catalog.gd")

var _document := Document.new()
var _list := ItemList.new()
var _id := LineEdit.new()
var _name := LineEdit.new()
var _preview := RichTextLabel.new()
var _status := Label.new()
var _file := Label.new()
var _dialog := FileDialog.new()
var _confirm := ConfirmationDialog.new()
var _selected := -1
var _confirmed_action: Callable


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_window().title = "Erelia Content Studio"
	get_tree().auto_accept_quit = false
	var margin := MarginContainer.new()
	add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["top", "bottom", "left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 12)
	margin.add_child(layout)
	var heading := Label.new()
	heading.text = "ERELIA CONTENT STUDIO  |  0.0.4"
	heading.add_theme_font_size_override("font_size", 24)
	layout.add_child(heading)
	var toolbar := HBoxContainer.new()
	layout.add_child(toolbar)
	_button(toolbar, "New", _new_catalog)
	_button(toolbar, "Open JSON", _open_dialog)
	_button(toolbar, "Save", _save)
	_button(toolbar, "Save As", _save_dialog)
	_file.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_file.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	toolbar.add_child(_file)
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 20)
	layout.add_child(body)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 280
	body.add_child(left)
	_label(left, "WORLD CATALOG")
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_select)
	left.add_child(_list)
	var ordering := HBoxContainer.new()
	left.add_child(ordering)
	_button(ordering, "Move up", _move.bind(-1))
	_button(ordering, "Move down", _move.bind(1))
	_button(left, "Remove selected", _remove)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 8)
	body.add_child(right)
	_label(right, "WORLD DEFINITION")
	_label(right, "Stable ID (new Worlds only)")
	_id.placeholder_text = "world-4"
	right.add_child(_id)
	_label(right, "Display name")
	_name.placeholder_text = "New World"
	right.add_child(_name)
	var edit := HBoxContainer.new()
	right.add_child(edit)
	_button(edit, "New World", _new_world)
	_button(edit, "Apply", _apply)
	_label(right, "PROGRESSION PREVIEW")
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview.bbcode_enabled = false
	right.add_child(_preview)
	var warning := Label.new()
	warning.text = "Changing IDs, deleting or reordering Worlds may invalidate existing saves. Publish to a new file and test before deploying."
	warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layout.add_child(warning)
	layout.add_child(_status)
	add_child(_dialog)
	_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dialog.add_filter("*.json", "World catalogs")
	_dialog.file_selected.connect(_file_selected)
	add_child(_confirm)
	_confirm.confirmed.connect(_on_confirmed)
	var error := _document.open_file(Catalog.DEFAULT_PATH)
	_render(0)
	_status.text = "Catalog loaded. Edit a World or create a new one." if error.is_empty() else error


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_guard_dirty(func() -> void: get_tree().quit())


func _button(parent: Control, title: String, action: Callable) -> void:
	var button := Button.new()
	button.text = title
	button.pressed.connect(action)
	parent.add_child(button)


func _label(parent: Control, title: String) -> void:
	var label := Label.new()
	label.text = title
	parent.add_child(label)


func _render(index: int) -> void:
	_list.clear()
	_preview.clear()
	_file.text = ("Untitled" if _document.path.is_empty() else _document.path.get_file()) + (" *" if _document.dirty else "")
	for i in range(_document.worlds.size()):
		var world: Dictionary = _document.worlds[i]
		var prefix := "%02d  " % (i + 1)
		_list.add_item(prefix + world["name"])
		_preview.add_text(prefix + world["name"] + "  [" + world["id"] + "]\n")
		if i == 0:
			_preview.add_text("      Starting World · initially unlocked\n")
		else:
			_preview.add_text("      Unlock: previous Grand Dungeon completed\n")
		if i + 1 < _document.worlds.size():
			_preview.add_text("      ↓ Portal\n")
	if index >= 0 and index < _document.worlds.size():
		_list.select(index)
		_select(index)
	else:
		_new_world()


func _select(index: int) -> void:
	_selected = index
	_id.text = _document.worlds[index]["id"]
	_id.editable = false
	_name.text = _document.worlds[index]["name"]


func _new_world() -> void:
	_selected = -1
	_list.deselect_all()
	_id.editable = true
	_id.clear()
	_name.clear()
	_id.grab_focus()


func _apply() -> void:
	var index := _selected
	var error := _document.rename(index, _name.text) if index >= 0 else _document.add(_id.text, _name.text)
	if not error.is_empty():
		_status.text = error
		return
	_render(index if index >= 0 else _document.worlds.size() - 1)
	_status.text = "World definition updated."


func _move(offset: int) -> void:
	var error := _document.move(_selected, offset)
	if error.is_empty():
		_render(_selected + offset)
	_status.text = "Order updated." if error.is_empty() else error


func _remove() -> void:
	if _selected < 0:
		return
	var index := _selected
	_ask("Remove this World? Existing server saves may become incompatible.", func() -> void:
		var error := _document.remove(index)
		if error.is_empty():
			_render(mini(index, _document.worlds.size() - 1))
		_status.text = "World removed." if error.is_empty() else error)


func _new_catalog() -> void:
	_guard_dirty(func() -> void:
		_document.worlds = [{"id": "world-1", "name": "World 1"}]
		_document.path = ""
		_document.dirty = true
		_render(0)
		_status.text = "New catalog.")


func _guard_dirty(action: Callable) -> void:
	if _document.dirty:
		_ask("Discard unsaved catalog changes?", action)
	else:
		action.call()


func _ask(message: String, action: Callable) -> void:
	_confirmed_action = action
	_confirm.dialog_text = message
	_confirm.popup_centered()


func _on_confirmed() -> void:
	if _confirmed_action.is_valid():
		var action := _confirmed_action
		_confirmed_action = Callable()
		action.call()


func _open_dialog() -> void:
	_guard_dirty(func() -> void:
		_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_dialog.popup_centered_ratio(0.7))


func _save() -> void:
	if _document.path.is_empty() or _document.path.begins_with("res://"):
		_save_dialog()
	else:
		_save_to(_document.path)


func _save_dialog() -> void:
	_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_dialog.current_file = "worlds.json"
	_dialog.popup_centered_ratio(0.7)


func _file_selected(path: String) -> void:
	if _dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
		_save_to(path)
		return
	var error := _document.open_file(path)
	if error.is_empty():
		_render(0)
	_status.text = "Catalog loaded." if error.is_empty() else error


func _save_to(path: String) -> void:
	if path.begins_with("res://"):
		_status.text = "Select an external catalog file."
		return
	var error := _document.save_file(path)
	if error.is_empty():
		_render(_selected)
	_status.text = "Catalog saved." if error.is_empty() else error
