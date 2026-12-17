extends RefCounted

const Decoration = preload("res://shared/voxel/dungeon_decoration.gd")
const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")
const Passage = preload("res://shared/voxel/dungeon_passage.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const Dungeon = preload("res://shared/voxel/dungeon_layout.gd")
const Allocation = preload("res://shared/voxel/dungeon_allocation.gd")
const Search = preload("res://shared/voxel/site_search.gd")
const MAX_FOUNDATION_DELTA := 12
const SURFACE_BUDGET := 65536
const Composer = preload("res://shared/voxel/site_composer.gd")
const Portal = preload("res://shared/voxel/portal_layout.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Overlay = preload("res://shared/voxel/road_overlay.gd")

var sites: Array[Dictionary] = []
var links: Array[Dictionary] = []
var airport_patches: Dictionary = {}
var patches: Dictionary = {}
# Surface-only edits for the island archive; live chunks retain all edits.
var surface_patches: Dictionary = {}
var issues: Array[String] = []
var reserved: Array[Rect2i] = []
var interior_extent := Vector2i.ZERO
var _interior_edge := 0
var _sample: Callable
var _base: Callable
var _centers: Array[Vector2] = []
var _radii: Array[Vector2] = []
var _size: Vector3i
var _spacing := 3
var _pads: Dictionary = {}
var _approaches: Dictionary = {}
var _composer: Composer
var _seed: String


func configure(root: String, terrain: RefCounted, config: Dictionary, exclusions: Array[Rect2i]) -> String:
	var error := prepare(root, terrain, config, exclusions)
	if error.is_empty():
		error = finish(terrain, config)
	release_inputs()
	return error


# Reserve the actual paired airports before portals are evaluated. The
# remaining sites must respect the selected portal approach corridors.
func prepare(root: String, terrain: RefCounted, config: Dictionary, exclusions: Array[Rect2i]) -> String:
	_size = terrain.dimensions
	_interior_edge = _size.x
	interior_extent = Vector2i.ZERO
	if config.get("islands", {}).get("outline", "") == "coastal":
		_spacing = maxi(3, mini(_size.x, _size.z) / 16)
	_seed = terrain.seed
	_composer = Composer.new(root)
	_base = terrain.column_sampler(false)
	_sample = terrain.column_sampler()
	_centers = terrain.layout.centers.duplicate()
	_radii = terrain.layout.radii.duplicate()
	reserved = exclusions.duplicate()
	for portal in terrain.portals:
		reserved.append(portal.get("access_area", portal["footprint"]))
	if _centers.is_empty():
		_centers.append(Vector2(_size.x, _size.z) / 2.0)
		_radii.append(_centers[0])
	var error := _airports(terrain.codes)
	if not error.is_empty():
		return error
	return ""


func finish(terrain: RefCounted, config: Dictionary) -> String:
	var airport_count := sites.size()
	_approaches = terrain.portal_approach_columns
	for portal in terrain.portals:
		var area: Rect2i = portal.get("access_area", portal["footprint"])
		if not reserved.has(area):
			reserved.append(area)
	var count := int(config.get("camps", 0))
	var camp_kit: Dictionary = {}
	if count > 0:
		camp_kit = _composer.camp_kit(config.get("camp_definition", Composer.Camp.DEFAULT))
		if camp_kit.has("error"):
			return camp_kit.error
	for i in range(count):
		var site := _place("camp-%d" % i, i % _centers.size(), camp_kit.area, camp_kit.height)
		if site.is_empty():
			return issues.back()
		# The last column of each west module is the open aisle.
		site["marker"] = Vector3(site["origin"]) + Vector3(-0.5, 0, 0.5)
		var error := _composer.camp(site["origin"], _seed + site["id"], camp_kit)
		if not error.is_empty():
			return error
	var definitions: Array = config.get("minor_dungeons", []).duplicate()
	if not config.get("grand_dungeon", "").is_empty():
		definitions.append(config["grand_dungeon"])
	var entrances: Array[Dictionary] = []
	var gate := _composer.asset("prefabs/dungeon-gate.json") if not definitions.is_empty() else {}
	if not definitions.is_empty() and (gate.is_empty() or not Portal.validate_prefab(gate).is_empty() or Prefab.coordinate(gate.size) != Vector3i.ONE * Room.SIDE or Prefab.coordinate(gate.anchor) != Vector3i(3, 1, 3)):
		return "Dungeon gate must fit the authored seven-voxel unit and have a valid arrival."
	# Reserve the most constrained parcel first, but preserve dungeon order
	# for event replay, interior allocation and the portal table.
	var order := range(definitions.size())
	if not config.get("grand_dungeon", "").is_empty():
		order.push_front(order.pop_back())
	for i: int in order:
		var grand: bool = i == config["minor_dungeons"].size()
		var id := "grand" if grand else "dungeon-%d" % i
		var reference := "prefabs/dungeon-castle.json" if grand else "prefabs/dungeon-fort.json"
		var building := _composer.asset(reference)
		if not Composer.valid_entrance(building, Composer.CASTLE_SIDE if grand else Composer.FORT_SIDE):
			return "Invalid dungeon entrance or obstructed courtyard: " + reference
		var footprint := Portal._footprint(building, Vector2i.ZERO, 0)
		var height := Prefab.coordinate(building.size).y
		var site: Dictionary = {}
		if terrain.layout.entrance_terraces.has(id):
			var terrace: Rect2i = terrain.layout.entrance_terraces[id]
			reserved.erase(terrace.grow(3))
			site = _candidate(id, island(terrace.get_center()), footprint, height, -1, terrace.get_center())
		if site.is_empty():
			site = _place(id, (i + 1) % _centers.size(), footprint, height)
		if site.is_empty():
			return issues.back()
		site["prefab"] = reference
		entrances.append({"site": sites.pop_back(), "definition": definitions[i], "building": building, "index": i})
	entrances.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.index < b.index)
	for entry in entrances:
		sites.append(entry.site)
		var error := _dungeon(entry["site"], entry["definition"], entry["building"])
		if not error.is_empty():
			return error
	# Keep the existing camp/dungeon/airport iteration order for event replay.
	for i in range(airport_count):
		sites.append(sites.pop_front())
	_compile(terrain.codes)
	return ""


func _airports(codes: Dictionary) -> String:
	for i in range(1, _centers.size()):
		var closest := 0
		for j in range(1, i):
			if _centers[i].distance_squared_to(_centers[j]) < _centers[i].distance_squared_to(_centers[closest]):
				closest = j
		var airport := _composer.asset("prefabs/airfield.json")
		if airport.is_empty():
			return "Missing airport prefab."
		var pair := "air-%d" % i
		var footprint := Portal._footprint(airport, Vector2i.ZERO, 0)
		var height := Prefab.coordinate(airport.size).y
		var a := _place(pair + "-a", closest, footprint, height, i)
		if not a.is_empty():
			_reserve_airport_access(a)
		var b := _place(pair + "-b", i, footprint, height, closest)
		if a.is_empty() or b.is_empty():
			issues.append("No supported airport pair for " + pair)
			return issues.back()
		_reserve_airport_access(b)
		var pair_assets: Array[Dictionary] = []
		for end in [a, b]:
			end["event"] = pair
			end["arrival"] = (a if end == b else b)["marker"]
			pair_assets.append({"origin": end["origin"], "prefab": airport})
		airport_patches[pair] = Portal.patches(pair_assets, {}, codes)
	return ""


func _reserve_airport_access(site: Dictionary) -> void:
	var access: Vector2i = site["access"]
	reserved.append(Rect2i(access - Vector2i.ONE * 2, Vector2i.ONE * 5))


func apply_airports(overlay: RefCounted, events: Dictionary) -> void:
	for pair in airport_patches:
		if not events.has(pair):
			continue
		var airport: Dictionary = airport_patches[pair]
		for coordinate in airport:
			if not overlay.patches.has(coordinate):
				overlay.patches[coordinate] = {"columns": {}, "cells": {}}
			overlay.patches[coordinate]["cells"].merge(airport[coordinate])


func _compile(codes: Dictionary) -> void:
	if not _pads.is_empty():
		patches = Overlay.compile(_pads, codes, "voxels/stone-block.json")
	var surface_placements: Array[Dictionary] = []
	var interiors: Array[Dictionary] = []
	for placement in _composer.placements:
		if placement.get("dungeon_interior", false):
			interiors.append(placement)
		else:
			surface_placements.append(placement)
	surface_patches = patches
	var surface_cells := Portal.patches(surface_placements, {}, codes)
	for coordinate in surface_cells:
		if not surface_patches.has(coordinate):
			surface_patches[coordinate] = {}
		surface_patches[coordinate].merge(surface_cells[coordinate], true)
	# Interior allocations occupy disjoint chunks beyond the overworld.
	# Share the compiled exterior edits instead of stamping large courtyards twice.
	patches = surface_patches.duplicate()
	patches.merge(Portal.patches(interiors, {}, codes))
	release_inputs()


# Also release callbacks on failed assembly: flat/biome samplers capture
# the parent terrain, which owns this object.
func release_inputs() -> void:
	_sample = Callable()
	_base = Callable()
	_composer = null
	_pads.clear()
	_approaches = {}


func island(point: Vector2i) -> int:
	var result := 0
	for i in range(1, _centers.size()):
		if _centers[i].distance_squared_to(point) < _centers[result].distance_squared_to(point):
			result = i
	return result


func _place(id: String, index: int, footprint: Rect2i, height: int, toward: int = -1) -> Dictionary:
	var random := RandomNumberGenerator.new()
	random.seed = (_seed + ":" + id).hash()
	for attempt in range(4096 if toward >= 0 or id == "grand" else 512):
		var angle := random.randf_range(-PI, PI)
		var radius := random.randf_range(0.18, 1.0) if _spacing > 3 else random.randf_range(0.35, 0.81)
		if toward >= 0:
			angle = (_centers[toward] - _centers[index]).angle() + angle * minf(1.0, 0.12 + attempt * 0.01)
			radius = random.randf_range(0.70, 0.85)
		var p := Vector2i(_centers[index] + Vector2.from_angle(angle) * radius * _radii[index])
		var site := _candidate(id, index, footprint, height, toward, p)
		if not site.is_empty():
			return site
	# The seeded ring is a preference, not the available buildable surface.
	# Airports must stay on their assigned island; other sites can use a
	# different island if the preferred one has no valid footprint.
	var count := 1 if toward >= 0 else _centers.size()
	var bounds := Rect2i(Vector2i.ZERO, Vector2i(_size.x, _size.z))
	for offset in range(count):
		var candidate_island := (index + offset) % _centers.size()
		var extent := Vector2i(ceil(_radii[candidate_island].x * 1.36), ceil(_radii[candidate_island].y * 1.36))
		var domain := Rect2i(Vector2i(_centers[candidate_island]) - extent, extent * 2 + Vector2i.ONE).intersection(bounds)
		for p in Search.grid(domain, SURFACE_BUDGET / count):
			var site := _candidate(id, candidate_island, footprint, height, toward, p)
			if not site.is_empty():
				return site
	issues.append("No supported contiguous %d x %d footprint and clear approach for %s within the placement search budget." % [footprint.size.x, footprint.size.y, id])
	return {}


func _candidate(id: String, index: int, footprint: Rect2i, height: int, toward: int, p: Vector2i) -> Dictionary:
	var area := Rect2i(p + footprint.position, footprint.size)
	if not Rect2i(0, 0, _size.x, _size.z).encloses(area.grow(3)) or Portal._intersects(area.grow(_spacing if toward < 0 else 3), reserved):
		return {}
	if island(p) != index:
		return {}
	var access_radius := 2 if toward >= 0 else 1
	var access := Vector2i(p.x, area.position.y - access_radius - 1)
	var entrance := footprint.size.x >= Composer.FORT_SIDE
	var level_at := access if entrance else p
	var h := int(_base.call(level_at.x, level_at.y)["height"])
	if h < 2 or h + height - 1 > _size.y:
		return {}
	if entrance:
		# Reject cliff edges before examining every column of a large parcel.
		for corner in [area.position, area.end - Vector2i.ONE, Vector2i(area.position.x, area.end.y - 1), Vector2i(area.end.x - 1, area.position.y), p]:
			var column: Dictionary = _base.call(corner.x, corner.y)
			if int(column.height) <= int(column.bottom) or int(column.bottom) >= h or absi(int(column.height) - h) > MAX_FOUNDATION_DELTA:
				return {}
	if _intersects_approach(area.grow(3)) or not _supported(area, h, _base, access, access_radius, index) or not _supported(area, h, _sample, access, access_radius, index):
		return {}
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var natural := int(_sample.call(x, z)["height"])
			_pads[Vector2i(x, z)] = {"height": h, "base": mini(natural, h) - 1, "natural": natural, "orientation": -1}
	reserved.append(area)
	# Keep the approach clear even when a later site's spacing is smaller.
	if toward < 0:
		reserved.append(Rect2i(access - Vector2i.ONE * access_radius, Vector2i.ONE * (access_radius * 2 + 1)))
	var site := {"id": id, "event": id, "origin": Vector3i(p.x, h, p.y), "footprint": area,
		"marker": Vector3(p.x + 0.5, h, p.y - 1.5), "access": access}
	sites.append(site)
	return site


func _intersects_approach(area: Rect2i) -> bool:
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			if _approaches.has(Vector2i(x, z)):
				return true
	return false


func _supported(area: Rect2i, h: int, sample: Callable, access: Vector2i, radius: int, index: int) -> bool:
	var limit := MAX_FOUNDATION_DELTA if area.size.x >= Composer.FORT_SIDE else 3
	var pad := Rect2i(access - Vector2i.ONE * radius, Vector2i.ONE * (radius * 2 + 1))
	if not Rect2i(0, 0, _size.x, _size.z).encloses(pad) or Portal._intersects(pad, reserved):
		return false
	for z in range(pad.position.y, pad.end.y):
		for x in range(pad.position.x, pad.end.x):
			var column: Dictionary = sample.call(x, z)
			if island(Vector2i(x, z)) != index or int(column["height"]) != h or int(column["bottom"]) >= h or column.has("transition") or column.get("passage", false):
				return false
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var c: Dictionary = sample.call(x, z)
			if island(Vector2i(x, z)) != index or int(c["height"]) <= int(c["bottom"]) or int(c["bottom"]) >= h or absi(int(c["height"]) - h) > limit:
				return false
	return true


func _dungeon(site: Dictionary, reference: String, building: Dictionary) -> String:
	var kit := _composer.dungeon(reference)
	if kit.has("error"):
		return kit.error
	var gate := _composer.asset("prefabs/dungeon-gate.json")
	var plan: Dictionary = {}
	var selected: Dictionary = {}
	var failures: Array[String] = []
	# Try the original layout first, then deterministic alternatives in any
	# World size. Preserve the room count, authored pool and topology rules.
	for attempt in range(9):
		var suffix := "" if attempt == 0 else ":" + str(attempt - 1)
		var candidate := Dungeon.new().plan(kit, _seed + site.id + suffix)
		if candidate.has("error"):
			if not failures.has(candidate.error):
				failures.append(candidate.error)
			continue
		selected = Allocation.allocate(candidate, _size.y, _interior_edge)
		if selected.has("area"):
			plan = candidate
			break
		if not failures.has(selected.error):
			failures.append(selected.error)
	if plan.is_empty():
		return "Cannot allocate %s: %s" % [site.id, "; ".join(failures)]
	var area: Rect2i = selected.area
	var bounds: Rect2i = plan.bounds
	var lock: Rect2i = selected.reservation
	reserved.append(lock)
	_interior_edge = area.end.x
	interior_extent = interior_extent.max(lock.end)
	var offset := area.position + Vector2i.ONE * Room.HALF - bounds.position * Room.SIDE
	var start := Vector3i(offset.x, selected.height, offset.y)
	var outside: Vector3i = site.origin
	var arrival := Prefab.coordinate(gate.markers.arrival) - Prefab.coordinate(gate.anchor)
	# The island approach points north. The first corridor runs east.
	var inside := Vector3(start + Prefab.rotate(arrival, 3)) + Vector3(0.5, 0, 0.5)
	var courtyard := Prefab.coordinate(building.markers.arrival) - Prefab.coordinate(building.anchor)
	var returning := Vector3(outside + courtyard) + Vector3(0.5, 0, 0.5)
	site["marker"] = returning
	_gate(site.id + "-in", building, outside, 0, inside)
	var interior_start := _composer.placements.size()
	_gate(site.id + "-out", interior_gate(gate), start, 3, returning)
	site["interior"] = area
	site["interior_reservation"] = lock
	site["gate"] = start
	site["definition"] = reference
	var levels: Dictionary = {}
	for entry in plan.rooms:
		for cell: Vector3i in entry.room.occupied:
			levels[int(entry.level) + cell.y] = true
	site["floors"] = levels.size()
	var error := _interior(site, plan, start)
	site["modules"] = []
	for index in range(interior_start, _composer.placements.size()):
		var module: Dictionary = _composer.placements[index]
		module["dungeon_interior"] = true
		# Origins identify the exact 7-voxel modules for Studio's chunk
		# export without retaining duplicate prefab/voxel data.
		site.modules.append({"origin": module.origin, "size": Prefab.coordinate(module.prefab.size), "cutaway": not module.prefab.get("id", "").is_empty(), "flight": module.prefab.get("flight", {})})
	return error


func _interior(site: Dictionary, plan: Dictionary, start: Vector3i) -> String:
	site["rooms"] = plan.rooms.size()
	site["connections"] = plan.graph
	site["chambers"] = []
	site["passages"] = []
	site["drops"] = []
	site["internal_drops"] = []
	site["decorations"] = []
	site["decoration_rejected"] = 0
	for entry in plan.rooms:
		var center := start + Vector3i(entry.origin.x, entry.level, entry.origin.y) * Room.SIDE
		var unit_accesses: Array[Vector3i] = []
		for cell: Vector3i in entry.room.occupied:
			var origin := center + Prefab.rotate(cell, entry.turns) * Room.SIDE
			if origin.y - 1 < 0 or origin.y - 1 + Room.SIDE > _size.y:
				return "Room exceeds world height."
			var key: Variant = cell if entry.room.has("volume") else Vector2i(cell.x, cell.z)
			var world_cell := Vector3i(entry.origin.x, entry.level, entry.origin.y) + Prefab.rotate(cell, entry.turns)
			var receiving := false
			for drop in plan.drops:
				if drop.bottom == world_cell:
					receiving = true
					break
			var internal_drop: bool = entry.room.get("volume", {}).has(cell + Vector3i.DOWN)
			var unit_access := origin
			if internal_drop or entry.get("openings", {}).has(key):
				unit_access += Vector3i.RIGHT * 2
			unit_accesses.append(unit_access)
			if internal_drop:
				var bottom := origin - Vector3i.UP * Room.SIDE
				var below := cell + Vector3i.DOWN
				while entry.room.volume.has(below + Vector3i.DOWN):
					below += Vector3i.DOWN
					bottom -= Vector3i.UP * Room.SIDE
				site.internal_drops.append({"top": origin, "bottom": bottom})
			var tile_seed := str(plan.get("seed", "")) + ":room:" + str(world_cell)
			var profile := Octotile.choose(plan.get("octotiles", {}), "room", tile_seed)
			var unit := Room.fit_cell(entry.room, cell, entry.used, entry.get("openings", {}).has(key), receiving, profile, tile_seed)
			var profiles: Dictionary = plan.get("decoration", {})
			var decoration: Dictionary = profiles.get(entry.get("slot", ""), profiles.get(entry.room.id, profiles.get(entry.room.get("category", ""), profiles.get("default", {}))))
			var protected: bool = internal_drop or receiving or entry.get("openings", {}).has(key) or entry.room.get("volume", {}).has(cell + Vector3i.UP)
			var authored: Dictionary = entry.room.get("tiles", {}).get(cell, entry.room.asset)
			var decorated := Decoration.apply(unit, decoration, tile_seed, protected, authored)
			site.decoration_rejected += decorated.rejected
			for item in decorated.placed:
				site.decorations.append({"prefab": item.prefab, "at": origin + Prefab.rotate(item.at - Vector3i(3, 1, 3), entry.turns), "turns": posmod(item.turns + entry.turns, 4)})
			_composer.placements.append({"origin": origin, "prefab": decorated.prefab, "turns": entry.turns, "in_void": true})
		var access := center
		var origin_key: Variant = Vector3i.ZERO if entry.room.has("volume") else Vector2i.ZERO
		if entry.get("openings", {}).has(origin_key) or entry.room.get("volume", {}).has(Vector3i.DOWN):
			access += Vector3i.RIGHT * 2
		site.chambers.append({"center": center, "prefab": entry.room.id, "turns": entry.turns,
			"doors": entry.used.size(), "units": entry.room.occupied.size(), "floor": entry.level, "access": access, "slot": entry.get("slot", ""), "composite": entry.room.get("composite_selection", {}), "unit_accesses": unit_accesses})

	site["first_room"] = site.chambers.front().center
	site["objective"] = Vector3(site.chambers.back().access) + Vector3(0.5, 0, 0.5)
	var flat_passages: Dictionary = {}
	for link in plan.edges:
		var direction: Vector2i = link.direction
		var point := start + Vector3i(link.at.x, link.level, link.at.y) * Room.SIDE
		var step := Vector3i(direction.x, 0, direction.y) * Room.SIDE
		site.passages.append({"at": point, "direction": direction, "from": link.from, "to": link.to, "rise": link.rise})
		var forward := Vector3i(direction.x, 0, direction.y)
		var prefix: Array = link.get("prefix", [])
		if link.get("corridor_source", false):
			var source: Vector2i = link.source
			var next: Vector2i = prefix.front() if not prefix.is_empty() else link.at + direction
			var branch: Vector2i = next - source
			var source_origin := start + Vector3i(source.x, link.level, source.y) * Room.SIDE
			if not flat_passages.has(source_origin):
				return "Corridor branch does not originate from a flat passage."
			_merge_ports(flat_passages, source_origin, [Vector3i(branch.x, 0, branch.y)])
		if not prefix.is_empty():
			var previous: Vector2i = link.source
			for i in range(prefix.size()):
				var tile: Vector2i = prefix[i]
				var next: Vector2i = prefix[i + 1] if i + 1 < prefix.size() else tile + direction
				var entry := previous - tile
				var departure := next - tile
				var ports: Array[Vector3i] = [Vector3i(entry.x, 0, entry.y), Vector3i(departure.x, 0, departure.y)]
				var origin := start + Vector3i(tile.x, link.level, tile.y) * Room.SIDE
				_merge_ports(flat_passages, origin, ports)
				previous = tile
			site.passages.back()["prefix"] = prefix.duplicate()
			site.passages.back()["source"] = start + Vector3i(link.source.x, link.level, link.source.y) * Room.SIDE
		if not link.rise:
			_merge_ports(flat_passages, point + step, [-forward, forward])
		else:
			var first := _passage_tile(plan, [-forward, forward], point + step, 3)
			_composer.placements.append({"origin": point + step, "prefab": first, "in_void": true})
			_composer.placements.append({"origin": point + step * 2 + Vector3i.UP * 3,
				"prefab": _passage_tile(plan, [-forward, forward], point + step * 2, 4), "in_void": true})
	site["junctions"] = []
	for origin: Vector3i in flat_passages:
		var ports: Array[Vector3i] = flat_passages[origin]
		if ports.size() > 2:
			site.junctions.append({"at": origin, "ports": ports.duplicate()})
		_composer.placements.append({"origin": origin, "prefab": _passage_tile(plan, ports, origin), "in_void": true})
	for drop in plan.drops:
		var top: Vector3i = start + drop.top * Room.SIDE
		var bottom: Vector3i = start + drop.bottom * Room.SIDE
		var ports: Array[Vector3i] = [Vector3i.UP]
		for exit in drop.exits:
			ports.append(Vector3i(-exit.direction.x, 0, -exit.direction.y))
		site.drops.append({"from": drop.from, "targets": drop.targets, "top": top, "bottom": bottom, "ports": ports})
		for y in range(bottom.y + Room.SIDE, top.y, Room.SIDE):
			_composer.placements.append({"origin": Vector3i(top.x, y, top.z),
				"prefab": _passage_tile(plan, [Vector3i.UP, Vector3i.DOWN], Vector3i(top.x, y, top.z)), "in_void": true})
		if not drop.exits.is_empty():
			_composer.placements.append({"origin": bottom, "prefab": _passage_tile(plan, ports, bottom), "in_void": true})
	return ""


static func _merge_ports(tiles: Dictionary, origin: Vector3i, additions: Array[Vector3i]) -> void:
	if not tiles.has(origin):
		var ports: Array[Vector3i] = []
		tiles[origin] = ports
	for port in additions:
		if port not in tiles[origin]:
			tiles[origin].append(port)


func _passage_tile(plan: Dictionary, ports: Array[Vector3i], origin: Vector3i, rise: int = 0) -> Dictionary:
	var tile_seed := str(plan.get("seed", "")) + ":corridor:" + str(origin)
	return Passage.tile(ports, rise, Octotile.choose(plan.get("octotiles", {}), "corridor", tile_seed), tile_seed)


func _gate(id: String, gate: Dictionary, origin: Vector3i, turns: int, arrival: Vector3) -> void:
	_composer.placements.append({"origin": origin, "prefab": gate, "turns": turns})
	var cells: Array[Vector3i] = []
	for cell in Prefab.placement(gate, origin, turns):
		if cell.voxel == Portal.PORTAL_VOXEL:
			cells.append(Prefab.coordinate(cell.position))
	links.append({"id": id, "cells": cells, "arrival": arrival, "facing": Vector3.RIGHT if turns == 0 else Vector3.FORWARD})


# The interior return portal is in empty space, not on solid terrain.
# Its authored north-facing aisle is the only opening; the other faces
# are sealed so a player cannot simply walk off the gate platform.
static func interior_gate(gate: Dictionary) -> Dictionary:
	var shell := Octotile.compose(Octotile.default_profile("room"), {Vector3i.FORWARD: "door"}, "interior-gate", true)
	var cells: Dictionary = {}
	for voxel in shell.cells:
		cells[Prefab.coordinate(voxel.position)] = voxel
	for voxel in gate.cells:
		if voxel.voxel != Prefab.AIR:
			cells[Prefab.coordinate(voxel.position)] = voxel
	var result := gate.duplicate(false)
	result.cells = cells.values()
	return result


# Studio can inspect the exact interior without constructing an overworld.
func preview_dungeon(root: String, kit: Dictionary, seed: String) -> Dictionary:
	var plan := Dungeon.new().plan(kit, seed)
	if plan.has("error"):
		return plan
	_size = Vector3i(1, 256, 1)
	var height := Allocation.elevation(plan, _size.y)
	if height < 0:
		return {"error": "Dungeon does not fit the preview height."}
	_composer = Composer.new(root)
	var site: Dictionary = {}
	var gate := _composer.asset("prefabs/dungeon-gate.json")
	if gate.is_empty():
		return {"error": "Missing dungeon gate."}
	var start := Vector3i(0, height, 0)
	_composer.placements.append({"origin": start, "prefab": interior_gate(gate), "turns": 3, "in_void": true})
	var error := _interior(site, plan, start)
	if not error.is_empty():
		return {"error": error}
	return {"site": site, "placements": _composer.placements, "plan": plan}
