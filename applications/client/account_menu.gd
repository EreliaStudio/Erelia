extends Control

signal studio_requested

const Offline = preload("res://shared/offline_session.gd")
const Accounts = preload("res://shared/account_api.gd")
const Config = preload("res://shared/runtime_config.gd")
const Remembered = preload("res://applications/client/remembered_session.gd")
const ChatView = preload("res://applications/client/chat_view.gd")
const Hosting = preload("res://applications/client/local_hosting.gd")
const History = preload("res://applications/client/private_server_history.gd")
const Backdrop = preload("res://applications/client/ui/menu_backdrop.gd")
const Palette = preload("res://applications/client/ui/game_theme.gd")

var _page: Control
var _status: Label
var _list: ItemList
var _manual: LineEdit
var _username_input: LineEdit
var _password_input: LineEdit
var _confirm_input: LineEdit
var _confirm_block: Control
var _form_title: Label
var _form_subtitle: Label
var _form_error: Label
var _signin_button: Button
var _offline_button: Button
var _mode_signin_button: Button
var _mode_register_button: Button
var _remember_login: CheckBox
var _session := ""
var _name := ""
var _account_id := ""
var _username := ""
var _storage_warning := false
var _register_mode := false
var _servers: Array[String] = []
var _saves: Array[Dictionary] = []
var _busy := false
var _offline := false
var _restore_pending := false
var _signing_in := false
var _hosting := Hosting.new()
var _history := History.new()
var _studio_active := false
var _screen := ""
var _settings_back: Callable = Callable()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = Palette.create_menu()
	get_tree().auto_accept_quit = false
	_show_home()
	_restore_session()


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
	_hosting.request_stop()


func _clear_page() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_page = null
	_status = null
	_list = null
	_manual = null
	_username_input = null
	_password_input = null
	_confirm_input = null
	_confirm_block = null
	_form_title = null
	_form_subtitle = null
	_form_error = null
	_signin_button = null
	_offline_button = null
	_mode_signin_button = null
	_mode_register_button = null
	_remember_login = null


func _panel_style(fill: Color, outline: Color, radius: int = 16, margin: int = 24) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = outline
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	style.content_margin_left = float(margin)
	style.content_margin_right = float(margin)
	style.content_margin_top = float(margin - 4)
	style.content_margin_bottom = float(margin - 4)
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.30)
	style.shadow_size = 18
	style.shadow_offset = Vector2(0.0, 5.0)
	return style


func _button(parent: Control, text: String, action: Callable, variant: String = "SecondaryButton", min_height: float = 44.0) -> Button:
	var button := Button.new()
	button.text = text
	button.theme_type_variation = variant
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size.y = min_height
	button.focus_mode = Control.FOCUS_ALL
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _field(parent: Control, title: String, placeholder: String) -> LineEdit:
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", Palette.MUTED)
	parent.add_child(label)
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.max_length = 254
	edit.custom_minimum_size.y = 42
	parent.add_child(edit)
	return edit


func _field_block(parent: Control, title: String, placeholder: String, secret: bool = false, max_length: int = 254) -> LineEdit:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", 2)
	parent.add_child(block)
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", Palette.MUTED)
	block.add_child(label)
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.max_length = max_length
	edit.secret = secret
	edit.custom_minimum_size.y = 36
	block.add_child(edit)
	return edit


func _caption(parent: Control, text: String, color: Color = Palette.MUTED, size: int = 12) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label


func _divider(parent: Control, text: String = "") -> void:
	if text.is_empty():
		var line := HSeparator.new()
		line.modulate = Color(0.55, 0.72, 0.9, 0.18)
		parent.add_child(line)
		return
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(row)
	var left := HSeparator.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.modulate = Color(0.55, 0.72, 0.9, 0.18)
	row.add_child(left)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", Palette.MUTED)
	row.add_child(label)
	var right := HSeparator.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.modulate = Color(0.55, 0.72, 0.9, 0.18)
	row.add_child(right)


