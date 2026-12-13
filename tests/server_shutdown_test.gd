extends SceneTree

const Connection = preload("res://applications/client/connection.gd")
const Fixtures = preload("res://tests/account_fixtures.gd")
var _connected := false


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var client := Connection.new()
	root.add_child(client)
	client.status_changed.connect(_status)
	client.received.connect(_message)
	if not await Fixtures.join(root, client, 0, "A"):
		quit(1)
		return
	create_timer(12.0).timeout.connect(func() -> void:
		push_error("Shutdown test timed out")
		quit(1))


func _message(message: Dictionary) -> void:
	if message.get("event") == "session.welcome":
		_connected = true
		print("SHUTDOWN_CLIENT_READY")


func _status(status: String) -> void:
	if status == "Disconnected":
		if _connected:
			print("SHUTDOWN_TEST_PASSED")
			quit()
		else:
			quit(1)
