extends SceneTree

const Probe = preload("res://tests/world_probe.gd")
const PortalDriver = preload("res://tests/portal_driver.gd")


func _initialize() -> void:
	call_deferred("_run")


func _wait(condition: Callable, timeout_ms: int = 8000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	if condition.call():
		return true
	push_error("Storage test timeout")
	quit(1)
	return false


func _run() -> void:
	var a := Probe.new(root)
	var b := Probe.new(root)
	if not await a.join(root, 0, "A") or not await b.join(root, 1, "A"):
		quit(1)
		return
	if not await _wait(func() -> bool: return a.world_id == "world-2" and b.world_id == "world-1" and b.unlocked(1)):
		return
	if not await b.driver.enter_exploration() or not await b.driver.approach("world-2"):
		push_error("Storage portal approach")
		quit(1)
		return
	var portal := b.driver.portal("world-2")
	var entry := PortalDriver.point(portal["entry"])
	var normal := (entry - PortalDriver.point(portal["arrival"])).normalized()
	if not await b.driver.move_to(entry - normal * 0.85):
		quit(1)
		return
	print("STORAGE_CLIENTS_READY")
	var trigger := OS.get_environment("TEST_STORAGE_LOCKED")
	if not await _wait(func() -> bool: return FileAccess.file_exists(trigger)):
		return
	b.driver.last_error = ""
	b.driver.input(Vector2(normal.x, normal.z))
	# The external SQLite connection is holding the write lock. Other clients
	# must still be serviced while the database worker is waiting.
	if not await _wait(func() -> bool: return (b.driver.position - entry).dot(normal) > -0.5, 800):
		return
	var started := Time.get_ticks_msec()
	var ping := a.request("command.execute", {"text": "/ping"})
	if not await _wait(func() -> bool: return a.answered(ping, ""), 750):
		return
	if not b.driver.last_error.is_empty():
		push_error("Storage failure preceded unrelated ping")
		quit(1)
		return
	print("PING_DURING_STORAGE_LOCK_MS ", Time.get_ticks_msec() - started)
	if not await _wait(func() -> bool: return b.driver.last_error == "storage_unavailable"):
		return
	if b.world_id != "world-1":
		push_error("Failed storage changed live membership")
		quit(1)
		return
	print("STORAGE_LOCK_TEST_PASSED")
	if not await _wait(func() -> bool: return not FileAccess.file_exists(trigger)):
		return
	if not await b.driver.traverse("world-2"):
		push_error("Storage retry through physical portal failed")
		quit(1)
		return
	print("STORAGE_RECOVERY_TEST_PASSED")
	quit()
