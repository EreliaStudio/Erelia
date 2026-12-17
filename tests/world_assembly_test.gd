extends SceneTree

const Example = preload("res://applications/content_studio/world_example.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const Registry = preload("res://applications/server/world/world_registry.gd")
const Stream = preload("res://applications/server/world/exploration_stream.gd")
const Session = preload("res://applications/server/session.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Config = preload("res://shared/world_config.gd")
const RoadChecks = preload("res://tests/road_network_checks.gd")
const ROOT := "res://content"
const LEVELS := {"guild-hall": 2, "forge": 1, "workshop": 1, "mage-tower": 1}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var config: Dictionary = Config.load_file(ROOT + "/worlds/world-2.json")["data"]
	var active := Example.compose(ROOT, config, "erelia", LEVELS, {"roads": true, "completed": true, "portal": "Open"})
	var initial := Example.compose(ROOT, config, "erelia", {}, {"roads": true})
	if active.has("error") or initial.has("error"):
		_fail(str(active.get("error", initial.get("error"))))
		return
	var open_town := Example.compose(ROOT, config, "erelia", LEVELS, {"roads": true, "completed": true, "portal": "Open", "walls": false})
	if open_town.has("error"):
		_fail(str(open_town["error"]))
		return
	if active.overlay.wall_modules.is_empty() or not open_town.overlay.wall_modules.is_empty():
		_fail("wall visibility changes wall geometry only")
		return
	if open_town.state != active.state or open_town.overlay.parcels != active.overlay.parcels or open_town.overlay.markers != active.overlay.markers or open_town.overlay.street_links != active.overlay.street_links or open_town.overlay.exits != active.overlay.exits:
		_fail("wall visibility changes progressive town layout or access points")
		return
	if Example.columns(open_town.overlay) != Example.columns(active.overlay) or open_town.roads.columns != active.roads.columns or open_town.roads.routes != active.roads.routes or open_town.overlay.growth_history() != active.overlay.growth_history():
		_fail("wall visibility changes road profiles, topology or saved history")
		return
	var terrain = active.terrain
	if initial.terrain.exterior.sites != terrain.exterior.sites or initial.terrain.portals != terrain.portals or initial.terrain.portal_approach_columns != terrain.portal_approach_columns or initial.terrain.portal_approach_routes != terrain.portal_approach_routes:
		_fail("unstable sites")
		return
	if initial.roads.columns.is_empty() or not initial.roads.issues.is_empty():
		_fail("missing initial camp network")
		return
	for site: Dictionary in initial.terrain.exterior.sites:
		if str(site["id"]).begins_with("camp-") and not initial.roads.columns.has(site["access"]):
			_fail("camp road missing before completion")
			return
	for route: Dictionary in initial.roads.routes:
		var id: String = route["id"]
		if id.begins_with("dungeon-") or id == "grand" or id == "forward":
			_fail("progression road published before completion")
			return
	if terrain.exterior.links.size() != 4 or terrain.exterior.sites.size() != 7 or not terrain.exterior.issues.is_empty():
		_fail("expected camp, two dungeons and two paired air links")
		return
	if active.roads.columns.is_empty() or not active.roads.issues.is_empty():
		_fail("incomplete ground network")
		return
	if not _island_network(active):
		_fail("active site or airport is not connected to its local ground network")
		return
	var sample: Callable = terrain.column_sampler()
	for site in terrain.exterior.sites:
		if not str(site["id"]).begins_with("air-"):
			continue
		var airport_access: Vector2i = site["access"]
		var airport_pad := Rect2i(airport_access - Vector2i.ONE * 2, Vector2i.ONE * 5)
		var footprint: Rect2i = site["footprint"]
		if footprint.intersects(airport_pad):
			_fail("five-wide airport approach overlaps the airport footprint")
			return
		if not _walkable_landing(active, airport_pad, site["origin"].y):
			_fail("actual airport landing voxels obstruct movement")
			return
		for z in range(airport_pad.position.y, airport_pad.end.y):
			for x in range(airport_pad.position.x, airport_pad.end.x):
				var column: Dictionary = sample.call(x, z)
				if column["height"] != site["origin"].y or column["bottom"] >= column["height"] or column.has("transition") or column.get("passage", false):
					_fail("airport approach is not a supported flat five-wide landing")
					return
				var point := Vector2i(x, z)
				if active.roads.columns.has(point):
					var profile: Dictionary = active.roads.columns[point]
					if profile["height"] != site["origin"].y or profile["orientation"] != -1:
						_fail("constructed road changes the airport landing grade")
						return
	for portal in terrain.portals:
		var access: Vector2i = portal["access"]
		var pad := Rect2i(access - Vector2i(2, 2), Vector2i(5, 5))
		if not portal["access_area"].encloses(pad) or portal["footprint"].intersects(pad):
			_fail("portal road access must be outside its prefab")
			return
		if not _walkable_landing(active, pad, portal["origin"].y):
			_fail("actual portal landing voxels obstruct movement")
			return
		for z in range(pad.position.y, pad.end.y):
			for x in range(pad.position.x, pad.end.x):
				var natural: Dictionary = sample.call(x, z)
				if natural.height != portal["origin"].y or natural.height <= natural.bottom:
					_fail("portal approach is not supported")
					return
	for point: Vector2i in active.roads.columns:
		var profile: Dictionary = active.roads.columns[point]
		var natural: Dictionary = sample.call(point.x, point.y)
		if natural.height <= natural.bottom or absi(profile.height - natural.height) > 3:
			_fail("unsupported road")
			return
	for link in terrain.exterior.links:
		var arrival: Vector3 = link.arrival
		var cell := Vector3i(arrival.floor())
		if _code(active, cell) != 0 or _code(active, cell + Vector3i.UP) != 0 or _code(active, cell + Vector3i.DOWN) == 0:
			_fail("unsafe arrival")
			return
		if _code(active, link.cells[0]) != terrain.codes["voxels/portal.json"] + (3 if link.id.ends_with("-out") else 0):
			_fail("missing trigger")
			return
	# A mature first-floor town once covered the second airport access.
	var first := Example.compose(ROOT, config, "erelia", LEVELS, {"role": 0, "roads": true, "completed": true, "portal": "Open"})
	if first.has("error") or not first.roads.issues.is_empty():
		_fail("first-floor airport access")
		return
	for site in first.terrain.exterior.sites:
		for parcel in first.overlay.parcels.values():
			var lot := Rect2i(parcel.position[0], parcel.position[1], parcel.size[0], parcel.size[1])
			if lot.intersects(site.footprint.grow(5)):
				_fail("town expansion obstructed a site")
				return
	if not await _travel(config):
		_fail("local transfers, construction or persisted progression")
		return
	print("WORLD_ASSEMBLY_TEST_PASSED")
	quit()


# Distinguish an intentional remote-island root from a failed route on
# an island. Ground routes must connect within their own tree; the airport
# pair graph connects these trees without inventing road columns over void.
func _island_network(scenario: Dictionary) -> bool:
	var terrain = scenario.terrain
	var roads = scenario.roads
	var trees: Dictionary = {}
	for row in scenario.overlay.road_snapshot["trees"]:
		var island := int(row[0])
		var centers: Dictionary = {}
		for point in row[1]:
			centers[Vector2i(int(point[0]), int(point[1]))] = true
		if centers.is_empty():
			return false
		trees[island] = centers
	for portal in terrain.portals:
		var access: Vector2i = portal["access"]
		var island: int = terrain.exterior.island(access)
		if not trees.has(island) or not trees[island].has(access):
			return false
		for z in range(-2, 3):
			for x in range(-2, 3):
				var point := access + Vector2i(x, z)
				var proof: Dictionary = terrain.portal_approach_columns.get(point, {})
				if proof.get("height", -1) != portal["origin"].y or proof.get("orientation", -2) != -1:
					return false
				var built: Dictionary = roads.columns.get(point, {})
				if maxi(absi(x), absi(z)) <= roads.main_width / 2 and (built.get("height", -1) != proof["height"] or built.get("orientation", -2) != -1):
					return false
	var pairs: Dictionary = {}
	for site in terrain.exterior.sites:
		var point: Vector2i = site.access
		var island: int = terrain.exterior.island(point)
		if not trees.has(island) or not trees[island].has(point):
			return false
		if not roads.columns.has(point) and (island not in roads.air_required or trees[island].size() != 1):
			return false
		var event: String = site.event
		if event.begins_with("air-"):
			if not pairs.has(event):
				pairs[event] = []
			pairs[event].append(island)
	for route in roads.routes:
		if not RoadChecks.route_geometry(route, roads.columns):
			return false
		var centers: Array = route.centers
		var island: int = terrain.exterior.island(centers.front())
		if terrain.exterior.island(centers.back()) != island:
			return false
		if not trees.has(island) or not trees[island].has(centers.front()) or not trees[island].has(centers.back()):
			return false
	# Check that each nontrivial local tree is connected by constructed
	# routes, not merely by its serialized list of centers.
	for island in trees:
		var pending: Array[Dictionary] = []
		for route in roads.routes:
			if terrain.exterior.island(route.centers.front()) == island:
				pending.append(route)
		if pending.is_empty():
			if trees[island].size() != 1:
				return false
			continue
		var reached_centers: Dictionary = {pending[0]["centers"][0]: true}
		while not pending.is_empty():
			var remaining: Array[Dictionary] = []
			for route in pending:
				var joined := false
				for point: Vector2i in route.centers:
					if reached_centers.has(point):
						joined = true
						break
				if joined:
					for point: Vector2i in route.centers:
						if not roads.columns.has(point):
							return false
						reached_centers[point] = true
				else:
					remaining.append(route)
			if remaining.size() == pending.size():
				return false
			pending = remaining
		for point in trees[island]:
			if not reached_centers.has(point):
				return false
	var reached: Dictionary = {0: true}
	for pair in pairs.values():
		if pair.size() != 2 or pair[0] == pair[1]:
			return false
	for _pass in range(pairs.size()):
		for pair in pairs.values():
			if reached.has(pair[0]) or reached.has(pair[1]):
				reached[pair[0]] = true
				reached[pair[1]] = true
	for island in trees:
		if not reached.has(island) or (island != 0 and island not in roads.air_required):
			return false
	for island in roads.air_required:
		if island == 0 or not trees.has(island) or not reached.has(island):
			return false
	return reached.size() == 3 and _primary_network(scenario)


# Only primary ground segments and activated, paired airport links count
# toward progression connectivity. Secondary paths cannot substitute.
func _primary_network(scenario: Dictionary) -> bool:
	var terrain = scenario.terrain
	var roads = scenario.roads
	var graph: Dictionary = {}
	for route in roads.routes:
		if not roads._is_primary(route):
			continue
		var centers: Array = route.centers
		for i in range(1, centers.size()):
			_link_centers(graph, centers[i - 1], centers[i])
	var airports: Dictionary = {}
	for site in terrain.exterior.sites:
		if not str(site.id).begins_with("air-"):
			continue
		if not airports.has(site.event):
			airports[site.event] = []
		airports[site.event].append(site.access)
	for pair in airports.values():
		if pair.size() == 2 and graph.has(pair[0]) and graph.has(pair[1]):
			_link_centers(graph, pair[0], pair[1])
	var required: Array[Vector2i] = []
	for portal in terrain.portals:
		var access: Vector2i = portal.access
		if not graph.has(access) or access + portal.direction not in graph[access]:
			return false
		required.append(access)
	if required.is_empty():
		return false
	var pending: Array[Vector2i] = [required[0]]
	var visited: Dictionary = {required[0]: true}
	var index := 0
	while index < pending.size():
		var point := pending[index]
		index += 1
		for neighbor: Vector2i in graph[point]:
			if not visited.has(neighbor):
				visited[neighbor] = true
				pending.append(neighbor)
	for point in required:
		if not visited.has(point):
			return false
	for gate in scenario.overlay.exits:
		var point := Vector2i(gate.position[0], gate.position[2])
		var direction := Vector2i(gate.direction[0], gate.direction[1])
		if visited.has(point + direction * int(gate.length)):
			return true
	return false


func _link_centers(graph: Dictionary, a: Vector2i, b: Vector2i) -> void:
	if not graph.has(a):
		graph[a] = []
	if not graph.has(b):
		graph[b] = []
	graph[a].append(b)
	graph[b].append(a)


func _walkable_landing(scenario: Dictionary, pad: Rect2i, height: int) -> bool:
	var chunks: Dictionary = {}
	for z in range(pad.position.y, pad.end.y):
		for x in range(pad.position.x, pad.end.x):
			for y in range(height - 1, height + 2):
				var point := Vector3i(x, y, z)
				var key := Chunk.coordinate(Vector3(point))
				if not chunks.has(key):
					var patch: Dictionary = scenario.overlay.patches.get(key, {})
					chunks[key] = Overlay.apply(scenario.terrain.generate(key, Callable(), patch.get("reserved", {})), key, patch)
				var code := Chunk.cell(chunks[key], point - key * Chunk.SIDE)
				if (y == height - 1 and code == 0) or (y >= height and code != 0):
					return false
	return true


func _code(scenario: Dictionary, point: Vector3i) -> int:
	var key := Chunk.coordinate(Vector3(point))
	var patch: Dictionary = scenario.overlay.patches.get(key, {})
	var bytes := Overlay.apply(scenario.terrain.generate(key, Callable(), patch.get("reserved", {})), key, patch)
	return Chunk.cell(bytes, point - key * Chunk.SIDE)


func _travel(config: Dictionary) -> bool:
	var path := "user://assembly-%d.sqlite3" % Time.get_ticks_usec()
	var worlds := Registry.new()
	if worlds.initialize(ROOT + "/worlds.json", path, "test", "erelia") != OK or await worlds.join("test", "Tester") != OK:
		return false
	var world := worlds.world("world-1")
	world.definition.generation = config
	var stream := Stream.new()
	var session := Session.new(WebSocketPeer.new())
	session.account_id = "test"
	# This direct server fixture bypasses authentication; explicitly model
	# the authenticated state required by the production entry boundary.
	session.opened = true
	var send := func(_session: RefCounted, _message: Dictionary) -> void: pass
	if not stream.configure(ROOT).is_empty():
		return false
	var preparations: Array[String] = []
	_prepare_once(stream, world, worlds, preparations)
	var prepared := await stream.prepare(world, worlds, self)
	while preparations.is_empty():
		await process_frame
	if not prepared.is_empty() or not preparations[0].is_empty() or not stream._layout_tasks.is_empty():
		return false
	if not stream.enter(session, world, Chunk.catalog(ROOT)["revision"], send, null, worlds).is_empty():
		return false
	var observer = stream._observers[session]
	var store = stream._stores["world-1"]
	var exterior = store.terrain.exterior
	for link in exterior.links:
		var cell: Vector3i = link.cells[0]
		for candidate: Vector3i in link.cells:
			if candidate.y < cell.y:
				cell = candidate
		observer.motion.position = Vector3(cell) + Vector3(0.5, 0, 0.5)
		await stream._portal_entry(session, observer, worlds, observer.position + (Vector3.RIGHT if link.id.ends_with("-out") else Vector3.FORWARD) * 2, Callable(), send)
		if observer.position != link.arrival or world.portal_table.at(link.arrival) != "" or worlds.is_unlocked("world-2"):
			return false
	for site in exterior.sites:
		if site.event not in ["camp-0", "air-1", "air-2", "dungeon-0"]:
			continue
		observer.ready = true
		observer.motion.position = site.get("objective", site.marker)
		if not (await stream.interact_site(session, worlds, send)).is_empty():
			return false
		if str(site.id).begins_with("air-") and str(site.id).ends_with("-a") and not (await stream.interact_site(session, worlds, send)).is_empty():
			return false
		if str(site.event).begins_with("air-") and observer.position != site.arrival:
			return false
	var saved: Vector3 = observer.position
	var deadline := Time.get_ticks_msec() + 30000
	while store.completed != world.completed and Time.get_ticks_msec() < deadline:
		store.refresh(world, {})
		await process_frame
	if store.completed != world.completed or store.city == null:
		return false
	var built := false
	for patch in store.city.patches.values():
		if not patch["cells"].is_empty():
			built = true
	if not built:
		return false
	stream.shutdown(worlds)
	worlds.flush_positions()
	var restored := Registry.new()
	if restored.initialize(ROOT + "/worlds.json", path, "test", "erelia") != OK or await restored.join("test", "Tester") != OK:
		return false
	var result: bool = restored.world("world-1").completed.size() == 4 and restored.player("test").saved_position == saved and not restored.is_unlocked("world-2")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return result


func _prepare_once(stream: Stream, world: RefCounted, worlds: RefCounted, results: Array[String]) -> void:
	results.append(await stream.prepare(world, worlds, self))


func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)
