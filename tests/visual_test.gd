extends SceneTree

const Menu = preload("res://applications/client/account_menu.gd")
const ChatView = preload("res://applications/client/chat_view.gd")
const Accounts = preload("res://shared/account_api.gd")
const Config = preload("res://shared/runtime_config.gd")
const Hosting = preload("res://applications/client/local_hosting.gd")
const History = preload("res://applications/client/private_server_history.gd")
var _menu: Menu


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	if not Config.initialize("client", PackedStringArray()).is_empty():
		_fail("Runtime configuration")
		return
	_menu = Menu.new()
	_menu._hosting = Hosting.new(OS.get_environment("TEST_LOCAL_SAVE_ROOT").path_join("visual"))
	_menu._history = History.new(OS.get_environment("TEST_LOCAL_SAVE_ROOT").path_join("history"))
	root.add_child(_menu)
	await _capture("login")
	# The existing regression authority supplies real tickets. Browser OIDC
	# login is exercised separately against the Keycloak deployment.
	var account := await Accounts.post(root, "/register", {"email": "visual@example.test", "password": "Visual fixture password 2026"})
	if account.has("error") or not account.has("account_id"):
		_fail("Fixture authentication")
		return
	_menu._accept_identity(account, account["session"])
	await _capture("main-menu")
	_menu._show_online()
	await _capture("online-menu")
	_menu._show_private()
	_menu._manual.text = "127.0.0.1:8767"
	await _menu._join_manual()
	if not await _wait(func() -> bool: return is_instance_valid(_menu._list) and _menu._status.text.contains("unavailable")):
		_fail("Offline server")
		return
	await _capture("unreachable-server")
	if not _menu._servers.is_empty():
		_fail("Unsuccessful connection added to history")
		return
	_menu._manual.text = "127.0.0.1:8766"
	await _menu._join_manual()
	if not await _wait(_chat_ready):
		_fail("Direct private join")
		return
	var chat := _menu.get_child(0) as ChatView
	chat._input.text = "/ping"
	chat._submit()
	if not await _wait(func() -> bool: return chat._console.get_parsed_text().contains("Pong")):
		_fail("Ping")
		return
	await _capture("private-chat")
	chat._toggle_connection()
	if not await _wait(func() -> bool: return is_instance_valid(_menu._list) and _menu._servers.size() == 1):
		_fail("Private history")
		return
	await _capture("private-servers")
	_menu._show_online()
	await _menu._join_official()
	if not await _wait(_chat_ready):
		_fail("Official join")
		return
	chat = _menu.get_child(0) as ChatView
	await _capture("official-chat")
	chat._toggle_connection()
	if not await _wait(func() -> bool: return not _chat_ready() and is_instance_valid(_menu._page)):
		_fail("Return from official")
		return
	_menu._show_main()
	_menu._show_new_game()
	_menu._manual.text = "Visual fixture world"
	await _capture("new-game")
	await _menu._create_local()
	if not await _wait(_chat_ready, 25000):
		_fail("New local game")
		return
	if not _menu._hosting.running():
		_fail("Local server process")
		return
	chat = _menu.get_child(0) as ChatView
	await _capture("local-game")
	chat._toggle_connection()
	if not await _wait(func() -> bool: return not _menu._hosting.active() and not _menu._busy, 25000):
		_fail("Local server shutdown")
		return
	_menu._show_saves()
	if _menu._saves.size() != 1:
		_fail("Local save listing")
		return
	await _capture("continue-game")
	await _menu._continue(0)
	if not await _wait(_chat_ready, 25000):
		_fail("Resume local game")
		return
	chat = _menu.get_child(0) as ChatView
	chat._toggle_connection()
	if not await _wait(func() -> bool: return not _menu._hosting.active() and not _menu._busy, 25000):
		_fail("Resumed server shutdown")
		return
	await _menu._logout()
	if not _menu._session.is_empty():
		_fail("Logout")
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
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png("res://build/evidence/" + name + ".png") != OK:
		_fail("Capture " + name)


func _wait(condition: Callable, timeout: int = 10000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	return condition.call()


func _fail(label: String) -> void:
	push_error("Visual test failed: " + label)
	quit(1)
