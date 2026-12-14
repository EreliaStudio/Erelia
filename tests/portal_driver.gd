extends RefCounted

# Test-only driver: all movement goes through the production input protocol.
const Connection = preload("res://applications/client/connection.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")

var client: Connection
var world := ""
var ready := false
var position := Vector3.ZERO
var portals: Array = []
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
	push_error("Portal driver move failed: " + str(position) + " -> " + str(target))
	return false


# The authored rectangular fixtures open along Z. Approach the front,
# circling the frame when necessary instead of walking into its pillars.
func approach(destination: String) -> bool:
	if not await wait_for(func() -> bool: return ready and not portal(destination).is_empty()):
		return false
	var item := portal(destination)
	var entry := point(item["entry"])
	var arrival := point(item["arrival"])
	var normal := (entry - arrival).normalized()
	var outside := arrival - normal * 3.0
	if position.distance_to(arrival) < 0.4:
		return true
	var side := Vector3(normal.z, 0, -normal.x)
	# A rejected transfer leaves us inside the opening. Back out before
	# approaching it again; moving sideways here would hit the frame.
	if absf((position - entry).dot(side)) < 0.8 and absf((position - entry).dot(normal)) < 1.0:
		return await move_to(arrival)
	if (position - entry).dot(normal) >= -0.5:
		if (position - entry).dot(side) < 0:
			side = -side
		var bypass := entry + side * 6.0
		if not await move_to(bypass + normal * (position - entry).dot(normal)):
			return false
		if not await move_to(bypass + normal * (outside - entry).dot(normal)):
			return false
	if not await move_to(outside):
		return false
	return await move_to(arrival)


func traverse(destination: String, expected_error: String = "") -> bool:
	if not await approach(destination):
		return false
	var source := world
	var item := portal(destination)
	var entry := point(item["entry"])
	var normal := (entry - point(item["arrival"])).normalized()
	last_error = ""
	var deadline := Time.get_ticks_msec() + 15000
	while world == source and last_error.is_empty() and Time.get_ticks_msec() < deadline:
		input(Vector2(normal.x, normal.z))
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