func _pill(parent: Control, text: String, accent: Color = Palette.ACTIVE) -> PanelContainer:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(accent.r, accent.g, accent.b, 0.10)
	style.border_color = Color(accent.r, accent.g, accent.b, 0.38)
	style.set_border_width_all(1)
	style.set_corner_radius_all(14)
	style.content_margin_left = 10.0
	style.content_margin_right = 10.0
	style.content_margin_top = 5.0
	style.content_margin_bottom = 5.0
	panel.add_theme_stylebox_override("panel", style)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", accent)
	panel.add_child(label)
	parent.add_child(panel)
	return panel


func _build_top_bar() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.custom_minimum_size.y = 30
	var mark := ColorRect.new()
	mark.color = Palette.ACTIVE
	mark.custom_minimum_size = Vector2(4, 20)
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(mark)
	var brand := Label.new()
	brand.text = "ERELIA"
	brand.add_theme_font_size_override("font_size", 20)
	brand.add_theme_color_override("font_color", Color("#f4faff"))
	row.add_child(brand)
	var product := Label.new()
	product.text = "PLAYER CLIENT"
	product.add_theme_font_size_override("font_size", 10)
	product.add_theme_color_override("font_color", Palette.MUTED)
	product.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(product)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_pill(row, "v" + str(ProjectSettings.get_setting("application/config/version")), Palette.MUTED)
	return row


func _hero_column(parent: Control, eyebrow: String, title: String, subtitle: String, description: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 12)
	parent.add_child(box)
	_caption(box, eyebrow, Palette.ACTIVE, 12)
	var title_label := Label.new()
	title_label.text = title
	title_label.add_theme_font_size_override("font_size", 76)
	title_label.add_theme_color_override("font_color", Color("#f5fbff"))
	box.add_child(title_label)
	var subtitle_label := Label.new()
	subtitle_label.text = subtitle
	subtitle_label.add_theme_font_size_override("font_size", 21)
	subtitle_label.add_theme_color_override("font_color", Color("#b8d9ef"))
	subtitle_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(subtitle_label)
	var description_label := Label.new()
	description_label.text = description
	description_label.add_theme_font_size_override("font_size", 14)
	description_label.add_theme_color_override("font_color", Palette.MUTED)
	description_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	description_label.custom_minimum_size.x = 300
	box.add_child(description_label)
	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", 8)
	box.add_child(chips)
	_pill(chips, "WORLDS", Color("#8be0ff"))
	_pill(chips, "CREATOR", Color("#f1c27d"))
	_pill(chips, "OFFLINE READY", Color("#a8e6a1"))
	return box


func _card(parent: Control, width: float = 360.0) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(width, 0)
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	panel.add_theme_stylebox_override("panel", _panel_style(Color("#0d1d31"), Color("#2a4f72"), 16, 20))
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	return box


func _begin_screen(title: String = "", subtitle: String = "") -> VBoxContainer:
	_clear_page()
	_page = Control.new()
	_page.name = "Page"
	_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_page)
	var backdrop := Backdrop.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_page.add_child(backdrop)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 34)
	margin.add_theme_constant_override("margin_right", 34)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_bottom", 18)
	_page.add_child(margin)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 14)
	margin.add_child(column)
	column.add_child(_build_top_bar())
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 10)
	column.add_child(content)
	if not title.is_empty():
		var heading := Label.new()
		heading.text = title
		heading.add_theme_font_size_override("font_size", 34)
		heading.add_theme_color_override("font_color", Color("#f4faff"))
		content.add_child(heading)
	if not subtitle.is_empty():
		var sub := Label.new()
		sub.text = subtitle
		sub.add_theme_font_size_override("font_size", 14)
		sub.add_theme_color_override("font_color", Palette.MUTED)
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		content.add_child(sub)
	_status = Label.new()
	_status.name = "Status"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Palette.MUTED)
	_status.custom_minimum_size.y = 18
	column.add_child(_status)
	return content


func _set_status(message: String) -> void:
	if _status != null and is_instance_valid(_status):
		_status.text = message


func _set_form_error(message: String) -> void:
	if _form_error != null and is_instance_valid(_form_error):
		_form_error.text = message
		_form_error.visible = not message.is_empty()


