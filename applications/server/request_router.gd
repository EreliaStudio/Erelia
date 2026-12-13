extends RefCounted

const Protocol = preload("res://shared/protocol.gd")
var _handlers: Dictionary = {}


func register(method: String, handler: Callable) -> void:
	assert(not _handlers.has(method))
	_handlers[method] = handler


func dispatch(account_id: String, message: Dictionary) -> Dictionary:
	var id := Protocol.request_id(message)
	if not Protocol.valid_request(message):
		return Protocol.failure(id, "invalid_request", "Invalid request envelope.")
	var method: String = message["method"]
	if not _handlers.has(method):
		return Protocol.failure(id, "unknown_method", "Unknown request method.")
	var handler: Callable = _handlers[method]
	return await handler.call(account_id, id, message["params"])
