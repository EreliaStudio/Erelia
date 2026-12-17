extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const RoadOverlay = preload("res://shared/voxel/road_overlay.gd")
const Access = preload("res://applications/server/world/city_access.gd")
const Streets = preload("res://applications/server/world/city_streets.gd")
const Walls = preload("res://applications/server/world/city_walls.gd")
const Enclosure = preload("res://applications/server/world/city_enclosure.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const State = preload("res://applications/server/world/city_state.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")

var patches: Dictionary = {}
var markers: Dictionary = {}
var parcels: Dictionary = {}
var exits: Array[Dictionary] = []
var wall_modules: Array[Dictionary] = []
var wall_spans: Array[Dictionary] = []
var street_links: Array[Dictionary] = []
var unconnected_lots := 0
var wall_metrics: Dictionary = {}
var exterior_roads: Dictionary = {}
var road_style: Dictionary = Definition.DEFAULT_ROADS[0].duplicate()
var hall_footprint := Rect2i()
var road_history: Dictionary = {}
var road_snapshot: Dictionary = {}
var _pending_enclosure: Dictionary = {}
var _structure_columns: Dictionary = {}
var _wall_columns: Dictionary = {}
var _portal_corridors: Dictionary = {}
var _access_columns: Dictionary = {}
var _sample: Callable
var _parcel_levels: Dictionary = {}
var elevation := 0
var spawn := Vector3.ZERO
var _columns: Dictionary = {}
var _bounds: Rect2i
var _dimensions: Vector3i
var _codes: Dictionary


func compose(terrain: RefCounted, content: Dictionary, state: Dictionary, include_walls: bool = true, defer_walls: bool = false) -> void:
	patches.clear()
	markers.clear()
	parcels.clear()
	exits.clear()
	wall_modules.clear()
	wall_spans.clear()
	street_links.clear()
	unconnected_lots = 0
	wall_metrics.clear()
	_columns.clear()
	_access_columns.clear()
	exterior_roads.clear()
	road_snapshot = {}
	_pending_enclosure.clear()
	road_history = state.get("road_history", {})
	road_style = Definition.road_style(content.get("data", {}).get("roads", []), State.level(state, Definition.HALL) if state.has("buildings") else 0)
	_parcel_levels.clear()
	_sample = terrain.column_sampler()
	_dimensions = terrain.dimensions
	_codes = terrain.codes
	_bounds = Rect2i(0, 0, _dimensions.x, _dimensions.z)
	_structure_columns.clear()
	_wall_columns.clear()
	var exterior_footprints: Array[Rect2i] = []
	for portal in terrain.portals:
		exterior_footprints.append(portal["footprint"])
		_reserve_area(portal.get("access_area", portal["footprint"]))
	for site in terrain.exterior.sites:
		exterior_footprints.append(site["footprint"])
		_reserve_area(site["footprint"])
		var radius := 2 if str(site["id"]).begins_with("air-") else 1
		var access: Vector2i = site["access"]
		_reserve_area(Rect2i(access - Vector2i.ONE * radius, Vector2i.ONE * (radius * 2 + 1)))
	var proof: Dictionary = terrain.portal_approach_columns
	_portal_corridors = proof
	var compatible := func(route: Dictionary) -> bool: return Access.compatible_profiles(route, proof)
	var exterior_blocked := func(point: Vector2i) -> bool:
		for area in exterior_footprints:
			if area.has_point(point):
				return true
		return false
	var route_sample := func(x: int, z: int) -> Dictionary:
		if exterior_blocked.call(Vector2i(x, z)):
			return {"height": 0, "bottom": 0}
		return _sample.call(x, z)
	var initial: Vector3 = terrain.spawn()
	var hall := Layout.hall_site(_bounds, Vector2i(floori(initial.x), floori(initial.z)))
	hall_footprint = hall
	spawn = initial
	if not hall.has_area():
		_sample = Callable()
		return
	if state.get("buildings", {}).has(Definition.HALL):
		hall = State.rectangle(state["buildings"][Definition.HALL], Layout.HALL_SIZE)
		hall_footprint = hall
	var center := hall.get_center()
	elevation = clampi(Layout.parcel_elevation(hall, _sample, int(initial.y)), 4, _dimensions.y - 1)
	var buildings: Dictionary = state.get("buildings", {})
	var definition: Dictionary = content["data"]
	var interactions: Dictionary = definition.get("interactions", {})
	if buildings.is_empty():
		var cart := Rect2i(center - Vector2i(5, 5), Vector2i(11, 11))
		_ground(cart, "voxels/grass-block.json", elevation)
		_place(content["prefabs"]["cart"], hall, "cart", interactions.get("cart", {}), elevation)
		# Camps may be connected before the Hall exists. Use the same approach
		# as the future building and keep its reserved footprint road-free.
		if not terrain.portals.is_empty() or not terrain.exterior.sites.is_empty():
			var future = get_script().new()
			var planned := State.set_level(State.initial(), definition, hall, _bounds, Definition.HALL, 1)
			future.compose(terrain, content, planned["state"], false, true)
			exits.assign(future.exits)
			var profiles: Dictionary = future.exterior_access_profiles()
			for point: Vector2i in profiles:
				if not hall.has_point(point):
					_access_columns[point] = profiles[point]
		_restore_local_roads()
	else:
		var lots: Array[Rect2i] = []
		for id in buildings:
			var size := Layout.HALL_SIZE if id == Definition.HALL else Layout.BUILDING_SIZE
			var lot := State.rectangle(buildings[id], size)
			lots.append(lot)
			_reserve_area(lot)
			var height := elevation if id == Definition.HALL else clampi(Layout.parcel_elevation(lot, _sample, elevation), 4, _dimensions.y - 1)
			_parcel_levels[lot] = height
			parcels[id] = {"position": [lot.position.x, lot.position.y], "size": [lot.size.x, lot.size.y], "level": State.level(state, id), "elevation": height}
		if lots.size() > 1:
			_streets(lots, proof, route_sample, exterior_blocked)
		for lot in lots:
			_ground(lot, "voxels/grass-block.json", int(_parcel_levels[lot]))
		for id in buildings:
			var lot := State.rectangle(buildings[id], Layout.HALL_SIZE if id == Definition.HALL else Layout.BUILDING_SIZE)
			var reference := Definition.building_prefab(definition, id, State.level(state, id), terrain.seed)
			var prefab: Dictionary = content["prefabs"][reference]
			_entry_path(prefab, lot, int(_parcel_levels[lot]))
			_place(prefab, lot, id, interactions.get(id, {}), int(_parcel_levels[lot]))
		_restore_local_roads()
		if lots.size() == 1:
			var access := Access.plan(_columns, _bounds, elevation, route_sample, _road_height, compatible)
			var front := Vector2i(hall.get_center().x, hall.position.y)
			access.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.point.distance_squared_to(front) < b.point.distance_squared_to(front))
			if not access.is_empty():
				var gate: Vector2i = access[0]["point"]
				var edge := Vector2i(gate.x, front.y)
				_ground(Rect2i(front, Vector2i.ONE).expand(edge).grow(1).intersection(hall), "voxels/dirt-block.json", elevation)
				_ground(Rect2i(edge, Vector2i.ONE).expand(gate).grow(1).intersection(hall), "voxels/dirt-block.json", elevation)
				_build_access(access[0])
		if lots.size() > 1:
			var level := State.level(state, Definition.HALL)
			var routes: Array[Dictionary] = []
			# Access planning is identical whether the wall geometry is emitted or not.
			var outline: Dictionary = {}
			var clear_outline := false
			# Try simpler alternatives, never the jagged urban footprint.
			for margin: int in [Enclosure.MARGIN, 2, 0]:
				for phase: Vector2i in [Vector2i.ZERO, Vector2i(5, 0), Vector2i(0, 5), Vector2i(5, 5)]:
					var candidate := Enclosure.plan(_columns, _bounds, _sample, margin, phase)
					if candidate.is_empty():
						continue
					var access := Access.plan_enclosure(candidate, _columns, _bounds, route_sample, compatible)
					if outline.is_empty():
						outline = candidate
					if access.is_empty():
						continue
					if routes.is_empty():
						outline = candidate
						routes = access
					if not Walls.clear_of_structures(candidate, _structure_columns):
						continue
					outline = candidate
					routes = access
					clear_outline = true
					break
				if clear_outline:
					break
			var simplified := not outline.is_empty()
			if routes.is_empty():
				# Preserve viable access even when the hull needs a later road crossing.
				routes = Access.plan(_columns, _bounds, elevation, route_sample, _road_height, compatible)
			wall_metrics = {"raw_corners": Enclosure.corners(_columns), "corners": Enclosure.corners(outline), "urban_area": _columns.size(), "enclosed_area": outline.size(), "simplified": simplified, "gates": 0, "omitted": not simplified}
			if simplified:
				_pending_enclosure = {"content": content, "level": level, "routes": routes, "seed": terrain.seed, "outline": outline, "urban": _columns.duplicate(), "include_walls": include_walls}
			for route in routes:
				_build_access(route)
	spawn = Vector3(center.x + 0.5, elevation, center.y + 4.5)
	_compile_columns()
	if not defer_walls:
		finish_walls({})
	if _pending_enclosure.is_empty():
		# Raw terrain samples belong to the planner, not the resident town.
		_sample = Callable()


