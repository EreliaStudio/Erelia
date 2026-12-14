extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const DEFAULT_PREFAB := "prefabs/world-portal.json"
const PORTAL_VOXEL := "voxels/portal.json"
const SAMPLE_COUNT := 512
const CLEARANCE := 2


# The caller supplies immutable terrain sampling and reserved city/spawn areas.
# Layout is independent of unlocked state, chunk order, and city progression.
static func plan(dimensions: Vector3i, seed: String, sample: Callable, previous: String, following: String, prefab: Dictionary, reserved: Array[Rect2i], separation: float, base_sample: Callable = Callable()) -> Dictionary:
	var portals: Array[Dictionary] = []
	if previous.is_empty() and following.is_empty():
		return {"portals": portals}
	if not previous.is_empty() and previous == following:
		return {"error": "Duplicate portal destinations."}
	if not sample.is_valid() or not is_finite(separation) or separation < 0.0:
		return {"error": "Invalid portal placement settings."}
	var size := Prefab.coordinate(prefab["size"])
	var anchor := Prefab.coordinate(prefab["anchor"])
	var markers: Dictionary = prefab.get("markers", {})
	if anchor.y != 1 or not markers.has("arrival") or not markers.has("interaction"):
		return {"error": "Portal prefab requires ground-level arrival and interaction markers."}
	for name in ["arrival", "interaction"]:
		var marker := Prefab.coordinate(markers[name])
		if marker.y != anchor.y or marker.y + CLEARANCE > size.y:
			return {"error": "Portal marker must have standing clearance."}
		for cell: Dictionary in prefab["cells"]:
			var point := Prefab.coordinate(cell["position"])
			if point.x == marker.x and point.z == marker.z:
				if point.y == marker.y - 1 and cell["voxel"] == Prefab.AIR:
					return {"error": "Portal marker has no floor."}
				if point.y >= marker.y and point.y < marker.y + CLEARANCE and cell["voxel"] != Prefab.AIR and (name == "arrival" or cell["voxel"] != PORTAL_VOXEL):
					return {"error": "Portal marker is obstructed."}
	var trigger_count := 0
	for cell: Dictionary in prefab["cells"]:
		if cell["voxel"] == PORTAL_VOXEL:
			trigger_count += 1
	if trigger_count == 0:
		return {"error": "Portal prefab requires at least one portal voxel."}
	if dimensions.x < size.x or dimensions.z < size.z or dimensions.y < size.y:
		return {"error": "World is too small for the portal prefab."}
	var random := RandomNumberGenerator.new()
	random.seed = (seed + ":portals").hash()
	var candidates: Array[Dictionary] = []
	var first: Dictionary = {}
	var second: Dictionary = {}
	var greatest_distance := -1.0
	for attempt in range(SAMPLE_COUNT):
		var origin := Vector2i(random.randi_range(0, dimensions.x - size.x), random.randi_range(0, dimensions.z - size.z))
		var footprint := Rect2i(origin, Vector2i(size.x, size.z))
		if _intersects(footprint, reserved):
			continue
		# Reject rough or empty sites before evaluating natural passages.
		if base_sample.is_valid() and _stable_height(footprint, base_sample, dimensions.y, size.y) < 0:
			continue
		var height := _stable_height(footprint, sample, dimensions.y, size.y)
		if height < 0:
			continue
		var site := {"footprint": footprint, "origin": Vector3i(origin.x + anchor.x, height, origin.y + anchor.z)}
		if first.is_empty():
			first = site
			if previous.is_empty() or following.is_empty():
				break
		for candidate in candidates:
			var candidate_footprint: Rect2i = candidate["footprint"]
			if footprint.grow(1).intersects(candidate_footprint):
				continue
			var distance := Vector2(footprint.get_center()).distance_to(Vector2(candidate_footprint.get_center()))
			if distance > greatest_distance:
				first = candidate
				second = site
				greatest_distance = distance
			if greatest_distance >= separation:
				break
		candidates.append(site)
		if not second.is_empty() and greatest_distance >= separation:
			break
	if first.is_empty():
		return {"error": "No supported portal footprint found within the placement search budget."}
	if not previous.is_empty() and not following.is_empty() and second.is_empty():
		return {"error": "No second disjoint supported portal footprint found within the placement search budget."}
	if not previous.is_empty():
		portals.append(_portal("backward", previous, first, prefab))
	if not following.is_empty():
		portals.append(_portal("forward", following, first if previous.is_empty() else second, prefab))
	return {"portals": portals}


