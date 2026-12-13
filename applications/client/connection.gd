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
	if socket.send_text(JSON.stringify(Protocol.request(id, method, params))) != OK:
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
			while socket.get_available_packet_count() > 0:
				var packet := socket.get_packet()
				var message := Protocol.decode(packet)
				if socket.was_string_packet() and not message.is_empty() and message.get("v") == Protocol.VERSION:
					received.emit(message)
		WebSocketPeer.STATE_CONNECTING:
			if Time.get_ticks_msec() - _started > 5000:
				socket = WebSocketPeer.new()
				_finish()
		WebSocketPeer.STATE_CLOSED:
			_finish()


func _finish() -> void:
	_active = false
	_connected = false
	status_changed.emit("Disconnected")
