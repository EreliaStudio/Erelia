extends SceneTree

const Menu = preload("res://applications/client/account_menu.gd")
const ChatView = preload("res://applications/client/chat_view.gd")
var _menu: Menu


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_menu = Menu.new()
	root.add_child(_menu)
	_menu._email.text = "visual@example.test"
	_menu._password.text = "Visual fixture password 2026"
	await _capture("login")
	await _menu._authenticate(true)
	if not await _wait(func() -> bool: return not _menu._session.is_empty() and _menu._servers.size() >= 1 and not _menu._busy):
		_fail("Register and directory")
		return
	_menu._manual.text = "127.0.0.1:8766"
	await _menu._add_server()
	if _menu._servers.size() != 2:
		_fail("Private endpoint")
		return
	await _capture("servers")
	_menu._manual.text = "127.0.0.1:8767"
	await _menu._add_server()
	if _menu._servers.size() != 3:
		_fail("Offline endpoint")
		return
	await _menu._join(2)
	if not await _wait(func() -> bool: return is_instance_valid(_menu._list) and _menu._status.text.contains("unavailable")):
		_fail("Offline server")
		return
	await _menu._join(1)
	if not await _wait(func() -> bool: return _chat_ready()):
		_fail("Private join")
		return
	var chat := _menu.get_child(0) as ChatView
	chat._input.text = "/ping"
	chat._submit()
	if not await _wait(func() -> bool: return chat._console.get_parsed_text().contains("Pong")):
		_fail("Ping")
		return
	await _capture("private-chat")
	chat._toggle_connection()
	if not await _wait(func() -> bool: return is_instance_valid(_menu._list) and _menu._servers.size() == 3):
		_fail("Return to directory")
		return
	await _menu._join(0)
	if not await _wait(func() -> bool: return _chat_ready()):
		_fail("Official join")
		return
	chat = _menu.get_child(0) as ChatView
	await _capture("official-chat")
	chat._toggle_connection()
	if not await _wait(func() -> bool: return is_instance_valid(_menu._list)):
		_fail("Return from official")
		return
	await _menu._logout()
	if not _menu._session.is_empty():
		_fail("Logout")
		return
	_menu._email.text = "visual@example.test"
	_menu._password.text = "Visual fixture password 2026"
	await _menu._authenticate(false)
	if not await _wait(func() -> bool: return not _menu._session.is_empty() and not _menu._busy):
		_fail("Login")
		return
	print("VISUAL_TEST_PASSED")
	quit()


func _chat_ready() -> bool:
	if _menu.get_child_count() == 0:
		return false
	var chat := _menu.get_child(0) as ChatView
	return chat != null and not chat._identity.is_empty()


func _capture(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png("res://build/evidence/" + name + ".png") != OK:
		_fail("Capture " + name)


func _wait(condition: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 10000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	return condition.call()


func _fail(label: String) -> void:
	push_error("Visual test failed: " + label)
	quit(1)
