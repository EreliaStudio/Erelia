extends SceneTree

const Enclosure = preload("res://applications/server/world/city_enclosure.gd")
const Walls = preload("res://applications/server/world/city_walls.gd")

const Layout = preload("res://applications/server/world/city_layout.gd")
const Access = preload("res://applications/server/world/city_access.gd")
const Streets = preload("res://applications/server/world/city_streets.gd")
const Roads = preload("res://shared/voxel/road_network.gd")
const Route = preload("res://shared/voxel/road_route.gd")


func _initialize() -> void:
	if Layout.HALL_SIZE != Vector2i(32, 32) or Layout.BUILDING_SIZE != Vector2i(16, 16):
		_fail("compact parcel dimensions")
		return
	var prefab := {"anchor": [8, 1, 8], "cells": [
		{"position": [0, 1, 0], "voxel": "wood", "orientation": 0},
		{"position": [15, 4, 15], "voxel": "wood", "orientation": 0}]}
	if not Layout.fits_prefab(Layout.BUILDING_SIZE, prefab):
		_fail("centered square prefab")
		return
	prefab["cells"].append({"position": [16, 1, 8], "voxel": "air", "orientation": 0})
	if Layout.fits_prefab(Layout.BUILDING_SIZE, prefab):
		_fail("explicit air outside parcel")
		return
	if not Layout.fits_prefab(Layout.HALL_SIZE, prefab):
		_fail("larger Hall parcel")
		return
	var hall := Rect2i(128, 128, 32, 32)
	var bounds := Rect2i(0, 0, 320, 320)
	var occupied: Array[Rect2i] = []
	var first := Layout.find_site(hall, occupied, bounds)
	if not first.has_area() or not occupied.is_empty():
		_fail("first adjacent parcel and no mutation")
		return
	var protected_road := {first.get_center(): true}
	var road_cost := func(parcel: Rect2i) -> int: return -1 if Layout.intersects_road(parcel, protected_road) else 0
	var rerouted := Layout.find_site(hall, occupied, bounds, 4, road_cost)
	if not rerouted.has_area() or Layout.intersects_road(rerouted, protected_road):
		_fail("preserve existing road during city expansion")
		return
	var preferred := func(parcel: Rect2i) -> int: return 0 if parcel.position.x >= hall.end.x else 100
	var east := Layout.find_site(hall, occupied, bounds, 4, preferred)
	if east.position.x < hall.end.x:
		_fail("terrain preference overrides symmetric layout")
		return
	var east_only := Rect2i(hall.position, Vector2i(32 + 20 * 3, 32))
	var chain: Array[Rect2i] = []
	for i in range(3):
		var next := Layout.find_site(hall, chain, east_only)
		if next.position != Vector2i(hall.end.x + 4 + 20 * i, hall.position.y + 8):
			_fail("grow along current city edge without concentric rings")
			return
		chain.append(next)
	if Layout.find_site(hall, chain, east_only).has_area():
		_fail("finite corridor exhausted")
		return
	for i in range(10):
		var next := Layout.find_site(hall, occupied, bounds)
		if next.size != Layout.BUILDING_SIZE or not bounds.encloses(next) or next.grow(4).intersects(hall):
			_fail("bounded parcel and Hall clearance")
			return
		if next != Layout.find_site(hall, occupied, bounds):
			_fail("repeatable fixed-orientation search")
			return
		for previous in occupied:
			if next.grow(4).intersects(previous):
				_fail("overlap or missing road clearance")
				return
		occupied.append(next)
	if Layout.find_site(hall, [], hall).has_area():
		_fail("finite bounds exhausted")
		return
	var sample := func(x: int, _z: int) -> Dictionary: return {"height": 0 if x < 32 else 48}
	if Layout.preparation_cost(Rect2i(0, 0, 32, 32), sample, 48) <= Layout.preparation_cost(Rect2i(32, 0, 32, 32), sample, 48):
		_fail("prefer solid terrain over void")
		return
	var urban: Dictionary = {}
	for z in range(10, 42):
		for x in range(10, 42):
			urban[Vector2i(x, z)] = true
	for z in range(18, 34):
		for x in range(42, 58):
			urban[Vector2i(x, z)] = true
	var flat := func(_x: int, _z: int) -> Dictionary: return {"height": 48}
	var outline := Enclosure.plan(urban, Rect2i(0, 0, 100, 100), flat)
	if outline.is_empty() or not outline.has(Vector2i(45, 15)):
		_fail("convex enclosure must bridge the building recess")
		return
	for point in urban:
		if not outline.has(point):
			_fail("convex enclosure excludes a building")
			return
	var void_sample := func(_x: int, _z: int) -> Dictionary: return {"height": 0}
	if outline != Enclosure.plan(urban, Rect2i(0, 0, 100, 100), void_sample):
		_fail("horizontal enclosure must not depend on relief")
		return
	var diagonal: Dictionary = {}
	for start: Vector2i in [Vector2i(15, 15), Vector2i(65, 65)]:
		for z in range(start.y, start.y + 10):
			for x in range(start.x, start.x + 10):
				diagonal[Vector2i(x, z)] = true
	var rope := Enclosure.plan(diagonal, Rect2i(0, 0, 100, 100), flat)
	if rope.is_empty() or not rope.has(Vector2i(45, 45)) or rope.has(Vector2i(15, 70)):
		_fail("convex rope should bridge diagonal sites without enclosing the entire rectangle")
		return
	var line: Dictionary = {}
	for x in range(5):
		line[Vector2i(x, 0)] = true
	var relief := func(p: Vector2i) -> int: return [20, 20, 0, 13, 13][p.x]
	var heights := Walls.levels(line, relief, 99)
	if heights[Vector2i(2, 0)] != 20 or heights[Vector2i(3, 0)] != 13:
		_fail("void inherits a neighboring level but lower ground remains lower")
		return
	# Terrain changes alter height, not the horizontal tiling.
	if not _wall_spans():
		_fail("frame oblique road crossings only between actual supports")
		return
	var no_gates: Array[Dictionary] = []
	var flat_modules := Walls.plan(outline, no_gates, Rect2i(0, 0, 100, 100), func(_p: Vector2i) -> int: return 20)
	var stepped_modules := Walls.plan(outline, no_gates, Rect2i(0, 0, 100, 100), func(p: Vector2i) -> int: return 20 if p.x < 35 else 13)
	if flat_modules.is_empty() or stepped_modules.size() != flat_modules.size():
		_fail("relief must not change wall module count")
		return
	var found_lower := false
	var found_upper := false
	for index in range(flat_modules.size()):
		var original := flat_modules[index]
		var stepped := stepped_modules[index]
		if original.kind != stepped.kind or original.pivot != stepped.pivot or original.turns != stepped.turns:
			_fail("relief must not change horizontal wall geometry")
			return
		var pivot: Vector2i = stepped.pivot
		var high := false
		for offset in Walls._core(stepped.kind):
			var column := pivot + Walls._rotate(offset, stepped.turns)
			high = high or column.x < 35
		if stepped.height != (20 if high else 13):
			_fail("a wall span must clear its highest supporting terrace")
			return
		found_lower = found_lower or stepped.height == 13
		found_upper = found_upper or stepped.height == 20
	if not found_lower or not found_upper:
		_fail("wall fixture must span both terrain levels")
		return
	var footprint: Dictionary = {}
	for z in range(16):
		for x in range(16):
			footprint[Vector2i(x, z)] = true
	var road := Roads.new()
	for z in range(6, 11):
		for x in range(12, 21):
			road.columns[Vector2i(x, z)] = {"height": 20, "orientation": -1, "base": 19, "natural": 20}
	var gates := Access.road_crossings(footprint, road.columns)
	if gates.size() != 1 or gates[0]["point"] != Vector2i(15, 8) or gates[0]["direction"] != Vector2i.RIGHT:
		_fail("center the gate on the existing five-wide road")
		return
	road.routes.append({"id": "town", "width": 5, "centers": [Vector2i(12, 8), Vector2i(20, 8)]})
	road._trees[0] = [Vector2i(12, 8), Vector2i(20, 8)]
	var restored := Roads.new()
	restored._restore(JSON.parse_string(JSON.stringify(road._snapshot())))
	if restored._snapshot() != road._snapshot():
		_fail("preserve road profiles and route topology across save and load")
		return
	if not _road_landings():
		_fail("town access must provide a complete supported road landing")
		return
	if not _supported_junction_search():
		_fail("invalid wide junctions must not exhaust the route search budget")
		return
	if not _widen_registered_center():
		_fail("a registered narrow center must not count as a five-wide connection")
		return
	if not _primary_root_connection():
		_fail("primary road must reach the original portal")
		return
	if not _proven_approach_activation():
		_fail("portal proof must be revalidated and only published on activation")
		return
	if not _reserved_approach_profiles():
		_fail("secondary road must preserve reserved future profiles")
		return
	if not _reserved_town_gate() or not _reserved_streets():
		_fail("town gates and streets must preserve reserved exterior grades")
		return
	if not _town_access_grade():
		_fail("town connection must match the actual constructed landing")
		return
	print("CITY_LAYOUT_TEST_PASSED")
	quit(0)


