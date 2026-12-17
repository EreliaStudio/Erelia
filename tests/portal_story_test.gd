extends SceneTree

const ChatView = preload("res://applications/client/chat_view.gd")
const Accounts = preload("res://tests/account_fixtures.gd")
const Fixture = preload("res://tests/world_fixture_control.gd")
const OUT := "res://build/portal-evidence/"

var _client: ChatView
var _placements: Dictionary = {}
var _locked_rejections := 0
var _world_changes := 0
var _entity_id := ""
var _entity_changed := false
var _responses: Dictionary = {}
var _frame := 0
var _last_capture := 0
var _recording := false


func _initialize() -> void:
	call_deferred("_run")


func _record(message: Dictionary) -> void:
	if message.get("type") == "response":
		_responses[message["id"]] = message
		return
	if message.get("type") != "notification":
		return
	var data: Dictionary = message["data"]
	match message.get("event"):
		"exploration.reset":
			var id: String = data.get("entity_id", "")
			if id.is_empty() or (not _entity_id.is_empty() and id != _entity_id):
				_entity_changed = true
			_entity_id = id
		"exploration.portals":
			_placements[data["world_id"]] = data["portals"]
		"world.changed":
			_world_changes += 1
		"portal.failed":
			if data.get("code") == "world_locked":
				_locked_rejections += 1


func _run() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	if DisplayServer.get_name() != "headless":
		root.size = Vector2i(1280, 800)
	var ticket := await Accounts.ticket(root, 0, "A")
	_client = ChatView.new()
	_client.configure("ws://127.0.0.1:8765", ticket)
	root.add_child(_client)
	_client._connection.received.connect(_record)
	var exploration := _client._exploration
	if not await _wait(func() -> bool: return exploration._ready_to_move and _placements.has("world-1"), "initial world and portal"):
		return
	var remote := _client._connection.send_request("world.travel", {"world_id": "world-2"})
	if not await _wait(func() -> bool: return _responses.has(remote), "remote travel rejected"):
		return
	if _responses[remote].get("error", {}).get("code") != "unknown_method":
		_fail("obsolete public travel route is still registered")
		return
	var start: Dictionary = _placements["world-1"][0]
	var arrival := _point(start["arrival"])
	var entry := _point(start["entry"])
	var normal := (entry - arrival).normalized()
	if not _check_orientation(normal, "forward"):
		return
	var outside := arrival - normal * 3.0
	# Walk to a clear approach, then to the opening. The fixture never assigns
	# the player position or requests world.travel.
	if not await _walk(outside, "world-1"):
		return
	if not await _walk(arrival, "world-1"):
		return
	_recording = true
	await _hold(0.5)
	if not await _walk(entry, "world-1"):
		return
	if not await _wait(func() -> bool: return _locked_rejections == 1, "locked portal rejection"):
		return
	if exploration._world_id != "world-1" or _world_changes != 1:
		_fail("locked portal changed membership")
		return
	var stopped: Vector3 = exploration._position
	await _hold(0.5)
	if exploration._position.distance_to(stopped) > 0.3 or _locked_rejections != 1 or exploration._world_id != "world-1":
		_fail("standing in locked portal moved or retriggered")
		return
	if not await _walk(arrival, "world-1"):
		return
	if exploration._position.distance_to(arrival) > 0.6:
		_fail("locked portal retreat missed arrival")
		return
	if not OS.get_environment("TEST_PORTAL_ROTATION").is_empty():
		if not await _walk(entry, "world-1"):
			return
		if not await _wait(func() -> bool: return _locked_rejections == 2, "repeated locked rejection"):
			return
		if exploration._world_id != "world-1" or _world_changes != 1:
			_fail("second rejection changed membership")
			return
		if not await _walk(arrival, "world-1"):
			return
		if exploration._position.distance_to(arrival) > 0.6:
			_fail("second retreat missed arrival")
			return
	_recording = false
	if Fixture.complete("world-1") != OK:
		_fail("authoritative completion fixture")
		return
	if not await _wait(func() -> bool: return _client._world_panel.unlocked(1), "forward unlock"):
		return
	_recording = true
	await _hold(0.4)
	if not await _walk(entry + normal * 1.0, "world-1", true):
		return
	if not await _wait(func() -> bool: return exploration._world_id == "world-2" and exploration._ready_to_move and _placements.has("world-2"), "physical travel"):
		return
	var reciprocal: Dictionary = _placements["world-2"][0]
	var destination := _point(reciprocal["arrival"])
	if exploration._position.distance_to(destination) > 0.6:
		_fail("not at reciprocal arrival: " + str(exploration._position))
		return
	# Orient toward the reciprocal portal and keep the player outside it.
	var return_entry := _point(reciprocal["entry"])
	var heading := return_entry - destination
	if not _check_orientation(heading.normalized(), "reciprocal"):
		return
	exploration._yaw = atan2(-heading.x, -heading.z)
	await _hold(1.0)
	if exploration._world_id != "world-2" or _world_changes != 2:
		_fail("arrival retriggered the portal")
		return
	if not await _walk(return_entry, "world-2", true):
		return
	if not await _wait(func() -> bool: return exploration._world_id == "world-1" and exploration._ready_to_move, "physical return"):
		return
	if exploration._position.distance_to(arrival) > 0.6 or _world_changes != 3:
		_fail("reciprocal return")
		return
	await _hold(1.0)
	_recording = false
	if exploration._world_id != "world-1" or _world_changes != 3:
		_fail("return arrival retriggered the portal")
		return
	if _entity_id.is_empty() or _entity_changed:
		_fail("entity lifetime changed during World travel")
		return
	print("PORTAL_STORY_TEST_PASSED frames=", _frame)
	quit(0)


