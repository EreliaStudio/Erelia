extends SceneTree

const Connection = preload("res://applications/client/connection.gd")
const Fixtures = preload("res://tests/account_fixtures.gd")
var _events: Array = [[], []]
var _failed := false


func _initialize() -> void:
	call_deferred("_run")


func _record(message: Dictionary, index: int) -> void:
	_events[index].append(message)


func _wait(condition: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 6000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not condition.call():
		_failed = true
		return false
	return true


func _error(index: int, id: String, code: String) -> bool:
	for event in _events[index]:
		if event.get("id") == id and event.get("error", {}).get("code") == code:
			return true
	return false


func _welcome(index: int) -> String:
	for event in _events[index]:
		if event.get("event") == "session.welcome":
			return event["data"]["name"]
	return ""


func _run() -> void:
	var a := Connection.new()
	var b := Connection.new()
	root.add_child(a)
	root.add_child(b)
	a.received.connect(_record.bind(0))
	b.received.connect(_record.bind(1))
	a.connect_to_server("ws://127.0.0.1:8765")
	b.connect_to_server("ws://127.0.0.1:8766")
	if not await _wait(func() -> bool: return a.socket.get_ready_state() == WebSocketPeer.STATE_OPEN and b.socket.get_ready_state() == WebSocketPeer.STATE_OPEN):
		quit(1)
		return
	await process_frame
	var id := a.send_request("chat.send", {"text": "unauthenticated"})
	await _wait(func() -> bool: return _error(0, id, "authentication_required"))
	var ticket := await Fixtures.ticket(root, 0, "A")
	id = b.send_request("session.join", {"ticket": ticket})
	await _wait(func() -> bool: return _error(1, id, "invalid_ticket"))
	a.send_request("session.join", {"ticket": ticket})
	await _wait(func() -> bool: return not _welcome(0).is_empty())
	var b_ticket := await Fixtures.ticket(root, 0, "B")
	b.send_request("session.join", {"ticket": b_ticket})
	await _wait(func() -> bool: return _welcome(1) == _welcome(0) and not _welcome(1).is_empty())
	# The same account can play independently on different servers.
	a.send_request("chat.send", {"text": "Only A"})
	await create_timer(0.5).timeout
	for event in _events[1]:
		if event.get("event") == "chat.message":
			_failed = true
	a.disconnect_from_server()
	b.disconnect_from_server()
	if _failed:
		quit(1)
	else:
		print("AUTH_BOUNDARY_TESTS_PASSED")
		quit()
