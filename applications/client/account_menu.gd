extends Control

const Accounts = preload("res://shared/account_api.gd")
const ChatView = preload("res://applications/client/chat_view.gd")

var _page: VBoxContainer
var _status: Label
var _email: LineEdit
var _password: LineEdit
var _list: ItemList
var _manual: LineEdit
var _session := ""
var _name := ""
var _servers: Array[Dictionary] = []
var _busy := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_show_login()


func _clear_page() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()


func _new_page(title: String) -> void:
	_clear_page()
	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_page = VBoxContainer.new()
	_page.custom_minimum_size = Vector2(560, 0)
	_page.add_theme_constant_override("separation", 14)
	center.add_child(_page)
	var heading := Label.new()
	heading.text = title
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.add_theme_font_size_override("font_size", 32)
	_page.add_child(heading)
	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_page.add_child(_status)


func _button(parent: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _field(title: String, placeholder: String, secret: bool = false) -> LineEdit:
	var label := Label.new()
	label.text = title
	_page.add_child(label)
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.secret = secret
	edit.max_length = 254
	edit.custom_minimum_size.y = 42
	_page.add_child(edit)
	return edit


func _show_login(message: String = "") -> void:
	_new_page("ERELIA")
	_status.text = message if not message.is_empty() else "Connect to your Erelia account"
	_email = _field("Email", "player@example.com")
	_password = _field("Password", "At least 8 characters", true)
	_password.max_length = 128
	var buttons := HBoxContainer.new()
	_page.add_child(buttons)
	_button(buttons, "Login", _authenticate.bind(false))
	_button(buttons, "Register", _authenticate.bind(true))
	_password.text_submitted.connect(func(_value: String) -> void: _authenticate(false))
	_email.grab_focus()


func _authenticate(register: bool) -> void:
	if _busy:
		return
	if _password.text.length() < 8:
		_status.text = "Password must contain at least 8 characters."
		return
	_busy = true
	_status.text = "Connecting to account service..."
	var result := await Accounts.post(self, "/register" if register else "/login",
		{"email": _email.text.strip_edges(), "password": _password.text})
	_password.clear()
	_busy = false
	if result.has("error") or not result.get("session") is String:
		_status.text = _error(result)
		return
	_session = result["session"]
	_name = result["name"]
	_show_servers()
	_refresh()


func _show_servers(message: String = "") -> void:
	_new_page("Select a server")
	_status.text = message if not message.is_empty() else "Signed in as " + _name
	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(560, 250)
	_list.item_activated.connect(func(index: int) -> void: _join(index))
	_page.add_child(_list)
	_manual = _field("Private server address", "127.0.0.1:8766 or wss://host:443")
	var buttons := HBoxContainer.new()
	_page.add_child(buttons)
	_button(buttons, "Add server", _add_server)
	_button(buttons, "Refresh", _refresh)
	_button(buttons, "Join server", _join_selected)
	_button(_page, "Logout", _logout)
	_render_servers()


func _render_servers() -> void:
	_list.clear()
	for server in _servers:
		_list.add_item("%s  |  %s  |  %s" % [server["name"], server["visibility"], server["endpoint"]])


func _refresh() -> void:
	if _busy:
		return
	_busy = true
	var result := await Accounts.post(self, "/servers", {}, _session)
	_busy = false
	if result.has("error"):
		_handle_error(result)
		return
	var private_servers: Array[Dictionary] = []
	for server in _servers:
		if server["visibility"] == "private":
			private_servers.append(server)
	_servers.clear()
	for server in result.get("servers", []):
		_servers.append(server)
	for server in private_servers:
		_servers.append(server)
	_render_servers()


func _add_server() -> void:
	if _busy:
		return
	var address := _manual.text.strip_edges()
	if not address.contains("://"):
		address = ("ws://" if address.begins_with("127.0.0.1:") else "wss://") + address
	_busy = true
	var result := await Accounts.post(self, "/resolve", {"endpoint": address}, _session)
	_busy = false
	if result.has("error"):
		_handle_error(result)
		return
	for index in range(_servers.size()):
		if _servers[index]["id"] == result["id"]:
			_list.select(index)
			return
	_servers.append(result)
	_render_servers()
	_list.select(_servers.size() - 1)
	_manual.clear()


func _join_selected() -> void:
	var selected := _list.get_selected_items()
	if selected.is_empty():
		_status.text = "Select a server first."
		return
	_join(selected[0])


func _join(index: int) -> void:
	if _busy or index < 0 or index >= _servers.size():
		return
	var server := _servers[index]
	if not Accounts.secure_game_endpoint(server["endpoint"]):
		_status.text = "A secure server endpoint is required."
		return
	_busy = true
	_status.text = "Requesting server ticket..."
	var result := await Accounts.post(self, "/ticket", {"server_id": server["id"]}, _session)
	_busy = false
	if result.has("error") or not result.get("ticket") is String:
		_handle_error(result)
		return
	_clear_page()
	var chat := ChatView.new()
	chat.configure(server["endpoint"], result["ticket"])
	chat.left.connect(_show_servers)
	add_child(chat)


func _logout() -> void:
	if _busy:
		return
	_busy = true
	await Accounts.post(self, "/logout", {}, _session)
	_busy = false
	_session = ""
	_name = ""
	_servers.clear()
	_show_login()


func _handle_error(result: Dictionary) -> void:
	if result.get("error") == "invalid_session":
		_session = ""
		_servers.clear()
		_show_login("Session expired. Log in again.")
	else:
		_status.text = _error(result)


func _error(result: Dictionary) -> String:
	return str(result.get("error", "invalid_account_response")).replace("_", " ").capitalize()
