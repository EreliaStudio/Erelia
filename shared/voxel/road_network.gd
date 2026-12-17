extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Visibility = preload("res://shared/voxel/road_visibility.gd")
const Layout = preload("res://shared/voxel/road_layout.gd")
const Route = preload("res://shared/voxel/road_route.gd")
const Overlay = preload("res://shared/voxel/road_overlay.gd")

var columns: Dictionary = {}
var issues: Array[String] = []
var routes: Array[Dictionary] = []
var air_required: Array[int] = []
var _landings: Dictionary = {}
var _proof_routes: Array = []
var _proof_columns: Dictionary = {}
var _departures: Dictionary = {}
var _trees: Dictionary = {}
var _reserved: Array[Rect2i] = []
var _access_slopes: Dictionary = {}
var _closed_landings: Dictionary = {}
var _terrain: RefCounted
var _layout := Layout.new()
var material := "voxels/dirt-block.json"
var main_width := 5


func build(terrain: RefCounted, city: RefCounted, events: Dictionary, unlocked: bool) -> void:
	_terrain = terrain
	_proof_routes = terrain.portal_approach_routes
	_proof_columns = terrain.portal_approach_columns
	var initial: Vector3 = terrain.spawn()
	var spawn := Vector2i(floori(initial.x), floori(initial.z))
	var start := spawn
	var finish := Vector2i(-1, -1)
	var camps: Array[Dictionary] = []
	for site: Dictionary in terrain.exterior.sites:
		if str(site["id"]).begins_with("camp-"):
			camps.append(site)
	for portal in terrain.portals:
		var area: Rect2i = portal["footprint"]
		var arrival: Vector3 = portal["arrival"]
		var access: Vector2i = portal.get("access", Vector2i(floori(arrival.x), floori(arrival.z)))
		_reserved.append(area)
		if portal.has("direction"):
			_departures[access] = portal["direction"]
		for z in range(-2, 3):
			for x in range(-2, 3):
				_landings[access + Vector2i(x, z)] = int(arrival.y)
		if portal["id"] == "backward":
			start = access
		elif portal["id"] == "forward":
			# Reserve the same trunk before unlock even without camps. A later
			# town gate can otherwise choose a different junction on replay.
			finish = access
	for site in terrain.exterior.sites:
		_reserved.append(site["footprint"])
		var radius := 2 if str(site["id"]).begins_with("air-") else 1
		for z in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				_landings[site["access"] + Vector2i(x, z)] = site["origin"].y
		# A road to another site must not expose an unfinished dungeon pad.
		if str(site["id"]).begins_with("dungeon-") or site["id"] == "grand":
			_set_closed_landing(site["access"], radius, true)
	for parcel in city.parcels.values():
		_reserved.append(Rect2i(parcel.position[0], parcel.position[1], parcel.size[0], parcel.size[1]))
	if city.hall_footprint.has_area() and city.parcels.is_empty():
		_reserved.append(city.hall_footprint)
	main_width = int(city.road_style.width)
	material = str(city.road_style.material)
	_restore(city.road_history)
	# Keep saved exterior profiles authoritative. For new links, the
	# actual constructed town access determines the landing grade.
	var dirt := int(terrain.codes["voxels/dirt-block.json"])
	var access_profiles: Dictionary = city.exterior_access_profiles()
	for point: Vector2i in access_profiles:
		if columns.has(point):
			continue
		var profile: Dictionary = access_profiles[point]
		if int(profile["code"]) == dirt:
			_landings[point] = int(profile["height"])
		else:
			_access_slopes[point] = true
	var gates: Array[Vector2i] = []
	var rejected_gates: Array[Vector2i] = []
	var gate_sample: Callable = terrain.column_sampler()
	for gate in city.exits:
		var p := Vector2i(gate.position[0], gate.position[2])
		var direction := Vector2i(gate.direction[0], gate.direction[1])
		var endpoint := p + direction * int(gate.length)
		var landing := _endpoint_plan(endpoint, 5, gate_sample)
		if not landing.has("error") and _matches_town_access(gate, endpoint, direction, landing["columns"], access_profiles, dirt):
			gates.append(endpoint)
		else:
			rejected_gates.append(endpoint)
	if gates.is_empty() and city.hall_footprint.has_area():
		issues.append("town: no_supported_road_endpoint (candidates: %s)" % [str(rejected_gates)])
	if start == spawn and not gates.is_empty():
		start = gates[0]
	var active_accesses: Array[Vector2i] = []
	_widen_primary(terrain.column_sampler())
	# A restored hidden trunk must not turn the locked portal into a
	# candidate junction when reconnecting a growing town.
	if finish.x >= 0 and not unlocked:
		_set_closed_landing(finish, 2, true)
	if _trees.is_empty():
		_attach(start, main_width, "origin")
		if start in gates and not _trees.is_empty():
			active_accesses.append(start)
	if not _trees.is_empty() and not gates.is_empty() and (start not in gates or not city.road_history.is_empty()):
		# Prefer an access already served by the immutable road network,
		# then a short new connection. Break ties deterministically.
		gates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			var distance_a := _connection_distance(a, start)
			var distance_b := _connection_distance(b, start)
			if distance_a != distance_b:
				return distance_a < distance_b
			return a.y < b.y or (a.y == b.y and a.x < b.x))
		for gate in gates:
			var failures := issues.size()
			_attach(gate, main_width, "town")
			if issues.size() == failures:
				active_accesses.append(gate)
				break
			if gate == gates.back():
				break
			issues.pop_back()
	# Never silently promote a destination to the main root after the
	# required origin failed. Separate-island roots are allowed only once
	# a valid origin or an existing network has been established.
	if not _trees.is_empty():
		if finish.x >= 0 and (unlocked or _trees.has(terrain.exterior.island(finish))):
			_set_closed_landing(finish, 2, false)
			_attach(finish, main_width, "forward")
		if finish.x >= 0 and not unlocked:
			# Other branches may use the shared approach, but cannot reach
			# the locked portal landing or use it as a junction.
			_set_closed_landing(finish, 2, true)
		# Camps are accessible before any progression event. Keep their seeded
		# order and do not record their completion just to build a road.
		for camp in camps:
			var failures := issues.size()
			_seed_camp_island(camp)
			if issues.size() != failures:
				continue
			_attach(camp["access"], _site_width(camp), camp["id"])
			if issues.size() == failures:
				active_accesses.append(camp["access"])
		# Replay the other completed branches in persisted event order.
		for event in events:
			for site in terrain.exterior.sites:
				if event == site["event"] and not str(site["id"]).begins_with("camp-"):
					if str(site["id"]).begins_with("dungeon-") or site["id"] == "grand":
						_set_closed_landing(site["access"], 1, false)
					var failures := issues.size()
					_attach(site["access"], _site_width(site), site["id"])
					if issues.size() == failures:
						active_accesses.append(site["access"])
	# Portal access geometry is independent of the city's current road width.
	# Preserve the full five-wide landings in the saved plan, even when the
	# connecting primary roads are only three voxels wide.
	var portal_pads := _complete_portal_landings(terrain.portals, unlocked)
	city.set_road_snapshot(_snapshot())
	if not unlocked and finish.x >= 0:
		columns = Visibility.before_exit(routes, columns, finish, active_accesses)
		# Visibility crops road ribbons by their width. Restore the complete
		# active portal landings, not the hidden forward landing.
		for access: Vector2i in portal_pads:
			if access != finish:
				columns.merge(portal_pads[access])
	city.exterior_roads = columns.duplicate()
	city.finish_walls(columns)
	terrain.exterior.apply_airports(city, events)
	reserve_prefabs(terrain, city)
	var edits := Overlay.compile(columns, terrain.codes, material) if not columns.is_empty() else {}
	for coordinate in edits:
		if not city.patches.has(coordinate):
			city.patches[coordinate] = {"columns": {}, "cells": {}}
		city.patches[coordinate]["road"] = edits[coordinate]
	_terrain = null
	for error in issues:
		push_warning(error)


