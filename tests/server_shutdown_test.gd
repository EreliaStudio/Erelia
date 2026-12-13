extends SceneTree

const Connection = preload("res://applications/client/connection.gd")
var _connected := false


func _initialize() -> void:
	var client := Connection.new()
	root.add_child(client)
	client.status_changed.connect(_status)
	client.connect_to_server("ws://127.0.0.1:8765")
	create_timer(12.0).timeout.connect(func() -> void:
		push_error("Shutdown test timed out")
		quit(1))


func _status(status: String) -> void:
	if status == "Connected":
		_connected = true
		print("SHUTDOWN_CLIENT_READY")
	elif status == "Disconnected":
		if _connected:
			print("SHUTDOWN_TEST_PASSED")
			quit()
		else:
			quit(1)
