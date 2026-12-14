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
var elevation := 0
var spawn := Vector3.ZERO
var _columns: Dictionary = {}
var _bounds: Rect2i
var _dimensions: Vector3i
var _codes: Dictionary


func compose(terrain: RefCounted, content: Dictionary, state: Dictionary, include_walls: bool = true) -> void:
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
	elevation = clampi(terrain.surface_at(center.x, center.y), 4, _dimensions.y - 1)
	var buildings: Dictionary = state.get("buildings", {})
	var definition: Dictionary = content["data"]
	var interactions: Dictionary = definition.get("interactions", {})
	if buildings.is_empty():
		var cart := Rect2i(center - Vector2i(5, 5), Vector2i(11, 11))
		_ground(cart, "voxels/grass-block.json")
		_place(content["prefabs"]["cart"], hall, "cart", interactions.get("cart", {}))
	else:
		var lots: Array[Rect2i] = []
		for id in buildings:
			var size := Layout.HALL_SIZE if id == Definition.HALL else Layout.BUILDING_SIZE
			var lot := State.rectangle(buildings[id], size)
			lots.append(lot)
			parcels[id] = {"position": [lot.position.x, lot.position.y], "size": [lot.size.x, lot.size.y], "level": State.level(state, id)}
		if lots.size() > 1:
			_streets(lots)
		for lot in lots:
			_ground(lot, "voxels/grass-block.json")
		for id in buildings:
			var lot := State.rectangle(buildings[id], Layout.HALL_SIZE if id == Definition.HALL else Layout.BUILDING_SIZE)
			var reference := Definition.building_prefab(definition, id, State.level(state, id), terrain.seed)
			var prefab: Dictionary = content["prefabs"][reference]
			if lots.size() > 1:
				_entry_path(prefab, lot)
			_place(prefab, lot, id, interactions.get(id, {}))
		if lots.size() > 1:
			var level := State.level(state, Definition.HALL)
			var routes := Access.plan(_columns, _bounds, elevation, terrain.column_sampler())
			if include_walls:
				_walls(content, level, routes, terrain.seed)
			for route in routes:
				_build_access(route)
	spawn = Vector3(center.x + 0.5, elevation, center.y + 4.5)
	_compile_columns()


func _ground(rect: Rect2i, reference: String) -> void:
	var clipped := rect.intersection(_bounds)
	var code: int = _codes[reference]
	for z in range(clipped.position.y, clipped.end.y):
		for x in range(clipped.position.x, clipped.end.x):
			_columns[Vector2i(x, z)] = code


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


func _entry_path(prefab: Dictionary, lot: Rect2i) -> void:
	if not prefab.get("markers", {}).has("entrance"):
		return
	var anchor := Prefab.coordinate(prefab["anchor"])
	var point := Prefab.coordinate(prefab["markers"]["entrance"]) - anchor
	var door := lot.get_center() + Vector2i(point.x, point.z)
	_ground(Rect2i(door.x - 1, lot.position.y, 3, maxi(1, door.y - lot.position.y + 1)), "voxels/dirt-block.json")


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
		var origin := Vector3i(pivot.x, elevation, pivot.y)
		wall_modules.append({"kind": kind, "position": [pivot.x, pivot.y], "turns": module["turns"], "prefab": reference})
		for cell in Prefab.placement(content["prefabs"][reference], origin, module["turns"]):
			var point := Prefab.coordinate(cell["position"])
			var column := Vector2i(point.x, point.z)
			if not _bounds.has_point(column):
				continue
			if kind != "gate" and protected.has(column):
				continue
			var code := 0 if cell["voxel"] == Prefab.AIR else int(_codes[cell["voxel"]]) + int(cell["orientation"])
			if code != 0 and not _columns.has(column) and not protected.has(column):
				_columns[column] = _codes["voxels/dirt-block.json"]
			_cell(point, code)


func _build_access(route: Dictionary) -> void:
	var gate: Vector2i = route["point"]
	var direction: Vector2i = route["direction"]
	var side := Vector2i(-direction.y, direction.x)
	for offset in range(-2, 3):
		var p := gate + side * offset
		_columns[p] = _codes["voxels/dirt-block.json"]
	for p: Vector2i in route["columns"]:
		var profile: Dictionary = route["columns"][p]
		var code: int = _codes["voxels/dirt-block.json"]
		if profile["shape"] == "slope":
			code = int(_codes["voxels/stone-slope.json"]) + int(profile["orientation"])
		elif profile["shape"] == "stair":
			code = int(_codes["voxels/stone-stair.json"]) + int(profile["orientation"])
		_access_columns[p] = {"height": profile["height"], "code": code}
	exits.append({"position": [gate.x, elevation, gate.y], "direction": [direction.x, direction.y], "length": route["length"], "target": route["target"], "style": route["style"]})


func _place(prefab: Dictionary, lot: Rect2i, owner: String, bindings: Dictionary) -> void:
	var center := lot.get_center()
	var origin := Vector3i(center.x, elevation, center.y)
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
	for point: Vector2i in _columns:
		for y in range(maxi(0, elevation - 4) / Chunk.SIDE, ceili(float(_dimensions.y) / Chunk.SIDE)):
			var coordinate := Vector3i(point.x / Chunk.SIDE, y, point.y / Chunk.SIDE)
			var local := point - Vector2i(coordinate.x, coordinate.z) * Chunk.SIDE
			_patch(coordinate)["columns"][local] = {"height": elevation, "code": _columns[point]}
	for point: Vector2i in _access_columns:
		var profile: Dictionary = _access_columns[point]
		for y in range(maxi(0, int(profile["height"]) - 4) / Chunk.SIDE, ceili(float(_dimensions.y) / Chunk.SIDE)):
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
			if global_y < height - 4:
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
	return elevation if _columns.has(point) else natural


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
