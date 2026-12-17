extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")

var store := Store.new()
var nav := Navigation.new()
var profile := Profile.new()

func _initialize() -> void:
	call_deferred("_run")

func _fail(reason: String) -> void:
	push_error("NAV_STREAM: " + reason + " " + str(nav.stats()))
	nav.close()
	store.shutdown()
	quit(1)

func _stream() -> void:
	var wanted := nav.interests("world")
	for coordinate in wanted:
		if store.can_request(coordinate) and store.pending.size() < 4:
			store.request(coordinate)
	store.collect(wanted, Time.get_ticks_usec() + 3000)

func _wait(id: int, max_ms: int = 25000) -> Dictionary:
	var deadline := Time.get_ticks_msec() + max_ms
	while Time.get_ticks_msec() < deadline:
		_stream()
		nav.service(Time.get_ticks_usec() + 2000)
		var result: Variant = nav.poll(id)
		if result != null:
			return result
		await process_frame
	return {}

func _run() -> void:
	var catalog := Chunk.catalog("res://content")
	store.geometry = Geometry.new()
	if not store.geometry.configure("res://content", catalog.references).is_empty():
		_fail("catalog")
		return
	store.terrain.dimensions = Vector3i(32, 16, 16)
	store.terrain.flat = true
	store.terrain.codes = catalog.codes
	nav.attach_region("world", store)
	var a := Vector3(14.5, 8.003, 5.5)
	var b := Vector3(17.5, 8.003, 5.5)
	if not nav.retain_origin("world", "stay", a):
		_fail("retained origin")
		return
	var started := Time.get_ticks_usec()
	var id := nav.request_path("world", profile, a, b, "moving", 1)
	var path := await _wait(id)
	if path.get("status") != "ready" or path.points.size() < 4:
		_fail("X seam path: " + str(path))
		return
	var first_us := Time.get_ticks_usec() - started
	if not nav.valid_result(path) or not nav.validate_segment(path, profile, path.points[0], path.points[1]):
		_fail("valid segment")
		return
	var stamp := store.nav_stamp(Vector3i.RIGHT)
	# Rebuild with the identical bytes: ABA must have a different stamp.
	store._unload(Vector3i.RIGHT)
	if nav.valid_result(path):
		_fail("unload invalidation immediate")
		return
	var before: int = nav.stats().builds
	id = nav.request_path("world", profile, a, b, "moving", 2)
	path = await _wait(id)
	if path.get("status") != "ready" or store.nav_stamp(Vector3i.RIGHT) == stamp or nav.stats().builds <= before:
		_fail("reload and resume: " + str(path))
		return
	# Same unchanged query should reuse tiles, stable tie/order and path.
	before = nav.stats().builds
	id = nav.request_path("world", profile, a, b, "moving", 3)
	var cached := await _wait(id)
	if cached.get("status") != "ready" or cached.points != path.points or nav.stats().builds != before:
		_fail("deterministic cache reuse")
		return
	# Cancellation and a detached region lifetime must never republish.
	id = nav.request_path("world", profile, a, b, "moving", 4)
	nav.service(Time.get_ticks_usec() + 3000)
	nav.detach_region("world")
	nav.attach_region("world", store)
	nav.service(Time.get_ticks_usec() + 2000)
	if nav.poll(id) != null or nav.valid_result(cached):
		_fail("region lifetime cancellation")
		return
	for i in range(Navigation.MAX_REQUESTS):
		if nav.request_path("world", profile, a, b, "cap-%d" % i, 1) < 0:
			_fail("early queue rejection")
			return
	if nav.request_path("world", profile, a, b, "overflow", 1) >= 0:
		_fail("queue cap")
		return
	print("NAVIGATION_STREAM_METRICS ", JSON.stringify({"initial_path_us": first_us, "stats": nav.stats()}))
	nav.close()
	store.shutdown()
	print("NAVIGATION_STREAM_PASSED")
	quit()
