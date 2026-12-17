extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
const Motion = preload("res://shared/character_motion.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const CityState = preload("res://applications/server/world/city_state.gd")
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
	# A short walk inside one published chunk must not wait for an
	# unrelated neighbor. A seam walk still requires both publications.
	var local_wanted := {Vector3i.ZERO: 0}
	store.request(Vector3i.ZERO)
	var local_deadline := Time.get_ticks_msec() + 5000
	while not store.is_ready(Vector3i.ZERO) and Time.get_ticks_msec() < local_deadline:
		store.collect(local_wanted, Time.get_ticks_usec() + 3000)
		await process_frame
	var interior := nav.local_guard("world", Vector3(7.5, 8.003, 7.5), Vector3(8.5, 8.003, 7.5))
	if not nav.valid_result(interior) or store.is_ready(Vector3i.RIGHT):
		_fail("local walk waited for an unrelated chunk")
		return
	if not nav.local_guard("world", Vector3(15.0, 8.003, 7.5), Vector3(16.0, 8.003, 7.5)).is_empty():
		_fail("local seam walk accepted unknown terrain")
		return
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
	var seam := nav.local_guard("world", Vector3(15.0, 8.003, 7.5), Vector3(16.0, 8.003, 7.5))
	if not nav.valid_result(seam):
		_fail("local seam walk did not resume after publication")
		return
	var stamp := store.nav_stamp(Vector3i.RIGHT)
	# Rebuild with the identical bytes: ABA must have a different stamp.
	store._unload(Vector3i.RIGHT)
	if nav.valid_result(path) or nav.valid_result(seam):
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
	# Traverse the actual certified waypoints with the authoritative controller.
	var motion := Motion.new()
	motion.attach(store.physics.space)
	motion.position = cached.points[0]
	motion.grounded = true
	for index in range(1, cached.points.size()):
		var goal: Vector3 = cached.points[index]
		var offset := Vector2(goal.x - motion.position.x, goal.z - motion.position.z)
		for tick in range(15):
			motion.step(offset.normalized(), false, 1.0 / 60.0)
		if motion.position.distance_to(goal) > 0.18:
			motion.close()
			_fail("actor failed to traverse certified path")
			return
	motion.close()
	# Dispatch a cached search, then edit the terrain before collecting it.
	id = nav.request_path("world", profile, a, b, "moving", 4)
	nav.service(Time.get_ticks_usec() + 3000)
	var overlay := Overlay.new()
	var cells := {}
	for y in range(8, 16):
		for z in range(16):
			cells[Chunk.index(Vector3i(0, y, z))] = catalog.codes["voxels/stone-block.json"]
	overlay.patches[Vector3i.RIGHT] = {"columns": {}, "cells": cells, "stone": catalog.codes["voxels/stone-block.json"]}
	store.replace_city(overlay, CityState.initial())
	if nav.valid_result(cached):
		_fail("overlay must invalidate prior route immediately")
		return
	var blocked := await _wait(id)
	if blocked.get("status") != "unreachable" or nav.stats().stale == 0:
		_fail("overlay search race or wall path: " + str(blocked))
		return
	# Cancellation and a detached region lifetime must never republish.
	id = nav.request_path("world", profile, a, b, "moving", 5)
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