# Compute the first Hall's actual access, never the currently saved town.
# Server and Studio use this same immutable target for portal placement.
func initial_portal_anchor(terrain: RefCounted, content: Dictionary) -> Dictionary:
	var initial: Vector3 = terrain.spawn()
	var bounds := Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z)
	var hall := Layout.hall_site(bounds, Vector2i(floori(initial.x), floori(initial.z)))
	if not hall.has_area():
		return {"error": "World is too small for a town."}
	var state := State.set_level(State.initial(), content["data"], hall, bounds, Definition.HALL, 1)
	if state.has("error"):
		return state
	compose(terrain, content, state["state"], false, true)
	if exits.is_empty():
		return {"error": "No supported first Guild Hall road approach."}
	var gate: Dictionary = exits[0]
	var point := Vector2i(gate["position"][0], gate["position"][2])
	var direction := Vector2i(gate["direction"][0], gate["direction"][1])
	var endpoint := point + direction * int(gate["length"])
	var landings: Dictionary = {}
	var slopes: Dictionary = {}
	var dirt: int = terrain.codes["voxels/dirt-block.json"]
	var profiles := exterior_access_profiles()
	for p: Vector2i in profiles:
		var profile: Dictionary = profiles[p]
		if int(profile["code"]) == dirt:
			landings[p] = int(profile["height"])
		else:
			slopes[p] = true
	return {"point": endpoint, "obstacles": [hall], "landings": landings, "slopes": slopes}