func _road_landings() -> bool:
	var bounds := Rect2i(0, 0, 48, 48)
	var flat := func(_x: int, _z: int) -> Dictionary: return {"height": 20, "bottom": 2}
	var center := Vector2i(24, 24)
	if not Access._road_landing({}, bounds, flat, center, 20):
		return false
	# All 25 columns matter, including corners outside the old two rows.
	for z in range(-2, 3):
		for x in range(-2, 3):
			var bad := center + Vector2i(x, z)
			var hole := func(px: int, pz: int) -> Dictionary:
				return {"height": 0, "bottom": 0} if Vector2i(px, pz) == bad else flat.call(px, pz)
			if Access._road_landing({}, bounds, hole, center, 20):
				return false
	var raised := func(_x: int, _z: int) -> Dictionary: return {"height": 23, "bottom": 2}
	if not Access._road_landing({}, bounds, raised, center, 20) or Access._road_landing({}, bounds, raised, center, 19):
		return false
	var approach_gap := func(x: int, _z: int) -> Dictionary:
		return {"height": 0, "bottom": 0} if x == center.x + 1 else {"height": 20, "bottom": 2}
	if not Access._route({}, bounds, 20, approach_gap, center, Vector2i.RIGHT).is_empty():
		return false
	var approach_cut := func(x: int, _z: int) -> Dictionary:
		return {"height": 30 if x == center.x + 1 else 20, "bottom": 2}
	if not Access._route({}, bounds, 20, approach_cut, center, Vector2i.RIGHT).is_empty():
		return false
	# A complete pad may be graded within the permitted limit. Requiring
	# identical natural heights on every lane would discard this gate.
	var uneven := func(_x: int, z: int) -> Dictionary:
		return {"height": 20 if z == center.y else 23, "bottom": 2}
	var graded := Access._route({}, bounds, 20, uneven, center, Vector2i.RIGHT)
	if graded.is_empty() or int(graded["target"]) != 20:
		return false
	var shallow := func(_x: int, _z: int) -> Dictionary: return {"height": 22, "bottom": 20}
	if Access._road_landing({}, bounds, shallow, center, 20) or Access._road_landing({}, bounds, flat, Vector2i(1, 24), 20):
		return false
	if Access._road_landing({center + Vector2i(2, 2): true}, bounds, flat, center, 20):
		return false
	# Exercise the access planner, and verify its selected landing with
	# the actual detailed five-wide road planner at every orientation.
	for direction: Vector2i in Access.DIRECTIONS:
		var access := Access._route({}, bounds, 17, flat, center, direction)
		if access.is_empty():
			return false
		var endpoint := center + direction * int(access["length"])
		var planner := Route.new()
		for p: Vector2i in access["columns"]:
			var profile: Dictionary = access["columns"][p]
			if profile["shape"] == "flat":
				planner.landings[p] = int(profile["height"])
		var blocked := func(p: Vector2i) -> bool:
			return access["columns"].has(p) and access["columns"][p]["shape"] != "flat"
		if planner.plan(Vector3i(48, 48, 48), flat, endpoint, endpoint, 5, blocked).has("error"):
			return false
	return true


