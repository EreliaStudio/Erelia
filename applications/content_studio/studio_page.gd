extends Control

signal state_changed
signal status_changed(message: String)
signal modal_requested(modal: Control)
signal modal_close_requested


func page_id() -> String:
	return ""

func page_title() -> String:
	return "Untitled"

func page_group() -> String:
	return "build"

func open_workspace(_path: String) -> void:
	pass

func refresh_dependencies() -> void:
	pass

func is_dirty() -> bool:
	return false

func can_undo() -> bool:
	return false

func can_redo() -> bool:
	return false

func undo() -> void:
	pass

func redo() -> void:
	pass

func can_validate() -> bool:
	return false

func validate() -> String:
	return ""

func can_save() -> bool:
	return false

func save() -> String:
	return ""

func activate() -> void:
	pass

func deactivate() -> void:
	pass