# A parcel can be clear while the only frontage to it is occupied by a
# lower, immutable portal approach. Check the same street rules before
# committing to a site near that corridor, on both server and Studio.
func placement_cost(terrain: RefCounted, fallback: int) -> Callable:
	var cost := Layout.parcel_cost(terrain, fallback, road_footprint())
	var proof: Dictionary = terrain.portal_approach_columns
	if _parcel_levels.is_empty() or proof.is_empty():
		return cost
	var sample: Callable = terrain.column_sampler()
	return func(parcel: Rect2i) -> int:
		var score := int(cost.call(parcel))
		if score < 0 or not Layout.intersects_road(parcel.grow(Streets.TERRACED_GAP), proof):
			return score
		var levels := _parcel_levels.duplicate()
		levels[parcel] = clampi(Layout.parcel_elevation(parcel, sample, elevation), 4, _dimensions.y - 1)
		var lots: Array[Rect2i] = []
		lots.assign(levels.keys())
		var plan := Streets.plan(lots, levels, _bounds, sample, proof)
		return score if plan.unconnected == 0 else -1


# The saved road geometry is independent of the current wall generation.
func road_footprint() -> Dictionary:
	var result := exterior_roads.duplicate()
	for row in road_snapshot.get("profiles", []):
		result[Vector2i(int(row[0]), int(row[1]))] = true
	result.merge(_local_roads(), true)
	return result


# Exterior routes must respect the constructed access and streets,
# including restored local profiles, rather than regrade their stairs.
func exterior_access_profiles() -> Dictionary:
	return _local_roads()


func _local_roads() -> Dictionary:
	var result: Dictionary = {}
	for point: Vector2i in _columns:
		var profile: Dictionary = _columns[point]
		if profile.has("shape") or int(profile["code"]) == int(_codes["voxels/dirt-block.json"]):
			result[point] = profile
	result.merge(_access_columns, true)
	return result


func set_road_snapshot(snapshot: Dictionary) -> void:
	State.freeze(snapshot)
	road_snapshot = snapshot


