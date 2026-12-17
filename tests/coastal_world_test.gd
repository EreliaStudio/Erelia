extends SceneTree

const Allocation = preload("res://shared/voxel/dungeon_allocation.gd")
const Example = preload("res://applications/content_studio/world_example.gd")
const Registry = preload("res://applications/server/world/world_registry.gd")
const Stream = preload("res://applications/server/world/exploration_stream.gd")
const Session = preload("res://applications/server/session.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Drop = preload("res://shared/voxel/dungeon_drop.gd")
const CityOverlay = preload("res://applications/server/world/city_overlay.gd")
const CityDefinition = preload("res://applications/server/world/city_definition.gd")
const RoadChecks = preload("res://tests/road_network_checks.gd")
const ROOT := "res://content"
const SEED := "wild-coast"
var _chunks: Dictionary = {}


# Studio uses preview-only destination IDs. The physical portal layout,
# including biome prefab, trigger cells, arrival and orientation, must match.
func _same_portal_geometry(actual: Array, preview: Array) -> bool:
	if actual.size() != preview.size():
		return false
	for i in range(actual.size()):
		var a: Dictionary = actual[i].duplicate()
		var b: Dictionary = preview[i].duplicate()
		a.erase("destination")
		b.erase("destination")
		if a != b:
			return false
	return true


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	if not _drop_connections():
		_fail("ordinary multi-floor drop connections")
		return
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
	if terrain.dimensions != Vector3i(2400, 256, 2400) or not actual.store.chunks.is_empty():
		_fail("expected metadata only for 150 by 150 chunks")
		return
	if terrain.seed != preview.seed or sites.sites != preview.terrain.exterior.sites or sites.links != preview.terrain.exterior.links or not _same_portal_geometry(terrain.portals, preview.terrain.portals) or terrain.portal_approach_columns != preview.terrain.portal_approach_columns or terrain.portal_approach_routes != preview.terrain.portal_approach_routes:
		_fail("server and Studio disagree")
		return
	if not sites.issues.is_empty() or sites.sites.size() != 17 or sites.links.size() != 10 or terrain.portals.size() != 1:
		_fail("incomplete site layout")
		return
	if actual.store.city == null or not _visible_sites(terrain, actual.store.city.exterior_roads, []):
		_fail("new server must publish camp roads without completion")
		return
	if not _portal_access(preview):
		_fail("blocked portal or unsupported wall in final chunks")
		return
	if not _road_network(preview):
		_fail("incomplete or disconnected coastal road network")
		return
	var earlier := Example.compose(ROOT, world.definition.generation, SEED, levels, {"role": 0, "roads": true})
	if earlier.has("error"):
		_fail(earlier.error)
		return
	var content := CityDefinition.for_world(ROOT, world.definition.generation)
	if content.has("error"):
		_fail(str(content["error"]))
		return
	# Preserve the initial camp roads during every town growth step, as
	# the live server does; do not build a mature city over a roadless map.
	var locked_overlay: CityOverlay = earlier.overlay
	var camp = earlier.roads
	if not _progression_roads(earlier.terrain, camp, []):
		_fail("initial camps must be connected without completed events")
		return
	var partial_state: Dictionary = earlier.state.duplicate(true)
	partial_state["road_history"] = locked_overlay.growth_history()
	var partial_overlay := CityOverlay.new()
	partial_overlay.compose(earlier.terrain, content, partial_state, true, true)
	var partial := Example.Roads.new()
	partial.build(earlier.terrain, partial_overlay, {"camp-0": true, "dungeon-0": true}, false)
	if not _progression_roads(earlier.terrain, partial, ["dungeon-0"]):
		_fail("only the completed dungeon may gain an access road")
		return
	for point in camp.columns:
		if partial.columns.get(point) != camp.columns[point]:
			_fail("completing a site replaced an initial camp road")
			return
	# Replay the same city and saved road history, not a separately
	# grown town whose parcel positions may depend on earlier roads.
	var state: Dictionary = earlier.state.duplicate(true)
	state["road_history"] = partial_overlay.growth_history()
	var unlocked_overlay := CityOverlay.new()
	unlocked_overlay.compose(earlier.terrain, content, state, true, true)
	var unlocked_roads := Example.Roads.new()
	var events: Dictionary = {"camp-0": true}
	for site in sites.sites:
		events[site.event] = true
	unlocked_roads.build(earlier.terrain, unlocked_overlay, events, true)
	if not _road_network({"terrain": earlier.terrain, "roads": unlocked_roads}):
		_fail("incomplete network after replaying the saved history")
		return
	for point in partial.columns:
		if unlocked_roads.columns.get(point) != partial.columns[point]:
			_fail("opening the portal replaced an earlier road")
			return
	var restored := Example.Roads.new()
	restored._restore(state["road_history"])
	for point in restored.columns:
		if unlocked_roads.columns.get(point) != restored.columns[point]:
			_fail("replaying the saved network changed a planned profile")
			return
	var counts: Array[int] = []
	var interiors: Array[Rect2i] = []
	var overworld := Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z)
	for site in sites.sites:
		if not _walkable(terrain, Vector3i(site.marker.floor())):
			_fail("blocked approach " + site.id)
			return
		if site.id.begins_with("camp-"):
			continue
		if Allocation.reservation(overworld).intersects(site.interior):
			_fail("Dungeon interior is inside the Overworld visibility clearance")
			return
		for area in interiors:
			if Allocation.reservation(area).intersects(site.interior):
				_fail("adjacent interiors within streaming radius")
				return
		if site.interior_reservation != Allocation.reservation(site.interior):
			_fail("Incorrect chunk-aligned interior reservation")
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
		var trigger: Vector3i = link.cells[0]
		var chunk := Chunk.coordinate(Vector3(trigger))
		var index := Chunk.index(trigger - chunk * Chunk.SIDE)
		var surface: Dictionary = sites.surface_patches.get(chunk, {})
		if link.id.ends_with("-out") == surface.has(index):
			_fail("archive must keep exterior gates and omit interior gates: " + link.id)
			return
		if not _walkable(terrain, Vector3i(link.arrival.floor())) or _cell(terrain, link.cells[0]) != terrain.codes["voxels/portal.json"] + (3 if link.id.ends_with("-out") else 0):
			_fail("unsafe gate " + link.id)
			return
	if not await _round_trips(stream, worlds, sites.sites):
		_fail("dungeon return or immediate retrigger")
		return
	if not await _permanent_growth(actual.store, worlds, path, content):
		_fail("permanent road geometry during construction, progression or restart")
		return
	stream.shutdown(worlds)
	worlds.flush_positions()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print("COASTAL_WORLD_TEST_PASSED")
	quit()


