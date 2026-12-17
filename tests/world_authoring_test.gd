extends SceneTree

const Definition = preload("res://applications/server/world/city_definition.gd")
const Roads = preload("res://shared/voxel/road_network.gd")
const Route = preload("res://shared/voxel/road_route.gd")
const Checks = preload("res://tests/road_network_checks.gd")
const Camp = preload("res://shared/voxel/camp_definition.gd")
const WFC = preload("res://shared/voxel/prefab_wfc.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const Dungeon = preload("res://shared/voxel/dungeon_layout.gd")
const Allocation = preload("res://shared/voxel/dungeon_allocation.gd")
const Drop = preload("res://shared/voxel/dungeon_drop.gd")
const JsonFile = preload("res://shared/content_json.gd")
const ROOT := "res://content"


func _initialize() -> void:
	if not _roads():
		_fail("catalog road progression and immutable expansion")
		return
	if not _camps():
		_fail("seeded WFC constraints and footprint")
		return
	if not _rooms():
		_fail("3D occupancy, rotations and exposed sockets")
		return
	print("WORLD_AUTHORING_TEST_PASSED")
	quit()


class Island extends RefCounted:
	func island(_point: Vector2i) -> int:
		return 0


class Terrain extends RefCounted:
	var dimensions := Vector3i(64, 48, 64)
	var portals: Array[Dictionary] = []
	var exterior := Island.new()

	func column_sampler() -> Callable:
		return func(_x: int, _z: int) -> Dictionary: return {"height": 12, "bottom": 2}


func _roads() -> bool:
	var city := Definition.load_file(ROOT)
	if city.has("error"):
		return false
	var rules: Array = city.data.roads
	if rules.size() != 2 or rules[0] != Definition.DEFAULT_ROADS[0] or rules[1] != Definition.DEFAULT_ROADS[1]:
		return false
	var data: Dictionary = city.data.duplicate(true)
	data.buildings["guild-hall"].append_array([{}, {}])
	data.erase("roads")
	var styles: Dictionary = Definition.validate_roads(ROOT, data)
	if styles.has("error") or styles.data != Definition.DEFAULT_ROADS:
		return false
	if Definition.road_style(styles.data, 0) != Definition.DEFAULT_ROADS[0]:
		return false
	data.roads = styles.data.duplicate(true)
	data.roads[1].material = "voxels/wood-block.json"
	if Definition.validate_roads(ROOT, data).has("error"):
		return false
	for invalid in [4, 1, 2, "5"]:
		data.roads[1].width = invalid
		if not Definition.validate_roads(ROOT, data).has("error"):
			return false
	data.roads[1].width = 5
	data.roads[2].width = 3
	if not Definition.validate_roads(ROOT, data).has("error"):
		return false
	data.roads[2].width = 5
	data.roads[1].material = "voxels/stone-slope.json"
	if not Definition.validate_roads(ROOT, data).has("error"):
		return false
	var roads := Roads.new()
	roads._terrain = Terrain.new()
	roads.main_width = 3
	roads._attach(Vector2i(12, 12), 3, "origin")
	roads._attach(Vector2i(30, 12), 3, "forward")
	if not roads.issues.is_empty() or roads.routes.size() != 1 or roads.routes[0].width != 3:
		return false
	var prior := roads.columns.duplicate(true)
	var snapshot := JSON.parse_string(JSON.stringify(roads._snapshot())) as Dictionary
	var expanded := Roads.new()
	expanded._terrain = roads._terrain
	expanded.main_width = 5
	expanded._restore(snapshot)
	expanded._widen_primary(expanded._terrain.column_sampler())
	if not expanded.issues.is_empty() or expanded.columns.size() <= prior.size() or expanded.routes[0].width != 5 or not Checks.route_geometry(expanded.routes[0], expanded.columns):
		return false
	for point in prior:
		if prior[point] != expanded.columns.get(point):
			return false
	var after := expanded._snapshot()
	expanded._widen_primary(expanded._terrain.column_sampler())
	return after == expanded._snapshot()


func _camps() -> bool:
	var kit := Camp.load_file(ROOT)
	if kit.has("error"):
		print(kit)
		return false
	var result := Camp.compose(kit, Vector3i.ZERO, "same")
	if result.has("error") or result != Camp.compose(kit, Vector3i.ZERO, "same"):
		return false
	var seen: Dictionary = {}
	var combinations: Dictionary = {}
	for i in range(16):
		var generated := Camp.compose(kit, Vector3i.ZERO, str(i))
		if generated.has("error"):
			return false
		seen.clear()
		var types: Dictionary = {}
		var signature: Array = []
		for placement in generated.placements:
			types[placement.prefab.id] = true
			signature.append([placement.prefab.id, placement.turns])
			for block in Prefab.placement(placement.prefab, placement.origin, placement.turns):
				var point := Prefab.coordinate(block.position)
				if seen.has(point) or not kit.area.has_point(Vector2i(point.x, point.z)) or (point.x == -1 and point.y >= 0 and point.y < 3 and block.voxel != Prefab.AIR):
					return false
				seen[point] = true
		if types.size() != 3 or signature[0][0] == signature[1][0] or signature[0][0] == signature[2][0] or signature[1][0] == signature[3][0] or signature[2][0] == signature[3][0]:
			return false
		combinations[JSON.stringify(signature)] = true
	if combinations.size() < 2:
		return false
	# Different authored opposing labels force a particular neighbor.
	var variants := [
		{"id": "a", "weight": 1.0, "faces": ["joint", "wall", "wall", "wall"]},
		{"id": "b", "weight": 1.0, "faces": ["wall", "wall", "joint", "wall"]},
	]
	var compatible := WFC.new().solve(Vector2i(2, 1), variants, [[0], [0, 1]], [], false, "joint")
	if compatible.get("choices", []) != [0, 1]:
		return false
	var impossible := WFC.new().solve(Vector2i(2, 1), variants, [[0], [0]], [], false, "joint")
	if not impossible.has("error"):
		return false
	var source: Dictionary = JsonFile.read(ROOT.path_join(Camp.DEFAULT)).data
	source.candidates[0].rotations = [4]
	return Camp.validate(ROOT, source).has("error")


static func volume() -> Dictionary:
	return {"version": 2, "id": "stacked", "unit": "prefabs/room-floor.json",
		"occupied_cells": [[0, 0, 0], [0, 1, 0], [1, 1, 0], [1, 1, 1]],
		"openings": [[0, 1, 0, "west"], [1, 1, 1, "east"], [0, 0, 0, "south"], [0, 0, 0, "down"], [1, 1, 1, "up"]]}


func _rooms() -> bool:
	var definition := volume()
	var room := Room.load_definition(ROOT, definition)
	if room.has("error") or room.occupied.size() != 4 or room.doors.size() != 3:
		print(room.get("error", "size"))
		return false
	for bad in [[0, 0, 0, "up"], [9, 0, 0, "west"], [0, 1, 0, "west"]]:
		var broken := definition.duplicate(true)
		broken.openings.append(bad)
		if not Room.load_definition(ROOT, broken).has("error"):
			return false
	var disconnected := definition.duplicate(true)
	disconnected.occupied_cells.append([5, 5, 5])
	if not Room.load_definition(ROOT, disconnected).has("error"):
		return false
	var no_entry := definition.duplicate(true)
	no_entry.openings = [[0, 0, 0, "south"]]
	if not Room.load_definition(ROOT, no_entry).has("error"):
		return false
	var unit := Room.fit_cell(room, Vector3i(0, 1, 0), {})
	for cell in unit.cells:
		if cell.position == [3, 0, 3]:
			return false # internal downward opening
	var old := Room.load_file(ROOT, "rooms/elbow.json")
	if old.has("error") or old.occupied.is_empty():
		return false
	var kit := {"count": 3, "floors": 1, "pool": [room], "sequence": [room], "end": old}
	for seed in ["volume", "volume-2", "volume-3"]:
		var plan := Dungeon.new().plan(kit, seed)
		if plan.has("error"):
			print(plan)
			return false
		if plan.rooms.size() != 3 or Allocation.elevation(plan, 64) < 0:
			return false
		var seen: Dictionary = {}
		for i in range(plan.rooms.size()):
			var entry: Dictionary = plan.rooms[i]
			for cell: Vector3i in entry.room.occupied:
				var p := Vector3i(entry.origin.x, entry.level, entry.origin.y) + Prefab.rotate(cell, entry.turns)
				if seen.has(p) or plan.occupied.get(p, -1) != i:
					return false
				seen[p] = true
	return true


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