func growth_history() -> Dictionary:
	var result := road_snapshot.duplicate()
	var local: Array = []
	var local_roads := _local_roads()
	for point: Vector2i in local_roads:
		var profile: Dictionary = local_roads[point]
		local.append([point.x, point.y, int(profile["height"]), int(profile["base"]), int(profile["code"]), profile.get("shape", "")])
	result["local"] = local
	State.freeze(result)
	return result


func _restore_local_roads() -> void:
	for row in road_history.get("local", []):
		var point := Vector2i(int(row[0]), int(row[1]))
		if not _bounds.has_point(point):
			continue
		var profile := {"height": int(row[2]), "base": int(row[3]), "code": int(row[4])}
		if not str(row[5]).is_empty():
			profile["shape"] = str(row[5])
		_access_columns[point] = profile
		if _columns.has(point):
			_columns[point] = profile


func finish_walls(roads: Dictionary) -> void:
	if _pending_enclosure.is_empty():
		return
	var outline: Dictionary = _pending_enclosure["outline"]
	var routes: Array[Dictionary] = _pending_enclosure["routes"]
	var corridors := _portal_corridors.duplicate()
	corridors.merge(_local_roads(), true)
	corridors.merge(roads, true)
	# The road and street plan is already committed. Search only for a
	# better horizontal enclosure; never move its streets or access pads.
	var best := _supported_enclosure(outline, routes, corridors)
	if best.openings > 0:
		var urban: Dictionary = _pending_enclosure["urban"]
		for margin: int in [Enclosure.MARGIN, 6, 8, 10, 12, 16, 20, 24, 2, 0]:
			for phase: Vector2i in [Vector2i.ZERO, Vector2i(5, 0), Vector2i(0, 5), Vector2i(5, 5)]:
				var candidate := Enclosure.plan(urban, _bounds, _sample, margin, phase)
				if candidate.is_empty() or candidate == outline or not Walls.clear_of_structures(candidate, _structure_columns):
					continue
				var plan := _supported_enclosure(candidate, routes, corridors)
				# Prefer a continuous wall, then the narrowest remaining spans.
				if plan.gaps.size() < best.gaps.size() or (plan.gaps.size() == best.gaps.size() and plan.openings < best.openings):
					best = plan
					outline = candidate
				if best.openings == 0:
					break
			if best.openings == 0:
				break
		# On compact islands the 11-cell hull grid can push an entire wall
		# into a dungeon or its landing. Try tight, unquantized bounds
		# only if every rope outline still has unsupported openings.
		if not best.gaps.is_empty():
			var box := Rect2i(urban.keys()[0], Vector2i.ONE)
			for point: Vector2i in urban:
				box = box.merge(Rect2i(point, Vector2i.ONE))
			for margin: int in [4, 3, 2, 1, 5, 6, 8]:
				var area := box.grow(margin)
				if not _bounds.grow(-3).encloses(area) or area.get_area() > Enclosure.MAX_AREA:
					continue
				var candidate := {}
				for z in range(area.position.y, area.end.y):
					for x in range(area.position.x, area.end.x):
						candidate[Vector2i(x, z)] = true
				var plan := _supported_enclosure(candidate, routes, corridors)
				if plan.gaps.size() < best.gaps.size():
					best = plan
					outline = candidate
				if best.gaps.is_empty():
					break
	var modules: Array[Dictionary] = best["modules"]
	var gaps: Dictionary = best["gaps"]
	var spans: Array[Dictionary] = best.spans
	wall_metrics["road_spans"] = spans.size()
	var gates: Dictionary = {}
	for module in modules:
		if module["kind"] == "gate":
			gates[module["pivot"]] = true
	var unframed := 0
	for point in gaps:
		if corridors.has(point):
			unframed += 1
	wall_metrics["corners"] = Enclosure.corners(outline)
	wall_metrics["enclosed_area"] = outline.size()
	wall_metrics["gates"] = gates.size()
	wall_metrics["open_perimeter_columns"] = gaps.size()
	wall_metrics["unframed_road_columns"] = unframed
	# Keep logical road exits (including their original connection endpoints)
	# distinct from physical gate prefabs. Report new actual wall crossings.
	var exits_by_point: Dictionary = {}
	for route in routes:
		exits_by_point[route["point"]] = route
	for crossing in best["crossings"]:
		if not exits_by_point.has(crossing["point"]):
			exits_by_point[crossing["point"]] = crossing
	exits.clear()
	for route in exits_by_point.values():
		var point: Vector2i = route["point"]
		var direction: Vector2i = route["direction"]
		exits.append({"position": [point.x, int(route.get("elevation", elevation)), point.y], "direction": [direction.x, direction.y], "length": route["length"], "target": route["target"], "style": route["style"], "gate_planned": gates.has(point)})
	if _pending_enclosure["include_walls"]:
		_walls(_pending_enclosure["content"], int(_pending_enclosure["level"]), str(_pending_enclosure["seed"]), modules, corridors)
		wall_spans = spans
		for span in spans:
			_span(span)
		if not gaps.is_empty():
			push_warning("Town wall has %d uncovered perimeter columns (%d reserved road columns); roads remain unobstructed." % [gaps.size(), unframed])
	_pending_enclosure.clear()
	_compile_columns()
	_sample = Callable()