func _preserves(previous: Dictionary, next: Dictionary) -> bool:
	for point in previous:
		if not next.has(point) or previous[point] != next[point]:
			print("ROAD_PROFILE_CHANGED ", point, " prior=", previous[point], " next=", next.get(point))
			return false
	return true


func _permanent_growth(store: RefCounted, worlds: Registry, path: String, content: Dictionary) -> bool:
	var terrain = store.terrain
	var world := worlds.world("world-1")
	var state := Example.State.initial()
	var previous: CityOverlay = store.city
	var bounds := Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z)
	var hall := previous.hall_footprint
	# All roads built before the Hall must already avoid its future parcel.
	if hall.has_area() and Example.Layout.intersects_road(hall, previous.exterior_roads):
		return false
	for stage in [["guild-hall", 1], ["forge", 1], ["guild-hall", 2], ["workshop", 1], ["mage-tower", 1], ["forge", 2], ["workshop", 2], ["mage-tower", 2]]:
		var cost := previous.placement_cost(terrain, previous.elevation)
		var candidate := Example.State.set_level(state, content["data"], hall, bounds, stage[0], stage[1], cost, Example.Streets.TERRACED_GAP)
		if candidate.has("error"):
			print("GROWTH_FAILED ", stage, " ", candidate)
			return false
		state = candidate["state"]
		state["road_history"] = previous.growth_history()
		# Use the actual persistent state and the live asynchronous overlay refresh.
		if await worlds.save_city("world-1", state) != OK:
			return false
		while store.city_state != world.city_state:
			store.refresh(world, content)
			await process_frame
		var next: CityOverlay = store.city
		if not _preserves(previous.exterior_roads, next.exterior_roads) or not _preserves(previous.exterior_access_profiles(), next.exterior_access_profiles()):
			print("GROWTH_CHANGED ", stage)
			return false
		if next.unconnected_lots != 0:
			print("GROWTH_UNCONNECTED ", stage, " ", next.unconnected_lots)
			return false
		for id in next.parcels:
			if not previous.parcels.has(id):
				var lot := Example.State.rectangle(state["buildings"][id], Example.Layout.HALL_SIZE if id == "guild-hall" else Example.Layout.BUILDING_SIZE)
				if Example.Layout.intersects_road(lot, previous.exterior_roads):
					return false
		previous = next
	# Progression extends the same network without moving existing lanes.
	if await worlds.complete_site("world-1", "dungeon-0") != OK:
		return false
	while store.completed != world.completed:
		store.refresh(world, content)
		await process_frame
	var active: CityOverlay = store.city
	if not _preserves(previous.exterior_roads, active.exterior_roads) or not _preserves(previous.exterior_access_profiles(), active.exterior_access_profiles()):
		return false
	# Reopen the real saved database and rebuild from the saved city and event order.
	var restored := Registry.new()
	if restored.initialize(ROOT + "/servers/official.json", path, "coastal", SEED) != OK:
		return false
	var saved := restored.world("world-1")
	var rebuilt := CityOverlay.new()
	rebuilt.compose(terrain, content, saved.city_state, true, true)
	var roads := Example.Roads.new()
	roads.build(terrain, rebuilt, saved.completed, saved.exit_open)
	if not roads.issues.is_empty():
		print("GROWTH_RESTORE_FAILED ", roads.issues)
		return false
	return rebuilt.exterior_roads == active.exterior_roads and rebuilt.exterior_access_profiles() == active.exterior_access_profiles() and rebuilt.road_snapshot == active.road_snapshot