# A registered root alone is not a constructed route. Only materialize a
# landing if an actual route reaches it, and validate every extra column
# against the same terrain, obstacle and immutable-profile constraints.
func _complete_portal_landings(portals: Array, unlocked: bool) -> Dictionary:
	var pads: Dictionary = {}
	var reached: Dictionary = {}
	for route in routes:
		for center: Vector2i in route["centers"]:
			reached[center] = true
	var sample: Callable = _terrain.column_sampler()
	for portal: Dictionary in portals:
		var access: Vector2i = portal["access"]
		if not reached.has(access):
			continue
		var hidden: bool = portal["id"] == "forward" and not unlocked
		if hidden:
			_set_closed_landing(access, 2, false)
		var pad := _endpoint_plan(access, 5, sample)
		if hidden:
			_set_closed_landing(access, 2, true)
		if pad.has("error"):
			issues.append("%s at %s: unsupported_five_wide_portal_landing" % [portal["id"], access])
			continue
		pads[access] = pad["columns"]
		columns.merge(pad["columns"])
	return pads


# A remote camp needs a local road even while its airport is locked.
# Register an existing airport landing, never a road across the void.
func _seed_camp_island(camp: Dictionary) -> void:
	var island: int = _terrain.exterior.island(camp["access"])
	if _trees.has(island):
		return
	for site: Dictionary in _terrain.exterior.sites:
		if str(site["id"]).begins_with("air-") and _terrain.exterior.island(site["access"]) == island:
			var sample: Callable = _terrain.column_sampler()
			if _endpoint_plan(site["access"], _site_width(site), sample).has("error"):
				continue
			_attach(site["access"], _site_width(site), site["id"])
			return
	issues.append("%s: no supported local camp road origin" % camp["id"])


