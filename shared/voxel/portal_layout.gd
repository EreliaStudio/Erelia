extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Approach = preload("res://shared/voxel/portal_approach.gd")
const JsonFile = preload("res://shared/content_json.gd")
const DEFAULT_PREFAB := "prefabs/world-portal.json"
const PORTAL_VOXEL := "voxels/portal.json"
const SAMPLE_COUNT := 512
const FALLBACK_COUNT := 8192
const ALTERNATIVE_COUNT := 64
const ALTERNATIVE_ROUTES := 12
const CLEARANCE := 2


# The caller supplies immutable terrain sampling and reserved city/spawn areas.
# Layout is independent of unlocked state, chunk order, and city progression.
static func plan(dimensions: Vector3i, seed: String, sample: Callable, previous: String, following: String, prefab: Dictionary, reserved: Array[Rect2i], separation: float, base_sample: Callable = Callable(), choose_prefab: Callable = Callable(), trigger_refs: Array[String] = [PORTAL_VOXEL], approach: Approach = null) -> Dictionary:
	var portals: Array[Dictionary] = []
	if previous.is_empty() and following.is_empty():
		return {"portals": portals, "approach_columns": {}, "approach_routes": []}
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
	var pair_required := not previous.is_empty() and not following.is_empty()
	var alternatives: Array[Dictionary] = []
	var first: Dictionary = {}
	var first_proof: Dictionary = {}
	var second: Dictionary = {}
	var second_proof: Dictionary = {}
	var greatest_distance := -1.0
	var toward := Vector2i(dimensions.x / 2, dimensions.z / 2)
	if not reserved.is_empty():
		toward = reserved[0].get_center()
	if approach == null:
		approach = Approach.new()
		# The first exclusion is the initial spawn/town area, not a road
		# obstacle. The remaining exclusions must not be crossed.
		var obstacles: Array[Rect2i] = reserved.duplicate()
		if not obstacles.is_empty():
			obstacles.pop_front()
		approach.configure(dimensions, sample, base_sample, {"point": toward}, [], [], obstacles)
	for attempt in range(FALLBACK_COUNT):
		if approach.exhausted() or (attempt == SAMPLE_COUNT and not second.is_empty()):
			break
		if pair_required and not first.is_empty() and second.is_empty() and approach.remaining() <= ALTERNATIVE_ROUTES:
			break
		var origin := Vector2i(random.randi_range(0, dimensions.x - size.x), random.randi_range(0, dimensions.z - size.z))
		# Begin with a seeded search around the intended road anchor. A
		# difficult distant candidate must not consume the entire budget.
		if first.is_empty() and attempt < SAMPLE_COUNT / 2:
			var angle := random.randf_range(-PI, PI)
			var maximum_radius := maxf(24.0, float(mini(dimensions.x, dimensions.z)) * 0.32)
			var local_limit := minf(maximum_radius, 96.0 + float(attempt) * 2.0)
			var radius := random.randf_range(12.0, local_limit)
			var candidate := approach.target_for(toward) + Vector2i(Vector2.from_angle(angle) * radius)
			origin = (candidate - Vector2i(anchor.x, anchor.z)).clamp(Vector2i.ZERO, Vector2i(dimensions.x - size.x, dimensions.z - size.z))
		var selected := prefab
		var site_anchor := anchor
		if choose_prefab.is_valid():
			var column := origin + Vector2i(anchor.x, anchor.z)
			selected = choose_prefab.call(column.x, column.y)
			site_anchor = Prefab.coordinate(selected["anchor"])
			origin = column - Vector2i(site_anchor.x, site_anchor.z)
		var pivot := origin + Vector2i(site_anchor.x, site_anchor.z)
		var oriented := _oriented_sites(selected, pivot, dimensions, sample, base_sample, reserved, approach.target_for(pivot), trigger_refs)
		if pair_required and alternatives.size() < ALTERNATIVE_COUNT:
			for site in oriented:
				if alternatives.size() >= ALTERNATIVE_COUNT:
					break
				alternatives.append(site)
		for site in oriented:
			if approach.exhausted():
				break
			if first.is_empty():
				var proof := approach.prove_connection(site)
				if proof.is_empty():
					continue
				first = site
				first_proof = proof
				break
			if pair_required and second.is_empty() and approach.remaining() <= ALTERNATIVE_ROUTES:
				break
			var footprint: Rect2i = site["access_area"]
			var first_footprint: Rect2i = first["access_area"]
			if footprint.grow(1).intersects(first_footprint):
				continue
			var distance := Vector2(footprint.get_center()).distance_to(Vector2(first_footprint.get_center()))
			if distance <= greatest_distance:
				continue
			var proof := approach.prove_connection(site, first, first_proof)
			if proof.is_empty():
				continue
			second = site
			second_proof = proof
			greatest_distance = distance
			break
		if not first.is_empty() and (previous.is_empty() or following.is_empty()):
			break
		if not second.is_empty() and greatest_distance >= separation:
			break
	if first.is_empty():
		return {"error": "No supported portal with a feasible road approach found within the placement search budget."}
	if pair_required and second.is_empty():
		var pair := _alternative_pair(alternatives, approach)
		if pair.is_empty():
			return {"error": "No second disjoint portal with a feasible road approach found within the placement search budget."}
		first = pair["first"]
		second = pair["second"]
		second_proof = pair["proof"]
	if not previous.is_empty():
		portals.append(_portal("backward", previous, first, trigger_refs))
	if not following.is_empty():
		portals.append(_portal("forward", following, first if previous.is_empty() else second, trigger_refs))
	var proof := second_proof if not second_proof.is_empty() else first_proof
	return {"portals": portals, "approach_columns": proof["columns"], "approach_routes": proof["routes"]}


