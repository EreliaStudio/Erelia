extends SceneTree

const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const WorldConfig = preload("res://shared/world_config.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const Access = preload("res://applications/server/world/city_access.gd")
const Streets = preload("res://applications/server/world/city_streets.gd")
const Walls = preload("res://applications/server/world/city_walls.gd")
const Enclosure = preload("res://applications/server/world/city_enclosure.gd")
const State = preload("res://applications/server/world/city_state.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")


func _initialize() -> void:
	if not _simplified_enclosure():
		_fail("enclosure simplifies the city without cutting protected streets or filling a large corner")
		return
	if not _street_flights():
		_fail("level streets and continuous stair flights")
		return
	if not _local_terraces():
		_fail("local parcel levels and terrain-preserving roads")
		return
	if not _modular_perimeter():
		_fail("wall modules cover the rectangular perimeter")
		return
	if not _protected_perimeter():
		_fail("wall modules must not intersect reserved structures")
		return
	if not _framed_crossings():
		_fail("physical gate coverage and explicit impossible crossings")
		return
	if not _enclosure_repair():
		_fail("wall enclosure can move away from a wide junction without moving the road")
		return
	if not _distributed_access():
		_fail("multiple distributed gates and non-overlapping routes")
		return
	if not _access_profiles():
		_fail("access profile orientation and landing")
		return
	var catalog := Chunk.catalog("res://content")
	var content := Definition.load_file("res://content")
	var terrain := Terrain.new()
	var config := WorldConfig.create("overlay", "Overlay")
	if content.has("error") or not terrain.configure("res://content", config, "overlay", catalog).is_empty():
		_fail("content")
		return
	var override := {"walls": [{"straight": [content["data"]["walls"][0]["straight"][1]]}]}
	var custom := Definition.load_file("res://content", override)
	if custom.has("error") or custom["data"]["walls"][0]["straight"] != override["walls"][0]["straight"]:
		_fail("per-world wall overrides")
		return
	var invalid := Definition.load_file("res://content", {"walls": [{"straight": [content["data"]["walls"][0]["corner"][0]]}]})
	if not invalid.has("error"):
		_fail("wrong wall dimensions rejected")
		return
	var initial := Overlay.new()
	initial.compose(terrain, content, State.initial())
	if not initial.markers.has("cart:construction") or not initial.parcels.is_empty():
		_fail("cart state")
		return
	var hall := Layout.hall_site(Rect2i(0, 0, 256, 256), Vector2i(128, 128))
	var state := State.set_level(State.initial(), content["data"], hall, Rect2i(0, 0, 256, 256), Definition.HALL, 2)["state"] as Dictionary
	var first := Overlay.new()
	first.compose(terrain, content, state)
	if first.markers.has("cart:construction") or not first.markers.has("guild-hall:guild-desk"):
		_fail("guild desk replaces cart")
		return
	var codes: Dictionary = catalog["codes"]
	if _cell(first, terrain, Vector3i(hall.position.x - 1, first.elevation - 1, hall.get_center().y)) == codes["voxels/dirt-block.json"]:
		_fail("no constructed streets for solitary Hall")
		return
	var position := Vector2i(hall.end.x + 20, hall.position.y + 8)
	state["buildings"]["forge"] = {"level": 1, "position": [position.x, position.y]}
	var detached := Overlay.new()
	detached.compose(terrain, content, state)
	if detached.street_links.size() != 1 or detached.unconnected_lots != 0:
		_fail("missing road corridor after removal of intervening parcel")
		return
	var link: Dictionary = detached.street_links[0]
	var from: Vector2i = link["from"]
	var to: Vector2i = link["to"]
	var direction := Vector2i(signi(to.x - from.x), signi(to.y - from.y))
	for distance in range(1, absi(to.x - from.x) + absi(to.y - from.y)):
		var p := from + direction * distance
		var middle := Vector3i(p.x, detached.elevation - 1, p.y)
		if _cell(detached, terrain, middle) != codes["voxels/dirt-block.json"] or _cell(detached, terrain, middle + Vector3i.UP) != 0:
			_fail("blocked road corridor at %s: surface %d, clearance %d" % [str(middle), _cell(detached, terrain, middle), _cell(detached, terrain, middle + Vector3i.UP)])
			return
	for id in ["forge", "workshop", "mage-tower"]:
		var candidate := State.set_level(state, content["data"], hall, Rect2i(0, 0, 256, 256), id, 2)
		if candidate.has("error"):
			_fail("level two placement")
			return
		state = candidate["state"]
	var complete := Overlay.new()
	complete.compose(terrain, content, state)
	var repeat := Overlay.new()
	repeat.compose(terrain, content, state)
	if complete.exits.is_empty() or complete.exits != repeat.exits:
		_fail("deterministic exits")
		return
	for gate in complete.exits:
		var p := Vector3i(gate["position"][0], gate["position"][1], gate["position"][2])
		var d := Vector3i(gate["direction"][0], 0, gate["direction"][1])
		var side := Vector3i(-d.z, 0, d.x)
		for offset in range(-2, 3):
			for y in range(4):
				if _cell(complete, terrain, p + side * offset + Vector3i.UP * y) != 0:
					_fail("five-wide clear gate")
					return
	if complete.wall_modules != repeat.wall_modules or complete.wall_modules.is_empty():
		_fail("deterministic modular walls")
		return
	var kinds: Dictionary = {}
	for module in complete.wall_modules:
		kinds[module["kind"]] = true
		if not content["data"]["walls"][1][module["kind"]].has(module["prefab"]):
			_fail("wall module uses configured prefab")
			return
	if not kinds.has("gate") or not kinds.has("straight"):
		_fail("wall modules and gates")
		return
	if complete.patches != repeat.patches:
		_fail("deterministic overlay")
		return
	var open_town := Overlay.new()
	open_town.compose(terrain, content, state, false)
	if not open_town.wall_modules.is_empty() or open_town.patches == complete.patches:
		_fail("wall visibility changes wall geometry")
		return
	if open_town.parcels != complete.parcels or open_town.markers != complete.markers or open_town.street_links != complete.street_links or open_town.exits != complete.exits:
		_fail("wall visibility changes town layout or access points")
		return
	if open_town.road_footprint() != complete.road_footprint() or open_town.growth_history() != complete.growth_history():
		_fail("wall visibility changes local road profiles or growth history")
		return
	for id in state["buildings"]:
		var size := Layout.HALL_SIZE if id == Definition.HALL else Layout.BUILDING_SIZE
		var lot := State.rectangle(state["buildings"][id], size)
		var center := lot.get_center()
		var reference: String = content["data"]["buildings"][id][1]["prefab"]
		var origin := Vector3i(center.x, complete.elevation, center.y)
		var cached: Dictionary = {}
		for cell in Prefab.placement(content["prefabs"][reference], origin, 0):
			var point := Prefab.coordinate(cell["position"])
			var coordinate := Chunk.coordinate(Vector3(point))
			if not cached.has(coordinate):
				cached[coordinate] = Overlay.apply(terrain.generate(coordinate), coordinate, complete.patches.get(coordinate, {}))
			var expected := 0 if cell["voxel"] == Prefab.AIR else int(codes[cell["voxel"]]) + int(cell["orientation"])
			if Chunk.cell(cached[coordinate], point - coordinate * Chunk.SIDE) != expected:
				_fail("prefab chunk boundary: " + id)
				return
	var removed := Overlay.new()
	removed.compose(terrain, content, State.destroy(state, content["data"], "forge")["state"])
	if removed.parcels.has("forge") or removed.markers.has("forge:anvil"):
		_fail("destroy clears marker and parcel")
		return
	print("CITY_OVERLAY_TEST_PASSED")
	quit(0)


class TerracedTerrain extends RefCounted:
	var dimensions := Vector3i(256, 128, 256)
	var seed := "terrace-test"
	var codes: Dictionary
	var portal_approach_columns: Dictionary = {}
	var portals: Array[Dictionary] = []
	var exterior := Terrain.Sites.new()

	func spawn() -> Vector3:
		return Vector3(128.5, 40, 128.5)

	func column_sampler() -> Callable:
		return func(x: int, _z: int) -> Dictionary:
			return {"height": 40 if x < 146 else 46, "bottom": 8}


func _street_flights() -> bool:
	var sample := func(x: int, _z: int) -> Dictionary: return {"height": 40 if x < 20 else 46}
	var bounds := Rect2i(0, 0, 64, 64)
	var lots: Array[Rect2i] = [Rect2i(4, 8, 10, 12), Rect2i(26, 8, 10, 12)]
	var levels := {lots[0]: 40, lots[1]: 46}
	var plan := Streets.plan(lots, levels, bounds, sample)
	if plan["unconnected"] != 0 or plan["links"].size() != 1 or plan["links"][0]["stairs"] != 6:
		return false
	var link: Dictionary = plan["links"][0]
	var start: Vector2i = link["from"]
	var finish: Vector2i = link["to"]
	var stairs := 0
	var previous := 40
	for x in range(start.x + 1, finish.x):
		var p := Vector2i(x, start.y)
		var column: Dictionary = plan["columns"][p]
		var height := int(column["height"])
		for offset in range(-2, 3):
			var other: Dictionary = plan["columns"][p + Vector2i(0, offset)]
			if other["height"] != height or other["shape"] != column["shape"]:
				return false
		if column["shape"] == "stair":
			if height != previous + 1 or column["orientation"] != 0:
				return false
			stairs += 1
		elif height != previous:
			return false
		previous = height
	if previous != 46 or stairs != 6:
		return false
	var reverse := Streets.flight(finish, start, 46, 40, lots, bounds, sample)
	return not reverse.is_empty() and reverse["stairs"] == 6 and plan == Streets.plan(lots, levels, bounds, sample)


func _local_terraces() -> bool:
	var terrain := TerracedTerrain.new()
	terrain.codes = Chunk.catalog("res://content")["codes"]
	var content := Definition.load_file("res://content")
	var state := State.initial()
	state["buildings"] = {"guild-hall": {"level": 2, "position": [112, 112]}, "forge": {"level": 2, "position": [156, 120]}}
	var overlay := Overlay.new()
	overlay.compose(terrain, content, state, false)
	if overlay.parcels["guild-hall"]["elevation"] != 40 or overlay.parcels["forge"]["elevation"] != 46:
		return false
	if overlay.surface_at(158, 128, 46) != 46 or overlay.unconnected_lots != 0 or overlay.street_links.size() != 1:
		return false
	var sample := terrain.column_sampler()
	if Layout.preparation_cost(Rect2i(156, 120, 16, 16), sample, 40) != 0:
		return false
	if not overlay.markers.has("forge:anvil"):
		return false
	var marker: Vector3 = overlay.markers["forge:anvil"]["position"]
	return marker.y >= 46


func _simplified_enclosure() -> bool:
	var urban: Dictionary = {}
	for rect: Rect2i in [Rect2i(16, 16, 24, 64), Rect2i(40, 16, 40, 24), Rect2i(40, 44, 4, 4), Rect2i(40, 56, 4, 4)]:
		for z in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				urban[Vector2i(x, z)] = {"height": 20, "shape": "flat"}
	var bounds := Rect2i(0, 0, 128, 128)
	var sample := func(_x: int, _z: int) -> Dictionary: return {"height": 20}
	var outline := Enclosure.plan(urban, bounds, sample)
	if outline.is_empty() or outline.has(Vector2i(76, 76)) or Enclosure.corners(outline) >= Enclosure.corners(urban) or Enclosure.corners(outline) <= 4:
		return false
	for p in urban:
		if not outline.has(p):
			return false
	var gates := Access.plan_enclosure(outline, urban, bounds, sample)
	if gates.is_empty() or gates != Access.plan_enclosure(outline, urban, bounds, sample):
		return false
	for gate in gates:
		if gate["approach"].is_empty() or not outline.has(gate["point"]):
			return false
		for p in gate["approach"]:
			if urban.has(p) or not outline.has(p):
				return false
	return outline == Enclosure.plan(urban, bounds, sample)


func _modular_perimeter() -> bool:
	var footprint: Dictionary = {}
	for z in range(10, 40):
		for x in range(10, 48):
			footprint[Vector2i(x, z)] = true
	var bounds := Rect2i(0, 0, 64, 64)
	var modules := Walls.plan(footprint, [], bounds)
	var covered: Dictionary = {}
	var kinds: Dictionary = {}
	for module in modules:
		var kind: String = module["kind"]
		kinds[kind] = int(kinds.get(kind, 0)) + 1
		var pivot: Vector2i = module["pivot"]
		for p in Walls._core(kind):
			var point := pivot + Walls._rotate(p, int(module["turns"]))
			if covered.has(point):
				return false
			covered[point] = true
	for p: Vector2i in footprint:
		for direction: Vector2i in Walls.DIRECTIONS:
			if not footprint.has(p + direction) and not covered.has(p):
				return false
	return kinds.get("corner", 0) == 4 and kinds.get("straight", 0) > 0 and kinds.get("joint", 0) > 0


func _protected_perimeter() -> bool:
	var footprint: Dictionary = {}
	for z in range(10, 40):
		for x in range(10, 48):
			footprint[Vector2i(x, z)] = true
	var bounds := Rect2i(0, 0, 64, 64)
	var baseline := Walls.plan(footprint, [], bounds)
	# The reservation intersects the full thickness of a wall, not just its centerline.
	var obstacle := {Vector2i(20, 9): true, Vector2i(10, 10): true}
	var hit := false
	for module in baseline:
		for column in Walls.module_columns(module.kind, module.pivot, int(module.turns)):
			if obstacle.has(column):
				hit = true
	var safe := Walls.plan(footprint, [], bounds, Callable(), 1, obstacle)
	if not hit or safe.is_empty():
		return false
	for module in safe:
		for column in Walls.module_columns(module.kind, module.pivot, int(module.turns)):
			if obstacle.has(column):
				return false
	if safe != Walls.plan(footprint, [], bounds, Callable(), 1, obstacle):
		return false
	if Walls.clear_of_structures(footprint, obstacle):
		return false
	var routes: Array[Dictionary] = [{"point": Vector2i(30, 10), "direction": Vector2i.UP, "elevation": 1}]
	var gate_obstacle := {Vector2i(33, 9): true}
	var open_gate := Walls.plan(footprint, routes, bounds, Callable(), 1, gate_obstacle)
	for module in open_gate:
		if module.kind == "gate":
			return false
		for column in Walls.module_columns(module.kind, module.pivot, int(module.turns)):
			if gate_obstacle.has(column) or column == Vector2i(30, 10):
				return false
	return not open_gate.is_empty()


func _framed_crossings() -> bool:
	var footprint: Dictionary = {}
	for z in range(10, 70):
		for x in range(10, 70):
			footprint[Vector2i(x, z)] = true
	var bounds := Rect2i(0, 0, 96, 96)
	var roads: Dictionary = {}
	for z in range(4, 76):
		for x in range(24, 29):
			roads[Vector2i(x, z)] = {"height": 20, "orientation": -1}
		for x in range(48, 51):
			roads[Vector2i(x, z)] = {"height": 20, "orientation": -1}
	var crossings := Access.road_crossings(footprint, roads)
	if crossings.size() != 4:
		return false
	var flat := func(_p: Vector2i) -> int: return 20
	var modules := Walls.plan(footprint, crossings, bounds, flat, 20, {}, roads)
	var count := 0
	for module in modules:
		if module.kind == "gate":
			count += 1
		else:
			for column in Walls.module_columns(module.kind, module.pivot, int(module.turns)):
				if roads.has(column):
					return false
	if count != 4 or not Walls.uncovered(footprint, modules).is_empty():
		return false
	var before := roads.duplicate(true)
	# Extend one road into a gate pillar; this gate cannot fit intact.
	roads[Vector2i(23, 10)] = {"height": 20, "orientation": -1}
	var widened := Walls.plan(footprint, crossings, bounds, flat, 20, {}, roads)
	var gaps := Walls.uncovered(footprint, widened)
	if not gaps.has(Vector2i(26, 10)):
		return false
	for module in widened:
		if module.kind == "gate" and module.pivot == Vector2i(26, 10):
			return false
	for point in before:
		if roads[point] != before[point]:
			return false
	# A raised lane at a crossing must not erase the prefab's lintel.
	roads = before.duplicate(true)
	roads[Vector2i(25, 10)]["height"] = 21
	var raised := Walls.plan(footprint, crossings, bounds, flat, 20, {}, roads)
	for module in raised:
		if module.kind == "gate" and module.pivot == Vector2i(26, 10):
			return false
	return Walls.uncovered(footprint, raised).has(Vector2i(26, 10))


func _enclosure_repair() -> bool:
	var urban: Dictionary = {}
	for z in range(32, 54):
		for x in range(32, 54):
			urban[Vector2i(x, z)] = {"height": 20}
	var bounds := Rect2i(0, 0, 128, 128)
	var sample := func(_x: int, _z: int) -> Dictionary: return {"height": 20, "bottom": 8}
	var outline := Enclosure.plan(urban, bounds, sample)
	var edge := 0
	for point: Vector2i in outline:
		if point.y == 42:
			edge = maxi(edge, point.x)
	var roads: Dictionary = {}
	# This junction is too wide precisely at the initial wall. Either
	# approach narrows to five lanes, so a nearby straight gate can fit.
	for x in range(48, 120):
		var radius := 4 if absi(x - edge) <= 2 else 2
		for z in range(42 - radius, 43 + radius):
			roads[Vector2i(x, z)] = {"height": 20, "orientation": -1}
	var before := roads.duplicate(true)
	var overlay := Overlay.new()
	overlay._bounds = bounds
	overlay._dimensions = Vector3i(128, 64, 128)
	overlay._sample = sample
	overlay.elevation = 20
	var no_routes: Array[Dictionary] = []
	if overlay._wall_plan(outline, no_routes, roads)["gaps"].is_empty():
		return false
	overlay._pending_enclosure = {"outline": outline, "routes": no_routes, "urban": urban, "include_walls": false}
	overlay.finish_walls(roads)
	return roads == before and overlay.wall_metrics["open_perimeter_columns"] == 0 and overlay.wall_metrics["gates"] > 0 and overlay.wall_metrics["enclosed_area"] != outline.size()


func _distributed_access() -> bool:
	var footprint: Dictionary = {}
	for z in range(32, 96):
		for x in range(32, 160):
			footprint[Vector2i(x, z)] = true
	var bounds := Rect2i(0, 0, 192, 128)
	var flat := func(_x: int, _z: int) -> Dictionary: return {"height": 20}
	var gates := Access.plan(footprint, bounds, 20, flat)
	if gates.size() <= 4 or gates != Access.plan(footprint, bounds, 20, flat):
		return false
	var directions: Dictionary = {}
	var columns: Dictionary = {}
	var points: Array[Vector2i] = []
	for gate in gates:
		directions[gate["direction"]] = true
		var point: Vector2i = gate["point"]
		for previous in points:
			if point.distance_squared_to(previous) < Access.MIN_GATE_SPACING * Access.MIN_GATE_SPACING:
				return false
		points.append(point)
		for column in gate["columns"]:
			if columns.has(column):
				return false
			columns[column] = true
	if directions.size() != 4:
		return false
	var east_only := func(x: int, _z: int) -> Dictionary: return {"height": 20 if x >= 160 else 0}
	var restricted := Access.plan(footprint, bounds, 20, east_only)
	if restricted.size() < 2:
		return false
	for gate in restricted:
		if gate["direction"] != Vector2i.RIGHT:
			return false
	return true


func _access_profiles() -> bool:
	var footprint: Dictionary = {}
	for z in range(8, 24):
		for x in range(8, 24):
			footprint[Vector2i(x, z)] = true
	for delta in [-3, -1, 1, 3]:
		var sample := func(x: int, _z: int) -> Dictionary:
			return {"height": 20 + delta if x >= 24 else 20}
		var route := Access._route(footprint, Rect2i(0, 0, 64, 64), 20, sample, Vector2i(23, 16), Vector2i.RIGHT)
		if route.is_empty() or route["target"] != 20 + delta:
			return false
		var transitions := 0
		for column in route["columns"].values():
			if column["shape"] == "flat":
				continue
			transitions += 1
			if column["orientation"] != (0 if delta > 0 else 2) or column["shape"] != "stair":
				return false
		if transitions != absi(delta) * Access.WIDTH:
			return false
	return true


func _cell(overlay: Overlay, terrain: Terrain, point: Vector3i) -> int:
	var coordinate := Chunk.coordinate(Vector3(point))
	var bytes := Overlay.apply(terrain.generate(coordinate), coordinate, overlay.patches.get(coordinate, {}))
	return Chunk.cell(bytes, point - coordinate * Chunk.SIDE)


func _fail(reason: String) -> void:
	push_error("City overlay: " + reason)
	quit(1)