# A child airport serving a progression portal needs the same five-wide
# connection that was checked at layout time. Unrelated branches stay narrow.
func _site_width(site: Dictionary) -> int:
	if not str(site["id"]).begins_with("air-"):
		return 3
	var access: Vector2i = site["access"]
	for route in _proof_routes:
		var centers: Array = route["centers"]
		if route["width"] == 5 and not centers.is_empty() and (centers.front() == access or centers.back() == access):
			return main_width
	return 3


# Saved exterior profiles are immutable, but they must not be used to
# claim a town connection at a different height from its actual landing.
static func _matches_town_access(gate: Dictionary, endpoint: Vector2i, direction: Vector2i, landing: Dictionary, local: Dictionary, dirt: int) -> bool:
	var side := Vector2i(-direction.y, direction.x)
	var height := int(gate["target"])
	for depth in range(3 if int(gate["length"]) >= 3 else 1):
		for offset in range(-2, 3):
			var p := endpoint - direction * depth + side * offset
			var profile: Dictionary = local.get(p, {})
			if int(gate["length"]) >= 3 and profile.is_empty():
				return false
			if not profile.is_empty() and (int(profile["height"]) != height or int(profile["code"]) != dirt):
				return false
			if not landing.has(p) or int(landing[p]["height"]) != height:
				return false
	return true


func _connection_distance(point: Vector2i, fallback: Vector2i) -> int:
	var island: int = _terrain.exterior.island(point)
	if not _trees.has(island):
		return point.distance_squared_to(fallback)
	var distance := 9223372036854775807
	for target: Vector2i in _trees[island]:
		distance = mini(distance, point.distance_squared_to(target))
	return distance


# Serialize explicit coordinates rather than Vector2i dictionary keys.
# Capture before visibility clipping so a locked exit keeps its planned route.
func _snapshot() -> Dictionary:
	var profiles: Array = []
	for point: Vector2i in columns:
		var profile: Dictionary = columns[point]
		profiles.append([point.x, point.y, profile["height"], profile["orientation"], profile["base"], profile["natural"]])
	var saved_routes: Array = []
	for route in routes:
		saved_routes.append({"id": route["id"], "width": route["width"], "centers": _encode_points(route["centers"]), "primary": _is_primary(route)})
	var trees: Array = []
	for island in _trees:
		trees.append([island, _encode_points(_trees[island])])
	return {"profiles": profiles, "routes": saved_routes, "trees": trees}