func _show_home(message: String = "") -> void:
	if _studio_active:
		return
	_screen = "home"
	var content := _begin_screen()
	var columns := HBoxContainer.new()
	columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_theme_constant_override("separation", 28)
	content.add_child(columns)
	_hero_column(
		columns,
		"PLAY · BUILD · EXPLORE",
		"ERELIA",
		"A world shaped by its players.",
		"Enter a persistent voxel world, build something that lasts, and bring your friends along."
	)
	var card := _card(columns, 340.0)
	_caption(card, "START", Palette.ACTIVE, 12)
	var card_title := Label.new()
	card_title.text = "Ready when you are."
	card_title.add_theme_font_size_override("font_size", 26)
	card_title.add_theme_color_override("font_color", Color("#f4faff"))
	card_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.add_child(card_title)
	_caption(card, "Sign in to play online, or open the in-game Content Studio to author the world.", Palette.MUTED, 13)
	_button(card, "Play", _show_login, "PrimaryButton", 50.0)
	_button(card, "Content Studio", _request_studio, "SecondaryButton", 44.0)
	_divider(card)
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 8)
	card.add_child(footer)
	_button(footer, "Settings", func() -> void: _show_settings(_show_home), "GhostButton", 36.0)
	_button(footer, "Quit", _quit, "GhostButton", 36.0)
	_set_status(message)


func _show_login(message: String = "") -> void:
	if _studio_active:
		return
	_screen = "login"
	_register_mode = false
	var content := _begin_screen()
	var columns := HBoxContainer.new()
	columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_theme_constant_override("separation", 28)
	content.add_child(columns)
	_hero_column(
		columns,
		"ACCOUNT ACCESS",
		"ERELIA",
		"One account. Every world.",
		"Your username and password are sent directly to the Erelia account server. No browser tab, no redirect."
	)
	var card := _card(columns, 365.0)
	_form_title = Label.new()
	_form_title.text = "Sign in"
	_form_title.add_theme_font_size_override("font_size", 24)
	_form_title.add_theme_color_override("font_color", Color("#f4faff"))
	card.add_child(_form_title)
	_form_subtitle = Label.new()
	_form_subtitle.text = "Use your Erelia username and password."
	_form_subtitle.add_theme_font_size_override("font_size", 12)
	_form_subtitle.add_theme_color_override("font_color", Palette.MUTED)
	_form_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.add_child(_form_subtitle)
	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 6)
	card.add_child(mode_row)
	_mode_signin_button = _button(mode_row, "Sign in", func() -> void: _set_auth_mode(false), "PrimaryButton", 30.0)
	_mode_register_button = _button(mode_row, "Create account", func() -> void: _set_auth_mode(true), "SecondaryButton", 30.0)
	_form_error = Label.new()
	_form_error.visible = false
	_form_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_form_error.add_theme_font_size_override("font_size", 12)
	_form_error.add_theme_color_override("font_color", Color("#ff9ba6"))
	card.add_child(_form_error)
	_username_input = _field_block(card, "Username", "your username", false, 32)
	_username_input.name = "UsernameInput"
	_username_input.text_submitted.connect(func(_value: String) -> void: _focus_password_or_submit())
	_password_input = _field_block(card, "Password", "at least 15 characters", true, 128)
	_password_input.name = "PasswordInput"
	_password_input.text_submitted.connect(func(_value: String) -> void: _submit_auth())
	_confirm_input = _field_block(card, "Confirm password", "repeat your password", true, 128)
	_confirm_input.name = "ConfirmPasswordInput"
	_confirm_input.text_submitted.connect(func(_value: String) -> void: _submit_auth())
	_confirm_block = _confirm_input.get_parent()
	_confirm_block.visible = false
	_remember_login = CheckBox.new()
	_remember_login.text = "Keep me signed in on this device"
	_remember_login.add_theme_font_size_override("font_size", 13)
	_remember_login.disabled = not Remembered.supported()
	_remember_login.tooltip_text = "Uses Windows user-bound encryption. Leave unchecked on shared PCs."
	card.add_child(_remember_login)
	_signin_button = _button(card, "Sign in", _submit_auth, "PrimaryButton", 44.0)
	_divider(card, "OR")
	_offline_button = _button(card, "Play offline", _enter_offline, "SecondaryButton", 40.0)
	_button(card, "Back", _show_home, "GhostButton", 30.0)
	_set_status(message)
	_update_auth_mode()
	_update_auth_controls()


