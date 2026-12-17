extends SceneTree

const Route = preload("res://shared/voxel/road_route.gd")
const Overlay = preload("res://shared/voxel/road_overlay.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Visibility = preload("res://shared/voxel/road_visibility.gd")
const RoadChecks = preload("res://tests/road_network_checks.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var size := Vector3i(48, 48, 48)
	var flat := func(_x: int, _z: int) -> Dictionary: return {"height": 12, "bottom": 2}
	if not _terrain_routes(flat):
		_fail("flat curves, diagonal clearance and elevation detours")
		return
	var planner := Route.new()
	var a := Vector2i(5, 16)
	var b := Vector2i(41, 16)
	var road := planner.plan(size, flat, a, b, 3)
	if road.has("error") or road["columns"].size() != 39 * 3 or planner.plan(size, flat, a, b, 3) != road:
		_fail("deterministic three-wide flat route")
		return
	# A branch meeting an already graded road uses its saved elevation
	# and complete profile rather than the underlying natural surface.
	var prior: Dictionary = {}
	for z in range(15, 18):
		for x in range(4, 7):
			prior[Vector2i(x, z)] = {"height": 13, "orientation": -1, "base": 10, "natural": 12}
	planner.existing = prior
	var graded := planner.plan(size, flat, a, a, 3)
	if graded.has("error") or graded["columns"] != prior:
		_fail("existing graded road profile must be retained")
		return
	planner.existing = {}
	if not _directed_approaches(size, flat, a, b):
		_fail("portal road must meet its front in search and replay")
		return
	var reserved := func(point: Vector2i) -> bool: return Rect2i(20, 10, 5, 12).has_point(point)
	road = planner.plan(size, flat, a, b, 3, reserved)
	if road.has("error"):
		_fail("route around reserved structure")
		return
	for point: Vector2i in road["columns"]:
		if reserved.call(point):
			_fail("reserved structure overwritten")
			return
	var gap := func(x: int, _z: int) -> Dictionary: return {"height": 0 if x == 24 else 12, "bottom": 2}
	if not planner.plan(size, gap, a, b, 3).has("error"):
		_fail("one-voxel void crossing accepted")
		return
	var terrace := func(x: int, _z: int) -> Dictionary: return {"height": 12 if x < 24 else 15, "bottom": 2}
	var ramp := planner.plan(size, terrace, a, b, 3)
	if ramp.has("error"):
		_fail("three-voxel terrace crossing")
		return
	var rising := 0
	for point: Vector2i in ramp["columns"]:
		var profile: Dictionary = ramp["columns"][point]
		if absi(int(profile["height"]) - int(terrace.call(point.x, point.y)["height"])) > 3:
			_fail("earthwork limit")
			return
		if int(profile["orientation"]) >= 0:
			rising += 1
			if int(profile["orientation"]) != 0:
				_fail("uphill ramp orientation")
				return
	if rising != 9:
		_fail("three rows of three-wide slopes")
		return
	var route := {"centers": ramp["centers"], "width": 3}
	if not _replay_checks(size, terrace, ramp):
		_fail("revalidate recorded road centers without altering existing profiles")
		return
	if not RoadChecks.route_geometry(route, ramp["columns"]):
		_fail("valid ramp geometry rejected")
		return
	var reverse := Route.new().plan(size, terrace, b, a, 3)
	if reverse.has("error") or not RoadChecks.route_geometry({"centers": reverse["centers"], "width": 3}, reverse["columns"]):
		_fail("valid downhill ramp geometry rejected")
		return
	var invalid: Dictionary = ramp["columns"].duplicate(true)
	for point in invalid:
		if int(invalid[point]["orientation"]) >= 0:
			invalid[point]["orientation"] = 2
			break
	if RoadChecks.route_geometry(route, invalid):
		_fail("incorrect ramp orientation accepted")
		return
	invalid = ramp["columns"].duplicate(true)
	invalid.erase(a + Vector2i(1, 1))
	if RoadChecks.route_geometry(route, invalid):
		_fail("missing pad corner accepted")
		return
	var steep := func(x: int, _z: int) -> Dictionary: return {"height": 8 if x < 24 else 30, "bottom": 2}
	if not planner.plan(size, steep, a, b, 5).has("error"):
		_fail("unsupported cliff accepted")
		return
	var catalog := Chunk.catalog("res://content")
	var codes: Dictionary = catalog["codes"]
	var patches := Overlay.compile(ramp["columns"], codes, "voxels/dirt-block.json")
	for point: Vector2i in ramp["columns"]:
		var profile: Dictionary = ramp["columns"][point]
		var surface := Vector3i(point.x, int(profile["height"]) - 1, point.y)
		var coordinate := Chunk.coordinate(Vector3(surface))
		var bytes := Overlay.apply(Chunk.empty(), patches[coordinate])
		var code := bytes.decode_u16(Chunk.index(surface - coordinate * Chunk.SIDE) * 2)
		var expected := int(codes["voxels/dirt-block.json"]) if int(profile["orientation"]) < 0 else int(codes["voxels/stone-slope.json"]) + int(profile["orientation"])
		if code != expected:
			_fail("chunk-local surface voxel")
			return
	if not _shared_exit_access(size, flat, a, b):
		_fail("active site already on the locked exit route must remain visible")
		return
	print("ROAD_ROUTE_TEST_PASSED")
	quit(0)


func _terrain_routes(flat: Callable) -> bool:
	var size := Vector3i(160, 48, 96)
	var start := Vector2i(8, 48)
	var end := Vector2i(150, 48)
	var planner := Route.new()
	for width: int in [3, 5]:
		var road := planner.plan(size, flat, start, end, width)
		if road.has("error") or road != planner.plan(size, flat, start, end, width):
			return false
		if planner.replay(size, flat, road.centers, width) != road:
			return false
		var deviation := 0
		var previous := start
		for center: Vector2i in road.centers:
			if center.distance_squared_to(previous) > 2:
				return false
			previous = center
			deviation = maxi(deviation, absi(center.y - start.y))
		if deviation < 2 or deviation > 6 or previous != end:
			return false
		# Neither endpoint pad includes this outside corner of the sweep.
		var diagonal := [start, start + Vector2i.ONE]
		var obstacle := start + Vector2i(width / 2 + 1, -width / 2)
		var blocked := func(point: Vector2i) -> bool: return point == obstacle
		if planner.replay(size, flat, diagonal, width).has("error") or not planner.replay(size, flat, diagonal, width, blocked).has("error"):
			return false
		# A short level detour wins over two avoidable flights in either order.
		for rise: int in [-3, 3]:
			var sample := func(x: int, z: int) -> Dictionary:
				return {"height": 12 + (rise if Rect2i(22, 45, 12, 7).has_point(Vector2i(x, z)) else 0), "bottom": 2}
			var detour := planner.plan(size, sample, start, Vector2i(48, 48), width)
			if detour.has("error"):
				return false
			for profile: Dictionary in detour.columns.values():
				if profile.height != 12 or profile.orientation != -1:
					return false
	return true


func _shared_exit_access(size: Vector3i, sample: Callable, a: Vector2i, b: Vector2i) -> bool:
	var result := Route.new().plan(size, sample, b, a, 5)
	if result.has("error"):
		return false
	var access := Vector2i(23, 16)
	var routes: Array[Dictionary] = [{"id": "forward", "centers": result["centers"].duplicate(), "width": 5}]
	var active: Array[Vector2i] = [access]
	var visible := Visibility.before_exit(routes, result["columns"], b, active)
	if routes.size() != 1 or routes[0]["id"] != "junction" or routes[0]["centers"].back() != access or visible.has(b):
		return false
	for z in range(-2, 3):
		for x in range(-2, 3):
			if visible.get(access + Vector2i(x, z)) != result["columns"].get(access + Vector2i(x, z)):
				return false
	for point in visible:
		if visible[point] != result["columns"][point]:
			return false
	return not visible.is_empty()


func _directed_approaches(size: Vector3i, sample: Callable, a: Vector2i, b: Vector2i) -> bool:
	var planner := Route.new()
	var direct := planner.plan(size, sample, a, b, 5)
	if direct.has("error"):
		return false
	planner.departures = {a: Vector2i.DOWN, b: Vector2i.DOWN}
	if not planner.replay(size, sample, direct["centers"], 5).has("error"):
		return false
	var result := planner.plan(size, sample, a, b, 5)
	if result.has("error"):
		return false
	var centers: Array = result["centers"]
	if centers[1] - a != Vector2i.DOWN or centers[-2] - b != Vector2i.DOWN:
		return false
	centers.reverse()
	return not planner.replay(size, sample, centers, 5).has("error")


func _replay_checks(size: Vector3i, sample: Callable, ramp: Dictionary) -> bool:
	var planner := Route.new()
	var centers: Array = ramp["centers"]
	var replayed := planner.replay(size, sample, centers, 3)
	if replayed != ramp:
		return false
	var reversed := centers.duplicate()
	reversed.reverse()
	var reverse := planner.replay(size, sample, reversed, 3)
	if reverse.has("error") or reverse["columns"] != ramp["columns"] or reverse["centers"] != reversed:
		return false
	var blocked_point: Vector2i = centers[centers.size() / 2]
	var blocked := func(p: Vector2i) -> bool: return p == blocked_point
	if not planner.replay(size, sample, centers, 3, blocked).has("error"):
		return false
	var corner: Vector2i = centers.front() + Vector2i(1, 1)
	planner.existing = ramp["columns"].duplicate(true)
	planner.existing[corner]["height"] += 1
	var before := planner.existing.duplicate(true)
	if not planner.replay(size, sample, centers, 3).has("error") or planner.existing != before:
		return false
	planner.existing = {}
	var first: Vector2i = centers.front()
	for invalid in [[], [first, first], [first, first + Vector2i.ONE * 2], [first, first + Vector2i.RIGHT * 20]]:
		if not planner.replay(size, sample, invalid, 3).has("error"):
			return false
	return true


func _fail(reason: String) -> void:
	push_error("Road route: " + reason)
	quit(1)
