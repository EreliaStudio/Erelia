extends Node

const Server = preload("res://applications/server/server.gd")
const Menu = preload("res://applications/client/account_menu.gd")
const Config = preload("res://shared/runtime_config.gd")


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if OS.has_feature("content_studio") or args.has("--content-studio"):
		get_tree().change_scene_to_file.call_deferred("res://applications/content_studio/studio.tscn")
		return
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
		for arg in args:
			if arg.begins_with("--port="):
				port = arg.trim_prefix("--port=").to_int()
			elif arg.begins_with("--bind="):
				address = arg.trim_prefix("--bind=")
		if port < 1 or port > 65535:
			push_error("Invalid port")
			get_tree().quit(1)
			return
		var server := Server.new()
		add_child(server)
		if server.start(port, address) != OK:
			get_tree().quit(1)
	else:
		add_child(Menu.new())
