extends RefCounted

const Layout = preload("res://shared/voxel/road_layout.gd")
const Route = preload("res://shared/voxel/road_route.gd")

const MAX_ROUTES := 96
const WIDTH := 5

var _size: Vector3i
var _sample: Callable
var _base: Callable
var _root: Vector2i
var _centers: Array[Vector2] = []
var _obstacles: Array[Rect2i] = []
var _slopes: Dictionary = {}
var _landings: Dictionary = {}
var _departures: Dictionary = {}
var _parents: Dictionary = {}
var _layout := Layout.new()
var _remaining := MAX_ROUTES


func configure(size: Vector3i, sample: Callable, base: Callable, anchor: Dictionary, centers: Array[Vector2], airports: Array[Dictionary], obstacles: Array[Rect2i]) -> void:
	_remaining = MAX_ROUTES
	_layout = Layout.new()
	_parents.clear()
	_departures.clear()
	_size = size
	_sample = sample
	_base = base if base.is_valid() else sample
	_root = anchor["point"]
	_centers = centers.duplicate()
	_obstacles = obstacles.duplicate()
	_obstacles.append_array(anchor.get("obstacles", []))
	_slopes = anchor.get("slopes", {})
	_landings = anchor.get("landings", {}).duplicate()
	var pairs: Dictionary = {}
	for airport in airports:
		_obstacles.append(airport["footprint"])
		_set_landing(_landings, airport["access"], airport["origin"].y, 2)
		var event: String = airport["event"]
		if not pairs.has(event):
			pairs[event] = {}
		pairs[event]["parent" if airport["id"].ends_with("-a") else "child"] = airport
	for pair in pairs.values():
		if not pair.has("parent") or not pair.has("child"):
			continue
		var parent := _island(pair["parent"]["access"])
		var child := _island(pair["child"]["access"])
		# Airport generation connects each new island to a lower index.
		if parent < child and not _parents.has(child):
			_parents[child] = pair


func exhausted() -> bool:
	return _remaining <= 0


func remaining() -> int:
	return _remaining


func target_for(point: Vector2i) -> Vector2i:
	var island := _island(point)
	if _parents.has(island):
		return _parents[island]["child"]["access"]
	return _root


# The proof is internal to placement. It is not a constructed road or an
# unlocked transport link. Reuse its profiles to avoid incompatible crossings.
func prove_connection(site: Dictionary, first: Dictionary = {}, prior: Dictionary = {}) -> Dictionary:
	var obstacles := _obstacles.duplicate()
	var footprint: Rect2i = site["footprint"]
	obstacles.append(footprint)
	var landings := _landings.duplicate()
	var departures := _departures.duplicate()
	if site.has("direction"):
		departures[site["access"]] = site["direction"]
	_set_landing(landings, site["access"], site["origin"].y, 2)
	if not first.is_empty():
		if first.has("direction"):
			departures[first["access"]] = first["direction"]
		obstacles.append(first["footprint"])
		_set_landing(landings, first["access"], first["origin"].y, 2)
	var existing: Dictionary = prior.get("columns", {}).duplicate()
	var routes: Array = prior.get("routes", []).duplicate()
	# A second portal may obstruct the first proof. Replan that proof
	# around both envelopes instead of rejecting an otherwise valid pair.
	if not first.is_empty() and (not _compatible(existing, footprint, landings) or not _directions_compatible(routes, departures)):
		existing.clear()
		routes.clear()
	if not first.is_empty() and existing.is_empty():
		if not _connect_site(first, obstacles, landings, existing, routes, departures):
			return {}
	if not _connect_site(site, obstacles, landings, existing, routes, departures):
		return {}
	return {"columns": existing, "routes": routes}


func _connect_site(site: Dictionary, obstacles: Array[Rect2i], landings: Dictionary, existing: Dictionary, routes: Array, departures: Dictionary) -> bool:
	var island := _island(site["access"])
	var anchor := _reachable_anchor(island, obstacles, landings, existing, routes, departures)
	if anchor.is_empty():
		return false
	var result := _route(site["access"], anchor["point"], WIDTH, island, obstacles, landings, existing, departures)
	if result.is_empty():
		return false
	existing.merge(result["columns"])
	routes.append({"centers": result["centers"], "width": WIDTH})
	return true


static func _directions_compatible(routes: Array, departures: Dictionary) -> bool:
	for route in routes:
		var centers: Array = route["centers"]
		for i in range(1, centers.size()):
			var a: Vector2i = centers[i - 1]
			var b: Vector2i = centers[i]
			if (departures.has(a) and b - a != departures[a]) or (departures.has(b) and a - b != departures[b]):
				return false
	return true


static func _compatible(columns: Dictionary, footprint: Rect2i, landings: Dictionary) -> bool:
	for point: Vector2i in columns:
		if footprint.has_point(point):
			return false
		if landings.has(point):
			var profile: Dictionary = columns[point]
			if profile["height"] != landings[point] or profile["orientation"] != -1:
				return false
	return true


# Only the authored, paired airport sites may connect islands. Every parent
# endpoint must have a physical local route to the already reachable anchor.
func _reachable_anchor(island: int, obstacles: Array[Rect2i], landings: Dictionary, existing: Dictionary, routes: Array, departures: Dictionary) -> Dictionary:
	if island == 0:
		return {"point": _root}
	if not _parents.has(island):
		return {}
	var pair: Dictionary = _parents[island]
	var parent: Vector2i = pair["parent"]["access"]
	var child: Vector2i = pair["child"]["access"]
	var parent_island := _island(parent)
	var anchor := _reachable_anchor(parent_island, obstacles, landings, existing, routes, departures)
	if anchor.is_empty():
		return {}
	var route := _route(parent, anchor["point"], WIDTH, parent_island, obstacles, landings, existing, departures)
	if route.is_empty():
		return {}
	existing.merge(route["columns"])
	routes.append({"centers": route["centers"], "width": WIDTH})
	return {"point": child}


func _route(start: Vector2i, finish: Vector2i, width: int, island: int, obstacles: Array[Rect2i], landings: Dictionary, existing: Dictionary, departures: Dictionary) -> Dictionary:
	if exhausted() or _island(start) != island or _island(finish) != island:
		return {}
	_remaining -= 1
	var blocked := func(point: Vector2i) -> bool:
		if _slopes.has(point) or _island(point) != island:
			return true
		for area: Rect2i in obstacles:
			if area.has_point(point):
				return true
		return false
	var planner := Route.new()
	planner.landings = landings
	planner.existing = existing
	planner.departures = departures
	var corridor: Array = []
	if start.distance_to(finish) > 96:
		if _layout.stride == 0:
			_layout.configure(_size, _base)
		corridor = _layout.corridor(start, finish).get("centers", [])
	var result := planner.plan(_size, _sample, start, finish, width, blocked, corridor)
	if result.get("error", "") == "conflicting_road_surface" and not exhausted():
		_remaining -= 1
		result = planner.plan(_size, _sample, finish, start, width, blocked, corridor)
	return {} if result.has("error") else result


func _island(point: Vector2i) -> int:
	var result := 0
	for i in range(1, _centers.size()):
		if _centers[i].distance_squared_to(point) < _centers[result].distance_squared_to(point):
			result = i
	return result


static func _set_landing(landings: Dictionary, point: Vector2i, height: int, radius: int) -> void:
	for z in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			landings[point + Vector2i(x, z)] = height