func _restore(history: Dictionary) -> void:
	for row in history.get("profiles", []):
		columns[Vector2i(int(row[0]), int(row[1]))] = {"height": int(row[2]), "orientation": int(row[3]), "base": int(row[4]), "natural": int(row[5])}
	for route in history.get("routes", []):
		routes.append({"id": str(route["id"]), "width": int(route["width"]), "centers": _decode_points(route["centers"]), "primary": _is_primary(route)})
	for row in history.get("trees", []):
		var island := int(row[0])
		_trees[island] = _decode_points(row[1])
		if island != 0:
			air_required.append(island)


static func _encode_points(points: Array) -> Array:
	var result: Array = []
	for point: Vector2i in points:
		result.append([point.x, point.y])
	return result


static func _decode_points(points: Array) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for point in points:
		result.append(Vector2i(int(point[0]), int(point[1])))
	return result


# Include neighboring chunks whose natural prefabs can cross the boundary.
# Each vertical stack shares the same immutable horizontal exclusion mask.
func reserve_prefabs(terrain: RefCounted, city: RefCounted) -> void:
	if terrain.flat:
		return
	var masks: Dictionary = {}
	var radius := int(terrain.prepared.get("radius", 0)) * 3
	var reserved: Dictionary = city.prefab_exclusion_columns()
	reserved.merge(columns)
	for p: Vector2i in reserved:
		for z in range(maxi(0, p.y - radius) / Chunk.SIDE, (p.y + radius) / Chunk.SIDE + 1):
			for x in range(maxi(0, p.x - radius) / Chunk.SIDE, (p.x + radius) / Chunk.SIDE + 1):
				var key := Vector2i(x, z)
				if not masks.has(key):
					masks[key] = {}
				masks[key][p] = true
	for key: Vector2i in masks:
		for y in range(ceili(float(terrain.dimensions.y) / Chunk.SIDE)):
			var coordinate := Vector3i(key.x, y, key.y)
			if not city.patches.has(coordinate):
				city.patches[coordinate] = {"columns": {}, "cells": {}}
			city.patches[coordinate]["reserved"] = masks[key]


func _set_closed_landing(access: Vector2i, radius: int, closed: bool) -> void:
	for z in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var point := access + Vector2i(x, z)
			if closed:
				_closed_landings[point] = true
			else:
				_closed_landings.erase(point)


func _blocked(p: Vector2i) -> bool:
	if _access_slopes.has(p) or _closed_landings.has(p):
		return true
	for area in _reserved:
		if area.has_point(p):
			return true
	return false


func _on_apron(endpoint: Vector2i, p: Vector2i) -> bool:
	for portal in _terrain.portals:
		var area: Rect2i = portal["footprint"]
		if area.has_point(endpoint) and area.has_point(p):
			return true
	return false


func _endpoint_plan(point: Vector2i, width: int, sample: Callable) -> Dictionary:
	var planner := Route.new()
	planner.existing = _planning_profiles()
	planner.landings = _landings
	planner.departures = _departures
	var island: int = _terrain.exterior.island(point)
	var blocked := func(p: Vector2i) -> bool:
		return _terrain.exterior.island(p) != island or (_blocked(p) and not _on_apron(point, p))
	return planner.plan(_terrain.dimensions, sample, point, point, width, blocked)