static func _intersects(footprint: Rect2i, reserved: Array[Rect2i]) -> bool:
	for area in reserved:
		if footprint.intersects(area):
			return true
	return false


static func _stable_height(footprint: Rect2i, sample: Callable, ceiling: int, prefab_height: int) -> int:
	var center := footprint.get_center()
	var column: Dictionary = sample.call(center.x, center.y)
	var height := int(column.get("height", 0))
	if height <= int(column.get("bottom", 0)) or height < 1 or height - 1 + prefab_height > ceiling:
		return -1
	for z in range(footprint.position.y, footprint.end.y):
		for x in range(footprint.position.x, footprint.end.x):
			column = sample.call(x, z)
			if int(column.get("height", 0)) != height or int(column.get("bottom", 0)) >= height or column.has("transition") or column.get("passage", false):
				return -1
	return height


static func _portal(id: String, destination: String, site: Dictionary, prefab: Dictionary) -> Dictionary:
	var origin: Vector3i = site["origin"]
	var anchor := Prefab.coordinate(prefab["anchor"])
	var arrival := origin + Prefab.coordinate(prefab["markers"]["arrival"]) - anchor
	var interaction := origin + Prefab.coordinate(prefab["markers"]["interaction"]) - anchor
	var trigger_cells: Array[Vector3i] = []
	for cell: Dictionary in Prefab.placement(prefab, origin, 0):
		if cell["voxel"] == PORTAL_VOXEL:
			trigger_cells.append(Prefab.coordinate(cell["position"]))
	return {"id": id, "destination": destination, "origin": origin, "footprint": site["footprint"],
		"trigger_cells": trigger_cells,
		"arrival": Vector3(arrival) + Vector3(0.5, 0.0, 0.5),
		"interaction": Vector3(interaction) + Vector3(0.5, 0.0, 0.5)}


# Build immutable chunk-local cell edits. Clear the authored envelope before
# stamping the prefab; absent cells outside that envelope remain untouched.
static func patches(portals: Array[Dictionary], prefab: Dictionary, codes: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	var size := Prefab.coordinate(prefab["size"])
	var anchor := Prefab.coordinate(prefab["anchor"])
	for portal in portals:
		var origin: Vector3i = portal["origin"]
		var start := origin - anchor
		for y in range(anchor.y, size.y):
			for z in range(size.z):
				for x in range(size.x):
					_set_cell(result, start + Vector3i(x, y, z), 0)
		for cell in Prefab.placement(prefab, origin, 0):
			var code := 0 if cell["voxel"] == Prefab.AIR else int(codes[cell["voxel"]]) + int(cell["orientation"])
			_set_cell(result, Prefab.coordinate(cell["position"]), code)
	return result


static func _set_cell(result: Dictionary, point: Vector3i, code: int) -> void:
	var coordinate := Chunk.coordinate(Vector3(point))
	if not result.has(coordinate):
		result[coordinate] = {}
	var edits: Dictionary = result[coordinate]
	edits[Chunk.index(point - coordinate * Chunk.SIDE)] = code


static func apply(bytes: PackedByteArray, edits: Dictionary) -> PackedByteArray:
	if bytes.size() != Chunk.BYTE_COUNT:
		return bytes
	for index in edits:
		bytes.encode_u16(int(index) * 2, int(edits[index]))
	return bytes