class JunctionIsland extends RefCounted:
	func island(_point: Vector2i) -> int:
		return 0


class JunctionTerrain extends RefCounted:
	var dimensions := Vector3i(64, 48, 64)
	var portals: Array[Dictionary] = []
	var exterior := JunctionIsland.new()

	func column_sampler(_include_passages: bool = true) -> Callable:
		return func(x: int, z: int) -> Dictionary:
			var hole := x in [22, 32] and z in [20, 30]
			return {"height": 0, "bottom": 0} if hole else {"height": 12, "bottom": 2}


func _supported_junction_search() -> bool:
	var roads := Roads.new()
	roads._terrain = JunctionTerrain.new()
	var source := Vector2i(25, 25)
	var valid := Vector2i(45, 25)
	var targets: Array[Vector2i] = [Vector2i(20, 20), Vector2i(20, 30), Vector2i(30, 20), Vector2i(30, 30), valid]
	roads._trees[0] = targets
	# All five existing junctions support three-wide roads. Four cannot
	# accommodate the wider town link because their outer lane is void.
	for target in targets:
		for z in range(-1, 2):
			for x in range(-1, 2):
				roads.columns[target + Vector2i(x, z)] = {"height": 12, "orientation": -1, "base": 11, "natural": 12}
	var prior := roads.columns.duplicate(true)
	roads._attach(source, 5, "town")
	if not roads.issues.is_empty() or roads.routes.size() != 1:
		return false
	var centers: Array = roads.routes[0]["centers"]
	if centers.front() != source or centers.back() != valid:
		return false
	for point in prior:
		if roads.columns[point] != prior[point]:
			return false
	return true