func _attach(point: Vector2i, width: int, id: String) -> void:
	var island: int = _terrain.exterior.island(point)
	# Validate the source before considering any candidate junction.
	var sample: Callable = _terrain.column_sampler()
	var endpoint := _endpoint_plan(point, width, sample)
	if endpoint.has("error"):
		issues.append("%s at %s: unsupported_road_endpoint" % [id, point])
		return
	if not _trees.has(island):
		_trees[island] = [point]
		if island != 0:
			air_required.append(island)
		return
	# A registered center is not proof that the requested width exists.
	# In particular, a three-wide branch must not count as a five-wide
	# town connection until the actual wider route has been constructed.
	var targets: Array[Vector2i] = []
	var seen: Dictionary = {}
	for target: Vector2i in _trees[island]:
		if not seen.has(target):
			seen[target] = true
			targets.append(target)
	var is_primary := _primary_id(id) or width == 5
	var primary := _primary_centers(island, width) if is_primary else {}
	if is_primary:
		# The first primary connection must reach the island root, not
		# terminate on a narrow spur that happens to be closer.
		if primary.is_empty() and not targets.is_empty() and targets[0] != point and (_departures.has(targets[0]) or (island == 0 and not routes.is_empty())):
			targets.resize(1)
		elif not primary.is_empty():
			var wide: Array[Vector2i] = []
			for target in targets:
				if primary.has(target):
					wide.append(target)
			targets = wide
	if point in targets:
		if targets.size() == 1:
			return
		var complete := true
		for p: Vector2i in endpoint["columns"]:
			if not columns.has(p):
				complete = false
				break
		if complete and (not is_primary or primary.has(point)):
			return
		targets.erase(point)
	targets.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := point.distance_squared_to(a)
		var db := point.distance_squared_to(b)
		return da < db or (da == db and (a.y < b.y or (a.y == b.y and a.x < b.x))))
	var proven := _replay_approach(point, targets, width, island, sample)
	if not proven.is_empty():
		_publish_route(proven, island, width, id)
		return
	var error := "unsupported_road_endpoint"
	var attempts := 0
	var last := Vector2i(-100, -100)
	for target: Vector2i in targets:
		if target.distance_squared_to(last) < 64:
			continue
		# Permit a landing to overlap an authored apron. Its prefab keeps
		# priority over the road and is never cut or replaced by the route.
		var blocked := func(p: Vector2i) -> bool:
			if _terrain.exterior.island(p) != island:
				return true
			if not _blocked(p):
				return false
			return not _on_apron(point, p) and not _on_apron(target, p)
		var planner := Route.new()
		planner.existing = _planning_profiles()
		planner.landings = _landings
		planner.departures = _departures
		# A narrow branch or a ramp can be a valid existing link but not a
		# full-width junction. Do not spend a route search on such a target.
		if planner.plan(_terrain.dimensions, sample, target, target, width, blocked).has("error"):
			continue
		last = target
		var corridor: Array = []
		if point.distance_to(target) > 96:
			if _layout.stride == 0:
				_layout.configure(_terrain.dimensions, _terrain.column_sampler(false))
			corridor = _layout.corridor(point, target).get("centers", [])
		var result := planner.plan(_terrain.dimensions, sample, point, target, width, blocked, corridor)
		if result.get("error", "") == "conflicting_road_surface":
			result = planner.plan(_terrain.dimensions, sample, target, point, width, blocked, corridor)
		error = result.get("error", "")
		if error.is_empty():
			_publish_route(result, island, width, id)
			return
		attempts += 1
		if attempts >= 4 or error == "road_search_budget_exhausted":
			break
	issues.append("%s at %s: %s" % [id, point, error])


# Prefer a previously verified segment when it joins a real registered
# center. It must still be valid with the current town and road profiles.
func _replay_approach(point: Vector2i, targets: Array[Vector2i], width: int, island: int, sample: Callable) -> Dictionary:
	var graph: Dictionary = {}
	for route in _proof_routes:
		var old_width := int(route["width"])
		if old_width < width:
			continue
		var centers: Array = _resize_centers(route["centers"], old_width, width)
		for i in range(1, centers.size()):
			var a: Vector2i = centers[i - 1]
			var b: Vector2i = centers[i]
			if _terrain.exterior.island(a) != island or _terrain.exterior.island(b) != island:
				continue
			if not graph.has(a):
				graph[a] = []
			if not graph.has(b):
				graph[b] = []
			if b not in graph[a]:
				graph[a].append(b)
			if a not in graph[b]:
				graph[b].append(a)
	if not graph.has(point):
		return {}
	var pending: Array[Vector2i] = [point]
	var previous: Dictionary = {point: point}
	var index := 0
	while index < pending.size():
		var current := pending[index]
		index += 1
		if current != point and current in targets:
			var segment: Array[Vector2i] = [current]
			while segment.back() != point:
				segment.append(previous[segment.back()])
			segment.reverse()
			var planner := Route.new()
			planner.existing = _planning_profiles()
			planner.landings = _landings
			planner.departures = _departures
			var blocked := func(p: Vector2i) -> bool:
				return _terrain.exterior.island(p) != island or (_blocked(p) and not _on_apron(point, p) and not _on_apron(current, p))
			var result := planner.replay(_terrain.dimensions, sample, segment, width, blocked)
			if not result.has("error"):
				return result
		for neighbor: Vector2i in graph[current]:
			if not previous.has(neighbor):
				previous[neighbor] = current
				pending.append(neighbor)
	return {}


