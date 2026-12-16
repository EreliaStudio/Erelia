extends SceneTree

const Connection = preload("res://applications/client/connection.gd")
const Fixtures = preload("res://tests/account_fixtures.gd")

var _clients: Array[Connection] = []
var _messages: Array = [[], [], []]
var _statuses: Array[String] = ["", "", ""]
var _failed := false


func _initialize() -> void:
	call_deferred("_run")


func _record(message: Dictionary, index: int) -> void:
	_messages[index].append(message)


func _status(status: String, index: int) -> void:
	_statuses[index] = status


func _wait(condition: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 5000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not condition.call():
		push_error("Timed out: " + label)
		_failed = true
		return false
	return true


func _has(index: int, key: String, value: Variant, predicate: Callable) -> bool:
	for message in _messages[index]:
		if message.get(key) == value and predicate.call(message):
			return true
	return false


func _response(index: int, id: String, ok: bool, code: String = "") -> bool:
	return _has(index, "id", id, func(m: Dictionary) -> bool:
		return m.get("type") == "response" and m.get("ok") == ok and (ok or m.get("error", {}).get("code") == code))


func _chat(index: int, sender: String, text: String) -> bool:
	return _has(index, "event", "chat.message", func(m: Dictionary) -> bool:
		return m["data"]["sender"] == sender and m["data"]["text"] == text)


func _welcome(index: int) -> String:
	for message in _messages[index]:
		if message.get("event") == "session.welcome":
			return message["data"]["name"]
	return ""


func _count(index: int, count: int) -> bool:
	for message in _messages[index]:
		if message.get("event") == "players.changed" and message["data"]["players"].size() == count:
			return true
	return false


func _run() -> void:
	for index in range(3):
		var client := Connection.new()
		root.add_child(client)
		_clients.append(client)
		client.received.connect(_record.bind(index))
		client.status_changed.connect(_status.bind(index))
		if not await Fixtures.join(root, client, index, "A"):
			quit(1)
			return
	if not await _wait(func() -> bool: return not _welcome(0).is_empty() and not _welcome(1).is_empty() and not _welcome(2).is_empty() and _count(0, 3), "three clients"):
		quit(1)
		return
	var sender := _welcome(0)
	if sender == _welcome(1) or sender == _welcome(2) or _welcome(1) == _welcome(2):
		_failed = true
	for messages in _messages:
		for idx in range(messages.size() - 1, -1, -1):
			if messages[idx].get("type") == "response":
				messages.remove_at(idx)
	var id := _clients[0].send_request("chat.send", {"text": "Hello Érelia"})
	await _wait(func() -> bool: return _response(0, id, true) and _chat(0, sender, "Hello Érelia") and _chat(1, sender, "Hello Érelia") and _chat(2, sender, "Hello Érelia"), "broadcast")
	for i in range(3):
		var text := "message %d" % i
		_clients[0].send_request("chat.send", {"text": text})
		await _wait(func() -> bool: return _chat(2, sender, text), "ordered chat")
	for command in ["/ping", "/help", "/players", "/echo private"]:
		id = _clients[0].send_request("command.execute", {"text": command})
		await _wait(func() -> bool: return _response(0, id, true), command)
		var expected := ""
		match command:
			"/ping":
				expected = "Pong"
			"/help":
				expected = "/ping, /help, /players, /echo <text>"
			"/echo private":
				expected = "private"
		if not expected.is_empty() and not _has(0, "id", id, func(m: Dictionary) -> bool:
			return m.get("result", {}).get("text") == expected):
			_failed = true
		if command == "/players" and not _has(0, "id", id, func(m: Dictionary) -> bool:
			var names: String = m.get("result", {}).get("text", "")
			return names.contains(_welcome(0)) and names.contains(_welcome(1)) and names.contains(_welcome(2))):
			_failed = true
	id = _clients[0].send_request("command.execute", {"text": "/unknown"})
	await _wait(func() -> bool: return _response(0, id, false, "unknown_command"), "unknown command")
	id = _clients[0].send_request("chat.send", {"text": "forged", "sender": _welcome(1)})
	await _wait(func() -> bool: return _response(0, id, false, "invalid_arguments"), "spoof")
	id = _clients[0].send_request("chat.send", {"text": "x".repeat(513)})
	await _wait(func() -> bool: return _response(0, id, false, "invalid_arguments"), "text limit")
	id = _clients[0].send_request("missing.method", {})
	await _wait(func() -> bool: return _response(0, id, false, "unknown_method"), "unknown method")
	_clients[0].socket.send_text("{")
	await _wait(func() -> bool: return _response(0, "", false, "invalid_request"), "malformed")
	_clients[0].socket.send_text("x".repeat(4097))
	await _wait(func() -> bool: return _response(0, "", false, "packet_too_large"), "packet limit")
	for index in [1, 2]:
		for message in _messages[index]:
			if message.get("type") == "response" or (message.get("event") == "chat.message" and message["data"]["text"] in ["private", "forged"]):
				_failed = true
	_messages[0].clear()
	var old := _welcome(2)
	_clients[2].disconnect_from_server()
	await _wait(func() -> bool: return _statuses[2] == "Disconnected" and _count(0, 2), "disconnect")
	_messages[2].clear()
	if not await Fixtures.join(root, _clients[2], 2, "A"):
		quit(1)
		return
	await _wait(func() -> bool: return _welcome(2) == old and _count(0, 3), "reconnect with stable account")
	# The next integration test reuses these accounts on the same server.
	# Finish the WebSocket close handshakes before exiting this process.
	for client in _clients:
		client.disconnect_from_server()
	await _wait(func() -> bool: return _statuses.count("Disconnected") == _clients.size(), "all clients disconnected")
	if _failed:
		quit(1)
	else:
		print("MULTIPLAYER_TESTS_PASSED")
		quit()
