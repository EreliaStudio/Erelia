extends SceneTree

# Source-only fixture, excluded from every exported application.
const Server = preload("res://applications/server/server.gd")
var _server: Server
var _trigger := OS.get_environment("TEST_WORLD_TRIGGER")


func _initialize() -> void:
	call_deferred("_start")


func _start() -> void:
	if _trigger.is_empty():
		quit(1)
		return
	_server = Server.new()
	root.add_child(_server)
	if _server.start(8765, "127.0.0.1") != OK:
		quit(1)
		return
	process_frame.connect(_tick)


func _tick() -> void:
	if not FileAccess.file_exists(_trigger):
		return
	var world_id := FileAccess.get_file_as_string(_trigger).strip_edges()
	DirAccess.remove_absolute(_trigger)
	var result := await _server.complete_grand_dungeon(world_id)
	if result.has("error"):
		push_error("Fixture completion failed: " + str(result["error"]))
		quit(1)
