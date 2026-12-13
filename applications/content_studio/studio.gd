extends Control

const JsonFile = preload("res://shared/content_json.gd")
const ServerEditor = preload("res://applications/content_studio/server_editor.gd")
const WorldEditor = preload("res://applications/content_studio/world_editor.gd")

var _server_editor := ServerEditor.new()
var _world_editor := WorldEditor.new()
var _status := Label.new()
var _workspace := Label.new()
var _dialog := FileDialog.new()
var _confirm := ConfirmationDialog.new()
var _action: Callable
var _creating := false

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_window().title = "Erelia Content Studio"
	get_tree().auto_accept_quit = false
	var margin := MarginContainer.new()
	add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["top", "bottom", "left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	var layout := VBoxContainer.new()
	margin.add_child(layout)
	var heading := Label.new()
	heading.text = "ERELIA CONTENT STUDIO  |  0.0.4"
	heading.add_theme_font_size_override("font_size", 24)
	layout.add_child(heading)
	var toolbar := HBoxContainer.new()
	layout.add_child(toolbar)
	_button(toolbar, "Create workspace", _choose_workspace.bind(true))
	_button(toolbar, "Open workspace", _choose_workspace.bind(false))
	_workspace.size_flags_horizontal = SIZE_EXPAND_FILL
	_workspace.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	toolbar.add_child(_workspace)
	var tabs := TabContainer.new()
	tabs.name = "Editors"
	tabs.size_flags_vertical = SIZE_EXPAND_FILL
	layout.add_child(tabs)
	_server_editor.configure(_status, _ask)
	_world_editor.configure(_status, _ask)
	tabs.add_child(_server_editor)
	tabs.add_child(_world_editor)
	_world_editor.files_changed.connect(_server_editor._refresh_world_refs)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layout.add_child(_status)
	add_child(_dialog)
	_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_dialog.dir_selected.connect(_workspace_selected)
	add_child(_confirm)
	_confirm.confirmed.connect(_confirmed)
	_open_workspace("res://content")


func _button(parent: Control, title: String, action: Callable) -> void:
	var button := Button.new()
	button.text = title
	button.pressed.connect(action)
	parent.add_child(button)


func _choose_workspace(create: bool) -> void:
	_guard(func() -> void:
		_creating = create
		_dialog.popup_centered_ratio(0.7))


func _workspace_selected(path: String) -> void:
	if _creating:
		for folder in ["servers", "worlds"]:
			if DirAccess.make_dir_recursive_absolute(path.path_join(folder)) not in [OK, ERR_ALREADY_EXISTS]:
				_status.text = "Cannot create workspace directories."
				return
		var names := ["servers/official.json", "worlds/world-1.json", "worlds/world-2.json", "worlds/world-3.json"]
		for name in names:
			if FileAccess.file_exists(path.path_join(name)):
				_status.text = "Workspace already contains sample filenames; nothing overwritten."
				return
		for name in names:
			var source := JsonFile.read("res://content/" + name)
			if source.has("error") or not JsonFile.write(path.path_join(name), source["data"]).is_empty():
				_status.text = "Cannot create sample workspace."
				return
	_open_workspace(path)


func _guard(action: Callable) -> void:
	if _server_editor.is_dirty() or _world_editor.is_dirty():
		_ask("Discard unsaved configuration changes?", action)
	else:
		action.call()


func _ask(message: String, action: Callable) -> void:
	_action = action
	_confirm.dialog_text = message
	_confirm.popup_centered()


func _confirmed() -> void:
	if _action.is_valid():
		var action := _action
		_action = Callable()
		action.call()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_guard(func() -> void: get_tree().quit())

func _open_workspace(path: String) -> void:
	_workspace.text = path
	_server_editor.open_workspace(path)
	_world_editor.open_workspace(path)
	_status.text = "Bundled example — create a workspace to edit." if path.begins_with("res://") else "Workspace opened."