# Proof profiles constrain grading but are not constructed road columns.
# Saved surfaces remain authoritative; only successful links publish edits.
func _planning_profiles() -> Dictionary:
	var profiles := _proof_columns.duplicate()
	profiles.merge(columns, true)
	return profiles


func _primary_centers(island: int, width: int = 5) -> Dictionary:
	var result: Dictionary = {}
	for route in routes:
		if not _is_primary(route) or int(route["width"]) < width:
			continue
		for center: Vector2i in route["centers"]:
			if _terrain.exterior.island(center) == island:
				result[center] = true
	return result


func _publish_route(result: Dictionary, island: int, width: int, id: String) -> void:
	for p: Vector2i in result["columns"]:
		# Existing surfaces are immutable, even if another route widens
		# or joins them. Retain the complete saved profile.
		if not _blocked(p) and not columns.has(p):
			columns[p] = result["columns"][p]
	_trees[island].append_array(result["centers"])
	routes.append({"id": id, "centers": result["centers"], "width": width, "primary": _primary_id(id) or width == 5})


func _primary_id(id: String) -> bool:
	if id in ["town", "forward", "origin", "junction"]:
		return true
	if id.begins_with("air-") and _terrain != null:
		for site in _terrain.exterior.sites:
			if site.id == id:
				for route in _proof_routes:
					var centers: Array = route.centers
					if int(route.width) == 5 and not centers.is_empty() and site.access in [centers.front(), centers.back()]:
						return true
	return false


static func _is_primary(route: Dictionary) -> bool:
	return route.get("primary", int(route.width) == 5 or str(route.id) in ["town", "forward", "origin", "junction"])


# A narrower flight keeps the same slope rows but extends the flat pads by
# moving their centers towards the flight. Expansion performs the inverse.
static func _resize_centers(centers: Array, old_width: int, width: int) -> Array:
	if width == old_width or centers.size() < 2:
		return centers.duplicate()
	var result: Array = centers.duplicate()
	for i in range(centers.size() - 1, 0, -1):
		var a: Vector2i = centers[i - 1]
		var b: Vector2i = centers[i]
		var delta := b - a
		if delta.length_squared() <= 2:
			continue
		var step := Vector2i(signi(delta.x), signi(delta.y))
		if width < old_width:
			result.insert(i, b - step)
			result.insert(i, a + step)
		else:
			if i < 2 or i + 1 >= centers.size() or centers[i - 2] != a - step or centers[i + 1] != b + step:
				return []
			result.erase(a)
			result.erase(b)
	return result


# Upgrades replay every existing primary centerline before publishing any
# new route. A failed expansion leaves the prior surface and topology intact.
func _widen_primary(sample: Callable) -> void:
	for route in routes:
		var old_width := int(route.width)
		if not _is_primary(route) or old_width >= main_width:
			continue
		var centers := _resize_centers(route.centers, old_width, main_width)
		if centers.is_empty():
			issues.append("%s: cannot widen existing flight" % route.id)
			continue
		var start: Vector2i = centers.front()
		var end: Vector2i = centers.back()
		var island: int = _terrain.exterior.island(start)
		var planner := Route.new()
		planner.existing = _planning_profiles()
		planner.landings = _landings
		planner.departures = _departures
		var blocked := func(p: Vector2i) -> bool:
			return _terrain.exterior.island(p) != island or (_blocked(p) and not _on_apron(start, p) and not _on_apron(end, p))
		var result := planner.replay(_terrain.dimensions, sample, centers, main_width, blocked)
		if result.has("error"):
			issues.append("%s: cannot widen existing road (%s)" % [route.id, result.error])
			continue
		for point: Vector2i in result.columns:
			if not columns.has(point) and not _blocked(point):
				columns[point] = result.columns[point]
		route.width = main_width
		route.centers = centers
		_trees[island].append_array(centers)