# A primary link must reach the original portal rather than only a
# closer, three-wide branch attached to that portal.
func _primary_root_connection() -> bool:
	var roads := Roads.new()
	roads._terrain = JunctionTerrain.new()
	var root := Vector2i(12, 40)
	var spur := Vector2i(36, 40)
	var destination := Vector2i(40, 45)
	roads._departures[root] = Vector2i.RIGHT
	roads._attach(root, 5, "origin")
	roads._attach(spur, 3, "camp-0")
	roads._attach(destination, 5, "forward")
	if not roads.issues.is_empty() or roads.routes.size() != 2:
		return false
	var primary: Array = roads.routes.back()["centers"]
	return primary.has(root) and primary.has(destination) and roads.routes.back()["width"] == 5


func _widen_registered_center() -> bool:
	var roads := Roads.new()
	roads._terrain = JunctionTerrain.new()
	var a := Vector2i(12, 40)
	var b := Vector2i(36, 40)
	var narrow := Route.new().plan(roads._terrain.dimensions, roads._terrain.column_sampler(), a, b, 3)
	if narrow.has("error"):
		return false
	roads.columns = narrow["columns"]
	roads._trees[0] = narrow["centers"].duplicate()
	# Persisted trees can contain repeated junction centers.
	roads._trees[0].append(a)
	roads.routes.append({"id": "camp-0", "centers": narrow["centers"], "width": 3})
	var prior := roads.columns.duplicate(true)
	roads._attach(a, 5, "town")
	if not roads.issues.is_empty() or roads.routes.size() != 2 or roads.routes.back()["width"] != 5:
		return false
	for z in range(-2, 3):
		for x in range(-2, 3):
			if not roads.columns.has(a + Vector2i(x, z)):
				return false
	for point in prior:
		if roads.columns[point] != prior[point]:
			return false
	# A second request is idempotent and must not add another link.
	roads._attach(a, 5, "town")
	return roads.issues.is_empty() and roads.routes.size() == 2


func _proven_approach_activation() -> bool:
	var a := Vector2i(12, 40)
	var b := Vector2i(36, 40)
	var centers: Array[Vector2i] = []
	for z in range(40, 46):
		centers.append(Vector2i(a.x, z))
	for x in range(a.x + 1, b.x + 1):
		centers.append(Vector2i(x, 45))
	for z in range(44, 39, -1):
		centers.append(Vector2i(b.x, z))
	var roads := Roads.new()
	roads._terrain = JunctionTerrain.new()
	var middle := centers.size() / 2
	roads._proof_routes = [{"centers": centers.slice(0, middle + 1), "width": 5}, {"centers": centers.slice(middle), "width": 5}]
	roads._trees[0] = [b]
	var site := {"id": "air-1-b", "access": a}
	if roads._site_width(site) != 5 or roads._site_width({"id": "camp-0", "access": a}) != 3:
		return false
	if not roads.columns.is_empty() or not roads.routes.is_empty():
		return false
	roads._attach(a, 5, "forward")
	if not roads.issues.is_empty() or roads.routes.size() != 1 or roads.routes[0]["centers"] != centers:
		return false
	var fallback := Roads.new()
	fallback._terrain = JunctionTerrain.new()
	fallback._proof_routes = roads._proof_routes
	fallback._trees[0] = [b]
	var obstacle := Vector2i(24, 45)
	fallback._reserved.append(Rect2i(obstacle, Vector2i.ONE))
	fallback._attach(a, 5, "forward")
	return fallback.issues.is_empty() and fallback.routes.size() == 1 and fallback.routes[0]["centers"] != centers and not fallback.columns.has(obstacle)


func _reserved_approach_profiles() -> bool:
	var roads := Roads.new()
	roads._terrain = JunctionTerrain.new()
	var a := Vector2i(12, 40)
	var b := Vector2i(36, 40)
	var reserved_point := Vector2i(24, 40)
	# A future raised pad forces compatible grading at this point;
	# it must not appear in the visible network merely by being reserved.
	roads._proof_columns[reserved_point] = {"height": 13, "orientation": -1, "base": 11, "natural": 12}
	var prior := roads._proof_columns.duplicate(true)
	roads._trees[0] = [b]
	if not roads.columns.is_empty() or roads._planning_profiles() != prior:
		return false
	roads._attach(a, 3, "camp-0")
	if not roads.issues.is_empty() or roads.routes.size() != 1 or roads._proof_columns != prior:
		return false
	if roads.columns.has(reserved_point) and roads.columns[reserved_point] != prior[reserved_point]:
		return false
	return true


