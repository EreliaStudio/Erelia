extends SceneTree

const ConstructionPanel = preload("res://applications/client/ui/construction_panel.gd")
var _requested := ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var panel := ConstructionPanel.new()
	root.add_child(panel)
	panel.construction_requested.connect(func(id: String, _level: int) -> void: _requested = id)
	panel.display([{"id": "guild-hall", "name": "Guild Hall", "level": 0, "error": ""}])
	if panel._list.visible or panel._action.disabled or panel._action.text != "Build":
		_fail("cart single action")
		return
	panel._request()
	if _requested != "guild-hall":
		_fail("build request")
		return
	panel.display([{"id": "guild-hall", "level": 1, "error": "missing_prerequisite"}, {"id": "forge", "level": 0, "error": ""}])
	if not panel._list.visible or not panel._action.disabled:
		_fail("guild desk and prerequisites")
		return
	panel._list.select(1)
	panel._update_selection()
	panel._request()
	if _requested != "forge" or panel._action.disabled:
		_fail("selected building")
		return
	print("CONSTRUCTION_PANEL_TEST_PASSED")
	quit(0)


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
