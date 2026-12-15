extends SceneTree

const Probe = preload("res://tests/world_probe.gd")
const Fixture = preload("res://tests/world_fixture_control.gd")
const PortalDriver = preload("res://tests/portal_driver.gd")


func _initialize() -> void:
	call_deferred("_run")


func _wait(condition: Callable, reason: String) -> bool:
	var deadline := Time.get_ticks_msec() + 8000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not condition.call():
		push_error("World integration: " + reason)
		quit(1)
		return false
	return true


func _request(probe: Probe, method: String, params: Dictionary, code: String = "") -> bool:
	var id := probe.request(method, params)
	return await _wait(func() -> bool: return probe.answered(id, code), method + " " + code)


func _traverse(probe: Probe, destination: String, expected_error: String = "") -> bool:
	if await probe.driver.traverse(destination, expected_error):
		return true
	push_error("Physical portal traversal failed: " + destination + " " + expected_error)
	quit(1)
	return false


func _check_rotated_clearance() -> bool:
	var entry := Vector3(32.5, 4.5, 32.5)
	var center := Vector2(entry.x, entry.z)
	for normal: Vector2 in [Vector2.DOWN, Vector2.RIGHT, Vector2.UP, Vector2.LEFT]:
		var axis := Vector3(normal.x, 0.0, normal.y)
		var arrival := entry - axis * 2.0
		arrival.y = 2.0
		var rear := arrival + axis * 4.0
		var facing := PortalDriver.horizontal_normal(entry, arrival)
		var obstacle := PortalDriver.exclusion(center, facing)
		var tangent := Vector2(-normal.y, normal.x)
		if facing != normal or not obstacle.has_point(center + tangent * 3.0) or obstacle.has_point(center + normal * 2.0):
			push_error("Portal fixture incorrect normal or clearance: normal=%s" % normal)
			return false
		if PortalDriver.retreat_point(entry, arrival, entry - axis * 0.5) != arrival:
			push_error("Portal fixture front retreat: normal=%s" % normal)
			return false
		if PortalDriver.retreat_point(entry, arrival, entry + axis * 0.5) != rear:
			push_error("Portal fixture rear retreat: normal=%s" % normal)
			return false
		var obstacles: Array[Rect2] = [obstacle]
		var start := Vector2(rear.x, rear.z)
		var target := Vector2(arrival.x, arrival.z)
		var path := PortalDriver.route(start, target, Rect2(0.5, 0.5, 63, 63), obstacles)
		if path.size() < 3 or path[0] != start or path[path.size() - 1] != target:
			push_error("Portal fixture missing detour: normal=%s" % normal)
			return false
		for index in range(1, path.size()):
			if not PortalDriver._clear_segment(path[index - 1], path[index], obstacles):
				push_error("Portal fixture detour intersects frame: normal=%s" % normal)
				return false
	return true


