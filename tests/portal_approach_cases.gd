extends RefCounted

const Portal = preload("res://shared/voxel/portal_layout.gd")
const Approach = preload("res://shared/voxel/portal_approach.gd")
const Route = preload("res://shared/voxel/road_route.gd")
const Example = preload("res://applications/content_studio/world_example.gd")
const Config = preload("res://shared/world_config.gd")
const Checks = preload("res://tests/road_network_checks.gd")
const ROOT := "res://content"


static func run(prefab: Dictionary) -> String:
	var error := _narrow_pass()
	if not error.is_empty():
		return error
	error = _alternate_orientation(prefab)
	if not error.is_empty():
		return error
	error = _blocked_authored_exit(prefab)
	if not error.is_empty():
		return error
	error = _seeded_disconnected_land(prefab)
	if not error.is_empty():
		return error
	error = _cramped_pair(prefab)
	if not error.is_empty():
		return error
	error = _airport_chain()
	if not error.is_empty():
		return error
	error = _three_islands()
	if not error.is_empty():
		return error
	return _growth()


static func _narrow_pass() -> String:
	var size := Vector3i(80, 64, 64)
	var sample := func(x: int, z: int) -> Dictionary:
		if x >= 38 and x <= 42 and (z < 31 or z > 33):
			return {"height": 0, "bottom": 0}
		return {"height": 8, "bottom": 0}
	var start := Vector2i(20, 32)
	var finish := Vector2i(60, 32)
	if Route.new().plan(size, sample, start, finish, 3).has("error"):
		return "narrow fixture must admit a three-wide road"
	var site := {"origin": Vector3i(13, 8, 32), "access": start, "footprint": Rect2i(10, 29, 7, 7)}
	var approach := Approach.new()
	approach.configure(size, sample, sample, {"point": finish}, [], [], [])
	if not approach.prove_connection(site).is_empty():
		return "portal accepted a passage narrower than five voxels"
	return ""


static func _alternate_orientation(prefab: Dictionary) -> String:
	var size := Vector3i(80, 64, 64)
	var sample := func(_x: int, _z: int) -> Dictionary: return {"height": 8, "bottom": 0}
	var target := Vector2i(60, 32)
	var sites := Portal._oriented_sites(prefab, Vector2i(30, 32), size, sample, sample, [], target)
	if sites.size() != 4:
		return "orientation fixture must have four supported aprons"
	var preferred: Dictionary = sites[0]
	var access: Vector2i = preferred["access"]
	var blocked: Array[Rect2i] = [Rect2i(access - Vector2i.ONE * 2, Vector2i.ONE * 5)]
	var approach := Approach.new()
	approach.configure(size, sample, sample, {"point": target}, [], [], blocked)
	if not approach.prove_connection(preferred).is_empty():
		return "blocked preferred orientation accepted"
	for i in range(1, sites.size()):
		var proof := approach.prove_connection(sites[i])
		if not proof.is_empty():
			if not _pad(proof["columns"], sites[i]["access"], 8):
				return "alternative orientation lost a lane"
			var centers: Array = proof["routes"].back()["centers"]
			if centers.front() != sites[i]["access"]:
				centers = centers.duplicate()
				centers.reverse()
			if centers.size() < 2 or centers[1] - centers[0] != sites[i]["direction"]:
				return "accepted portal road does not approach its front"
			return ""
	return "failed to find a viable alternative orientation"


static func _blocked_authored_exit(prefab: Dictionary) -> String:
	var size := Vector3i(80, 64, 64)
	var sample := func(_x: int, _z: int) -> Dictionary: return {"height": 8, "bottom": 0}
	var blocked := prefab.duplicate(true)
	var arrival := Vector3i(int(prefab["markers"]["arrival"][0]), int(prefab["markers"]["arrival"][1]), int(prefab["markers"]["arrival"][2]))
	var anchor := Vector3i(int(prefab["anchor"][0]), int(prefab["anchor"][1]), int(prefab["anchor"][2]))
	var exit := arrival + Portal._arrival_facing(arrival - anchor)
	blocked["cells"].append({"position": [exit.x, exit.y, exit.z], "voxel": "voxels/stone-block.json", "orientation": 0})
	if not Portal.validate_prefab(blocked).is_empty():
		return "blocked exit fixture must retain a valid arrival marker"
	if not Portal._oriented_sites(blocked, Vector2i(30, 32), size, sample, sample, [], Vector2i(60, 32)).is_empty():
		return "portal with an obstructed authored exit accepted"
	return ""


