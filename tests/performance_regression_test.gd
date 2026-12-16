extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
const Renderer = preload("res://applications/client/chunk_renderer.gd")
const Session = preload("res://applications/server/session.gd")
const Protocol = preload("res://shared/protocol.gd")
const Config = preload("res://shared/world_config.gd")
const PredictionChecks = preload("res://tests/movement_prediction_checks.gd")

var store := Store.new()


func _initialize() -> void:
	call_deferred("_run")


func _rates() -> bool:
	var session := Session.new(WebSocketPeer.new())
	var movement := Protocol.request("1", "exploration.input", {"x": 0, "z": 0, "jump": false})
	for i in range(20):
		if not session.allow_request(movement):
			return false
	if session.allow_request(movement):
		return false # unauthenticated traffic has no movement allowance
	session.opened = true
	session.rate_count = 0
	for i in range(Session.INPUT_LIMIT):
		if not session.allow_request(movement):
			return false
	if session.allow_request(movement):
		return false
	for i in range(Session.REQUEST_LIMIT):
		if not session.allow_request(Protocol.request("2", "command.execute", {"text": "/ping"})):
			return false
	if session.allow_request({}):
		return false # malformed envelope uses the exhausted ordinary budget
	# Invalid movement payloads must not inherit the privileged input allowance.
	var invalid := Protocol.request("3", "exploration.input", {"x": 2.0, "z": 0.0, "jump": false})
	if session.allow_request(invalid):
		return false
	invalid = Protocol.request("4", "exploration.input", {"x": 0.0, "z": 0.0, "jump": "yes"})
	if session.allow_request(invalid):
		return false
	# The movement quota remains separate from the ordinary exhausted budget.
	session.input_count = 0
	return session.allow_request(movement)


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
	if not _rates():
		_fail("isolated input and ordinary request budgets")
		return
	var root_path := "res://content"
	var catalog := Chunk.catalog(root_path)
	store.geometry = Geometry.new()
	if not store.geometry.configure(root_path, catalog["references"]).is_empty() or not store.terrain.configure(root_path, Config.create("flat-test", "Flat test"), "test", catalog).is_empty():
		_fail("fixture setup")
		return
	var a := Vector3i(3, 0, 3)
	var b := a + Vector3i.RIGHT
	if not await _load({a: 0, b: 1}) or not _faces_match(a, {Vector3i.RIGHT: store.chunks[b]["bytes"]}):
		_fail("initial collision seam")
		return
	var x := a.x * Chunk.SIDE + 8
	var z := a.z * Chunk.SIDE + 8
	var prediction_error := PredictionChecks.run(store, Vector3(x + 0.5, store.surface_at(x, z) + 0.04, z + 0.5))
	if not prediction_error.is_empty():
		_fail(prediction_error)
		return
	# Removing a neighbor reopens its shared boundary. Dirty chunks are not
	# considered collision-ready until the matching worker result is published.
	store.collect({a: 0})
	if store.is_ready(a) or store.chunks.has(b):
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
	push_error("Performance regression: " + label)
	store.shutdown()
	quit(1)