func _progression_roads(terrain: RefCounted, roads: RefCounted, completed: Array) -> bool:
	if roads.columns.is_empty() or not roads.issues.is_empty() or not roads.air_required.is_empty():
		print("PROGRESSION missing network or routing issues: ", roads.issues, " air=", roads.air_required)
		return false
	for route: Dictionary in roads.routes:
		var id: String = route["id"]
		if id == "forward" or ((id.begins_with("dungeon-") or id == "grand") and id not in completed):
			print("PROGRESSION premature route: ", id)
			return false
		var centers: Array = route["centers"]
		# Clipping the locked trunk may leave a single legitimate flat
		# junction pad. Check every lane rather than treating it as a flight.
		if id == "junction" and centers.size() == 1:
			var center: Vector2i = centers[0]
			var height: int = roads.columns.get(center, {}).get("height", -1)
			if height < 0 or not _road_pad(roads.columns, center, height, int(route["width"]) / 2):
				print("PROGRESSION invalid junction pad: ", center)
				return false
		elif not RoadChecks.route_geometry(route, roads.columns):
			print("PROGRESSION invalid geometry: ", id, " centers=", centers.size())
			return false
	# Every visible route must be part of one connected coastal network.
	if roads.routes.is_empty():
		return false
	var pending: Array = roads.routes.duplicate()
	var reached: Dictionary = {pending[0]["centers"][0]: true}
	while not pending.is_empty():
		var remaining: Array = []
		for route: Dictionary in pending:
			var connected := false
			for center: Vector2i in route["centers"]:
				if reached.has(center):
					connected = true
					break
			if connected:
				for center: Vector2i in route["centers"]:
					reached[center] = true
			else:
				remaining.append(route)
		if remaining.size() == pending.size():
			print("PROGRESSION disconnected road network")
			return false
		pending = remaining
	for site: Dictionary in terrain.exterior.sites:
		if (str(site["id"]).begins_with("camp-") or site["id"] in completed) and not reached.has(site["access"]):
			print("PROGRESSION unreachable access: ", site["id"])
			return false
	return _visible_sites(terrain, roads.columns, completed)