static func _seeded_disconnected_land(prefab: Dictionary) -> String:
	var size := Vector3i(96, 64, 64)
	var sample := func(x: int, _z: int) -> Dictionary:
		return {"height": 0, "bottom": 0} if x >= 52 and x < 64 else {"height": 8, "bottom": 0}
	var reserved: Array[Rect2i] = [Rect2i(15, 22, 20, 20)]
	for seed in ["approach-a", "approach-b", "approach-c"]:
		var result := Portal.plan(size, seed, sample, "", "next", prefab, reserved, 25.0)
		if result.has("error"):
			return "reachable site not found: " + str(result["error"])
		var portal: Dictionary = result["portals"][0]
		var columns: Dictionary = result["approach_columns"]
		if portal["origin"].x >= 52 or not _pad(columns, portal["access"], 8):
			return "portal selected detached land without an airport"
		for point: Vector2i in columns:
			if point.x >= 52:
				return "road proof crosses the disconnected land gap"
	return ""


static func _cramped_pair(prefab: Dictionary) -> String:
	var size := Vector3i(48, 64, 48)
	var sample := func(_x: int, _z: int) -> Dictionary: return {"height": 8, "bottom": 0}
	var reserved: Array[Rect2i] = [Rect2i(17, 17, 14, 14)]
	var result := Portal.plan(size, "cramped-approaches", sample, "previous", "next", prefab, reserved, 1000.0)
	if result.has("error"):
		return "cramped world must accept a closer viable pair: " + str(result["error"])
	if result != Portal.plan(size, "cramped-approaches", sample, "previous", "next", prefab, reserved, 1000.0):
		return "cramped layout or its proof is not deterministic"
	var first: Dictionary = result["portals"][0]
	var second: Dictionary = result["portals"][1]
	var a: Rect2i = first["access_area"]
	var b: Rect2i = second["access_area"]
	if a.grow(1).intersects(b):
		return "cramped portal approaches overlap"
	for portal in result["portals"]:
		if not _pad(result["approach_columns"], portal["access"], 8):
			return "cramped portal proof does not cover its full landing"
	return ""


static func _airport_chain() -> String:
	var size := Vector3i(96, 64, 64)
	var sample := func(x: int, _z: int) -> Dictionary:
		return {"height": 0, "bottom": 0} if x >= 44 and x < 52 else {"height": 8, "bottom": 0}
	var centers: Array[Vector2] = [Vector2(24, 32), Vector2(72, 32)]
	var root := Vector2i(12, 32)
	var airports: Array[Dictionary] = [
		{"id": "air-1-a", "event": "air-1", "origin": Vector3i(36, 8, 32), "access": Vector2i(30, 32), "footprint": Rect2i(33, 29, 7, 7)},
		{"id": "air-1-b", "event": "air-1", "origin": Vector3i(60, 8, 32), "access": Vector2i(66, 32), "footprint": Rect2i(57, 29, 7, 7)}]
	var site := {"origin": Vector3i(83, 8, 32), "access": Vector2i(75, 32), "footprint": Rect2i(80, 29, 7, 7)}
	var approach := Approach.new()
	approach.configure(size, sample, sample, {"point": root}, centers, [], [])
	if not approach.prove_connection(site).is_empty():
		return "unlinked island accepted"
	approach.configure(size, sample, sample, {"point": root}, centers, airports, [])
	var proof := approach.prove_connection(site)
	if proof.is_empty():
		return "valid airport pair and ground approaches rejected"
	var columns: Dictionary = proof["columns"]
	if not _pad(columns, site["access"], 8) or not columns.has(root) or not columns.has(airports[0]["access"]) or not columns.has(airports[1]["access"]):
		return "airport proof missing a required ground endpoint"
	for point: Vector2i in columns:
		var natural: Dictionary = sample.call(point.x, point.y)
		if natural["height"] <= natural["bottom"]:
			return "airport connection contains a void road column"
	var blocked := func(x: int, z: int) -> Dictionary:
		return {"height": 0, "bottom": 0} if x >= 20 and x <= 22 else sample.call(x, z)
	approach.configure(size, blocked, blocked, {"point": root}, centers, airports, [])
	if not approach.prove_connection(site).is_empty():
		return "airport pair accepted without reachable parent access"
	return ""


