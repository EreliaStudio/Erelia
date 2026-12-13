extends Node

const Protocol = preload("res://shared/protocol.gd")
const Session = preload("res://applications/server/session.gd")
const Router = preload("res://applications/server/request_router.gd")
const Commands = preload("res://applications/server/commands.gd")
const MAX_CONNECTIONS := 64
const HANDSHAKE_TIMEOUT_MS := 5000

var _listener := TCPServer.new()
var _sessions: Array[Session] = []
var _next_identity := 1
var _router := Router.new()
var _commands: Commands


func start(port: int, address: String) -> Error:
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
			_sessions.append(Session.new(socket, "Player-%d" % _next_identity))
			_next_identity += 1
	for session in _sessions.duplicate():
		_poll_session(session)


func _poll_session(session: Session) -> void:
	var socket := session.socket
	socket.poll()
	match socket.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			if not session.opened:
				session.opened = true
				_send(session, Protocol.make_notification("session.welcome", {"name": session.name}))
				_broadcast(Protocol.make_notification("players.changed", {"players": Array(_player_names())}))
			for index in range(mini(socket.get_available_packet_count(), 20)):
				var packet := socket.get_packet()
				if not session.allow_request():
					socket.close(1008, "Rate limit")
					break
				if packet.size() > Protocol.MAX_PACKET_BYTES:
					_send(session, Protocol.failure("", "packet_too_large", "Packet exceeds limit."))
					continue
				var message := Protocol.decode(packet) if socket.was_string_packet() else {}
				_send(session, _router.dispatch(session.name, message))
		WebSocketPeer.STATE_CONNECTING:
			if Time.get_ticks_msec() - session.created_at > HANDSHAKE_TIMEOUT_MS:
				_remove(session)
		WebSocketPeer.STATE_CLOSED:
			_remove(session)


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
