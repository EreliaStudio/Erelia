extends SceneTree

const ChatView = preload("res://applications/client/chat_view.gd")
var _views: Array[ChatView] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(1500, 640)
	var layout := HBoxContainer.new()
	root.add_child(layout)
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for index in range(3):
		var view := ChatView.new()
		view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		view.size_flags_vertical = Control.SIZE_EXPAND_FILL
		layout.add_child(view)
		_views.append(view)
		view._toggle_connection()
	if not await _wait(func() -> bool:
		for view in _views:
			if not view._status.text.contains("3 online"):
				return false
		return true):
		_fail("Connection")
		return
	_submit(0, "Hello everyone!")
	_submit(1, "Welcome to Erelia.")
	_submit(2, "All three clients are connected.")
	_submit(0, "/ping")
	_submit(1, "/players")
	_submit(2, "/echo Private console response")
	if not await _wait(func() -> bool:
		for view in _views:
			var chat := view._chat.get_parsed_text()
			if not chat.contains("Hello everyone!") or not chat.contains("Welcome to Erelia.") or not chat.contains("All three clients are connected."):
				return false
		return _views[0]._console.get_parsed_text().contains("Pong") and _views[1]._console.get_parsed_text().contains(_views[0]._identity) and _views[2]._console.get_parsed_text().contains("Private console response")):
		_fail("Chat and commands")
		return
	for view in _views:
		if view._chat.get_parsed_text().contains("Private console response"):
			_fail("Command leaked to public chat")
			return
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png("res://build/evidence/three-clients.png") != OK:
		_fail("Capture")
		return
	print("VISUAL_TEST_PASSED")
	quit()


func _submit(index: int, text: String) -> void:
	_views[index]._input.text = text
	_views[index]._submit()


func _wait(condition: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 5000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	return condition.call()


func _fail(label: String) -> void:
	push_error("Visual test failed: " + label)
	quit(1)