# The first viable site can occupy a bottleneck in a cramped world. Try
# other geometrically disjoint pairs, farthest first, within the same budget.
static func _alternative_pair(candidates: Array[Dictionary], approach: Approach) -> Dictionary:
	var pairs: Array[Array] = []
	for i in range(candidates.size()):
		var a: Rect2i = candidates[i]["access_area"]
		for j in range(i + 1, candidates.size()):
			var b: Rect2i = candidates[j]["access_area"]
			if not a.grow(1).intersects(b):
				pairs.append([i, j, Vector2(a.get_center()).distance_squared_to(Vector2(b.get_center()))])
	pairs.sort_custom(func(a: Array, b: Array) -> bool:
		return a[2] > b[2] or (a[2] == b[2] and (a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))))
	var proofs: Dictionary = {}
	for pair in pairs:
		if approach.exhausted():
			break
		var first := candidates[pair[0]]
		if not proofs.has(pair[0]):
			proofs[pair[0]] = approach.prove_connection(first)
		var proof: Dictionary = proofs[pair[0]]
		if proof.is_empty():
			continue
		var second := candidates[pair[1]]
		var combined := approach.prove_connection(second, first, proof)
		if not combined.is_empty():
			return {"first": first, "second": second, "proof": combined}
	return {}


# Rotate the whole authored envelope around its anchor, including markers.
static func _footprint(prefab: Dictionary, pivot: Vector2i, turns: int) -> Rect2i:
	var anchor := Prefab.coordinate(prefab["anchor"])
	var size := Prefab.coordinate(prefab["size"])
	var result := Rect2i()
	for x: int in [0, size.x - 1]:
		for z: int in [0, size.z - 1]:
			var offset := Prefab.rotate(Vector3i(x - anchor.x, 0, z - anchor.z), turns)
			var point := pivot + Vector2i(offset.x, offset.z)
			result = result.merge(Rect2i(point, Vector2i.ONE)) if result.has_area() else Rect2i(point, Vector2i.ONE)
	return result


