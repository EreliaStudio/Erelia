extends Control

signal studio_requested

const Offline = preload("res://shared/offline_session.gd")
const Accounts = preload("res://shared/account_api.gd")
const Config = preload("res://shared/runtime_config.gd")
const OIDC = preload("res://applications/client/oidc_session.gd")
const ChatView = preload("res://applications/client/chat_view.gd")
const Hosting = preload("res://applications/client/local_hosting.gd")
const History = preload("res://applications/client/private_server_history.gd")

var _page: VBoxContainer
var _status: Label
var _list: ItemList
var _manual: LineEdit
var _session := ""
var _name := ""
var _account_id := ""
var _servers: Array[String] = []
var _saves: Array[Dictionary] = []
var _busy := false
var _offline := false
var _restore_pending := false
var _remember_login: CheckBox
var _oidc := OIDC.new()
var _hosting := Hosting.new()
var _history := History.new()
var _studio_active := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().auto_accept_quit = false
	_show_login()
	_busy = true
	_restore_pending = true
	_status.text = "Checking for a remembered session..."
	var identity := await _oidc.restore(self)
	_restore_pending = false
	if _offline:
		return
	_busy = false
	if not identity.has("error"):
		_accept_identity(identity, _oidc.access_token)
	else:
		_show_login("" if identity.get("error") == "no_saved_session" else _error(identity))


func _process(_delta: float) -> void:
	if _studio_active:
		return
	_hosting.poll()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and not _studio_active:
		_quit()


func suspend_for_studio() -> void:
	_studio_active = true
	visible = false
	set_process(false)


func resume_from_studio() -> void:
	_studio_active = false
	visible = true
	set_process(true)
	if _page == null:
		return
	for child in _page.find_children("*", "Button", true, false):
		if child is Button and child.visible and not child.disabled:
			child.grab_focus()
			break


func _request_studio() -> void:
	if _studio_active:
		return
	studio_requested.emit()


func _exit_tree() -> void:
	_oidc.cancel()
	_hosting.request_stop()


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
	button.custom_minimum_size.y = 42
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _field(title: String, placeholder: String) -> LineEdit:
	var label := Label.new()
	label.text = title
	_page.add_child(label)
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.max_length = 254
	edit.custom_minimum_size.y = 42
	_page.add_child(edit)
	return edit


func _show_login(message: String = "") -> void:
	_new_page("ERELIA")
	_status.text = message if not message.is_empty() else "Sign in with your Erelia account to play."
	_remember_login = CheckBox.new()
	_remember_login.text = "Keep me signed in on this device"
	_remember_login.disabled = not OIDC.Remembered.supported()
	_page.add_child(_remember_login)
	_button(_page, "Sign in / Register", _authenticate)
	_button(_page, "Play offline", _enter_offline)
	_button(_page, "Content Studio", _request_studio)
	_button(_page, "Cancel login", _oidc.cancel)
	_button(_page, "Quit", _quit)


func _enter_offline() -> void:
	if _busy and not _restore_pending:
		return
	_offline = true
	_busy = false
	_session = ""
	_account_id = Offline.OWNER
	_name = Offline.NAME
	_show_main()


func _leave_offline() -> void:
	# A restore in flight must not replace the menu after leaving offline mode.
	if _restore_pending:
		return
	_offline = false
	_clear_identity()
	_show_login()


func _authenticate() -> void:
	if _busy:
		return
	_busy = true
	_status.text = "Complete sign-in or registration in your browser."
	var identity := await _oidc.sign_in(self, _remember_login.button_pressed)
	_busy = false
	if identity.has("error"):
		_status.text = _error(identity)
		return
	_accept_identity(identity, _oidc.access_token)


func _accept_identity(identity: Dictionary, token: String) -> void:
	_account_id = identity["account_id"]
	_name = identity["name"]
	_session = token
	_show_main("Signed in, but this device could not securely save the session." if _oidc.storage_warning else "")


func _show_main(message: String = "") -> void:
	if _busy:
		return
	_new_page("ERELIA")
	_status.text = ("Offline mode — local worlds only." + (" " + message if not message.is_empty() else "")) if _offline else (message if not message.is_empty() else "Signed in as " + _name)
	_button(_page, "New Game", _show_new_game)
	_button(_page, "Continue Game", _show_saves)
	if not _offline:
		_button(_page, "Online", _show_online)
	_button(_page, "Content Studio", _request_studio)
	_button(_page, "Settings", _show_settings)
	if _offline:
		_button(_page, "Back to sign in", _leave_offline)
	else:
		_button(_page, "Logout", _logout)
	_button(_page, "Quit", _quit)


func _show_settings() -> void:
	if _busy:
		return
	_new_page("Settings")
	var details := Label.new()
	details.text = "Network configuration is loaded at startup.\nAccount: " + Config.account_url() + "\nOfficial server: " + Config.official_server()
	details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_page.add_child(details)
	_button(_page, "Back", _show_main)


func _show_new_game() -> void:
	if _busy:
		return
	_new_page("New Game")
	_manual = _field("World name", "My World")
	_button(_page, "Create and play", _create_local)
	_button(_page, "Back", _show_main)


func _create_local() -> void:
	if _busy:
		return
	var result := _hosting.create(_account_id, _manual.text)
	if result.has("error"):
		_status.text = result["error"]
		return
	await _start_local(result["id"])


