extends SceneTree

const Connection = preload("res://applications/client/connection.gd")
const Accounts = preload("res://tests/account_fixtures.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const ContentRoot = preload("res://shared/content_root.gd")

var client := Connection.new()
var _chunks: Dictionary = {}
var _unloaded: Dictionary = {}
var _state: Dictionary = {}
var _welcome := false
var _catalog: Dictionary


func _initialize() -> void:
	call_deferred("_run")


func _record(message: Dictionary) -> void:
	if message.get("type") != "notification":
		return
	var data: Dictionary = message["data"]
	match message.get("event"):
		"session.welcome":
			_welcome = true
		"exploration.chunk":
			_chunks[Chunk.point(data["coordinate"])] = data["cells"]
		"exploration.unload":
			var coordinate := Chunk.point(data["coordinate"])
			_chunks.erase(coordinate)
			_unloaded[coordinate] = true
		"exploration.players":
			_state = data


func _run() -> void:
	_catalog = Chunk.catalog(ContentRoot.installed())
	root.add_child(client)
	client.received.connect(_record)
	var ticket := await Accounts.ticket(root, 0, "C")
	if ticket.is_empty() or client.connect_to_server("ws://127.0.0.1:8768") != OK:
		_fail("flat fixture connect")
		return
	if not await _wait(func() -> bool: return client.socket.get_ready_state() == WebSocketPeer.STATE_OPEN, "socket"):
		return
	await process_frame
	client.send_request("session.join", {"ticket": ticket})
	if not await _wait(func() -> bool: return _welcome, "authentication"):
		return
	client.send_request("exploration.enter", {"revision": _catalog["revision"]})
	if not await _wait(func() -> bool: return _state.get("ready", false) and _chunks.size() == 50, "initial interest"):
		return
	var initial := _chunks.duplicate()
	var start_x: float = _state["position"][0]
	# Spawn is centered at X=128.5, just inside chunk 8. Walk west.
	for i in range(25):
		client.send_request("exploration.input", {"x": -1, "z": 0, "jump": false})
		await create_timer(0.11).timeout
	client.send_request("exploration.input", {"x": 0, "z": 0, "jump": false})
	if not await _wait(func() -> bool: return _state["position"][0] < start_x - 2.0 and not _unloaded.is_empty() and _chunks.size() == 50, "move, load and unload"):
		return
	var new_count := 0
	for coordinate in _chunks:
		if not initial.has(coordinate):
			new_count += 1
	if new_count != 10 or _unloaded.size() != 10:
		_fail("exact chunk interest delta")
		return
	for coordinate in _unloaded:
		if _chunks.has(coordinate):
			_fail("unloaded chunk retained")
			return
	var stopped: float = _state["position"][0]
	await create_timer(0.6).timeout
	if absf(float(_state["position"][0]) - stopped) > 0.4:
		_fail("stop input")
		return
	var checkpoint := Vector3(_state["position"][0], _state["position"][1], _state["position"][2])
	client.disconnect_from_server()
	if not await _wait(func() -> bool: return client.socket.get_ready_state() == WebSocketPeer.STATE_CLOSED, "disconnect"):
		return
	await create_timer(0.35).timeout
	_state.clear()
	_chunks.clear()
	_welcome = false
	var next_ticket := await Accounts.ticket(root, 0, "C")
	if next_ticket.is_empty() or client.connect_to_server("ws://127.0.0.1:8768") != OK:
		_fail("reconnect")
		return
	if not await _wait(func() -> bool: return client.socket.get_ready_state() == WebSocketPeer.STATE_OPEN, "reconnected socket"):
		return
	await process_frame
	client.send_request("session.join", {"ticket": next_ticket})
	if not await _wait(func() -> bool: return _welcome, "reconnected authentication"):
		return
	client.send_request("exploration.enter", {"revision": _catalog["revision"]})
	if not await _wait(func() -> bool: return _state.get("ready", false), "restored exploration"):
		return
	var restored := Vector3(_state["position"][0], _state["position"][1], _state["position"][2])
	if restored.distance_to(checkpoint) > 0.4:
		_fail("restore actual player coordinates")
		return
	print("CHUNK_STREAM_TEST_PASSED")
	quit()


func _wait(condition: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 20000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not condition.call():
		_fail(label)
		return false
	return true


func _fail(label: String) -> void:
	push_error("Chunk streaming test: " + label)
	quit(1)