func _run() -> void:
	if not _check_rotated_clearance():
		push_error("Portal fixture clearance or retreat failed for a quarter-turn orientation")
		quit(1)
		return
	# A second portal behind the reciprocal arrival must not cause an
	# immediate unintended return through the first portal.
	var obstacles: Array[Rect2] = [PortalDriver.exclusion(Vector2(114.5, 35.5), Vector2.DOWN),
		PortalDriver.exclusion(Vector2(16.5, 223.5), Vector2.DOWN)]
	var start := Vector2(114.5, 33.5)
	var target := Vector2(16.5, 221.5)
	var path := PortalDriver.route(start, target, Rect2(0.5, 0.5, 255, 255), obstacles)
	if path.size() < 3 or path[0] != start or path[path.size() - 1] != target:
		push_error("Portal fixture path must avoid the reciprocal trigger")
		quit(1)
		return
	for index in range(1, path.size()):
		if not PortalDriver._clear_segment(path[index - 1], path[index], obstacles):
			push_error("Portal fixture path intersects a trigger or frame")
			quit(1)
			return
	var a := Probe.new(root)
	var b := Probe.new(root)
	var other := Probe.new(root)
	if not await a.join(root, 0, "A") or not await b.join(root, 1, "A") or not await other.join(root, 0, "B"):
		quit(1)
		return
	if OS.get_environment("TEST_WORLD_RESTART") == "1":
		if not await _wait(func() -> bool: return a.world_id == "world-3" and a.unlocked(2) and b.world_id == "world-1" and b.unlocked(2) and other.world_id == "world-1" and not other.unlocked(1), "restart restores progression and membership"):
			return
		if not await a.driver.enter_exploration():
			push_error("Restart exploration unavailable")
			quit(1)
			return
		if not await _traverse(a, "world-2"):
			return
		if not await _request(a, "world.travel", {"world_id": "world-1"}, "unknown_method"):
			return
		if not await _wait(func() -> bool: return a.world_id == "world-2", "return after restart"):
			return
		print("WORLD_RESTART_TESTS_PASSED")
		quit()
		return
	if not await _wait(func() -> bool: return a.world_id == "world-1" and b.world_id == "world-1" and other.world_id == "world-1" and a.members.size() == 2 and b.members.size() == 2 and other.members.size() == 1 and a.catalog.size() == 3 and not a.unlocked(1), "starting World"):
		return
	if not await a.driver.enter_exploration():
		push_error("Initial exploration unavailable")
		quit(1)
		return
	if not await _traverse(a, "world-2", "world_locked"):
		return
	if not await _request(a, "world.travel", {"world_id": "world-2"}, "unknown_method"):
		return
	if not await _request(a, "world.travel", {"world_id": "unknown"}, "unknown_method"):
		return
	if not await _request(a, "world.unlock", {"world_id": "world-2"}, "unknown_method"):
		return
	if Fixture.complete("world-1") != OK:
		quit(1)
		return
	if not await _wait(func() -> bool: return a.unlocked(1) and b.unlocked(1) and not a.unlocked(2) and not other.unlocked(1), "shared unlock and isolated server"):
		return
	var late := Probe.new(root)
	if not await late.join(root, 2, "A"):
		quit(1)
		return
	if not await _wait(func() -> bool: return late.world_id == "world-1" and late.unlocked(1) and a.members.size() == 3, "new player inherits unlock"):
		return
	if not await _request(a, "world.travel", {"world_id": "world-2"}, "unknown_method") or not await _traverse(a, "world-2"):
		return
	if not await _wait(func() -> bool: return a.world_id == "world-2" and a.members == [a.identity] and b.members.size() == 2 and not a.identity in b.members, "split presence"):
		return
	if not await _request(a, "chat.send", {"text": "Global across Worlds"}):
		return
	if not await _wait(func() -> bool: return b.saw_chat("Global across Worlds") and late.saw_chat("Global across Worlds"), "global chat retained"):
		return
	if not await _traverse(a, "world-3", "world_locked"):
		return
	if Fixture.complete("world-2") != OK:
		quit(1)
		return
	if not await _wait(func() -> bool: return a.unlocked(2) and b.unlocked(2) and not other.unlocked(1), "second unlock"):
		return
	if not await _request(b, "world.travel", {"world_id": "world-3"}, "unknown_method"):
		return
	if not await _traverse(a, "world-1"):
		return
	if not await _wait(func() -> bool: return a.world_id == "world-1" and a.members.size() == 3, "return portal"):
		return
	if not await _traverse(a, "world-2") or not await _traverse(a, "world-3"):
		return
	if not await _wait(func() -> bool: return a.world_id == "world-3" and a.members == [a.identity], "frontier reached"):
		return
	if not a.presence_is_local() or not b.presence_is_local() or not late.presence_is_local() or other.saw_chat("Global across Worlds"):
		push_error("World event leaked")
		quit(1)
		return
	a.client.disconnect_from_server()
	if not await _wait(func() -> bool: return a.status == "Disconnected", "disconnect"):
		return
	if not await a.join(root, 0, "A"):
		quit(1)
		return
	if not await _wait(func() -> bool: return a.world_id == "world-3" and a.members == [a.identity], "reconnect last World"):
		return
	if not await a.driver.enter_exploration():
		quit(1)
		return
	if a.driver.position.distance_to(PortalDriver.point(a.driver.portal("world-2")["arrival"])) > 0.7:
		push_error("Reconnect did not restore the portal arrival.")
		quit(1)
		return
	print("WORLD_NETWORK_TESTS_PASSED")
	quit()
