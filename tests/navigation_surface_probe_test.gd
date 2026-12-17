extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Candidates = preload("res://shared/navigation/voxel_surface_candidates.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Motion = preload("res://shared/character_motion.gd")
const Probe = preload("res://shared/navigation/surface_probe.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
const Body = preload("res://shared/character_geometry.gd")

var _store := Store.new()
var _motion := Motion.new()
var _map := RID()
var _region := RID()
var _graph := AStar3D.new()
var _links: Dictionary = {}
var _probe: Probe


func _initialize() -> void:
	create_timer(25.0).timeout.connect(func() -> void: _fail("timeout"))
	call_deferred("_run")


func _put(bytes: PackedByteArray, codes: Dictionary, point: Vector3i, voxel: String, orientation: int = 0) -> void:
	bytes.encode_u16(Chunk.index(point) * 2, int(codes["voxels/" + voxel + ".json"]) + orientation)


func _fail(reason: String) -> void:
	push_error("NAVIGATION_SURFACE_PROBE: " + reason)
	_cleanup()
	quit(1)


func _cleanup() -> void:
	if _probe != null:
		_probe.close()
	if _region.is_valid():
		NavigationServer3D.free_rid(_region)
		_region = RID()
	if _map.is_valid():
		NavigationServer3D.free_rid(_map)
		_map = RID()
	_motion.close()
	_store.shutdown()


func _contains(points: PackedVector3Array, point: Vector3, tolerance: float = 0.01) -> bool:
	for candidate in points:
		if candidate.distance_to(point) <= tolerance:
			return true
	return false


func _native_endpoint(start: Vector3, finish: Vector3) -> bool:
	var path := NavigationServer3D.map_get_path(_map, start, finish, true)
	return not path.is_empty() and path[-1].distance_to(finish) <= 0.6


func _reference_graph(candidates: PackedVector3Array) -> void:
	# Synchronous fixture oracle only. Production must budget and cache these
	# collision checks; do not construct this graph in a simulation tick.
	var columns: Dictionary = {}
	for candidate in candidates:
		var supported: Variant = _probe.stand(candidate)
		if supported == null:
			continue
		var point: Vector3 = supported
		var id := _graph.get_available_point_id()
		_graph.add_point(id, point)
		var column := Vector2i(floori(point.x), floori(point.z))
		if not columns.has(column):
			columns[column] = []
		columns[column].append(id)
		_links[id] = []
	for column in columns:
		for id in columns[column]:
			var at := _graph.get_point_position(id)
			for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				for other in columns.get(column + offset, []):
					var goal := _graph.get_point_position(other)
					if absf(at.y - goal.y) > Motion.STEP_HEIGHT + 0.15:
						continue
					if _probe.walk(at, goal):
						_graph.connect_points(id, other, false)
						_links[id].append(other)


func _bounded_reachable(start_id: int, end_id: int, limit: int) -> bool:
	# Unweighted reachability oracle with an explicit visit budget; not a
	# replacement for the production weighted path service.
	var queue: Array[int] = [start_id]
	var visited := {start_id: true}
	var cursor := 0
	while cursor < queue.size() and cursor < limit:
		var id := queue[cursor]
		cursor += 1
		if id == end_id:
			return true
		for other in _links[id]:
			if not visited.has(other):
				visited[other] = true
				queue.append(other)
	return false


func _run() -> void:
	var catalog := Chunk.catalog("res://content")
	var geometry := Geometry.new()
	if not geometry.configure("res://content", catalog["references"]).is_empty():
		_fail("collision geometry")
		return
	var bytes := Chunk.empty()
	var codes: Dictionary = catalog["codes"]
	# Independent decks over a ground floor, a very low roof, oriented
	# slopes/stairs/slabs and a solid wall. No artificial navigation geometry.
	for x in range(16):
		for z in range(16):
			_put(bytes, codes, Vector3i(x, 0, z), "grass-block")
	for x in range(2, 8):
		for z in range(2, 8):
			_put(bytes, codes, Vector3i(x, 4, z), "wood-block")
	for x in range(9, 13):
		for z in range(2, 7):
			_put(bytes, codes, Vector3i(x, 2, z), "wood-block")
	for z in range(10, 13):
		_put(bytes, codes, Vector3i(3, 1, z), "grass-slope")
		_put(bytes, codes, Vector3i(4, 1, z), "stone-block")
		_put(bytes, codes, Vector3i(6, 1, z), "wood-stair")
		_put(bytes, codes, Vector3i(8, 1, z), "stone-slab")
	for y in range(1, 4):
		_put(bytes, codes, Vector3i(14, y, 10), "stone-block")
	var faces := geometry.faces(bytes)
	var start := Time.get_ticks_usec()
	var candidates := Candidates.extract(faces, Vector3i.ZERO)
	var extract_us := Time.get_ticks_usec() - start
	if candidates.is_empty() or candidates != Candidates.extract(faces, Vector3i.ZERO):
		_fail("deterministic extraction")
		return
	if not _contains(candidates, Vector3(4.5, 1, 4.5)) or not _contains(candidates, Vector3(4.5, 5, 4.5)):
		_fail("stacked floor or deck collapsed")
		return
	if _contains(candidates, Vector3(3.5, 4.0, 3.5)):
		_fail("underside accepted")
		return
	if not _contains(candidates, Vector3(8.5, 1.5, 11.5)):
		_fail("slab height lost")
		return
	var translated := Candidates.extract(faces, Vector3i(1, 2, 3))
	if not _contains(translated, Vector3(20.5, 37, 52.5)):
		_fail("chunk identity translation")
		return
	# Physics validates the geometric candidates, including the low ceiling.
	_store._publish(Vector3i.ZERO, bytes, Chunk.wire(bytes), faces)
	_motion.attach(_store.physics.space)
	await physics_frame
	await physics_frame
	if not _motion.place(Vector3(4.5, 1.1, 4.5)) or not _motion.place(Vector3(4.5, 5.1, 4.5)) or _motion.place(Vector3(10.5, 1.1, 4.5)):
		_fail("native collision clearance oracle")
		return
	_probe = Probe.new(_store.physics.space, Profile.new(), func(_at: Vector3) -> bool: return true)
	var small := Probe.new(_store.physics.space, Profile.new(0.20, 0.8), func(_at: Vector3) -> bool: return true)
	if _probe.stand(Vector3(10.5, 1, 4.5)) != null or small.stand(Vector3(10.5, 1, 4.5)) == null:
		small.close()
		_fail("two physical profiles under low ceiling")
		return
	small.close()
	start = Time.get_ticks_usec()
	_reference_graph(candidates)
	var graph_us := Time.get_ticks_usec() - start
	# Compare the actual native navmesh on the identical collision input.
	# Explicit resolution/profile settings; this is a measured experiment,
	# not permission to traverse a navmesh edge without a controller check.
	var mesh := NavigationMesh.new()
	mesh.agent_height = Body.HEIGHT
	mesh.agent_radius = Body.RADIUS
	mesh.agent_max_climb = Motion.STEP_HEIGHT
	mesh.agent_max_slope = 50.0
	mesh.cell_size = 0.25
	mesh.cell_height = 0.125
	mesh.region_min_size = 1.0
	var source := NavigationMeshSourceGeometryData3D.new()
	source.add_faces(faces, Transform3D.IDENTITY)
	start = Time.get_ticks_usec()
	NavigationServer3D.bake_from_source_geometry_data(mesh, source)
	var bake_us := Time.get_ticks_usec() - start
	if mesh.get_polygon_count() == 0:
		_fail("native bake returned no polygons")
		return
	_map = NavigationServer3D.map_create()
	NavigationServer3D.map_set_cell_size(_map, mesh.cell_size)
	NavigationServer3D.map_set_cell_height(_map, mesh.cell_height)
	NavigationServer3D.map_set_active(_map, true)
	_region = NavigationServer3D.region_create()
	NavigationServer3D.region_set_navigation_mesh(_region, mesh)
	NavigationServer3D.region_set_map(_region, _map)
	var deadline := Time.get_ticks_msec() + 5000
	while NavigationServer3D.map_get_iteration_id(_map) == 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	if NavigationServer3D.map_get_iteration_id(_map) == 0:
		_fail("native map synchronization")
		return
	var ground := Vector3(3.5, 1, 3.5)
	var ground_goal := Vector3(6.5, 1, 6.5)
	var deck := Vector3(3.5, 5, 3.5)
	var deck_goal := Vector3(6.5, 5, 6.5)
	deadline = Time.get_ticks_msec() + 5000
	while NavigationServer3D.map_get_path(_map, ground, ground_goal, true).is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	# A disconnected query may return a partial path. Endpoint validation is
	# required before any native result is reported as reachable.
	if not _native_endpoint(ground, ground_goal) or not _native_endpoint(deck, deck_goal) or _native_endpoint(ground, deck_goal):
		_fail("native stacked-floor path semantics")
		return
	var ground_id := _graph.get_closest_point(ground)
	var ground_goal_id := _graph.get_closest_point(ground_goal)
	var deck_id := _graph.get_closest_point(deck)
	var deck_goal_id := _graph.get_closest_point(deck_goal)
	for pair in [[ground_id, ground_goal_id, true], [deck_id, deck_goal_id, true], [ground_id, deck_goal_id, false]]:
		if (not _graph.get_id_path(pair[0], pair[1]).is_empty()) != pair[2] or _bounded_reachable(pair[0], pair[1], _graph.get_point_count()) != pair[2]:
			_fail("reference graph stacked-floor reachability")
			return
	var queries: Array[int] = []
	var astar_queries: Array[int] = []
	var bounded_queries: Array[int] = []
	for index in range(100):
		start = Time.get_ticks_usec()
		_native_endpoint(ground, ground_goal if index % 2 == 0 else deck_goal)
		queries.append(Time.get_ticks_usec() - start)
		var end_id := ground_goal_id if index % 2 == 0 else deck_goal_id
		start = Time.get_ticks_usec()
		_graph.get_id_path(ground_id, end_id)
		astar_queries.append(Time.get_ticks_usec() - start)
		start = Time.get_ticks_usec()
		_bounded_reachable(ground_id, end_id, _graph.get_point_count())
		bounded_queries.append(Time.get_ticks_usec() - start)
	queries.sort()
	astar_queries.sort()
	bounded_queries.sort()
	print("NAVIGATION_SURFACE_PROBE_METRICS ", JSON.stringify({"triangles": faces.size() / 3, "candidates": candidates.size(), "extract_us": extract_us, "validated_nodes": _graph.get_point_count(), "reference_graph_us": graph_us, "native_polygons": mesh.get_polygon_count(), "native_bake_us": bake_us, "native_query_p95_us": queries[94], "astar_query_p95_us": astar_queries[94], "bounded_reachability_p95_us": bounded_queries[94]}))
	_cleanup()
	print("NAVIGATION_SURFACE_PROBE_PASSED")
	quit()