func _visible_sites(terrain: RefCounted, columns: Dictionary, completed: Array) -> bool:
	for site: Dictionary in terrain.exterior.sites:
		var expected: bool = str(site["id"]).begins_with("camp-") or site["id"] in completed
		var access: Vector2i = site["access"]
		if columns.has(access) != expected:
			print("PROGRESSION incorrect access visibility: ", site["id"], " expected=", expected, " at=", access)
			return false
		if expected and not _road_pad(columns, access, site["origin"].y, 1):
			print("PROGRESSION incomplete access pad: ", site["id"], " at=", access)
			return false
	if columns.has(terrain.portals[0]["access"]):
		print("PROGRESSION locked exit landing visible")
		return false
	return true


func _road_pad(columns: Dictionary, access: Vector2i, height: int, radius: int) -> bool:
	for z in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var p := access + Vector2i(x, z)
			if not columns.has(p) or int(columns[p]["height"]) != height or int(columns[p]["orientation"]) != -1:
				return false
	return true


# Count required destinations, not incidental town reconnections created
# during growth. Every named branch must still exist and reach the main road.
func _road_network(preview: Dictionary) -> bool:
	var roads = preview.roads
	var terrain = preview.terrain
	var expected: Dictionary = {"forward": terrain.portals[0]["access"]}
	for site in terrain.exterior.sites:
		expected[site.id] = site.access
	var ids: Array[String] = []
	for route in roads.routes:
		ids.append(route.id)
	print("COASTAL_ROAD_IDS ", ids, " issues=", roads.issues)
	if expected.size() != 18 or not roads.issues.is_empty() or not roads.air_required.is_empty():
		return false
	var seen: Dictionary = {}
	var pending: Array[Dictionary] = []
	for route in roads.routes:
		var centers: Array = route["centers"]
		var id: String = route["id"]
		if centers.size() < 2:
			return false
		if expected.has(id):
			if seen.has(id) or expected[id] not in [centers.front(), centers.back()]:
				return false
			seen[id] = true
		elif id != "town":
			return false
		pending.append(route)
	# A destination already on another route does not need a duplicate
	# branch. It must still be physically present at the required width.
	var reached: Dictionary = {expected["forward"]: true}
	while not pending.is_empty():
		var remaining: Array[Dictionary] = []
		for route in pending:
			var joined := false
			for p: Vector2i in route.centers:
				if reached.has(p):
					joined = true
					break
			if joined:
				for p: Vector2i in route.centers:
					if not roads.columns.has(p):
						return false
					reached[p] = true
			else:
				remaining.append(route)
		if remaining.size() == pending.size():
			return false
		pending = remaining
	for id in expected:
		var p: Vector2i = expected[id]
		if not reached.has(p) or not roads.columns.has(p):
			return false
		var radius: int = roads.main_width / 2 if id == "forward" else 1
		var height := int(roads.columns[p]["height"])
		for z in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				var lane := p + Vector2i(x, z)
				if not roads.columns.has(lane):
					return false
				var profile: Dictionary = roads.columns[lane]
				if int(profile["height"]) != height or int(profile["orientation"]) != -1:
					return false
	for route in roads.routes:
		if not RoadChecks.route_geometry(route, roads.columns):
			return false
	for profile in roads.columns.values():
		if int(profile["natural"]) <= 0 or absi(int(profile["height"]) - int(profile["natural"])) > 3:
			return false
	return true