func _focus_password_or_submit() -> void:
	if _password_input != null:
		_password_input.grab_focus()


func _set_auth_mode(register: bool) -> void:
	if _signing_in:
		return
	_register_mode = register
	_update_auth_mode()


func _update_auth_mode() -> void:
	if _form_title != null:
		_form_title.text = "Create account" if _register_mode else "Sign in"
	if _form_subtitle != null:
		_form_subtitle.text = "Choose a username and a password of at least 15 characters." if _register_mode else "Use your Erelia username and password."
	if _signin_button != null:
		_signin_button.text = "Create account" if _register_mode else "Sign in"
	if _confirm_block != null:
		_confirm_block.visible = _register_mode
	if _mode_signin_button != null:
		_mode_signin_button.theme_type_variation = "SecondaryButton" if _register_mode else "PrimaryButton"
	if _mode_register_button != null:
		_mode_register_button.theme_type_variation = "PrimaryButton" if _register_mode else "SecondaryButton"
	_set_form_error("")


func _update_auth_controls() -> void:
	var disabled := _busy or _signing_in
	if _signin_button != null:
		_signin_button.disabled = disabled
	if _offline_button != null:
		_offline_button.disabled = _signing_in
	if _username_input != null:
		_username_input.editable = not disabled
	if _password_input != null:
		_password_input.editable = not disabled
	if _confirm_input != null:
		_confirm_input.editable = not disabled
	if _mode_signin_button != null:
		_mode_signin_button.disabled = disabled
	if _mode_register_button != null:
		_mode_register_button.disabled = disabled
	if _remember_login != null:
		_remember_login.disabled = disabled or not Remembered.supported()


func _submit_auth() -> void:
	if _busy or _signing_in:
		return
	var username := _username_input.text.strip_edges() if _username_input != null else ""
	var password := _password_input.text if _password_input != null else ""
	if username.is_empty():
		_set_form_error("Enter your username.")
		_set_status("")
		return
	if password.length() < 15:
		_set_form_error("Password must contain at least 15 characters.")
		_set_status("")
		return
	if _register_mode and _confirm_input != null and _confirm_input.text != password:
		_set_form_error("Passwords do not match.")
		_set_status("")
		return
	_signing_in = true
	_busy = true
	_set_form_error("")
	_set_status("Creating account..." if _register_mode else "Signing in...")
	_update_auth_controls()
	var path := "/register" if _register_mode else "/login"
	var result := await Accounts.post(self, path, {"username": username, "password": password})
	_signing_in = false
	_busy = false
	if result.has("error"):
		_update_auth_controls()
		_set_form_error(_account_error(result))
		_set_status("")
		return
	var token := str(result.get("session", ""))
	if token.is_empty():
		_update_auth_controls()
		_set_form_error("The account server returned an invalid response.")
		_set_status("")
		return
	_storage_warning = false
	if _remember_login != null and _remember_login.button_pressed and Remembered.supported():
		if not await Remembered.save(self, token):
			_storage_warning = true
			Remembered.forget()
	_username = username
	_accept_identity(result, token)


func _enter_offline() -> void:
	if _busy and not _restore_pending:
		return
	_offline = true
	_busy = false
	_session = ""
	_account_id = Offline.OWNER
	_name = Offline.NAME
	_username = Offline.NAME
	_show_main()


func _leave_offline() -> void:
	if _restore_pending:
		return
	_offline = false
	_clear_identity()
	_show_login()


func _accept_identity(identity: Dictionary, token: String) -> void:
	_busy = false
	_account_id = str(identity.get("account_id", ""))
	_name = str(identity.get("name", "Player"))
	if identity.has("username"):
		_username = str(identity["username"])
	_session = token
	_offline = false
	_show_main("Signed in, but this device could not securely save the session." if _storage_warning else "")


