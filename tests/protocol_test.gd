extends SceneTree

const Protocol = preload("res://shared/protocol.gd")
const Router = preload("res://applications/server/request_router.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var request := Protocol.request("1", "chat.send", {"text": "hello"})
	var router := Router.new()
	var valid := Protocol.valid_request(Protocol.decode(JSON.stringify(request).to_utf8_buffer()))
	valid = valid and not Protocol.valid_request({"v": 1})
	valid = valid and not Protocol.valid_text(" ")
	valid = valid and not Protocol.valid_text("a\nb")
	valid = valid and not Protocol.valid_text("x".repeat(513))
	valid = valid and (await router.dispatch("Player-1", request))["error"]["code"] == "unknown_method"
	if not valid:
		push_error("Protocol checks failed")
		quit(1)
		return
	print("PROTOCOL_TESTS_PASSED")
	quit()
