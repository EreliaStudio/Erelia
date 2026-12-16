extends Node

const Protocol = preload("res://shared/protocol.gd")

signal status_changed(status: String)
signal received(message: Dictionary)

var socket := WebSocketPeer.new()
var _active := false
var _connected := false
var _started := 0
var _next_id := 1


func connect_to_server(url: String) -> Error:
	if _active:
		return ERR_ALREADY_IN_USE
	socket = WebSocketPeer.new()
	socket.inbound_buffer_size = 262144
	var result := socket.connect_to_url(url)
	if result == OK:
		_active = true
		_started = Time.get_ticks_msec()
		status_changed.emit("Connecting")
	else:
		status_changed.emit("Connection failed")
	return result


func disconnect_from_server() -> void:
	socket.close()


func send_request(method: String, params: Dictionary) -> String:
	if not _connected:
		return ""
	var id := str(_next_id)
	_next_id += 1
	if socket.send_text(JSON.stringify(Protocol.request(id, method, params), "", false)) != OK:
		return ""
	return id


func _process(_delta: float) -> void:
	if not _active:
		return
	socket.poll()
	match socket.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			if not _connected:
				_connected = true
				status_changed.emit("Connected")
			# Bound receive work per rendered frame, while preserving packet order.
			var deadline := Time.get_ticks_usec() + 2500
			var processed := 0
			while socket.get_available_packet_count() > 0 and processed < 32:
				if processed > 0 and Time.get_ticks_usec() >= deadline:
					break
				processed += 1
				var packet := socket.get_packet()
				var message := Protocol.decode(packet, Protocol.MAX_SERVER_PACKET_BYTES)
				if socket.was_string_packet() and _valid_message(message):
					received.emit(message)
		WebSocketPeer.STATE_CONNECTING:
			if Time.get_ticks_msec() - _started > 5000:
				socket = WebSocketPeer.new()
				_finish()
		WebSocketPeer.STATE_CLOSED:
			_finish()


func _valid_message(message: Dictionary) -> bool:
	if message.get("v") != Protocol.VERSION:
		return false
	match message.get("type"):
		"notification":
			if not message.get("data") is Dictionary:
				return false
			var data: Dictionary = message["data"]
			match message.get("event"):
				"session.welcome":
					return data.get("name") is String
				"players.changed":
					return data.get("players") is Array
				"chat.message":
					return data.get("sender") is String and data.get("text") is String
			return true
		"response":
			if not message.get("id") is String or not message.get("ok") is bool:
				return false
			if message["ok"]:
				return message.get("result") is Dictionary
			return message.get("error") is Dictionary and message["error"].get("message") is String
	return false


func _finish() -> void:
	_active = false
	_connected = false
	status_changed.emit("Disconnected")