# The arrival marker determines the outward side. Reserve a supported
# five-wide landing beyond the prefab so routes cannot enter its back.
static func _oriented_sites(prefab: Dictionary, pivot: Vector2i, dimensions: Vector3i, sample: Callable, base_sample: Callable, reserved: Array[Rect2i], toward: Vector2i, trigger_refs: Array[String] = [PORTAL_VOXEL]) -> Array[Dictionary]:
	var anchor := Prefab.coordinate(prefab["anchor"])
	var size := Prefab.coordinate(prefab["size"])
	var local := Prefab.coordinate(prefab["markers"]["arrival"]) - anchor
	var facing := _arrival_facing(local)
	if not _arrival_exit_clear(prefab, anchor + local, facing, trigger_refs):
		return []
	var bounds := Rect2i(0, 0, dimensions.x, dimensions.z)
	var sites: Array[Dictionary] = []
	for turns in range(4):
		var footprint := _footprint(prefab, pivot, turns)
		if not bounds.encloses(footprint) or _intersects(footprint, reserved):
			continue
		if base_sample.is_valid() and _stable_height(footprint, base_sample, dimensions.y, size.y) < 0:
			continue
		var height := _stable_height(footprint, sample, dimensions.y, size.y)
		if height < 0:
			continue
		var rotated := Prefab.rotate(local, turns)
		var direction3 := Prefab.rotate(facing, turns)
		var direction := Vector2i(direction3.x, direction3.z)
		var edge := pivot + Vector2i(rotated.x, rotated.z)
		while footprint.has_point(edge):
			edge += direction
		var access := edge + direction * 2
		var pad := Rect2i(access - Vector2i(2, 2), Vector2i(5, 5))
		var area := footprint.merge(pad)
		if not bounds.encloses(area) or _intersects(area, reserved):
			continue
		# Flat natural ground at the same altitude connects the authored
		# arrival to the road landing without unsupported fill.
		if _stable_height(pad, sample, dimensions.y, 4) != height:
			continue
		sites.append({"footprint": footprint, "access_area": area, "access": access,
			"origin": Vector3i(pivot.x, height, pivot.y), "prefab": prefab, "turns": turns, "direction": direction})
	sites.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da: int = a["access"].distance_squared_to(toward)
		var db: int = b["access"].distance_squared_to(toward)
		return da < db or (da == db and a["turns"] < b["turns"]))
	return sites


static func _arrival_facing(local: Vector3i) -> Vector3i:
	var facing := Vector3i(signi(local.x), 0, 0) if absi(local.x) > absi(local.z) else Vector3i(0, 0, signi(local.z))
	return Vector3i.FORWARD if facing == Vector3i.ZERO else facing


# Missing floor cells retain the verified natural footprint. Explicit air
# below the arrival path or any authored obstacle at standing height does not.
static func _arrival_exit_clear(prefab: Dictionary, arrival: Vector3i, direction: Vector3i, trigger_refs: Array[String]) -> bool:
	var size := Prefab.coordinate(prefab["size"])
	var cells: Dictionary = {}
	for cell in prefab["cells"]:
		cells[Prefab.coordinate(cell["position"])] = cell["voxel"]
	var point := arrival
	while point.x >= 0 and point.x < size.x and point.z >= 0 and point.z < size.z:
		var floor_reference: String = cells.get(point - Vector3i.UP, "")
		if floor_reference == Prefab.AIR or floor_reference in trigger_refs:
			return false
		for y in range(CLEARANCE):
			if cells.get(point + Vector3i.UP * y, Prefab.AIR) != Prefab.AIR:
				return false
		point += direction
	return true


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
	var turns: int = site.get("turns", 0)
	var arrival := origin + Prefab.rotate(Prefab.coordinate(prefab["markers"]["arrival"]) - anchor, turns)
	var trigger_cells: Array[Vector3i] = []
	for cell: Dictionary in Prefab.placement(prefab, origin, turns):
		if cell["voxel"] in trigger_refs:
			trigger_cells.append(Prefab.coordinate(cell["position"]))
	return {"id": id, "destination": destination, "origin": origin, "footprint": site["footprint"],
		"trigger_cells": trigger_cells, "prefab": prefab, "turns": turns,
		"access": site["access"], "access_area": site["access_area"], "direction": site["direction"],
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
		var turns: int = portal.get("turns", 0)
		# Interiors occupy verified void. Clearing a full bounding box there
		# would erase an adjacent room inside the notch of an L.
		if not portal.get("in_void", false):
			for y in range(anchor.y, size.y):
				for z in range(size.z):
					for x in range(size.x):
						_set_cell(result, origin + Prefab.rotate(Vector3i(x, y, z) - anchor, turns), 0)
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