func _portal_access(preview: Dictionary) -> bool:
	var terrain = preview.terrain
	var overlay = preview.overlay
	var cached: Dictionary = {}
	var cell := func(p: Vector3i) -> int:
		var coordinate := Chunk.coordinate(Vector3(p))
		if not cached.has(coordinate):
			var patch: Dictionary = overlay.patches.get(coordinate, {})
			cached[coordinate] = CityOverlay.apply(terrain.generate(coordinate, Callable(), patch.get("reserved", {})), coordinate, patch)
		return Chunk.cell(cached[coordinate], p - coordinate * Chunk.SIDE)
	for portal in terrain.portals:
		var arrival := Vector3i(Vector3(portal["arrival"]).floor())
		var access: Vector2i = portal["access"]
		var direction: Vector2i = portal["direction"]
		var offset := access - Vector2i(arrival.x, arrival.z)
		var distance: int = offset.x * direction.x + offset.y * direction.y
		if distance < 0:
			return false
		for step in range(distance + 1):
			var point := arrival + Vector3i(direction.x, 0, direction.y) * step
			if int(cell.call(point + Vector3i.DOWN)) == 0 or int(cell.call(point)) != 0 or int(cell.call(point + Vector3i.UP)) != 0:
				print("Blocked final portal approach at ", point)
				return false
		for trigger: Vector3i in portal["trigger_cells"]:
			var code := int(cell.call(trigger))
			var base: int = terrain.codes["voxels/portal.json"]
			if code < base or code >= base + 8:
				return false
	for site in terrain.exterior.sites:
		if not site.has("interior"):
			continue
		var side := 64 if site.id == "grand" else 32
		var center: Vector3i = site.origin
		if site.footprint != Rect2i(Vector2i(center.x, center.z) - Vector2i.ONE * (side / 2), Vector2i.ONE * side):
			return false
		# Inspect the actual chunk edits from the road through the gatehouse
		# to the trigger. This also covers the return landing inside the court.
		if site.marker != Vector3(center) + Vector3(0.5, 0, -1.5):
			return false
		for z in range(site.access.y, center.z):
			for x in range(center.x - 1, center.x + 2):
				var point := Vector3i(x, center.y, z)
				if int(cell.call(point + Vector3i.DOWN)) == 0 or int(cell.call(point)) != 0 or int(cell.call(point + Vector3i.UP)) != 0:
					print("Blocked dungeon approach at ", point)
					return false
		for dx in range(-1, 2):
			for y in range(4):
				if int(cell.call(center + Vector3i(dx, y, 0))) != terrain.codes["voxels/portal.json"]:
					return false
	var metrics: Dictionary = overlay.wall_metrics
	if metrics.get("open_perimeter_columns", -1) != 0 or metrics.get("unframed_road_columns", -1) != 0 or overlay.wall_modules.is_empty():
		print("Incomplete wall ", metrics)
		return false
	for span in overlay.wall_spans:
		var point: Vector2i = span.from
		while point != span.to + span.direction:
			if int(cell.call(Vector3i(point.x, span.height, point.y))) == 0:
				return false
			if preview.roads.columns.has(point):
				var grade: int = preview.roads.columns[point].height
				for y in range(grade, grade + 4):
					if int(cell.call(Vector3i(point.x, y, point.y))) != 0:
						return false
			point += span.direction
	return true


