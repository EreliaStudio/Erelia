extends Node

const Protocol = preload("res://shared/protocol.gd")
const Session = preload("res://applications/server/session.gd")
const Router = preload("res://applications/server/request_router.gd")
const Commands = preload("res://applications/server/commands.gd")
const Accounts = preload("res://shared/account_api.gd")
const MAX_CONNECTIONS := 64
const HANDSHAKE_TIMEOUT_MS := 15000

var _listener := TCPServer.new()
var _sessions: Array[Session] = []
var _server_id := OS.get_environment("ERELIA_SERVER_ID")
var _server_secret := OS.get_environment("ERELIA_SERVER_SECRET")
var _router := Router.new()
var _commands: Commands


func start(port: int, address: String) -> Error:
	if _server_id.is_empty() or _server_secret.is_empty() or address != "127.0.0.1":
		push_error("Server credentials and a loopback listener are required. Use a WSS reverse proxy for remote access.")
		return ERR_INVALID_PARAMETER
	_commands = Commands.new(_player_names)
	_router.register("chat.send", _chat)
	_router.register("command.execute", _commands.execute)
	var result := _listener.listen(port, address)
	if result != OK:
		push_error("Listen failed: %s" % error_string(result))
	else:
		print("SERVER_READY %s:%d" % [address, port])
	return result


func _process(_delta: float) -> void:
	while _listener.is_connection_available():
		var stream := _listener.take_connection()
		if _sessions.size() >= MAX_CONNECTIONS:
			stream.disconnect_from_host()
			break
		var socket := WebSocketPeer.new()
		socket.inbound_buffer_size = 16384
		socket.outbound_buffer_size = 65536
		if socket.accept_stream(stream) == OK:
			_sessions.append(Session.new(socket))
	for session in _sessions.duplicate():
		_poll_session(session)


func _poll_session(session: Session) -> void:
	var socket := session.socket
	socket.poll()
	match socket.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			if not session.opened and Time.get_ticks_msec() - session.created_at > HANDSHAKE_TIMEOUT_MS:
				socket.close(1008, "Authentication timeout")
				return
			for index in range(mini(socket.get_available_packet_count(), 20)):
				var packet := socket.get_packet()
				if not session.allow_request():
					socket.close(1008, "Rate limit")
					break
				if packet.size() > Protocol.MAX_PACKET_BYTES:
					_send(session, Protocol.failure("", "packet_too_large", "Packet exceeds limit."))
					continue
				var message := Protocol.decode(packet) if socket.was_string_packet() else {}
				if session.opened:
					_send(session, _router.dispatch(session.name, message))
				else:
					_handle_join(session, message)
		WebSocketPeer.STATE_CONNECTING:
			if Time.get_ticks_msec() - session.created_at > HANDSHAKE_TIMEOUT_MS:
				_remove(session)
		WebSocketPeer.STATE_CLOSED:
			_remove(session)


func _handle_join(session: Session, message: Dictionary) -> void:
	var id := Protocol.request_id(message)
	if not Protocol.valid_request(message) or message.get("method") != "session.join":
		_send(session, Protocol.failure(id, "authentication_required", "Join with a valid ticket first."))
		return
	var params: Dictionary = message["params"]
	var ticket: Variant = params.get("ticket")
	if session.authenticating or params.size() != 1 or not ticket is String or ticket.length() != 43:
		_send(session, Protocol.failure(id, "invalid_ticket", "Invalid join request."))
		return
	session.authenticating = true
	var result := await Accounts.post(self, "/redeem", {"server_id": _server_id, "ticket": ticket}, _server_secret)
	session.authenticating = false
	if not _sessions.has(session) or session.socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	if result.has("error") or not result.get("account_id") is String or not result.get("name") is String:
		_send(session, Protocol.failure(id, "invalid_ticket", "Ticket rejected or authority unavailable."))
		return
	for other in _sessions:
		if other.opened and other.account_id == result["account_id"]:
			_send(session, Protocol.failure(id, "already_connected", "Account already connected."))
			return
	session.account_id = result["account_id"]
	session.name = result["name"]
	session.opened = true
	_send(session, Protocol.response(id, {}))
	_send(session, Protocol.make_notification("session.welcome", {"name": session.name}))
	_broadcast(Protocol.make_notification("players.changed", {"players": Array(_player_names())}))


func _remove(session: Session) -> void:
	_sessions.erase(session)
	if session.opened:
		_broadcast(Protocol.make_notification("players.changed", {"players": Array(_player_names())}))


func _player_names() -> PackedStringArray:
	var names := PackedStringArray()
	for session in _sessions:
		if session.opened and session.socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
			names.append(session.name)
	return names


func _chat(identity: String, id: String, params: Dictionary) -> Dictionary:
	if params.size() != 1 or not Protocol.valid_text(params.get("text")):
		return Protocol.failure(id, "invalid_arguments", "Expected a non-empty chat message (512 characters maximum).")
	var text: String = params["text"]
	if text.begins_with("/"):
		return Protocol.failure(id, "invalid_arguments", "Use command.execute for commands.")
	_broadcast(Protocol.make_notification("chat.message", {"sender": identity, "text": text}))
	return Protocol.response(id, {})


func _send(session: Session, message: Dictionary) -> void:
	if session.socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
		if session.socket.send_text(JSON.stringify(message)) != OK:
			session.socket.close(1008, "Output buffer full")


func _broadcast(message: Dictionary) -> void:
	for session in _sessions:
		if session.opened:
			_send(session, message)
