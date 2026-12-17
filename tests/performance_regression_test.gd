extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Stream = preload("res://applications/server/world/exploration_stream.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
const Renderer = preload("res://applications/client/chunk_renderer.gd")
const Session = preload("res://applications/server/session.gd")
const Protocol = preload("res://shared/protocol.gd")
const Config = preload("res://shared/world_config.gd")
const ChunkChecks = preload("res://tests/chunk_optimization_checks.gd")
const PredictionChecks = preload("res://tests/movement_prediction_checks.gd")
const EntityChecks = preload("res://tests/entity_lifecycle_checks.gd")

const TEST_TIMEOUT_SECONDS := 90.0

var store := Store.new()
var _phase := "initialization"


func _initialize() -> void:
	# A script error can abort a coroutine without quitting the SceneTree.
	# The external CI timeout also covers a blocked main thread or worker.
	create_timer(TEST_TIMEOUT_SECONDS, true, false, true).timeout.connect(_on_timeout)
	call_deferred("_run")


func _on_timeout() -> void:
	push_error("Performance regression timed out during: " + _phase)
	quit(1)


func _stage(label: String) -> void:
	_phase = label
	print("PERFORMANCE_REGRESSION_STAGE ", label)


func _rates() -> bool:
	var session := Session.new(WebSocketPeer.new())
	var movement := Protocol.request("1", "exploration.input", {"x": 0, "z": 0, "jump": false})
	var start := session.created_at
	for i in range(20):
		if not session.allow_request(movement, start):
			return false
	if session.allow_request(movement, start):
		return false # unauthenticated traffic has no movement allowance
	session.opened = true
	session.rate_count = 0
	# A full backlog may arrive at once after congestion. No subsequent
	# packet is allowed until tokens refill; abusive bursts are rejected.
	for i in range(Session.INPUT_BURST):
		if not session.allow_request(movement, start):
			return false
	if session.allow_request(movement, start):
		return false
	# 60 Hz legitimate traffic remains admissible indefinitely even after
	# the full burst, while a sustained excessive rate exhausts the bucket.
	for i in range(1, 241):
		if not session.allow_request(movement, start + i * 17):
			return false
	var now := start + 5000
	for i in range(Session.REQUEST_LIMIT):
		if not session.allow_request(Protocol.request("2", "command.execute", {"text": "/ping"}), now):
			return false
	if session.allow_request({}, now):
		return false
	var invalid := Protocol.request("3", "exploration.input", {"x": 2.0, "z": 0.0, "jump": false})
	if session.allow_request(invalid, now):
		return false
	invalid = Protocol.request("4", "exploration.input", {"x": 0.0, "z": 0.0, "jump": "yes"})
	if session.allow_request(invalid, now):
		return false
	return session.allow_request(movement, now)


func _load(wanted: Dictionary) -> bool:
	var deadline := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		var ready := true
		for coordinate in wanted:
			if not store.is_ready(coordinate):
				ready = false
				if store.can_request(coordinate):
					store.request(coordinate)
		if ready:
			return true
		store.collect(wanted)
		await process_frame
	return false


func _faces_match(coordinate: Vector3i, neighbors: Dictionary) -> bool:
	var entry: Dictionary = store.chunks[coordinate]
	var expected := store.geometry.faces(entry["bytes"], neighbors)
	var actual: ConcavePolygonShape3D = entry["shape"]
	return actual != null and actual.get_faces() == Geometry.shape(expected).get_faces()


func _run() -> void:
	_stage("dependency compilation")
	var helpers: Array[Script] = [ChunkChecks, PredictionChecks, EntityChecks]
	for helper in helpers:
		if not helper.can_instantiate():
			_fail("regression helper failed to compile: " + helper.resource_path)
			return
	_stage("input budgets")
	if Stream._next_due(0, 100000, 50000) != 150000 or Stream._next_due(50000, 221000, 50000) != 250000:
		_fail("wall-clock service skips missed slots without catch-up")
		return
	if not _rates():
		_fail("isolated input and ordinary request budgets")
		return
	_stage("terrain fixture and spawn cache")
	var root_path := "res://content"
	var catalog := Chunk.catalog(root_path)
	store.geometry = Geometry.new()
	if not store.geometry.configure(root_path, catalog["references"]).is_empty() or not store.terrain.configure(root_path, Config.create("flat-test", "Flat test"), "test", catalog).is_empty():
		_fail("fixture setup")
		return
	store.spawn_data = Store.prepare_spawn(store.terrain, null)
	var prepared_position := store.spawn()
	if prepared_position != store.terrain.spawn() or store.spawn_data["heights"].size() != pow(2 * Store.SPAWN_CACHE_RADIUS + 1, 2):
		_fail("bounded prepared spawn cache")
		return
	for point: Vector2i in store.spawn_data["heights"]:
		if store.surface_at(point.x, point.y) != store.terrain.surface_at(point.x, point.y):
			_fail("prepared spawn heights preserve natural terrain")
			return
	_stage("initial collision seam")
	var a := Vector3i(3, 0, 3)
	var b := a + Vector3i.RIGHT
	var interest := {a: 0, b: 1}
	interest.make_read_only()
	store.collect(interest)
	if store.has_all(interest) or not await _load(interest) or not store.has_all(interest) or not _faces_match(a, {Vector3i.RIGHT: store.chunks[b]["bytes"]}):
		_fail("incremental interest fill and initial collision seam")
		return
	var x := a.x * Chunk.SIDE + 8
	var z := a.z * Chunk.SIDE + 8
	var at := Vector3(x + 0.5, store.surface_at(x, z) + 0.04, z + 0.5)
	_stage("entity lifecycle")
	var entity_error := EntityChecks.run(store, at)
	if not entity_error.is_empty():
		_fail(entity_error)
		return
	_stage("movement prediction")
	var prediction_error := PredictionChecks.run(store, at)
	if not prediction_error.is_empty():
		_fail(prediction_error)
		return
	# Removing a neighbor reopens its shared boundary. Dirty chunks are not
	# considered collision-ready until the matching worker result is published.
	_stage("collision invalidation and reload")
	var reduced := {a: 0}
	reduced.make_read_only()
	store.collect(reduced)
	if store.has_all(interest) or not store.has_all(reduced) or store.is_ready(a) or store.chunks.has(b):
		_fail("dirty seam cannot be considered ready")
		return
	# Re-add the same coordinate while a stale boundary mesh may be in flight.
	if not await _load({a: 0, b: 1}) or not _faces_match(a, {Vector3i.RIGHT: store.chunks[b]["bytes"]}):
		_fail("stale worker result after unload/reload")
		return
	var renderer := Renderer.new()
	renderer.root = root_path
	renderer.references = catalog["references"]
	if not renderer.configure().is_empty():
		_fail("renderer setup")
		return
	_stage("chunk optimization and idle world retirement")
	var mesh_error := await ChunkChecks.run(self, renderer, catalog)
	if not mesh_error.is_empty():
		_fail(mesh_error)
		return
	_stage("diagnostic meshes and cleanup")
	var node := renderer.build(a, store.chunks[a]["bytes"], {}, true, false)
	if node == null or node.has_node("ColliderMesh") or Renderer.triangle_count(node, true) <= 0:
		_fail("debug mesh must not exist during normal rendering")
		return
	Renderer.ensure_debug_mesh(node)
	var debug := node.get_node("ColliderMesh") as MeshInstance3D
	if debug.mesh.get_faces() != node.get_node("Collider").get_child(0).shape.get_faces():
		_fail("lazy diagnostic mesh matches physics")
		node.free()
		return
	Renderer.remove_debug_mesh(node)
	if node.has_node("ColliderMesh"):
		_fail("debug mesh release")
		node.free()
		return
	node.free()
	store.collect({})
	if not store.chunks.is_empty() or store.dirty_count() != 0:
		_fail("resident memory released when last interest is removed")
		return
	store.shutdown()
	print("PERFORMANCE_REGRESSION_PASSED")
	quit()


func _fail(label: String) -> void:
	push_error("Performance regression [" + _phase + "]: " + label)
	store.shutdown()
	quit(1)