func _restore_session() -> void:
	_busy = true
	_restore_pending = true
	var restore_error := ""
	_set_status("Checking for a saved session...")
	if Remembered.supported():
		var saved := await Remembered.load_token(self)
		if _offline or _studio_active:
			_restore_pending = false
			_busy = false
			return
		if not saved.is_empty():
			var identity := await Accounts.post(self, "/identity", {}, saved)
			if _offline or _studio_active:
				_restore_pending = false
				_busy = false
				return
			if not identity.has("error") and identity.get("account_id") is String:
				_restore_pending = false
				_busy = false
				_session = saved
				_accept_identity(identity, saved)
				return
			if str(identity.get("error", "")) != "account_service_unavailable":
				Remembered.forget()
			else:
				restore_error = _account_error(identity)
	_restore_pending = false
	_busy = false
	if _screen == "home" or _screen == "login":
		_set_status(restore_error)
		_update_auth_controls()


func _show_main(message: String = "") -> void:
	if _busy:
		return
	_screen = "main"
	var content := _begin_screen()
	var columns := HBoxContainer.new()
	columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_theme_constant_override("separation", 24)
	content.add_child(columns)
	var main_column := VBoxContainer.new()
	main_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main_column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main_column.alignment = BoxContainer.ALIGNMENT_CENTER
	main_column.add_theme_constant_override("separation", 12)
	columns.add_child(main_column)
	_caption(main_column, "MAIN MENU", Palette.ACTIVE, 12)
	var heading := Label.new()
	var greeting_name := _username if not _username.is_empty() else _name
	heading.text = "Welcome back, " + (greeting_name if not greeting_name.is_empty() else "player") + "."
	heading.add_theme_font_size_override("font_size", 34)
	heading.add_theme_color_override("font_color", Color("#f4faff"))
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	main_column.add_child(heading)
	_caption(main_column, "Choose a world to continue, or start a new one.", Palette.MUTED, 14)
	var actions := VBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.custom_minimum_size.x = 360
	main_column.add_child(actions)
	_button(actions, "Continue Game", _show_saves, "PrimaryButton", 50.0)
	_button(actions, "New Game", _show_new_game, "SecondaryButton", 44.0)
	if not _offline:
		_button(actions, "Online", _show_online, "SecondaryButton", 44.0)
	_button(actions, "Content Studio", _request_studio, "SecondaryButton", 44.0)
	_set_status(message)

	var profile := _card(columns, 275.0)
	_caption(profile, "ACCOUNT", Palette.ACTIVE, 12)
	var avatar_row := HBoxContainer.new()
	avatar_row.add_theme_constant_override("separation", 12)
	profile.add_child(avatar_row)
	var avatar := PanelContainer.new()
	avatar.custom_minimum_size = Vector2(44, 44)
	avatar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	avatar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var avatar_style := StyleBoxFlat.new()
	avatar_style.bg_color = Color("#193957")
	avatar_style.border_color = Color("#64c8ff")
	avatar_style.set_border_width_all(1)
	avatar_style.set_corner_radius_all(22)
	avatar_style.content_margin_left = 0.0
	avatar_style.content_margin_right = 0.0
	avatar_style.content_margin_top = 0.0
	avatar_style.content_margin_bottom = 0.0
	avatar.add_theme_stylebox_override("panel", avatar_style)
	var initial := Label.new()
	initial.text = (_username if not _username.is_empty() else _name).substr(0, 1).to_upper()
	initial.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	initial.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	initial.add_theme_font_size_override("font_size", 20)
	initial.add_theme_color_override("font_color", Color("#c9f1ff"))
	avatar.add_child(initial)
	avatar_row.add_child(avatar)
	var name_box := VBoxContainer.new()
	name_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_box.add_theme_constant_override("separation", 2)
	avatar_row.add_child(name_box)
	var display_name := Label.new()
	display_name.text = _username if not _username.is_empty() else _name
	display_name.add_theme_font_size_override("font_size", 16)
	display_name.add_theme_color_override("font_color", Color("#f4faff"))
	display_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_box.add_child(display_name)
	_caption(name_box, "OFFLINE MODE" if _offline else "ONLINE ACCOUNT", Palette.MUTED, 11)
	_divider(profile)
	_caption(profile, "CONNECTION", Palette.MUTED, 11)
	var connection_text := "Local worlds only" if _offline else Config.account_url()
	var connection_label := Label.new()
	connection_label.text = connection_text
	connection_label.add_theme_font_size_override("font_size", 12)
	connection_label.add_theme_color_override("font_color", Color("#b8d9ef"))
	connection_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	profile.add_child(connection_label)
	var server_label := Label.new()
	server_label.text = Config.official_server() if not _offline else "Private local server"
	server_label.add_theme_font_size_override("font_size", 12)
	server_label.add_theme_color_override("font_color", Palette.MUTED)
	server_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	profile.add_child(server_label)
	_divider(profile)
	_button(profile, "Settings", func() -> void: _show_settings(_show_main), "GhostButton", 34.0)
	if _offline:
		_button(profile, "Back to sign in", _leave_offline, "GhostButton", 34.0)
	else:
		_button(profile, "Logout", _logout, "GhostButton", 34.0)
	_button(profile, "Quit", _quit, "GhostButton", 34.0)