func _drop_connections() -> bool:
	var room := {"clear_rim": true, "clear_landing": true, "occupied": [Vector3i.ZERO, Vector3i.RIGHT, Vector3i.RIGHT * 2], "footprint": {Vector2i.ZERO: true, Vector2i.RIGHT: true, Vector2i.RIGHT * 2: true}}
	var rooms: Array[Dictionary] = [
		{"room": room, "level": 0, "origin": Vector2i.ZERO, "turns": 0},
		{"room": room, "level": 4, "origin": Vector2i.ZERO, "turns": 0},
		{"room": room, "level": 0, "origin": Vector2i(10, 10), "turns": 0}]
	var occupied: Dictionary = {}
	for index in range(rooms.size()):
		var entry := rooms[index]
		for tile: Vector2i in room.footprint:
			occupied[Vector3i(entry.origin.x + tile.x, entry.level, entry.origin.y + tile.y)] = index
	occupied[Vector3i(2, 2, 0)] = -1
	var drops := Drop.find_all(rooms, occupied)
	if drops.size() != 2:
		return false
	for drop in drops:
		if drop.from != 1 or drop.targets != [0] or drop.top.y != 4 or drop.bottom.y != 0:
			return false
	return true


# Load only the chunks needed by both physical gate approaches. Use the same
# asynchronous generation, overlay and collider publication as a live observer.
func _gate_chunks(store: Store, approaches: Array[Vector3]) -> bool:
	var wanted: Dictionary = {}
	var limit := Chunk.coordinate(Vector3(store.terrain.extent() - Vector3i.ONE))
	for position in approaches:
		var low := Chunk.coordinate(position - Vector3(0.9, 1.5, 0.9)).clamp(Vector3i.ZERO, limit)
		var high := Chunk.coordinate(position + Vector3(0.9, 3.1, 0.9)).clamp(Vector3i.ZERO, limit)
		for y in range(low.y, high.y + 1):
			for z in range(low.z, high.z + 1):
				for x in range(low.x, high.x + 1):
					wanted[Vector3i(x, y, z)] = true
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		var ready := true
		for coordinate in wanted:
			if not store.is_ready(coordinate):
				ready = false
				if store.can_request(coordinate):
					store.request(coordinate)
		if ready:
			await physics_frame
			await physics_frame
			return true
		store.collect(wanted)
		await process_frame
	return false


func _gate_walk(stream: Stream, session: Session, observer: Observer, store: Store,
		worlds: Registry, trigger: Vector3, arrival: Vector3, send: Callable) -> bool:
	for i in range(40):
		await physics_frame
		var previous := observer.position
		var direction := Vector2(trigger.x - previous.x, trigger.z - previous.z).normalized()
		observer.input(direction, false)
		observer.step(store, 0.05)
		await stream._portal_entry(session, observer, worlds, previous, Callable(), send)
		if not observer.ready:
			if observer.position != arrival or observer.world_id != "world-1" or worlds.is_unlocked("world-2"):
				return false
			# Restore the destination using real collision and support. Do not
			# inject a ready position or skip the arrival spawn check.
			await physics_frame
			await physics_frame
			observer.step(store, 0.05)
			if not observer.ready or not observer.motion.grounded or observer.position.distance_to(arrival) > 0.05:
				return false
			var world = worlds.world(observer.world_id)
			for idle in range(4):
				var at := observer.position
				observer.input(Vector2.ZERO, false)
				observer.step(store, 0.05)
				await stream._portal_entry(session, observer, worlds, at, Callable(), send)
				if not observer.ready or world.portal_table.at(observer.position + Vector3.UP * 0.8) != "" or observer.position.distance_to(arrival) > 0.05:
					return false
			return true
	print("Physical dungeon gate not reached: ", trigger, " actual=", observer.position)
	return false


