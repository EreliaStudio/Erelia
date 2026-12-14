extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Access = preload("res://applications/server/world/city_access.gd")
const Walls = preload("res://applications/server/world/city_walls.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const State = preload("res://applications/server/world/city_state.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")

var patches: Dictionary = {}
var markers: Dictionary = {}
var parcels: Dictionary = {}
var exits: Array[Dictionary] = []
var wall_modules: Array[Dictionary] = []
var _access_columns: Dictionary = {}
var _sample: Callable
var _parcel_levels: Dictionary = {}
var elevation := 0
var spawn := Vector3.ZERO
var _columns: Dictionary = {}
var _bounds: Rect2i
var _dimensions: Vector3i
var _codes: Dictionary


func compose(terrain: RefCounted, content: Dictionary, state: Dictionary, include_walls: bool = true) -> void:
	patches.clear()
	markers.clear()
	parcels.clear()
	exits.clear()
	wall_modules.clear()
	_columns.clear()
	_access_columns.clear()
	_parcel_levels.clear()
	_sample = terrain.column_sampler()
	_dimensions = terrain.dimensions
	_codes = terrain.codes
	_bounds = Rect2i(0, 0, _dimensions.x, _dimensions.z)
	var initial: Vector3 = terrain.spawn()
	var hall := Layout.hall_site(_bounds, Vector2i(floori(initial.x), floori(initial.z)))
	spawn = initial
	if not hall.has_area():
		return
	if state.get("buildings", {}).has(Definition.HALL):
		hall = State.rectangle(state["buildings"][Definition.HALL], Layout.HALL_SIZE)
	var center := hall.get_center()
	elevation = clampi(Layout.parcel_elevation(hall, _sample, int(initial.y)), 4, _dimensions.y - 1)
	var buildings: Dictionary = state.get("buildings", {})
	var definition: Dictionary = content["data"]
	var interactions: Dictionary = definition.get("interactions", {})
	if buildings.is_empty():
		var cart := Rect2i(center - Vector2i(5, 5), Vector2i(11, 11))
		_ground(cart, "voxels/grass-block.json", elevation)
		_place(content["prefabs"]["cart"], hall, "cart", interactions.get("cart", {}), elevation)
	else:
		var lots: Array[Rect2i] = []
		for id in buildings:
			var size := Layout.HALL_SIZE if id == Definition.HALL else Layout.BUILDING_SIZE
			var lot := State.rectangle(buildings[id], size)
			lots.append(lot)
			var height := elevation if id == Definition.HALL else clampi(Layout.parcel_elevation(lot, _sample, elevation), 4, _dimensions.y - 1)
			_parcel_levels[lot] = height
			parcels[id] = {"position": [lot.position.x, lot.position.y], "size": [lot.size.x, lot.size.y], "level": State.level(state, id), "elevation": height}
		if lots.size() > 1:
			_streets(lots)
		for lot in lots:
			_ground(lot, "voxels/grass-block.json", int(_parcel_levels[lot]))
		for id in buildings:
			var lot := State.rectangle(buildings[id], Layout.HALL_SIZE if id == Definition.HALL else Layout.BUILDING_SIZE)
			var reference := Definition.building_prefab(definition, id, State.level(state, id), terrain.seed)
			var prefab: Dictionary = content["prefabs"][reference]
			if lots.size() > 1:
				_entry_path(prefab, lot, int(_parcel_levels[lot]))
			_place(prefab, lot, id, interactions.get(id, {}), int(_parcel_levels[lot]))
		if lots.size() > 1:
			var level := State.level(state, Definition.HALL)
			_connect_lots(lots)
			var routes := Access.plan(_columns, _bounds, elevation, _sample, _road_height)
			if include_walls:
				_walls(content, level, routes, terrain.seed)
			for route in routes:
				_build_access(route)
	spawn = Vector3(center.x + 0.5, elevation, center.y + 4.5)
	_compile_columns()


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


func _streets(lots: Array[Rect2i]) -> void:
	for lot in lots:
		_ground(lot.grow(3), "voxels/dirt-block.json")
	# Normally the frontier policy already guarantees an adjacent parcel.
	# Demolition can disconnect a district; keep the remaining lots connected.
	var remaining := lots.duplicate()
	remaining.sort_custom(func(a: Rect2i, b: Rect2i) -> bool:
		return a.position.y < b.position.y or (a.position.y == b.position.y and a.position.x < b.position.x))
	var connected: Array[Rect2i] = [remaining.pop_front()]
	while not remaining.is_empty():
		var best_index := 0
		var best_origin := connected[0]
		var best_distance := 2147483647
		for origin in connected:
			for i in range(remaining.size()):
				var target: Rect2i = remaining[i]
				var dx := maxi(0, maxi(origin.position.x - target.end.x, target.position.x - origin.end.x))
				var dz := maxi(0, maxi(origin.position.y - target.end.y, target.position.y - origin.end.y))
				if dx + dz < best_distance:
					best_index = i
					best_origin = origin
					best_distance = dx + dz
		var target: Rect2i = remaining.pop_at(best_index)
		if not best_origin.grow(3).intersects(target.grow(3)):
			_link(best_origin.get_center(), target.get_center())
		connected.append(target)


func _link(a: Vector2i, b: Vector2i) -> void:
	var road := "voxels/dirt-block.json"
	_ground(Rect2i(mini(a.x, b.x) - 3, a.y - 3, absi(a.x - b.x) + 7, 7), road)
	_ground(Rect2i(b.x - 3, mini(a.y, b.y) - 3, 7, absi(a.y - b.y) + 7), road)


func _entry_path(prefab: Dictionary, lot: Rect2i, height: int) -> void:
	if not prefab.get("markers", {}).has("entrance"):
		return
	var anchor := Prefab.coordinate(prefab["anchor"])
	var point := Prefab.coordinate(prefab["markers"]["entrance"]) - anchor
	var door := lot.get_center() + Vector2i(point.x, point.z)
	_ground(Rect2i(door.x - 1, lot.position.y, 3, maxi(1, door.y - lot.position.y + 1)), "voxels/dirt-block.json", height)


# Join facing parcels with two-wide stairs when the available street
# length and local earthwork budget permit. Otherwise retain natural relief.
func _connect_lots(lots: Array[Rect2i]) -> void:
	for i in range(lots.size()):
		for j in range(i + 1, lots.size()):
			var a := lots[i]
			var b := lots[j]
			if a.end.x <= b.position.x or b.end.x <= a.position.x:
				var left := a if a.end.x <= b.position.x else b
				var right := b if left == a else a
				var first := maxi(left.position.y, right.position.y) + 2
				var last := mini(left.end.y, right.end.y) - 2
				if last > first:
					_connect_gap(Vector2i(left.end.x - 1, (first + last) / 2), Vector2i(right.position.x, (first + last) / 2), int(_parcel_levels[left]), int(_parcel_levels[right]))
			elif a.end.y <= b.position.y or b.end.y <= a.position.y:
				var top := a if a.end.y <= b.position.y else b
				var bottom := b if top == a else a
				var first := maxi(top.position.x, bottom.position.x) + 2
				var last := mini(top.end.x, bottom.end.x) - 2
				if last > first:
					_connect_gap(Vector2i((first + last) / 2, top.end.y - 1), Vector2i((first + last) / 2, bottom.position.y), int(_parcel_levels[top]), int(_parcel_levels[bottom]))


func _connect_gap(a: Vector2i, b: Vector2i, start_height: int, end_height: int) -> void:
	var distance := absi(b.x - a.x) + absi(b.y - a.y)
	var delta := end_height - start_height
	if distance < 2 or distance > 25 or absi(delta) >= distance:
		return
	var direction := Vector2i(signi(b.x - a.x), signi(b.y - a.y))
	var side := Vector2i(-direction.y, direction.x)
	var orientation := Access.DIRECTIONS.find(direction if delta >= 0 else -direction)
	var changes: Dictionary = {}
	for i in range(1, distance):
		var previous := start_height + roundi(float(delta) * (i - 1) / (distance - 1))
		var next := start_height + roundi(float(delta) * i / (distance - 1))
		var height := maxi(previous, next)
		var code: int = _codes["voxels/dirt-block.json"] if previous == next else int(_codes["voxels/stone-stair.json"]) + orientation
		for offset in range(2):
			var point := a + direction * i + side * offset
			if not _columns.has(point):
				return
			var natural := int(_sample.call(point.x, point.y)["height"])
			if natural <= 0 or absi(natural - height) > 3:
				return
			for lot in _parcel_levels:
				if lot.has_point(point):
					return
			changes[point] = _profile(point, height, code)
	_columns.merge(changes, true)


func _walls(content: Dictionary, level: int, routes: Array[Dictionary], seed: String) -> void:
	var choices: Dictionary = content["data"]["walls"][level - 1]
	var protected: Dictionary = {}
	for route in routes:
		var gate: Vector2i = route["point"]
		var direction: Vector2i = route["direction"]
		var side := Vector2i(-direction.y, direction.x)
		for depth in range(-2, 3):
			for offset in range(-2, 3):
				protected[gate + direction * depth + side * offset] = true
	for module in Walls.plan(_columns, routes, _bounds):
		var kind: String = module["kind"]
		var pivot: Vector2i = module["pivot"]
		var reference := Definition.choose(choices[kind], seed, "wall:" + kind + ":" + str(pivot))
		var height := _road_height(pivot)
		if kind == "gate":
			for route in routes:
				if route["point"] == pivot:
					height = int(route.get("elevation", height))
		if height <= 0:
			continue
		var origin := Vector3i(pivot.x, height, pivot.y)
		wall_modules.append({"kind": kind, "position": [pivot.x, pivot.y], "turns": module["turns"], "prefab": reference, "elevation": height})
		for cell in Prefab.placement(content["prefabs"][reference], origin, module["turns"]):
			var point := Prefab.coordinate(cell["position"])
			var column := Vector2i(point.x, point.z)
			if not _bounds.has_point(column):
				continue
			if kind != "gate" and protected.has(column):
				continue
			var code := 0 if cell["voxel"] == Prefab.AIR else int(_codes[cell["voxel"]]) + int(cell["orientation"])
			if code != 0 and not protected.has(column) and point.y == height:
				var ground := _road_height(column)
				if ground > 0:
					_columns[column] = _profile(column, height, _codes["voxels/dirt-block.json"])
			_cell(point, code)


func _build_access(route: Dictionary) -> void:
	var gate: Vector2i = route["point"]
	var direction: Vector2i = route["direction"]
	var side := Vector2i(-direction.y, direction.x)
	for offset in range(-2, 3):
		var p := gate + side * offset
		_columns[p] = _profile(p, int(route.get("elevation", elevation)), _codes["voxels/dirt-block.json"])
	for p: Vector2i in route["columns"]:
		var profile: Dictionary = route["columns"][p]
		var code: int = _codes["voxels/dirt-block.json"]
		if profile["shape"] == "slope":
			code = int(_codes["voxels/stone-slope.json"]) + int(profile["orientation"])
		elif profile["shape"] == "stair":
			code = int(_codes["voxels/stone-stair.json"]) + int(profile["orientation"])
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
	for index in patch["cells"]:
		bytes.encode_u16(int(index) * 2, patch["cells"][index])
	return bytes


func surface_at(x: int, z: int, natural: int) -> int:
	var point := Vector2i(x, z)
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
