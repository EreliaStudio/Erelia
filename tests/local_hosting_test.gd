extends SceneTree

const Offline = preload("res://shared/offline_session.gd")
const Hosting = preload("res://applications/client/local_hosting.gd")
const Connection = preload("res://applications/client/connection.gd")
const Accounts = preload("res://shared/account_api.gd")
const JsonFile = preload("res://shared/content_json.gd")

var _hosting: Hosting
var _events: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _wait(condition: Callable, timeout: int = 10000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout
	while not condition.call() and Time.get_ticks_msec() < deadline:
		_hosting.poll()
		await process_frame
	return condition.call()


func _open(endpoint: String, index: int, expected: String) -> bool:
	var connection := Connection.new()
	_events[connection] = []
	connection.received.connect(func(message: Dictionary) -> void: _events[connection].append(message))
	root.add_child(connection)
	if connection.connect_to_server(endpoint) != OK:
		return false
	if not await _wait(func() -> bool: return not _event(connection, "session.challenge").is_empty()):
		return false
	var challenge: String = _event(connection, "session.challenge")["challenge"]
	var ticket := await Accounts.post(root, "/direct-ticket", {"challenge": challenge}, OS.get_environment("TEST_SESSION_" + str(index)))
	if not ticket.has("ticket"):
		return false
	var id := connection.send_request("session.join", {"ticket": ticket["ticket"], "direct": true})
	if id.is_empty() or not await _wait(func() -> bool: return not _response(connection, id).is_empty()):
		return false
	var response := _response(connection, id)
	var accepted := bool(response.get("ok", false))
	var correct: bool = (accepted and await _wait(func() -> bool: return not _event(connection, "session.welcome").is_empty())) if expected.is_empty() else (not accepted and response.get("error", {}).get("code") == expected)
	connection.disconnect_from_server()
	await _wait(func() -> bool: return connection.socket.get_ready_state() == WebSocketPeer.STATE_CLOSED)
	connection.queue_free()
	return correct


func _open_offline(endpoint: String, secret: String, expected: String, online: bool = false) -> bool:
	var connection := Connection.new()
	_events[connection] = []
	connection.received.connect(func(message: Dictionary) -> void: _events[connection].append(message))
	root.add_child(connection)
	if connection.connect_to_server(endpoint) != OK:
		return false
	if not await _wait(func() -> bool: return not _event(connection, "session.challenge").is_empty()):
		return false
	var challenge: String = _event(connection, "session.challenge")["challenge"]
	var params := {"ticket": "a".repeat(43), "direct": true} if online else {"offline_proof": Offline.proof(secret, challenge)}
	var id := connection.send_request("session.join", params)
	if id.is_empty() or not await _wait(func() -> bool: return not _response(connection, id).is_empty()):
		return false
	var response := _response(connection, id)
	var accepted := bool(response.get("ok", false))
	var correct: bool = (accepted and await _wait(func() -> bool: return not _event(connection, "session.welcome").is_empty())) if expected.is_empty() else (not accepted and response.get("error", {}).get("code") == expected)
	connection.disconnect_from_server()
	await _wait(func() -> bool: return connection.socket.get_ready_state() == WebSocketPeer.STATE_CLOSED)
	connection.queue_free()
	return correct


func _event(connection: Connection, event: String) -> Dictionary:
	for item: Dictionary in _events[connection]:
		if item.get("event") == event:
			return item["data"]
	return {}


func _response(connection: Connection, id: String) -> Dictionary:
	for item: Dictionary in _events[connection]:
		if item.get("id") == id:
			return item
	return {}


func _run() -> void:
	_hosting = Hosting.new(OS.get_environment("TEST_LOCAL_SAVE_ROOT").path_join("unit"))
	var error := await _exercise()
	if _hosting.active():
		await _hosting.stop(self)
	if not error.is_empty():
		push_error(error)
		quit(1)
		return
	print("LOCAL_HOSTING_TEST_PASSED")
	quit()


func _exercise() -> String:
	var owner := OS.get_environment("TEST_ACCOUNT_0")
	var other := OS.get_environment("TEST_ACCOUNT_1")
	if owner.is_empty() or other.is_empty():
		return "Missing fixture identity"
	if not _hosting.create(owner, "").has("error"):
		return "Accepted invalid save name"
	var first := _hosting.create(owner, "Same name")
	var second := _hosting.create(owner, "Same name")
	if first.has("error") or second.has("error") or first["id"] == second["id"]:
		return "Independent save identities"
	if _hosting.saves(owner).size() != 2 or not _hosting.saves(other).is_empty():
		return "Save listing isolation"
	var denied := await _hosting.start(self, other, first["id"])
	if not denied.has("error"):
		return "Foreign save accessible"
	for save in [first, second, first]:
		var started := await _hosting.start(self, owner, save["id"])
		if started.has("error"):
			return "Local launch: " + str(started["error"])
		var endpoint: String = started["endpoint"]
		var competing := Hosting.new(OS.get_environment("TEST_LOCAL_SAVE_ROOT").path_join("unit"))
		var conflict := await competing.start(self, owner, save["id"])
		if not conflict.has("error"):
			await competing.stop(self)
			return "Concurrent simulation accepted"
		if not await _open_offline(endpoint, "a".repeat(64), "invalid_ticket"):
			return "Online server accepted offline proof"
		if not await _open(endpoint, 1, "access_denied"):
			return "Non-owner joined private game"
		if not await _open(endpoint, 0, ""):
			return "Owner failed to join"
		if not await _hosting.stop(self) or _hosting.active():
			return "Graceful local shutdown failed"
	# Local saves remain usable when switching authentication modes.
	var offline_save := _hosting.create(Offline.OWNER, "Offline world")
	if offline_save.has("error") or _hosting.saves(Offline.OWNER).size() != 3 or _hosting.saves(owner).size() != 3 or _hosting.saves(other).size() != 1:
		return "Shared local save listing failed"
	if not (await _hosting.start(self, Offline.OWNER, offline_save["id"])).has("error"):
		return "Offline world accepted online launch"
	if not (await _hosting.start(self, owner, first["id"], true)).has("error"):
		return "Online world accepted offline launch"
	for save in [offline_save, first, offline_save]:
		var offline_started := await _hosting.start(self, Offline.OWNER, save["id"], true)
		if offline_started.has("error"):
			return "Offline launch failed: " + str(offline_started["error"])
		var endpoint: String = offline_started["endpoint"]
		var secret := _hosting.offline_secret()
		if not await _open_offline(endpoint, "f".repeat(64), "offline_mode"):
			return "Wrong capability was accepted"
		if not await _open_offline(endpoint, secret, "offline_mode", true):
			return "Online connection accepted by offline server"
		if not await _open_offline(endpoint, secret, ""):
			return "Offline owner failed to join"
		if not await _open_offline(endpoint, secret, "offline_mode"):
			return "Second player was accepted by offline server"
		if not await _hosting.stop(self) or not _hosting.offline_secret().is_empty():
			return "Offline shutdown failed"
	# Continue the same offline-created world while signed in. Online joins
	# still require the account that launched it, not the save's player key.
	var online_started := await _hosting.start(self, owner, offline_save["id"])
	if online_started.has("error"):
		return "Cannot resume offline world while signed in"
	if not await _open(online_started["endpoint"], 1, "access_denied"):
		return "Other account joined a private local world"
	if not await _open(online_started["endpoint"], 0, ""):
		return "Signed-in player failed to resume offline save"
	if not await _hosting.stop(self):
		return "Shared save shutdown failed"
	return ""
