extends Control

const Connection = preload("res://applications/client/connection.gd")
const Protocol = preload("res://shared/protocol.gd")

var _connection := Connection.new()
var _address := LineEdit.new()
var _connect := Button.new()
var _status := Label.new()
var _chat := RichTextLabel.new()
var _console := RichTextLabel.new()
var _input := LineEdit.new()
var _send := Button.new()
var _pending: Dictionary = {}
var _identity := ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_connection)
	_connection.status_changed.connect(_on_status)
	_connection.received.connect(_on_message)
	var margin := MarginContainer.new()
	add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 10)
	margin.add_child(layout)
	var title := Label.new()
	title.text = "ERELIA  |  Network foundation 0.0.1"
	title.add_theme_font_size_override("font_size", 22)
	layout.add_child(title)
	var bar := HBoxContainer.new()
	layout.add_child(bar)
	_address.text = "ws://127.0.0.1:8765"
	_address.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_address)
	_connect.text = "Connect"
	_connect.pressed.connect(_toggle_connection)
	bar.add_child(_connect)
	layout.add_child(_status)
	_add_log(layout, "CHAT", _chat, 3.0)
	_add_log(layout, "CONSOLE", _console, 1.0)
	var entry := HBoxContainer.new()
	layout.add_child(entry)
	_input.placeholder_text = "Enter a message or /command"
	_input.max_length = Protocol.MAX_TEXT_LENGTH
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.text_submitted.connect(func(_value: String) -> void: _submit())
	entry.add_child(_input)
	_send.text = "Send"
	_send.pressed.connect(_submit)
	entry.add_child(_send)
	_on_status("Disconnected")


func _add_log(parent: VBoxContainer, title: String, log: RichTextLabel, ratio: float) -> void:
	var label := Label.new()
	label.text = title
	parent.add_child(label)
	var panel := PanelContainer.new()
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.size_flags_stretch_ratio = ratio
	parent.add_child(panel)
	log.scroll_following = true
	log.bbcode_enabled = false
	panel.add_child(log)


func _append(log: RichTextLabel, text: String) -> void:
	log.add_text(text + "\n")
	while log.get_paragraph_count() > 500:
		log.remove_paragraph(0)


func _toggle_connection() -> void:
	if _connect.text == "Disconnect":
		_connection.disconnect_from_server()
	else:
		_connection.connect_to_server(_address.text.strip_edges())


func _on_status(status: String) -> void:
	_status.text = status
	_connect.text = "Connect" if status in ["Disconnected", "Connection failed"] else "Disconnect"
	_input.editable = status == "Connected"
	_send.disabled = status != "Connected"
	if status != "Connected":
		_pending.clear()
		_identity = ""
	_append(_console, status)


func _submit() -> void:
	var text := _input.text.strip_edges()
	if not Protocol.valid_text(text):
		return
	var command := text.begins_with("/")
	if command and _pending.size() >= 64:
		_append(_console, "Too many pending commands.")
		return
	var id := _connection.send_request("command.execute" if command else "chat.send", {"text": text})
	if id.is_empty():
		_append(_console, "Unable to send request.")
		return
	if command:
		_pending[id] = {"text": text, "time": Time.get_ticks_msec()}
		_append(_console, "> " + text)
	_input.clear()


func _on_message(message: Dictionary) -> void:
	if message.get("type") == "notification":
		var data: Dictionary = message["data"]
		match message.get("event"):
			"session.welcome":
				_identity = data["name"]
				_append(_console, "Assigned identity: " + _identity)
			"players.changed":
				_status.text = "Connected as %s | %d online" % [_identity, data["players"].size()]
			"chat.message":
				_append(_chat, "[%s] %s" % [data["sender"], data["text"]])
	elif message.get("type") == "response":
		var id: String = message["id"]
		if not message["ok"]:
			_append(_console, "Error: " + str(message["error"]["message"]))
		elif _pending.has(id):
			var result: String = message["result"].get("text", "")
			if _pending[id]["text"] == "/ping":
				result += " — %d ms" % (Time.get_ticks_msec() - _pending[id]["time"])
			_append(_console, result)
		_pending.erase(id)
