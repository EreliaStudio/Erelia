extends Control

const StudioWorkspace = preload("res://applications/content_studio/studio_workspace.gd")
const StudioShell = preload("res://applications/content_studio/studio_shell.gd")
const StudioPage = preload("res://applications/content_studio/studio_page.gd")
const PrefabsPage = preload("res://applications/content_studio/prefabs_page.gd")
const ShapesPage = preload("res://applications/content_studio/shapes_page.gd")
const StudioPalette = preload("res://applications/client/ui/game_theme.gd")

signal closed

var _store := StudioWorkspace.new()
var _shell := StudioShell.new()
var _configured_root := ""
var _pending_pages: Array = []
var _closed := false


func configure(root_override: String = "") -> void:
	_configured_root = root_override
	if root_override.is_empty():
		_store.configure()
	else:
		_store.configure(root_override)


func _ready() -> void:
	theme = StudioPalette.create_studio()
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not _configured_root.is_empty():
		_store.configure(_configured_root)
	add_child(_shell)
	_shell.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shell.workspace_create_requested.connect(_on_create_workspace)
	_shell.workspace_open_requested.connect(_on_open_workspace)
	_shell.close_requested.connect(_finish_close)
	_shell.configure(_store.list(), "")
	_shell.register_page(PrefabsPage.new())
	_shell.register_page(ShapesPage.new())
	for page in _pending_pages:
		_shell.register_page(page)
	_pending_pages.clear()
	_shell.set_status("Content Studio ready. Create or open an isolated workspace.")


func register_page(page: StudioPage) -> void:
	if _shell.get_parent() == null:
		_pending_pages.append(page)
		return
	_shell.register_page(page)


func create_workspace(workspace_id: String) -> String:
	var result := _store.create(workspace_id)
	if result.has("error"):
		return str(result["error"])
	var path := str(result.get("path", ""))
	_shell.close_modal()
	_shell.update_workspaces(_store.list(), path)
	_shell.open_workspace(path)
	return ""


func open_workspace(path: String) -> String:
	var error := _store.open(path)
	if not error.is_empty():
		return error
	_shell.update_workspaces(_store.list(), path)
	_shell.open_workspace(path)
	return ""


func request_close() -> void:
	_shell.request_close()


func is_dirty() -> bool:
	return _shell.is_dirty()


func _on_create_workspace(workspace_id: String) -> void:
	var error := create_workspace(workspace_id)
	if not error.is_empty():
		_shell.show_modal_error(error)


func _on_open_workspace(path: String) -> void:
	var error := open_workspace(path)
	if not error.is_empty():
		_shell.set_status(error)


func _finish_close() -> void:
	if _closed:
		return
	_closed = true
	var page := _shell.current_page()
	if page != null:
		page.deactivate()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	closed.emit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		request_close()


func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
