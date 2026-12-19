extends "res://applications/content_studio/studio_page.gd"

const PageLayout = preload("res://applications/content_studio/studio_page_layout.gd")

var mock_id := "mock"
var mock_title := "Mock"
var mock_group := "build"
var workspace := ""
var draft := ""
var dirty := false
var undo_available := true
var redo_available := true
var validate_error := ""
var save_error := ""
var open_count := 0
var refresh_count := 0
var undo_calls := 0
var redo_calls := 0
var validate_calls := 0
var save_calls := 0
var activate_calls := 0
var deactivate_calls := 0
var input_count := 0
var active := false
var layout := PageLayout.new()
var library := PanelContainer.new()
var canvas := PanelContainer.new()
var inspector := PanelContainer.new()
var strip := PanelContainer.new()


func _init() -> void:
	library.name = "Library"
	canvas.name = "Canvas"
	inspector.name = "Inspector"
	strip.name = "Strip"
	library.custom_minimum_size = Vector2(120, 80)
	canvas.custom_minimum_size = Vector2(120, 80)
	inspector.custom_minimum_size = Vector2(120, 80)
	strip.custom_minimum_size = Vector2(120, 24)
	for panel in [library, canvas, inspector, strip]:
		var label := Label.new()
		label.text = panel.name
		panel.add_child(label)


func _ready() -> void:
	add_child(layout)
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layout.configure(library, canvas, inspector, strip)


func page_id() -> String:
	return mock_id


func page_title() -> String:
	return mock_title


func page_group() -> String:
	return mock_group


func open_workspace(path: String) -> void:
	workspace = path
	draft = ""
	dirty = false
	open_count += 1
	state_changed.emit()


func refresh_dependencies() -> void:
	refresh_count += 1


func is_dirty() -> bool:
	return dirty


func can_undo() -> bool:
	return undo_available


func can_redo() -> bool:
	return redo_available


func undo() -> void:
	undo_calls += 1
	state_changed.emit()


func redo() -> void:
	redo_calls += 1
	state_changed.emit()


func can_validate() -> bool:
	return true


func validate() -> String:
	validate_calls += 1
	return validate_error


func can_save() -> bool:
	return true


func save() -> String:
	save_calls += 1
	if not save_error.is_empty():
		dirty = true
		state_changed.emit()
		return save_error
	dirty = false
	state_changed.emit()
	return ""


func activate() -> void:
	active = true
	activate_calls += 1
	set_process_unhandled_input(true)
	layout.set_input_enabled(true)


func deactivate() -> void:
	active = false
	deactivate_calls += 1
	set_process_unhandled_input(false)
	layout.set_input_enabled(false)


func _unhandled_input(event: InputEvent) -> void:
	if active and event is InputEventKey and event.pressed:
		input_count += 1


func set_draft(value: String) -> void:
	draft = value
	dirty = true
	state_changed.emit()
