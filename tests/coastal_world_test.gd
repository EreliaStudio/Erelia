extends SceneTree

const Example = preload("res://applications/content_studio/world_example.gd")
const Registry = preload("res://applications/server/world/world_registry.gd")
const Stream = preload("res://applications/server/world/exploration_stream.gd")
const Session = preload("res://applications/server/session.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Dungeon = preload("res://shared/voxel/dungeon_layout.gd")
const ROOT := "res://content"
const SEED := "wild-coast"
var _chunks: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var path := "user://coastal-%d.sqlite3" % Time.get_ticks_usec()
	var worlds := Registry.new()
	if worlds.initialize(ROOT + "/servers/official.json", path, "coastal", SEED) != OK or await worlds.join("test", "Coastal") != OK:
		_fail("world registry")
		return
	var world := worlds.world("world-1")
	var stream := Stream.new()
	if not stream.configure(ROOT).is_empty():
		_fail("server catalog")
		return
	var actual := stream._store(world)
	var levels := {"guild-hall": 2, "forge": 2, "workshop": 2, "mage-tower": 2}
	var preview := Example.compose(ROOT, world.definition.generation, SEED, levels, {"role": 0, "roads": true, "portal": "Open", "completed": true})
	if actual.has("error") or preview.has("error"):
		_fail(str(actual.get("error", preview.get("error"))))
		return
	var terrain = actual.store.terrain
	var sites = terrain.exterior
	if terrain.dimensions != Vector3i(4800, 256, 4800) or not actual.store.chunks.is_empty():
		_fail("expected metadata only for 300 by 300 chunks")
		return
	if terrain.seed != preview.seed or sites.sites != preview.terrain.exterior.sites or sites.links != preview.terrain.exterior.links:
		_fail("server and Studio disagree")
		return
	if not sites.issues.is_empty() or sites.sites.size() != 17 or sites.links.size() != 10 or terrain.portals.size() != 1:
		_fail("incomplete site layout")
		return
	if not preview.roads.issues.is_empty() or preview.roads.routes.size() != 18:
		_fail("expected one main road and 17 branches")
		return
	for site in sites.sites:
		if not preview.roads.columns.has(site.access):
			_fail("unconnected site " + site.id)
			return
	var earlier := Example.compose(ROOT, world.definition.generation, SEED, levels, {"role": 0, "roads": false})
	if earlier.has("error"):
		_fail(earlier.error)
		return
	var camp := Example.Roads.new()
	camp.build(earlier.terrain, earlier.overlay, {"camp-0": true}, false)
	if camp.columns.is_empty() or not camp.issues.is_empty() or not camp.columns.has(sites.sites[0].access):
		_fail("missing first camp road")
		return
	for route in camp.routes:
		if route.id == "forward":
			_fail("exit road published while locked")
			return
	for point in camp.columns:
		if preview.roads.columns.get(point) != camp.columns[point]:
			_fail("opening the portal replaced an earlier road")
			return
	var counts: Array[int] = []
	var interiors: Array[Rect2i] = []
	for site in sites.sites:
		if not _walkable(terrain, Vector3i(site.marker.floor())):
			_fail("blocked approach " + site.id)
			return
		if site.id.begins_with("camp-"):
			continue
		for area in interiors:
			if area.grow(80).intersects(site.interior):
				_fail("adjacent interiors within streaming radius")
				return
		interiors.append(site.interior)
		counts.append(site.rooms)
		if not _connected(terrain, site):
			_fail("disconnected or blocked dungeon " + site.id)
			return
	if counts != [7, 9, 10, 12, 24]:
		_fail("room counts")
		return
	for link in sites.links:
		var orientation := 3 if link.id.ends_with("-out") else 0
		if not _walkable(terrain, Vector3i(link.arrival.floor())) or _cell(terrain, link.cells[0]) != int(terrain.codes["voxels/portal.json"]) + orientation:
			_fail("unsafe gate " + link.id)
			return
	if not await _round_trips(stream, worlds, sites.sites):
		_fail("dungeon return or immediate retrigger")
		return
	stream.shutdown(worlds)
	worlds.flush_positions()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print("COASTAL_WORLD_TEST_PASSED")
	quit()


func _round_trips(stream: Stream, worlds: Registry, sites: Array) -> bool:
	var session := Session.new(WebSocketPeer.new())
	session.account_id = "test"
	var send := func(_session: RefCounted, _message: Dictionary) -> void: pass
	var world := worlds.world("world-1")
	if not stream.enter(session, world, Chunk.catalog(ROOT)["revision"], send, null, worlds).is_empty():
		return false
	var observer = stream._observers[session]
	for site in sites:
		if not site.has("interior"):
			continue
		var inside: Vector3i = site.first_room + Vector3i.LEFT * Dungeon.STEP
		for source: Vector3i in [site.origin, inside]:
			var destination: Vector3i = inside if source == site.origin else site.origin
			var arrival := Vector3(destination) + (Vector3(2.5, 0, 0.5) if source == site.origin else Vector3(0.5, 0, -1.5))
			observer.motion.position = Vector3(source) + Vector3(0.5, 0, 0.5)
			var approach := Vector3.FORWARD if source == site.origin else Vector3.RIGHT
			await stream._portal_entry(session, observer, worlds, observer.position + approach, Callable(), send)
			if observer.position != arrival or world.portal_table.at(arrival) != "" or worlds.is_unlocked("world-2"):
				return false
	return true


func _connected(terrain: RefCounted, site: Dictionary) -> bool:
	var graph: Dictionary = site.connections
	var queue: Array[Vector2i] = [Vector2i.ZERO]
	var depth := {Vector2i.ZERO: 0}
	var links := 0
	var fork := false
	var cursor := 0
	var end_depth := -1
	while cursor < queue.size():
		var room := queue[cursor]
		cursor += 1
		var center: Vector3i = site.first_room + Vector3i(room.x, 0, room.y) * Dungeon.STEP
		if center == Vector3i(site.objective.floor()):
			end_depth = depth[room]
		fork = fork or graph[room].size() >= 3
		for next: Vector2i in graph[room]:
			if not graph.has(next) or room not in graph[next]:
				return false
			links += 1
			if not depth.has(next):
				depth[next] = depth[room] + 1
				queue.append(next)
			var direction := next - room
			if direction.length_squared() != 1:
				return false
			for i in range(Dungeon.STEP / 2 + 1):
				if not _walkable(terrain, center + Vector3i(direction.x, 0, direction.y) * i):
					return false
	var gate: Vector3i = site.first_room + Vector3i.LEFT * Dungeon.STEP
	# The return gate is perpendicular to the entrance corridor, with its
	# arrival on the room side. No detour around a portal column is needed.
	if not _walkable(terrain, gate + Vector3i.RIGHT * 2):
		return false
	for i in range(Dungeon.STEP - 1):
		if not _walkable(terrain, site.first_room + Vector3i.LEFT * i):
			return false
	return fork and links >= 2 * graph.size() and queue.size() == site.rooms and end_depth == depth[queue.back()]


func _walkable(terrain: RefCounted, p: Vector3i) -> bool:
	return _cell(terrain, p + Vector3i.DOWN) != 0 and _cell(terrain, p) == 0 and _cell(terrain, p + Vector3i.UP) == 0


func _cell(terrain: RefCounted, p: Vector3i) -> int:
	var key := Chunk.coordinate(Vector3(p))
	if not _chunks.has(key):
		_chunks[key] = terrain.generate(key)
	return Chunk.cell(_chunks[key], p - key * Chunk.SIDE)


func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)