func _supported_enclosure(outline: Dictionary, routes: Array[Dictionary], corridors: Dictionary) -> Dictionary:
	var plan := _wall_plan(outline, routes, corridors)
	plan["openings"] = plan.gaps.size()
	plan["spans"] = Walls.road_spans(plan.modules, plan.gaps, corridors, _structure_columns, _dimensions.y)
	return plan


func _wall_plan(outline: Dictionary, routes: Array[Dictionary], corridors: Dictionary) -> Dictionary:
	var crossings := Access.road_crossings(outline, corridors)
	var candidates: Array[Dictionary] = []
	for route in routes:
		var point: Vector2i = route["point"]
		var direction: Vector2i = route["direction"]
		if Access._edge(outline, point, direction, Vector2i(-direction.y, direction.x)):
			candidates.append(route)
	for crossing in crossings:
		for i in range(candidates.size() - 1, -1, -1):
			if candidates[i]["point"].distance_squared_to(crossing["point"]) < 49:
				candidates.remove_at(i)
		candidates.append(crossing)
	var blocked := corridors.duplicate()
	for route in candidates:
		var gate: Vector2i = route["point"]
		var direction: Vector2i = route["direction"]
		var side := Vector2i(-direction.y, direction.x)
		for depth in range(-2, 3):
			for offset in range(-2, 3):
				var point := gate + direction * depth + side * offset
				if not blocked.has(point):
					blocked[point] = true
	var modules := Walls.plan(outline, candidates, _bounds, _road_height, elevation, _structure_columns, blocked)
	return {"modules": modules, "gaps": Walls.uncovered(outline, modules), "crossings": crossings}


# Road columns retain their natural surface, including terrace passages.
# Only building pads and short local ramps request a new height.
func _ground(rect: Rect2i, reference: String, height: int = -1) -> void:
	var clipped := rect.intersection(_bounds)
	var code: int = _codes[reference]
	for z in range(clipped.position.y, clipped.end.y):
		for x in range(clipped.position.x, clipped.end.x):
			var point := Vector2i(x, z)
			var natural: Dictionary = _sample.call(x, z)
			var target := int(natural["height"]) if height < 0 else height
			if target <= 0:
				continue
			var surface_code := code
			if height < 0 and natural.has("transition"):
				var shape := "voxels/stone-stair.json" if natural["transition"] == "stair" else "voxels/stone-slope.json"
				surface_code = int(_codes[shape]) + int(natural["orientation"])
			_columns[point] = _profile(point, target, surface_code)


func _profile(point: Vector2i, height: int, code: int) -> Dictionary:
	var natural: Dictionary = _sample.call(point.x, point.y)
	var surface := int(natural["height"])
	var base := maxi(0, height - 4)
	if surface > 0:
		# Fill down to solid ground rather than leaving a suspended slab.
		base = mini(base, maxi(int(natural.get("bottom", 0)), surface - 1))
	return {"height": height, "code": code, "base": base}


func _road_height(point: Vector2i) -> int:
	if _columns.has(point):
		return int(_columns[point]["height"])
	return int(_sample.call(point.x, point.y)["height"])


func _streets(lots: Array[Rect2i], proof: Dictionary, route_sample: Callable, exterior_blocked: Callable) -> void:
	var plan := Streets.plan(lots, _parcel_levels, _bounds, route_sample, proof, exterior_blocked)
	street_links.assign(plan["links"])
	unconnected_lots = int(plan["unconnected"])
	for point: Vector2i in plan["columns"]:
		var road: Dictionary = plan["columns"][point]
		var code: int = _codes["voxels/dirt-block.json"]
		if road["shape"] == "stair":
			code = int(_codes["voxels/stone-stair.json"]) + int(road["orientation"])
		var profile := _profile(point, int(road["height"]), code)
		profile["shape"] = road["shape"]
		_columns[point] = profile


