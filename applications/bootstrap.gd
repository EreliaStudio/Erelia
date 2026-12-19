extends Node

const Server = preload("res://applications/server/server.gd")
const Menu = preload("res://applications/client/account_menu.gd")
const StudioApp = preload("res://applications/content_studio/studio_app.gd")
const Config = preload("res://shared/runtime_config.gd")

var _menu: Menu
var _studio: StudioApp


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var dedicated := OS.has_feature("dedicated_server") or args.has("--server")
	var error := Config.initialize("server" if dedicated else "client", args)
	if not error.is_empty():
		push_error(error)
		if not dedicated:
			OS.alert(error, "Erelia configuration")
		get_tree().quit(1)
		return
	if dedicated:
		var port := Config.server_port()
		var address := Config.server_bind()
		var local_id := ""
		var local_state := ""
		var local_owner := ""
		var local_auth_owner := ""
		var local_control := ""
		for arg in args:
			if arg.begins_with("--local-id="):
				local_id = arg.trim_prefix("--local-id=")
			elif arg.begins_with("--local-state="):
				local_state = arg.trim_prefix("--local-state=")
			elif arg.begins_with("--local-owner="):
				local_owner = arg.trim_prefix("--local-owner=")
			elif arg.begins_with("--local-auth-owner="):
				local_auth_owner = arg.trim_prefix("--local-auth-owner=")
			elif arg.begins_with("--local-control="):
				local_control = arg.trim_prefix("--local-control=")
			elif arg.begins_with("--port="):
				port = arg.trim_prefix("--port=").to_int()
			elif arg.begins_with("--bind="):
				address = arg.trim_prefix("--bind=")
		var local := not local_id.is_empty() and not local_state.is_empty() and not local_owner.is_empty() and not local_control.is_empty()
		if (not local and not (local_id + local_state + local_owner + local_control + local_auth_owner).is_empty()) or port < (0 if local else 1) or port > 65535:
			push_error("Invalid port")
			get_tree().quit(1)
			return
		var server := Server.new()
		add_child(server)
		if server.start(port, address, local_id, local_state, local_owner, local_control, args.has("--offline-local"), local_auth_owner) != OK:
			get_tree().quit(1)
	else:
		_menu = Menu.new()
		_menu.studio_requested.connect(_open_studio)
		add_child(_menu)


func _open_studio() -> void:
	if _studio != null:
		return
	_menu.suspend_for_studio()
	_studio = StudioApp.new()
	_studio.closed.connect(_close_studio)
	add_child(_studio)


func _close_studio() -> void:
	if _studio == null:
		return
	remove_child(_studio)
	_studio.queue_free()
	_studio = null
	_menu.resume_from_studio()
