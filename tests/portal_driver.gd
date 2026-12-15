extends RefCounted

# Test-only driver: all movement goes through the production input protocol.
const Connection = preload("res://applications/client/connection.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")

var client: Connection
var world := ""
var ready := false
var position := Vector3.ZERO
var portals: Array = []
var dimensions := Vector2.ZERO
var last_error := ""
var _tree: SceneTree


func _init(connection: Connection) -> void:
	client = connection
	_tree = Engine.get_main_loop() as SceneTree
	client.received.connect(_record)


func reset() -> void:
	world = ""
	ready = false
	position = Vector3.ZERO
	portals.clear()
	last_error = ""


func _record(message: Dictionary) -> void:
	if message.get("type") != "notification":
		return
	var data: Dictionary = message["data"]
	match message.get("event"):
		"world.changed":
			world = data["world_id"]
			ready = false
			portals.clear()
		"exploration.reset":
			ready = false
			position = point(data["position"])
			dimensions = Vector2(data["size"][0], data["size"][2])
		"exploration.portals":
			if data["world_id"] == world:
				portals = data["portals"]
		"exploration.players":
			if data["world_id"] == world:
				position = point(data["position"])
				ready = data["ready"]
		"portal.failed":
			last_error = data["code"]


static func point(values: Array) -> Vector3:
	return Vector3(values[0], values[1], values[2])


func portal(destination: String) -> Dictionary:
	for item: Dictionary in portals:
		if item["destination"] == destination:
			return item
	return {}


func wait_for(condition: Callable, timeout_ms: int = 45000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await _tree.process_frame
	return condition.call()


func enter_exploration() -> bool:
	var catalog := Chunk.catalog("res://content")
	client.send_request("exploration.enter", {"revision": catalog["revision"]})
	return await wait_for(func() -> bool: return ready and not portals.is_empty())


func input(direction: Vector2) -> void:
	client.send_request("exploration.input", {"x": direction.x, "z": direction.y, "jump": false})


func move_to(target: Vector3) -> bool:
	var source := world
	var deadline := Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < deadline and world == source:
		if ready:
			var offset := target - position
			var horizontal := Vector2(offset.x, offset.z)
			if horizontal.length() < 0.18:
				input(Vector2.ZERO)
				return true
			input(horizontal.limit_length(1.0))
		await _tree.create_timer(0.10).timeout
	input(Vector2.ZERO)
	push_error("Portal driver move failed: %s -> %s; source=%s current=%s ready=%s portal_error=%s" % [position, target, source, world, ready, last_error])
	return false


# These are test-fixture clearances for the authored rectangular frame,
# including the capsule radius. This is not the procedural road planner.
static func horizontal_normal(entry: Vector3, arrival: Vector3) -> Vector2:
	return Vector2(entry.x - arrival.x, entry.z - arrival.z).normalized()


static func exclusion(entry: Vector2, normal: Vector2) -> Rect2:
	var size := Vector2(2.5, 7.0) if absf(normal.x) > absf(normal.y) else Vector2(7.0, 2.5)
	return Rect2(entry - size * 0.5, size)


static func retreat_point(entry: Vector3, arrival: Vector3, current: Vector3) -> Vector3:
	var normal := horizontal_normal(entry, arrival)
	var offset := Vector2(current.x - entry.x, current.z - entry.z)
	if offset.dot(normal) <= 0.0:
		return arrival
	# Reflect the arrival marker across the frame on the rear side.
	return Vector3(2.0 * entry.x - arrival.x, arrival.y, 2.0 * entry.z - arrival.z)


static func _clear_segment(from: Vector2, to: Vector2, obstacles: Array[Rect2]) -> bool:
	for rect in obstacles:
		if rect.has_point(from) or rect.has_point(to):
			return false
		var corners: Array[Vector2] = [rect.position, Vector2(rect.end.x, rect.position.y),
			rect.end, Vector2(rect.position.x, rect.end.y)]
		for i in range(4):
			if Geometry2D.segment_intersects_segment(from, to, corners[i], corners[(i + 1) % 4]) != null:
				return false
	return true


# Visibility graph over the corners of every portal's exclusion rectangle.
# The path deliberately cannot enter any portal until traverse() requests it.
static func route(from: Vector2, to: Vector2, bounds: Rect2, obstacles: Array[Rect2]) -> PackedVector2Array:
	var graph := AStar2D.new()
	graph.add_point(0, from)
	graph.add_point(1, to)
	var next_id := 2
	for obstacle in obstacles:
		var outer := obstacle.grow(0.35)
		var corners: Array[Vector2] = [outer.position, Vector2(outer.end.x, outer.position.y),
			outer.end, Vector2(outer.position.x, outer.end.y)]
		for corner in corners:
			if bounds.has_point(corner):
				graph.add_point(next_id, corner)
				next_id += 1
	for i in range(next_id):
		for j in range(i + 1, next_id):
			if _clear_segment(graph.get_point_position(i), graph.get_point_position(j), obstacles):
				graph.connect_points(i, j)
	return graph.get_point_path(0, 1)


func approach(destination: String) -> bool:
	if not await wait_for(func() -> bool: return ready and not portal(destination).is_empty()):
		return false
	var item := portal(destination)
	var arrival := point(item["arrival"])
	# Back out of a rejected trigger along its opening, not into a pillar.
	# Also handles a previously rejected *different* portal.
	var obstacles: Array[Rect2] = []
	for placed: Dictionary in portals:
		var entry := point(placed["entry"])
		var placed_arrival := point(placed["arrival"])
		var rect := exclusion(Vector2(entry.x, entry.z), horizontal_normal(entry, placed_arrival))
		obstacles.append(rect)
		if rect.has_point(Vector2(position.x, position.z)):
			if not await move_to(retreat_point(entry, placed_arrival, position)):
				return false
	if position.distance_to(arrival) < 0.4:
		return true
	var bounds := Rect2(Vector2(0.5, 0.5), dimensions - Vector2.ONE)
	var path := route(Vector2(position.x, position.z), Vector2(arrival.x, arrival.z), bounds, obstacles)
	if path.is_empty():
		push_error("No clear fixture route to " + destination + " from " + str(position))
		return false
	print("PORTAL_ROUTE world=", world, " destination=", destination, " path=", path)
	for index in range(1, path.size()):
		if not await move_to(Vector3(path[index].x, arrival.y, path[index].y)):
			return false
	return true


func traverse(destination: String, expected_error: String = "") -> bool:
	if not await approach(destination):
		return false
	var source := world
	var item := portal(destination)
	var entry := point(item["entry"])
	var normal := horizontal_normal(entry, point(item["arrival"]))
	last_error = ""
	var deadline := Time.get_ticks_msec() + 15000
	while world == source and last_error.is_empty() and Time.get_ticks_msec() < deadline:
		input(normal)
		await _tree.create_timer(0.10).timeout
	if not expected_error.is_empty():
		input(Vector2.ZERO)
		return world == source and last_error == expected_error
	if world != destination or not last_error.is_empty():
		input(Vector2.ZERO)
		return false
	if not await wait_for(func() -> bool: return ready and not portal(source).is_empty()):
		return false
	input(Vector2.ZERO)
	return position.distance_to(point(portal(source)["arrival"])) < 0.7