func _entry_path(prefab: Dictionary, lot: Rect2i, height: int) -> void:
	if not prefab.get("markers", {}).has("entrance"):
		return
	var anchor := Prefab.coordinate(prefab["anchor"])
	var point := Prefab.coordinate(prefab["markers"]["entrance"]) - anchor
	var door := lot.get_center() + Vector2i(point.x, point.z)
	_ground(Rect2i(door.x - 1, lot.position.y, 3, maxi(1, door.y - lot.position.y + 1)), "voxels/dirt-block.json", height)


func _walls(content: Dictionary, level: int, seed: String, modules: Array[Dictionary], corridors: Dictionary) -> void:
	var choices: Dictionary = content["data"]["walls"][level - 1]
	var stone: int = _codes["voxels/stone-block.json"]
	for module in modules:
		var kind: String = module["kind"]
		var pivot: Vector2i = module["pivot"]
		var reference := Definition.choose(choices[kind], seed, "wall:" + kind + ":" + str(pivot))
		var height: int = module["height"]
		var origin := Vector3i(pivot.x, height, pivot.y)
		for column in Walls.module_columns(kind, pivot, int(module["turns"])):
			_wall_columns[column] = true
		wall_modules.append({"kind": kind, "position": [pivot.x, pivot.y], "turns": module["turns"], "prefab": reference, "elevation": height})
		for cell in Prefab.placement(content["prefabs"][reference], origin, module["turns"]):
			var point := Prefab.coordinate(cell["position"])
			var column := Vector2i(point.x, point.z)
			if not _bounds.has_point(column):
				continue
			# The planner rejected any module overlapping a structure.
			if corridors.has(column):
				if kind != "gate" or point.y < int(corridors[column]["height"]) + 4:
					continue
			var code := 0 if cell["voxel"] == Prefab.AIR else int(_codes[cell["voxel"]]) + int(cell["orientation"])
			if code != 0 and point.y == height and not corridors.has(column):
				_wall_support(column, height, stone)
			_cell(point, code)


func _span(span: Dictionary) -> void:
	var stone: int = _codes["voxels/stone-block.json"]
	var wood: int = _codes["voxels/wood-block.json"]
	var start: Vector2i = span.from
	var end: Vector2i = span.to
	var axis: Vector2i = span.direction
	var height: int = span.height
	for point: Vector2i in [start, end]:
		var base: int = span.left_base if point == start else span.right_base
		for y in range(base, height):
			_cell(Vector3i(point.x, y, point.y), stone)
	var point := start
	while point != end + axis:
		_wall_columns[point] = true
		_cell(Vector3i(point.x, height, point.y), stone)
		if (point.x + point.y - start.x - start.y) % 2 == 0:
			_cell(Vector3i(point.x, height + 1, point.y), wood)
		point += axis


func _reserve_area(area: Rect2i) -> void:
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			_structure_columns[Vector2i(x, z)] = true


func prefab_exclusion_columns() -> Dictionary:
	var result := _wall_columns.duplicate()
	result.merge(_columns)
	result.merge(_access_columns)
	return result


func _wall_support(column: Vector2i, height: int, stone: int) -> void:
	# Buttress every solid base cell down to the actual local surface.
	# Replace the partial top voxel on a natural slope to avoid a wedge of air.
	var natural: Dictionary = _sample.call(column.x, column.y)
	var ground := int(natural["height"])
	if _columns.has(column):
		ground = int(_columns[column]["height"])
	elif ground <= 0:
		ground = maxi(0, height - 4)
	elif natural.has("transition"):
		ground -= 1
	for y in range(ground, height):
		_cell(Vector3i(column.x, y, column.y), stone)