static func _three_islands() -> String:
	var size := Vector3i(144, 64, 64)
	var sample := func(x: int, _z: int) -> Dictionary:
		if (x >= 44 and x < 52) or (x >= 92 and x < 100):
			return {"height": 0, "bottom": 0}
		return {"height": 8, "bottom": 0}
	var centers: Array[Vector2] = [Vector2(24, 32), Vector2(72, 32), Vector2(120, 32)]
	var root := Vector2i(12, 32)
	var airports: Array[Dictionary] = [
		{"id": "air-1-a", "event": "air-1", "origin": Vector3i(36, 8, 32), "access": Vector2i(30, 32), "footprint": Rect2i(33, 29, 7, 7)},
		{"id": "air-1-b", "event": "air-1", "origin": Vector3i(60, 8, 32), "access": Vector2i(66, 32), "footprint": Rect2i(57, 29, 7, 7)},
		{"id": "air-2-a", "event": "air-2", "origin": Vector3i(86, 8, 32), "access": Vector2i(80, 32), "footprint": Rect2i(83, 29, 7, 7)},
		{"id": "air-2-b", "event": "air-2", "origin": Vector3i(108, 8, 32), "access": Vector2i(114, 32), "footprint": Rect2i(105, 29, 7, 7)}]
	var site := {"origin": Vector3i(131, 8, 32), "access": Vector2i(123, 32), "footprint": Rect2i(128, 29, 7, 7)}
	var approach := Approach.new()
	approach.configure(size, sample, sample, {"point": root}, centers, airports, [])
	var proof := approach.prove_connection(site)
	if proof.is_empty():
		return "valid chained airport approaches rejected"
	var columns: Dictionary = proof["columns"]
	for route in proof["routes"]:
		if route["width"] != 5 or not Checks.route_geometry(route, columns):
			return "chained airport proof lacks a five-wide primary link"
	if not _pad(columns, site["access"], 8) or not columns.has(root):
		return "chained airport proof misses the root or portal landing"
	for airport in airports:
		if not columns.has(airport["access"]):
			return "chained airport proof misses an intermediate landing"
	for point: Vector2i in columns:
		var natural: Dictionary = sample.call(point.x, point.y)
		if natural["height"] <= natural["bottom"]:
			return "chained airport proof crosses void"
	var disconnected := func(x: int, z: int) -> Dictionary:
		return {"height": 0, "bottom": 0} if x >= 72 and x <= 74 else sample.call(x, z)
	approach.configure(size, disconnected, disconnected, {"point": root}, centers, airports, [])
	if not approach.prove_connection(site).is_empty():
		return "chained airport proof accepted disconnected intermediate land"
	return ""


static func _growth() -> String:
	var config := Config.create("approach-growth", "Portal approach growth")
	config["size"] = [192, 64, 192]
	for seed in ["growth-a", "growth-b"]:
		var initial := Example.compose(ROOT, config, seed, {}, {"roads": true})
		var grown := Example.compose(ROOT, config, seed, {"guild-hall": 1, "forge": 1}, {"roads": true, "portal": "Open"})
		if initial.has("error") or grown.has("error"):
			return "portal growth fixture: " + str(initial.get("error", grown.get("error", "")))
		if initial.terrain.portals != grown.terrain.portals or initial.terrain.portal_approach_columns != grown.terrain.portal_approach_columns or initial.terrain.portal_approach_routes != grown.terrain.portal_approach_routes:
			return "portal layout changes when town grows or exit unlocks"
		if not initial.roads.columns.is_empty() or not _connected(grown, true):
			return "grown town lacks a continuous portal road network"
		var cityless := Example.compose(ROOT, config, seed, {}, {"city": false, "roads": true, "portal": "Open"})
		if cityless.has("error") or not _connected(cityless, false):
			return "cityless portal pair lacks a continuous road"
	return ""


static func _connected(scenario: Dictionary, town: bool) -> bool:
	var roads = scenario.roads
	if not roads.issues.is_empty() or roads.routes.is_empty():
		return false
	var pending: Array = roads.routes.duplicate()
	var reached: Dictionary = {pending[0]["centers"][0]: true}
	while not pending.is_empty():
		var remaining: Array = []
		for route in pending:
			if not Checks.route_geometry(route, roads.columns):
				return false
			var joined := false
			for point in route["centers"]:
				if reached.has(point):
					joined = true
					break
			if joined:
				for point in route["centers"]:
					reached[point] = true
			else:
				remaining.append(route)
		if remaining.size() == pending.size():
			return false
		pending = remaining
	for portal in scenario.terrain.portals:
		if not reached.has(portal["access"]) or not _pad(roads.columns, portal["access"], portal["origin"].y):
			return false
	if town:
		for gate in scenario.overlay.exits:
			var point := Vector2i(gate["position"][0], gate["position"][2])
			var direction := Vector2i(gate["direction"][0], gate["direction"][1])
			if reached.has(point + direction * int(gate["length"])):
				return true
		return false
	return true


static func _pad(columns: Dictionary, access: Vector2i, height: int) -> bool:
	for z in range(-2, 3):
		for x in range(-2, 3):
			var profile: Dictionary = columns.get(access + Vector2i(x, z), {})
			if profile.get("height", -1) != height or profile.get("orientation", -2) != -1:
				return false
	return true