func _show_saves(message: String = "") -> void:
	if _busy:
		return
	_new_page("Continue Game")
	_status.text = message
	_saves = _hosting.saves(_account_id)
	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(560, 250)
	_list.item_activated.connect(_continue)
	_page.add_child(_list)
	for save in _saves:
		_list.add_item(save["name"])
	if _saves.is_empty():
		_status.text = "No local worlds yet."
	_button(_page, "Play", _continue_selected)
	_button(_page, "Back", _show_main)


func _continue_selected() -> void:
	var selected := _list.get_selected_items()
	if selected.is_empty():
		_status.text = "Select a world first."
		return
	await _continue(selected[0])


func _continue(index: int) -> void:
	if not _busy and index >= 0 and index < _saves.size():
		await _start_local(_saves[index]["id"])


func _refresh_identity() -> bool:
	if _offline:
		return true
	if _oidc.active():
		if not await _oidc.refresh(self):
			_clear_identity()
			_show_login("Session expired. Sign in again.")
			return false
		_session = _oidc.access_token
	return not _session.is_empty()


func _start_local(id: String) -> void:
	_busy = true
	if not await _refresh_identity():
		_busy = false
		return
	_status.text = "Starting local server..."
	var started := await _hosting.start(get_tree(), _account_id, id, _offline)
	_busy = false
	if started.has("error"):
		_status.text = started["error"]
		return
	_play(started["endpoint"], false, true)


func _show_online(message: String = "") -> void:
	if _busy or _offline:
		return
	_new_page("Online")
	_status.text = message
	_button(_page, "Join Official Server", _join_official)
	_button(_page, "Connect to Private Server", _show_private)
	_button(_page, "Back", _show_main)


func _join_official() -> void:
	await _join_endpoint(Config.official_server(), false)


func _show_private(message: String = "") -> void:
	if _busy:
		return
	_new_page("Private Servers")
	_status.text = message
	_servers = _history.read(_account_id, Config.official_server())
	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(560, 250)
	_list.item_activated.connect(_join)
	_list.item_selected.connect(func(index: int) -> void: _manual.text = _servers[index])
	_page.add_child(_list)
	for endpoint in _servers:
		_list.add_item(endpoint)
	_manual = _field("IP address or hostname and port", "127.0.0.1:8765 or wss://host:443")
	_button(_page, "Connect", _join_manual)
	_button(_page, "Update selected address", _edit_server)
	_button(_page, "Remove selected server", _remove_server)
	_button(_page, "Back", _show_online)


func _address() -> String:
	var address := _manual.text.strip_edges().trim_suffix("/")
	if not address.contains("://"):
		address = ("ws://" if address.begins_with("127.0.0.1:") else "wss://") + address
	return address


func _join_manual() -> void:
	await _join_endpoint(_address(), true)


func _join(index: int) -> void:
	if index >= 0 and index < _servers.size():
		await _join_endpoint(_servers[index], true)


func _edit_server() -> void:
	if _busy:
		return
	var selected := _list.get_selected_items()
	var endpoint := _address()
	if selected.is_empty() or not Accounts.secure_game_endpoint(endpoint) or endpoint == Config.official_server():
		_status.text = "Select a private server and enter a valid address."
		return
	_servers[selected[0]] = endpoint
	var error := _history.write(_account_id, _servers, Config.official_server())
	_show_private(error)


func _remove_server() -> void:
	if _busy:
		return
	var selected := _list.get_selected_items()
	if selected.is_empty():
		return
	_servers.remove_at(selected[0])
	var error := _history.write(_account_id, _servers, Config.official_server())
	_show_private(error)


func _join_endpoint(endpoint: String, private: bool) -> void:
	if _busy or _offline:
		return
	if not Accounts.secure_game_endpoint(endpoint):
		_status.text = "A valid secure server endpoint is required."
		return
	_busy = true
	var valid := await _refresh_identity()
	_busy = false
	if valid:
		_play(endpoint, private, false)


func _play(endpoint: String, private: bool, local: bool) -> void:
	if _offline and (not local or endpoint != _hosting.endpoint()):
		_show_main("Multiplayer is disabled in offline mode.")
		return
	_clear_page()
	var chat := ChatView.new()
	if _offline:
		chat.configure_offline(endpoint, _hosting.offline_secret())
	else:
		chat.configure_direct(endpoint, _session)
	chat.left.connect(_left.bind(private, local))
	if private:
		chat.joined.connect(_remember.bind(endpoint))
	add_child(chat)


func _remember(endpoint: String) -> void:
	var saved := _history.read(_account_id, Config.official_server())
	saved.erase(endpoint)
	saved.push_front(endpoint)
	var error := _history.write(_account_id, saved, Config.official_server())
	if not error.is_empty():
		push_warning(error)


func _left(reason: String, private: bool, local: bool) -> void:
	_busy = true
	if local and not await _hosting.stop(get_tree()):
		reason += " | Local server did not confirm a clean shutdown."
	_busy = false
	if reason.contains("invalid_session"):
		_clear_identity()
		_show_login("Session expired. Sign in again.")
	elif local:
		_show_main(reason)
	elif private:
		_show_private(reason)
	else:
		_show_online(reason)


func _logout() -> void:
	if _busy or _offline:
		return
	_busy = true
	await _oidc.sign_out(self)
	_clear_identity()
	_busy = false
	_show_login()


func _clear_identity() -> void:
	_session = ""
	_name = ""
	_account_id = ""
	_servers.clear()
	_saves.clear()


func _quit() -> void:
	_oidc.cancel()
	if _hosting.active():
		await _hosting.stop(get_tree())
	get_tree().quit()


func _error(result: Dictionary) -> String:
	return OIDC.login_error(str(result.get("error", "invalid_account_response")))