func _build_access(route: Dictionary) -> void:
	var gate: Vector2i = route["point"]
	var direction: Vector2i = route["direction"]
	var side := Vector2i(-direction.y, direction.x)
	for offset in range(-2, 3):
		var p := gate + side * offset
		if not _access_columns.has(p):
			_columns[p] = _profile(p, int(route.get("elevation", elevation)), _codes["voxels/dirt-block.json"])
	var access: Dictionary = route["columns"].duplicate()
	access.merge(route.get("approach", {}), true)
	for p: Vector2i in access:
		var profile: Dictionary = access[p]
		var code: int = _codes["voxels/dirt-block.json"]
		if profile["shape"] == "slope":
			code = int(_codes["voxels/stone-slope.json"]) + int(profile["orientation"])
		elif profile["shape"] == "stair":
			code = int(_codes["voxels/stone-stair.json"]) + int(profile["orientation"])
		if not _access_columns.has(p):
			_access_columns[p] = _profile(p, int(profile["height"]), code)
	exits.append({"position": [gate.x, int(route.get("elevation", elevation)), gate.y], "direction": [direction.x, direction.y], "length": route["length"], "target": route["target"], "style": route["style"]})


func _place(prefab: Dictionary, lot: Rect2i, owner: String, bindings: Dictionary, height: int) -> void:
	var center := lot.get_center()
	var origin := Vector3i(center.x, height, center.y)
	for cell in Prefab.placement(prefab, origin, 0):
		var code := 0 if cell["voxel"] == Prefab.AIR else int(_codes[cell["voxel"]]) + int(cell["orientation"])
		_cell(Prefab.coordinate(cell["position"]), code)
	var anchor := Prefab.coordinate(prefab["anchor"])
	for id in bindings:
		if not prefab.get("markers", {}).has(id):
			continue
		var position := origin + Prefab.coordinate(prefab["markers"][id]) - anchor
		if Prefab.in_bounds(position, _dimensions):
			markers[owner + ":" + id] = {"position": Vector3(position) + Vector3(0.5, 0, 0.5), "service": bindings.get(id, ""), "name": id.replace("-", " ").capitalize()}


func _patch(coordinate: Vector3i) -> Dictionary:
	if not patches.has(coordinate):
		patches[coordinate] = {"columns": {}, "cells": {}, "height": elevation, "stone": _codes["voxels/stone-block.json"]}
	return patches[coordinate]


func _cell(point: Vector3i, code: int) -> void:
	if not Prefab.in_bounds(point, _dimensions):
		return
	var coordinate := Chunk.coordinate(Vector3(point))
	var patch := _patch(coordinate)
	patch["cells"][Chunk.index(point - coordinate * Chunk.SIDE)] = code


func _compile_columns() -> void:
	var profiles := _columns.duplicate()
	profiles.merge(_access_columns, true)
	for point: Vector2i in profiles:
		var profile: Dictionary = profiles[point]
		for y in range(int(profile["base"]) / Chunk.SIDE, ceili(float(_dimensions.y) / Chunk.SIDE)):
			var coordinate := Vector3i(point.x / Chunk.SIDE, y, point.y / Chunk.SIDE)
			var local := point - Vector2i(coordinate.x, coordinate.z) * Chunk.SIDE
			_patch(coordinate)["columns"][local] = profile


static func apply(bytes: PackedByteArray, coordinate: Vector3i, patch: Dictionary) -> PackedByteArray:
	if patch.is_empty() or bytes.size() != Chunk.BYTE_COUNT:
		return bytes
	for point: Vector2i in patch["columns"]:
		var profile: Dictionary = patch["columns"][point]
		var height: int = profile["height"]
		for y in range(Chunk.SIDE):
			var global_y := coordinate.y * Chunk.SIDE + y
			if global_y < int(profile.get("base", height - 4)):
				continue
			var code := 0
			if global_y < height:
				code = profile["code"] if global_y == height - 1 else patch["stone"]
			bytes.encode_u16(Chunk.index(Vector3i(point.x, y, point.y)) * 2, code)
	if patch.has("road"):
		bytes = RoadOverlay.apply(bytes, patch["road"])
	for index in patch["cells"]:
		bytes.encode_u16(int(index) * 2, patch["cells"][index])
	return bytes


func surface_at(x: int, z: int, natural: int) -> int:
	var point := Vector2i(x, z)
	if exterior_roads.has(point):
		return int(exterior_roads[point]["height"])
	if _access_columns.has(point):
		return int(_access_columns[point]["height"])
	return int(_columns[point]["height"]) if _columns.has(point) else natural


func nearest(position: Vector3, distance: float = 4.0) -> String:
	var best := ""
	for id in markers:
		if markers[id]["service"] != "construction":
			continue
		var point: Vector3 = markers[id]["position"]
		var current := position.distance_to(point)
		if current <= distance:
			best = id
			distance = current
	return best