func _round_trips(stream: Stream, worlds: Registry, sites: Array) -> bool:
	var session := Session.new(WebSocketPeer.new())
	session.account_id = "test"
	# Direct fixture bypasses authentication; model the authenticated session.
	session.opened = true
	var send := func(_session: RefCounted, _message: Dictionary) -> void: pass
	var world := worlds.world("world-1")
	var preparation := await stream.prepare(world, worlds, self)
	if not preparation.is_empty():
		push_error("World preparation failed: " + preparation)
		return false
	if not stream.enter(session, world, Chunk.catalog(ROOT)["revision"], send, null, worlds).is_empty():
		return false
	var observer: Observer = stream._observers[session]
	var store: Store = stream._stores["world-1"]
	for site in sites:
		if not site.has("interior"):
			continue
		var inside: Vector3i = site.gate
		var outside: Vector3i = site.origin
		var outward := Vector3(outside) + Vector3(0.5, 0, -1.5)
		var inward := Vector3(inside) + Vector3(2.5, 0, 0.5)
		var entrance := Vector3(outside) + Vector3(0.5, 0, 0.5)
		var exit := Vector3(inside) + Vector3(0.5, 0, 0.5)
		if not await _gate_chunks(store, [outward, entrance, inward, exit]):
			print("Gate chunks unavailable: ", site.id)
			return false
		# The initial exterior approach is a fixture spawn. The interior
		# approach must result from the actual registered local transfer.
		observer.reset("world-1", store.spawn(), store, outward)
		await physics_frame
		await physics_frame
		observer.step(store, 0.05)
		if not observer.ready or not observer.motion.grounded or observer.position.distance_to(outward) > 0.05:
			print("Unsafe dungeon entrance approach: ", site.id)
			return false
		if not await _gate_walk(stream, session, observer, store, worlds, entrance, inward, send):
			print("Physical local entrance failed: ", site.id)
			return false
		if not await _gate_walk(stream, session, observer, store, worlds, exit, outward, send):
			print("Physical local exit failed: ", site.id)
			return false
		print("DUNGEON_PHYSICAL_ROUND_TRIP_PASSED ", site.id)
	return true


func _connected(terrain: RefCounted, site: Dictionary) -> bool:
	var graph: Dictionary = site.connections
	var queue: Array[int] = [0]
	var reached := {0: true}
	while not queue.is_empty():
		var room: int = queue.pop_back()
		for next: int in graph[room]:
			if not graph.has(next):
				return false
			if not reached.has(next):
				reached[next] = true
				queue.append(next)
	if reached.size() != site.rooms:
		return false
	var falls: Dictionary = {}
	for drop in site.drops + site.get("internal_drops", []):
		var top: Vector3i = drop.top
		var bottom: Vector3i = drop.bottom
		if top.y <= bottom.y or not _walkable(terrain, bottom):
			return false
		for x in range(-1, 2):
			for z in range(-1, 2):
				for y in range(bottom.y, top.y + 2):
					if _cell(terrain, Vector3i(top.x + x, y, top.z + z)) != 0:
						return false
		for direction: Vector3i in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
			falls[top + direction * 2] = bottom
	# Flood actual generated chunk cells from the arrival marker.
	var start: Vector3i = site.gate + Vector3i.RIGHT * 2
	var pending: Array[Vector3i] = [start]
	var visited := {start: true}
	while not pending.is_empty():
		var p: Vector3i = pending.pop_back()
		if falls.has(p) and not visited.has(falls[p]):
			visited[falls[p]] = true
			pending.append(falls[p])
		for direction: Vector3i in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
			for dy in [0, 1, -1]:
				var next := p + direction + Vector3i.UP * int(dy)
				if visited.has(next):
					break
				if site.interior.has_point(Vector2i(next.x, next.z)) and _walkable(terrain, next):
					visited[next] = true
					pending.append(next)
					break
	var levels: Dictionary = {}
	for chamber in site.chambers:
		if not visited.has(chamber.access) or chamber.center.y != site.gate.y + chamber.floor * 7:
			print(site.id, " inaccessible ", chamber)
			return false
		for access: Vector3i in chamber.get("unit_accesses", [chamber.access]):
			if not visited.has(access):
				return false
			levels[(access.y - site.gate.y) / 7] = true
	return levels.size() == site.floors and visited.has(Vector3i(site.objective.floor()))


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