func _wall_spans() -> bool:
	for axis: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN]:
		var modules: Array[Dictionary] = [
			{"kind": "joint", "pivot": Vector2i.ZERO, "turns": 0, "height": 14},
			{"kind": "joint", "pivot": axis * 10, "turns": 0, "height": 17}]
		var gaps := {}
		var roads := {}
		for i in range(1, 10):
			gaps[axis * i] = true
			roads[axis * i] = {"height": 19 if i == 6 else 15}
		if not Walls.road_spans(modules, gaps, roads, {axis * 3: true}, 64).is_empty() or gaps.size() != 9:
			return false
		if not Walls.road_spans(modules, gaps, roads, {}, 24).is_empty() or gaps.size() != 9:
			return false
		var spans := Walls.road_spans(modules, gaps, roads, {}, 64)
		if spans.size() != 1 or not gaps.is_empty() or spans[0].height != 23 or spans[0].direction != axis:
			return false
	return true


func _reserved_town_gate() -> bool:
	var point := Vector2i(12, 12)
	var route := {"point": point, "direction": Vector2i.RIGHT, "length": 6, "target": 20,
		"columns": {point + Vector2i.RIGHT: {"height": 20, "shape": "flat", "orientation": 0}}}
	var overlap := point + Vector2i.RIGHT
	var reserved := {overlap: {"height": 20, "orientation": -1}}
	if not Access.compatible_profiles(route, reserved):
		return false
	reserved[overlap]["orientation"] = 0
	if Access.compatible_profiles(route, reserved):
		return false
	reserved[overlap]["orientation"] = -1
	reserved[point + Vector2i(8, 2)] = {"height": 21, "orientation": -1}
	if Access.compatible_profiles(route, reserved):
		return false
	reserved[point + Vector2i(8, 2)]["height"] = 20
	return Access.compatible_profiles(route, reserved)


func _reserved_streets() -> bool:
	var a := Rect2i(4, 8, 8, 8)
	var b := Rect2i(24, 8, 8, 8)
	var lots: Array[Rect2i] = [a, b]
	var levels := {a: 20, b: 20}
	var bounds := Rect2i(0, 0, 40, 32)
	var sample := func(_x: int, _z: int) -> Dictionary: return {"height": 20, "bottom": 2}
	var reserved: Dictionary = {}
	for z in range(8, 16):
		reserved[Vector2i(18, z)] = {"height": 20, "orientation": -1}
	if Streets.plan(lots, levels, bounds, sample, reserved)["unconnected"] != 0:
		return false
	for point in reserved:
		reserved[point]["orientation"] = 0
	var blocked := Streets.plan(lots, levels, bounds, sample, reserved)
	if blocked["unconnected"] != 1:
		return false
	for point in reserved:
		if blocked["columns"].has(point):
			return false
	return true


func _town_access_grade() -> bool:
	var endpoint := Vector2i(12, 12)
	var gate := {"target": 20, "length": 6}
	var landing: Dictionary = {}
	var local: Dictionary = {}
	for z in range(-2, 3):
		for x in range(-2, 3):
			var point := endpoint + Vector2i(x, z)
			landing[point] = {"height": 20}
			if x <= 0:
				local[point] = {"height": 20, "code": 1}
	if not Roads._matches_town_access(gate, endpoint, Vector2i.RIGHT, landing, local, 1):
		return false
	var corner := endpoint + Vector2i(-2, 2)
	local[corner]["height"] = 21
	if Roads._matches_town_access(gate, endpoint, Vector2i.RIGHT, landing, local, 1):
		return false
	local[corner]["height"] = 20
	local[corner]["code"] = 2
	if Roads._matches_town_access(gate, endpoint, Vector2i.RIGHT, landing, local, 1):
		return false
	local[corner]["code"] = 1
	landing[corner]["height"] = 21
	if Roads._matches_town_access(gate, endpoint, Vector2i.RIGHT, landing, local, 1):
		return false
	landing[corner]["height"] = 20
	local.erase(corner)
	return not Roads._matches_town_access(gate, endpoint, Vector2i.RIGHT, landing, local, 1)


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
