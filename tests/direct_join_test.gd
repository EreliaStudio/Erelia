extends SceneTree

const Connection = preload("res://applications/client/connection.gd")
const Accounts = preload("res://shared/account_api.gd")
const ADDRESS := "ws://127.0.0.1:8770"

var _events: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _open() -> Connection:
	var client := Connection.new()
	_events[client] = []
	client.received.connect(_record.bind(client))
	root.add_child(client)
	if client.connect_to_server(ADDRESS) != OK:
		return null
	if not await _wait(func() -> bool: return not _challenge(client).is_empty()):
		return null
	return client


func _record(message: Dictionary, client: Connection) -> void:
	_events[client].append(message)


func _challenge(client: Connection) -> String:
	for message: Dictionary in _events[client]:
		if message.get("event") == "session.challenge":
			return str(message["data"].get("challenge", ""))
	return ""


func _identity(client: Connection) -> String:
	for message: Dictionary in _events[client]:
		if message.get("event") == "session.welcome":
			return str(message["data"]["name"])
	return ""


func _response(client: Connection, id: String) -> Dictionary:
	for message: Dictionary in _events[client]:
		if message.get("id") == id:
			return message
	return {}


func _wait(condition: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 8000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	return condition.call()


func _ticket(client: Connection, index: int) -> String:
	var result := await Accounts.post(root, "/direct-ticket", {"challenge": _challenge(client)},
		OS.get_environment("TEST_SESSION_" + str(index)))
	return str(result.get("ticket", ""))


func _reject(client: Connection, method: String, params: Dictionary, code: String) -> bool:
	var id := client.send_request(method, params)
	if id.is_empty() or not await _wait(func() -> bool: return not _response(client, id).is_empty()):
		return false
	return _response(client, id).get("error", {}).get("code") == code


func _run() -> void:
	var error := await _exercise()
	if not error.is_empty():
		push_error("Direct join: " + error)
		quit(1)
		return
	print("DIRECT_JOIN_TEST_PASSED")
	quit()


func _exercise() -> String:
	var a := await _open()
	var b := await _open()
	if a == null or b == null:
		return "unregistered server unavailable"
	if _challenge(a).length() != 64 or _challenge(a) == _challenge(b):
		return "connection challenges are not distinct"
	if not await _reject(a, "chat.send", {"text": "unauthenticated"}, "authentication_required"):
		return "unauthenticated request accepted"
	var ticket := await _ticket(a, 0)
	if ticket.is_empty():
		return "ticket issuance failed"
	if not await _reject(b, "session.join", {"ticket": ticket, "direct": true}, "invalid_ticket"):
		return "ticket accepted by another connection"
	if not await _reject(a, "session.join", {"ticket": ticket}, "invalid_ticket"):
		return "legacy join accepted without server credentials"
	a.send_request("session.join", {"ticket": ticket, "direct": true})
	if not await _wait(func() -> bool: return not _identity(a).is_empty()):
		return "valid direct join failed"
	var first := _identity(a)
	if not await _reject(b, "session.join", {"ticket": ticket, "direct": true}, "invalid_ticket"):
		return "consumed ticket accepted"
	var duplicate := await _ticket(b, 0)
	if duplicate.is_empty() or not await _reject(b, "session.join", {"ticket": duplicate, "direct": true}, "already_connected"):
		return "duplicate account connection accepted"
	var other := await _ticket(b, 1)
	if other.is_empty():
		return "second account ticket failed"
	b.send_request("session.join", {"ticket": other, "direct": true})
	if not await _wait(func() -> bool: return not _identity(b).is_empty()):
		return "second account cannot join"
	if _identity(b) == first:
		return "identity isolation"
	a.disconnect_from_server()
	if not await _wait(func() -> bool: return a.socket.get_ready_state() == WebSocketPeer.STATE_CLOSED):
		return "disconnect timeout"
	# Let the authoritative server remove the disconnected session.
	await create_timer(0.5).timeout
	var c := await _open()
	if c == null:
		return "reconnect unavailable"
	var fresh := await _ticket(c, 0)
	if fresh.is_empty():
		return "reconnect ticket failed"
	c.send_request("session.join", {"ticket": fresh, "direct": true})
	if not await _wait(func() -> bool: return _identity(c) == first):
		return "identity not restored on reconnect"
	c.disconnect_from_server()
	b.disconnect_from_server()
	await create_timer(0.5).timeout
	return ""
