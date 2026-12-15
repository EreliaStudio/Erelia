extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")
const DEFAULT_PREFAB := "prefabs/world-portal.json"
const PORTAL_VOXEL := "voxels/portal.json"
const SAMPLE_COUNT := 512
const FALLBACK_COUNT := 8192
const CLEARANCE := 2


# The caller supplies immutable terrain sampling and reserved city/spawn areas.
# Layout is independent of unlocked state, chunk order, and city progression.
static func plan(dimensions: Vector3i, seed: String, sample: Callable, previous: String, following: String, prefab: Dictionary, reserved: Array[Rect2i], separation: float, base_sample: Callable = Callable(), choose_prefab: Callable = Callable(), trigger_refs: Array[String] = [PORTAL_VOXEL]) -> Dictionary:
	var portals: Array[Dictionary] = []
	if previous.is_empty() and following.is_empty():
		return {"portals": portals}
	if not previous.is_empty() and previous == following:
		return {"error": "Duplicate portal destinations."}
	if not sample.is_valid() or not is_finite(separation) or separation < 0.0:
		return {"error": "Invalid portal placement settings."}
	var validation := validate_prefab(prefab, trigger_refs)
	if not validation.is_empty():
		return {"error": validation}
	var size := Prefab.coordinate(prefab["size"])
	var anchor := Prefab.coordinate(prefab["anchor"])
	if dimensions.x < size.x or dimensions.z < size.z or dimensions.y < size.y:
		return {"error": "World is too small for the portal prefab."}
	var random := RandomNumberGenerator.new()
	random.seed = (seed + ":portals").hash()
	var candidates: Array[Dictionary] = []
	var first: Dictionary = {}
	var second: Dictionary = {}
	var greatest_distance := -1.0
	for attempt in range(FALLBACK_COUNT):
		# Preserve previously valid layouts, including close portal pairs.
		if attempt == SAMPLE_COUNT and not second.is_empty():
			break
		var origin := Vector2i(random.randi_range(0, dimensions.x - size.x), random.randi_range(0, dimensions.z - size.z))
		var selected := prefab
		var site_anchor := anchor
		var site_size := size
		if choose_prefab.is_valid():
			var column := origin + Vector2i(anchor.x, anchor.z)
			selected = choose_prefab.call(column.x, column.y)
			site_anchor = Prefab.coordinate(selected["anchor"])
			site_size = Prefab.coordinate(selected["size"])
			origin = column - Vector2i(site_anchor.x, site_anchor.z)
		var footprint := Rect2i(origin, Vector2i(site_size.x, site_size.z))
		if not Rect2i(0, 0, dimensions.x, dimensions.z).encloses(footprint) or _intersects(footprint, reserved):
			continue
		# Reject rough or empty sites before evaluating natural passages.
		if base_sample.is_valid() and _stable_height(footprint, base_sample, dimensions.y, site_size.y) < 0:
			continue
		var height := _stable_height(footprint, sample, dimensions.y, site_size.y)
		if height < 0:
			continue
		var site := {"footprint": footprint, "origin": Vector3i(origin.x + site_anchor.x, height, origin.y + site_anchor.z), "prefab": selected}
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
		portals.append(_portal("backward", previous, first, trigger_refs))
	if not following.is_empty():
		portals.append(_portal("forward", following, first if previous.is_empty() else second, trigger_refs))
	return {"portals": portals}


# The voxel's authored trigger tag, not its asset name, defines its behavior.
static func trigger_references(root: String) -> Array[String]:
	var result: Array[String] = []
	for filename in DirAccess.get_files_at(root.path_join("voxels")):
		if not filename.ends_with(".json"):
			continue
		var reference := "voxels/" + filename
		var loaded := JsonFile.read(root.path_join(reference))
		if not loaded.has("error") and loaded["data"] is Dictionary and loaded["data"].get("trigger", "") == "portal":
			result.append(reference)
	return result


static func validate_prefab(prefab: Dictionary, trigger_refs: Array[String] = [PORTAL_VOXEL]) -> String:
	var size := Prefab.coordinate(prefab["size"])
	var anchor := Prefab.coordinate(prefab["anchor"])
	var markers: Dictionary = prefab.get("markers", {})
	if anchor.y != 1 or not markers.has("arrival"):
		return "Portal prefab requires a ground-level arrival marker."
	var arrival := Prefab.coordinate(markers["arrival"])
	if arrival.y != anchor.y or arrival.y + CLEARANCE > size.y:
		return "Portal arrival must have standing clearance."
	var trigger_count := 0
	for cell: Dictionary in prefab["cells"]:
		var point := Prefab.coordinate(cell["position"])
		var reference: String = cell["voxel"]
		if reference in trigger_refs:
			if point.y < anchor.y:
				return "Portal trigger must be above the floor."
			trigger_count += 1
		if point.x != arrival.x or point.z != arrival.z:
			continue
		if point.y == arrival.y - 1 and (reference == Prefab.AIR or reference in trigger_refs):
			return "Portal arrival has no solid floor."
		if point.y >= arrival.y and point.y < arrival.y + CLEARANCE and reference != Prefab.AIR:
			return "Portal arrival is obstructed or inside a trigger."
	return "" if trigger_count > 0 else "Portal prefab requires at least one portal voxel."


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


static func _portal(id: String, destination: String, site: Dictionary, trigger_refs: Array[String]) -> Dictionary:
	var prefab: Dictionary = site["prefab"]
	var origin: Vector3i = site["origin"]
	var anchor := Prefab.coordinate(prefab["anchor"])
	var arrival := origin + Prefab.coordinate(prefab["markers"]["arrival"]) - anchor
	var trigger_cells: Array[Vector3i] = []
	for cell: Dictionary in Prefab.placement(prefab, origin, 0):
		if cell["voxel"] in trigger_refs:
			trigger_cells.append(Prefab.coordinate(cell["position"]))
	return {"id": id, "destination": destination, "origin": origin, "footprint": site["footprint"],
		"trigger_cells": trigger_cells, "prefab": prefab,
		"arrival": Vector3(arrival) + Vector3(0.5, 0.0, 0.5)}


# Build immutable chunk-local cell edits. Clear the authored envelope before
# stamping the prefab; absent cells outside that envelope remain untouched.
static func patches(portals: Array[Dictionary], prefab: Dictionary, codes: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for portal in portals:
		var selected: Dictionary = portal.get("prefab", prefab)
		var size := Prefab.coordinate(selected["size"])
		var anchor := Prefab.coordinate(selected["anchor"])
		var origin: Vector3i = portal["origin"]
		var start := origin - anchor
		# Interiors occupy verified void. Clearing a full bounding box there
		# would erase an adjacent room inside the notch of an L.
		if not portal.get("in_void", false):
			for y in range(anchor.y, size.y):
				for z in range(size.z):
					for x in range(size.x):
						_set_cell(result, start + Vector3i(x, y, z), 0)
		for cell in Prefab.placement(selected, origin, portal.get("turns", 0)):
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