func _check_orientation(normal: Vector3, direction: String) -> bool:
	var value := OS.get_environment("TEST_PORTAL_ROTATION")
	if value.is_empty():
		return true
	var turns := int(value)
	var expected: Array[Vector3] = [Vector3.BACK, Vector3.RIGHT, Vector3.FORWARD, Vector3.LEFT]
	if not value.is_valid_int() or turns < 0 or turns >= expected.size() or not normal.is_equal_approx(expected[turns]):
		_fail("%s orientation: expected rotation %s, got %s" % [direction, value, normal])
		return false
	return true


func _point(values: Array) -> Vector3:
	return Vector3(values[0], values[1], values[2])


func _walk(target: Vector3, source: String, expect_transfer: bool = false) -> bool:
	var exploration := _client._exploration
	var deadline := Time.get_ticks_msec() + 120000
	while Time.get_ticks_msec() < deadline:
		if exploration._world_id != source:
			return expect_transfer
		if exploration._ready_to_move:
			var offset: Vector3 = target - exploration._position
			var horizontal := Vector2(offset.x, offset.z)
			if horizontal.length() < 0.20:
				_input(Vector2.ZERO)
				if not expect_transfer:
					return true
			else:
				var direction := horizontal.limit_length(1.0)
				exploration._yaw = atan2(-direction.x, -direction.y)
				exploration._pitch = 0.20
				_input(direction)
		await _capture_frame()
		await create_timer(0.10).timeout
	_fail("walk timeout " + str(target) + " at " + str(exploration._position))
	return false


func _input(direction: Vector2) -> void:
	_client._connection.send_request("exploration.input", {"x": direction.x, "z": direction.y, "jump": false})


func _hold(seconds: float) -> void:
	_input(Vector2.ZERO)
	var deadline := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < deadline:
		await _capture_frame()
		await create_timer(0.10).timeout


func _wait(condition: Callable, reason: String) -> bool:
	var deadline := Time.get_ticks_msec() + 90000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await _capture_frame()
		await process_frame
	if not condition.call():
		_fail(reason)
		return false
	return true


func _capture_frame() -> void:
	if not _recording or DisplayServer.get_name() == "headless":
		return
	if Time.get_ticks_msec() - _last_capture < 125:
		return
	_last_capture = Time.get_ticks_msec()
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png(OUT + "frames/%05d.png" % _frame) != OK:
		_fail("capture actual client frame")
		return
	_frame += 1


func _fail(reason: String) -> void:
	push_error("Portal story: " + reason)
	quit(1)
