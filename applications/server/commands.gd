extends RefCounted

const Protocol = preload("res://shared/protocol.gd")
var _commands: Dictionary = {}
var _players: Callable


func _init(players: Callable) -> void:
	_players = players
	_commands = {"ping": _ping, "help": _help, "players": _list_players, "echo": _echo}


func register(command: String, handler: Callable) -> void:
	assert(not _commands.has(command))
	_commands[command] = handler


func execute(identity: String, id: String, params: Dictionary) -> Dictionary:
	if params.size() != 1 or not Protocol.valid_text(params.get("text")):
		return Protocol.failure(id, "invalid_arguments", "Expected a command.")
	var text: String = params["text"]
	if not text.begins_with("/"):
		return Protocol.failure(id, "invalid_arguments", "Commands begin with /.")
	var parts := text.substr(1).split(" ", false, 1)
	if parts.is_empty() or not _commands.has(parts[0]):
		return Protocol.failure(id, "unknown_command", "Unknown command. Try /help.")
	var arguments := parts[1] if parts.size() > 1 else ""
	var handler: Callable = _commands[parts[0]]
	return await handler.call(identity, id, arguments)


func _ping(_identity: String, id: String, arguments: String) -> Dictionary:
	return _no_args(id, arguments, "Pong")


func _help(_identity: String, id: String, arguments: String) -> Dictionary:
	return _no_args(id, arguments, "/ping, /help, /players, /echo <text>")


func _list_players(_identity: String, id: String, arguments: String) -> Dictionary:
	return _no_args(id, arguments, ", ".join(_players.call()))


func _echo(_identity: String, id: String, arguments: String) -> Dictionary:
	if not Protocol.valid_text(arguments):
		return Protocol.failure(id, "invalid_arguments", "Usage: /echo <text>")
	return Protocol.response(id, {"text": arguments})


func _no_args(id: String, arguments: String, text: String) -> Dictionary:
	if not arguments.is_empty():
		return Protocol.failure(id, "invalid_arguments", "Unexpected arguments.")
	return Protocol.response(id, {"text": text})
