extends Control

const Offline = preload("res://shared/offline_session.gd")
const Connection = preload("res://applications/client/connection.gd")
const Accounts = preload("res://shared/account_api.gd")
const Protocol = preload("res://shared/protocol.gd")
const Exploration = preload("res://applications/client/exploration_view.gd")
const PartyPanel = preload("res://applications/client/party_panel.gd")
const WorldPanel = preload("res://applications/client/world_panel.gd")

var _connection := Connection.new()
signal left(reason: String)
signal joined

var _address := LineEdit.new()
var _endpoint := ""
var _ticket := ""
var _account_session := ""
var _offline_secret := ""
var _challenge_pending := false
var _join_id := ""
var _leaving := false
var _connect := Button.new()
var _status := Label.new()
var _chat := RichTextLabel.new()
var _console := RichTextLabel.new()
var _input := LineEdit.new()
var _send := Button.new()
var _pending: Dictionary = {}
var _identity := ""
var _world_panel := WorldPanel.new()
var _exploration := Exploration.new()
var _tabs := TabContainer.new()
var _party := PartyPanel.new()
var _exploration_id := ""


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
	title.text = "ERELIA  |  %s" % ProjectSettings.get_setting("application/config/version")
	title.add_theme_font_size_override("font_size", 22)
	layout.add_child(title)
	var bar := HBoxContainer.new()
	layout.add_child(bar)
	_address.text = _endpoint
	_address.editable = false
	_address.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_address)
	_connect.text = "Leave server"
	_connect.pressed.connect(_toggle_connection)
	bar.add_child(_connect)
	layout.add_child(_status)
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(_tabs)
	_exploration.name = "Explore"
	_tabs.add_child(_exploration)
	_exploration.configure(_connection)
	var body := HBoxContainer.new()
	body.name = "Worlds and Chat"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 20)
	_tabs.add_child(body)
	body.add_child(_world_panel)
	var logs := VBoxContainer.new()
	logs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(logs)
	_add_log(logs, "GLOBAL CHAT", _chat, 3.0)
	_add_log(logs, "CONSOLE", _console, 1.0)
	_party.name = "Party"
	_party.configure(_connection)
	_tabs.add_child(_party)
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
	_input.editable = false
	_send.disabled = true
	_status.text = "Connecting"
	if _connection.connect_to_server(_endpoint) != OK:
		_leave("Server unavailable")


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


func configure(endpoint: String, ticket: String) -> void:
	_endpoint = endpoint
	_ticket = ticket


func configure_direct(endpoint: String, account_session: String) -> void:
	_endpoint = endpoint
	_account_session = account_session


func configure_offline(endpoint: String, secret: String) -> void:
	_endpoint = endpoint
	_offline_secret = secret


func _toggle_connection() -> void:
	_leave("Disconnected")


func _leave(reason: String) -> void:
	if _leaving:
		return
	_leaving = true
	_ticket = ""
	_account_session = ""
	_offline_secret = ""
	_connection.disconnect_from_server()
	call_deferred("_emit_left", reason)


func _emit_left(reason: String) -> void:
	left.emit(reason)


func _on_status(status: String) -> void:
	_status.text = status
	_append(_console, status)
	if status == "Connected":
		_status.text = "Authenticating"
		if _account_session.is_empty() and _offline_secret.is_empty():
			_join_id = _connection.send_request("session.join", {"ticket": _ticket})
			_ticket = ""
			if _join_id.is_empty():
				_leave("Unable to authenticate")
	elif status in ["Disconnected", "Connection failed"]:
		_leave("Server disconnected or unavailable")


func _join_direct(challenge: Variant) -> void:
	if (_account_session.is_empty() and _offline_secret.is_empty()) or _challenge_pending or _leaving:
		return
	if not challenge is String or challenge.length() != 64:
		_leave("Invalid server challenge")
		return
	_challenge_pending = true
	if not _offline_secret.is_empty():
		var proof := Offline.proof(_offline_secret, challenge)
		_offline_secret = ""
		if proof.is_empty():
			_leave("Invalid local server challenge")
			return
		_join_id = _connection.send_request("session.join", {"offline_proof": proof})
		if _join_id.is_empty():
			_leave("Unable to authenticate local session")
		return
	var result := await Accounts.post(self, "/direct-ticket", {"challenge": challenge}, _account_session)
	_account_session = ""
	if _leaving:
		return
	if result.has("error") or not result.get("ticket") is String:
		_leave(str(result.get("error", "Unable to authenticate")))
		return
	_join_id = _connection.send_request("session.join", {"ticket": result["ticket"], "direct": true})
	if _join_id.is_empty():
		_leave("Unable to authenticate")


func _submit() -> void:
	var text := _input.text.strip_edges()
	if _identity.is_empty() or not Protocol.valid_text(text):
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
			"session.challenge":
				_join_direct(data.get("challenge"))
			"session.welcome":
				_identity = data["name"]
				joined.emit()
				_input.editable = true
				_send.disabled = false
				_append(_console, "Assigned identity: " + _identity)
				_exploration_id = _exploration.enter(_identity)
			"party.changed":
				_party.apply(data)
			"players.changed":
				_status.text = "Connected as %s | %d online" % [_identity, data["players"].size()]
			"world.catalog", "world.changed", "world.presence":
				_world_panel.apply_event(message["event"], data)
				if message["event"] == "world.changed":
					_exploration.change_world(data["world_id"])
			"exploration.reset", "exploration.chunk", "exploration.unload", "exploration.players", "exploration.error", "city.changed":
				_exploration.apply_event(message["event"], data)
			"portal.failed":
				_append(_console, "Portal: " + str(data.get("code", "unavailable")).replace("_", " ").capitalize())
			"chat.message":
				_append(_chat, "[%s] %s" % [data["sender"], data["text"]])
	elif message.get("type") == "response":
		_exploration.apply_response(message)
		var id: String = message["id"]
		if id == _join_id:
			if not message["ok"]:
				_leave(str(message["error"]["message"]))
			return
		if id == _exploration_id and not message["ok"]:
			_exploration.show_error(str(message["error"]["message"]))
		if not message["ok"]:
			_append(_console, "Error: " + str(message["error"]["message"]))
		elif _pending.has(id):
			var result: String = message["result"].get("text", "")
			if _pending[id]["text"] == "/ping":
				result += " — %d ms" % (Time.get_ticks_msec() - _pending[id]["time"])
			_append(_console, result)
		_pending.erase(id)