func _show_settings(return_to: Callable = Callable()) -> void:
	if _busy:
		return
	_screen = "settings"
	_settings_back = return_to if return_to.is_valid() else _show_main
	var content := _begin_screen("Settings", "Runtime configuration loaded at startup.")
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_child(row)
	var card := _card(row, 520.0)
	_caption(card, "CONNECTION", Palette.ACTIVE, 12)
	_settings_row(card, "Account service", Config.account_url())
	_settings_row(card, "Official server", Config.official_server())
	_settings_row(card, "Session mode", "Offline" if _offline else "Direct username / password")
	_divider(card)
	_button(card, "Back", func() -> void: _settings_back.call(), "SecondaryButton", 42.0)
	_set_status("")


func _settings_row(parent: Control, title: String, value: String) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	parent.add_child(box)
	_caption(box, title.to_upper(), Palette.MUTED, 11)
	var label := Label.new()
	label.text = value if not value.is_empty() else "Not configured"
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", Color("#e6f3ff"))
	label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	box.add_child(label)


func _show_new_game() -> void:
	if _busy:
		return
	_screen = "new_game"
	var content := _begin_screen("New Game", "Create a local world and launch a private server.")
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_child(row)
	var card := _card(row, 460.0)
	_caption(card, "LOCAL WORLD", Palette.ACTIVE, 12)
	_manual = _field(card, "World name", "My World")
	_manual.name = "WorldNameInput"
	_manual.text_submitted.connect(func(_value: String) -> void: _create_local())
	_button(card, "Create and play", _create_local, "PrimaryButton", 46.0)
	_button(card, "Back", _show_main, "GhostButton", 36.0)
	_set_status("")


func _create_local() -> void:
	if _busy:
		return
	var result := _hosting.create(_account_id, _manual.text)
	if result.has("error"):
		_set_status(str(result["error"]))
		return
	await _start_local(result["id"])


func _show_saves(message: String = "") -> void:
	if _busy:
		return
	_screen = "saves"
	var content := _begin_screen("Continue Game", "Resume a local world.")
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_child(row)
	var card := _card(row, 560.0)
	_saves = _hosting.saves(_account_id)
	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(0, 230)
	_list.item_activated.connect(_continue)
	card.add_child(_list)
	for save in _saves:
		_list.add_item(str(save["name"]))
	if _saves.is_empty():
		_caption(card, "No local worlds yet. Create one from New Game.", Palette.MUTED, 13)
	_set_status(message if not message.is_empty() else ("No local worlds yet." if _saves.is_empty() else ""))
	_button(card, "Play", _continue_selected, "PrimaryButton", 44.0)
	_button(card, "Back", _show_main, "GhostButton", 36.0)


func _continue_selected() -> void:
	var selected := _list.get_selected_items()
	if selected.is_empty():
		_set_status("Select a world first.")
		return
	await _continue(selected[0])


func _continue(index: int) -> void:
	if not _busy and index >= 0 and index < _saves.size():
		await _start_local(_saves[index]["id"])


func _refresh_identity() -> bool:
	if _offline:
		return true
	if _session.is_empty():
		_show_login("Session expired. Sign in again.")
		return false
	return true


