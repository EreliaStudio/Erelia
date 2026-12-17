extends SceneTree

const ChatView = preload("res://applications/client/chat_view.gd")
const Accounts = preload("res://tests/account_fixtures.gd")
const Fixture = preload("res://tests/world_fixture_control.gd")
const PortalDriver = preload("res://tests/portal_driver.gd")


func _initialize() -> void:
	call_deferred("_run")


func _wait(condition: Callable, reason: String) -> bool:
	var deadline := Time.get_ticks_msec() + 30000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not condition.call():
		push_error("World visual: " + reason)
		quit(1)
		return false
	return true


func _capture(filename: String) -> bool:
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	return image != null and image.save_png("res://build/evidence/" + filename + ".png") == OK


func _run() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(1500, 680)
	var layout := HBoxContainer.new()
	root.add_child(layout)
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var views: Array[ChatView] = []
	var drivers: Array[PortalDriver] = []
	for index in range(2):
		var ticket := await Accounts.ticket(root, index, "A")
		var view := ChatView.new()
		view.configure("ws://127.0.0.1:8765", ticket)
		view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		view.size_flags_vertical = Control.SIZE_EXPAND_FILL
		layout.add_child(view)
		view._tabs.current_tab = 1
		views.append(view)
		drivers.append(PortalDriver.new(view._connection))
	var a := views[0]
	var b := views[1]
	if not await _wait(func() -> bool: return a._world_panel._current == "world-1" and b._world_panel._current == "world-1" and a._world_panel._members.item_count == 2 and b._world_panel._members.item_count == 2, "initial clients"):
		return
	if not await _wait(func() -> bool:
		return a._exploration._ready_to_move and b._exploration._ready_to_move and a._exploration._avatars.has(b._exploration._local_entity_id) and b._exploration._avatars.has(a._exploration._local_entity_id),
		"two local exploration observers"):
		return
	if not await _capture("worlds-locked"):
		quit(1)
		return
	if Fixture.complete("world-1") != OK:
		quit(1)
		return
	if not await _wait(func() -> bool: return a._world_panel.unlocked(1) and b._world_panel.unlocked(1), "unlock"):
		return
	a._tabs.current_tab = 0
	if not await drivers[0].traverse("world-2"):
		push_error("Physical portal visual test failed")
		quit(1)
		return
	if not await _wait(func() -> bool: return a._world_panel._current == "world-2" and a._world_panel._members.item_count == 1 and b._world_panel._members.item_count == 1, "split"):
		return
	if not await _wait(func() -> bool:
		return a._exploration._world_id == "world-2" and a._exploration._ready_to_move and a._exploration._chunks.size() >= 10 and b._exploration._ready_to_move and not b._exploration._avatars.has(a._exploration._local_entity_id) and not a._exploration._avatars.has(b._exploration._local_entity_id),
		"cross-world chunks and visibility"):
		return
	a._tabs.current_tab = 0
	b._tabs.current_tab = 0
	if not await _capture("exploration-worlds-separated"):
		quit(1)
		return
	a._tabs.current_tab = 1
	b._tabs.current_tab = 1
	a._input.text = "Hello from World 2!"
	a._submit()
	if not await _wait(func() -> bool: return b._chat.get_parsed_text().contains("Hello from World 2!"), "global chat"):
		return
	if not await _capture("worlds-split"):
		quit(1)
		return
	print("WORLD_VISUAL_TESTS_PASSED")
	quit()