func _start_local(id: String) -> void:
	_busy = true
	if not await _refresh_identity():
		_busy = false
		if _screen == "login":
			_update_auth_controls()
		return
	_set_status("Starting local server...")
	var started := await _hosting.start(get_tree(), _account_id, id, _offline)
	_busy = false
	if started.has("error"):
		_set_status(str(started["error"]))
		return
	_play(started["endpoint"], false, true)


func _show_online(message: String = "") -> void:
	if _busy or _offline:
		return
	_screen = "online"
	var content := _begin_screen("Online", "Choose how you want to connect.")
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 18)
	content.add_child(row)
	var official := _card(row, 310.0)
	_caption(official, "OFFICIAL SERVER", Palette.ACTIVE, 12)
	var official_title := Label.new()
	official_title.text = Config.official_server()
	official_title.add_theme_font_size_override("font_size", 16)
	official_title.add_theme_color_override("font_color", Color("#f4faff"))
	official_title.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	official.add_child(official_title)
	_caption(official, "Join the configured public world.", Palette.MUTED, 13)
	_button(official, "Join Official Server", _join_official, "PrimaryButton", 44.0)
	var private := _card(row, 310.0)
	_caption(private, "PRIVATE SERVERS", Color("#f1c27d"), 12)
	_caption(private, "Direct connection by address", Color("#f4faff"), 16)
	_caption(private, "Return to a saved endpoint or add a new one.", Palette.MUTED, 13)
	_button(private, "Connect to Private Server", _show_private, "SecondaryButton", 44.0)
	_button(content, "Back", _show_main, "GhostButton", 36.0)
	_set_status(message)


func _join_official() -> void:
	await _join_endpoint(Config.official_server(), false)


func _show_private(message: String = "") -> void:
	if _busy:
		return
	_screen = "private"
	var content := _begin_screen("Private Servers", "Connect directly to a server address.")
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_child(row)
	var card := _card(row, 580.0)
	_caption(card, "RECENT SERVER ADDRESSES", Palette.ACTIVE, 12)
	_servers = _history.read(_account_id, Config.official_server())
	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(0, 170)
	_list.item_activated.connect(_join)
	_list.item_selected.connect(func(index: int) -> void: _manual.text = _servers[index])
	card.add_child(_list)
	for endpoint in _servers:
		_list.add_item(endpoint)
	_manual = _field(card, "IP address or hostname and port", "127.0.0.1:8765 or wss://host:443")
	_manual.name = "ServerAddressInput"
	_button(card, "Connect", _join_manual, "PrimaryButton", 44.0)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	card.add_child(actions)
	_button(actions, "Update selected address", _edit_server, "GhostButton", 36.0)
	_button(actions, "Remove selected server", _remove_server, "GhostButton", 36.0)
	_button(card, "Back", _show_online, "GhostButton", 36.0)
	_set_status(message)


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
		_set_status("Select a private server and enter a valid address.")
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
		_set_status("A valid secure server endpoint is required.")
		return
	_busy = true
	var valid := await _refresh_identity()
	_busy = false
	if _screen == "login":
		_update_auth_controls()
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
	if not _session.is_empty():
		await Accounts.post(self, "/logout", {}, _session)
	Remembered.forget()
	_clear_identity()
	_busy = false
	_show_login()


func _clear_identity() -> void:
	_session = ""
	_name = ""
	_account_id = ""
	_username = ""
	_servers.clear()
	_saves.clear()


func _quit() -> void:
	if _hosting.active():
		await _hosting.stop(get_tree())
	get_tree().quit()


func _account_error(result: Dictionary) -> String:
	var code := str(result.get("error", "invalid_account_response"))
	match code:
		"invalid_credentials":
			return "Incorrect username or password."
		"registration_unavailable":
			return "This username is already taken."
		"invalid_credentials_format":
			return "Use 3–32 letters, digits, underscores or hyphens for the username and at least 15 characters for the password."
		"rate_limited":
			return "Too many attempts. Wait a minute and try again."
		"account_service_unavailable", "identity_service_unavailable":
			return "Cannot reach the account server. Check your connection and try again."
		"secure_account_endpoint_required":
			return "The account server must use HTTPS."
		"invalid_credentials_format_error":
			return "Check your username and password."
		_:
			return code.replace("_", " ").capitalize() + "."


func _error(result: Dictionary) -> String:
	return _account_error(result)
