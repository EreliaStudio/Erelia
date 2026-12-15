extends RefCounted

const Passage = preload("res://shared/voxel/dungeon_passage.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const Dungeon = preload("res://shared/voxel/dungeon_layout.gd")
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
	if not error.is_empty():
		return error
	return finish(terrain, config)


# Reserve the actual paired airports before portals are evaluated. The
# remaining sites must respect the selected portal approach corridors.
func prepare(root: String, terrain: RefCounted, config: Dictionary, exclusions: Array[Rect2i]) -> String:
	_size = terrain.dimensions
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
	for i in range(int(config.get("camps", 0))):
		var site := _place("camp-%d" % i, i % _centers.size(), 8)
		if not site.is_empty():
			# The last column of each west module is the open aisle.
			site["marker"] = Vector3(site["origin"]) + Vector3(-0.5, 0, -1.5)
			var error := _composer.camp(site["origin"], _seed + site["id"])
			if not error.is_empty():
				return error
	var definitions: Array = config.get("minor_dungeons", []).duplicate()
	if not config.get("grand_dungeon", "").is_empty():
		definitions.append(config["grand_dungeon"])
	var entrances: Array[Dictionary] = []
	for i in range(definitions.size()):
		var id := "dungeon-%d" % i if i < config["minor_dungeons"].size() else "grand"
		var site := _place(id, (i + 1) % _centers.size(), 7)
		if site.is_empty() and id == "grand":
			return "No viable Grand Dungeon entrance."
		if not site.is_empty():
			entrances.append({"site": site, "definition": definitions[i]})
	for entry in entrances:
		var error := _dungeon(entry["site"], entry["definition"])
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
		var a := _place(pair + "-a", closest, 7, i)
		if not a.is_empty():
			_reserve_airport_access(a)
		var b := _place(pair + "-b", i, 7, closest)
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
	for placement in _composer.placements:
		if not placement.get("dungeon_interior", false):
			surface_placements.append(placement)
	surface_patches = patches.duplicate(true)
	var surface_cells := Portal.patches(surface_placements, {}, codes)
	for coordinate in surface_cells:
		if not surface_patches.has(coordinate):
			surface_patches[coordinate] = {}
		surface_patches[coordinate].merge(surface_cells[coordinate], true)
	var cells := Portal.patches(_composer.placements, {}, codes)
	for coordinate in cells:
		if not patches.has(coordinate):
			patches[coordinate] = {}
		patches[coordinate].merge(cells[coordinate], true)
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


func _place(id: String, index: int, width: int, toward: int = -1) -> Dictionary:
	var random := RandomNumberGenerator.new()
	random.seed = (_seed + ":" + id).hash()
	for attempt in range(4096 if toward >= 0 or id == "grand" else 512):
		var angle := random.randf_range(-PI, PI)
		var radius := random.randf_range(0.18, 1.0) if _spacing > 3 else random.randf_range(0.35, 0.81)
		if toward >= 0:
			angle = (_centers[toward] - _centers[index]).angle() + angle * minf(1.0, 0.12 + attempt * 0.01)
			radius = random.randf_range(0.70, 0.85)
		var p := Vector2i(_centers[index] + Vector2.from_angle(angle) * radius * _radii[index])
		var area := Rect2i(p - Vector2i.ONE * (width / 2), Vector2i.ONE * width)
		if not Rect2i(0, 0, _size.x, _size.z).encloses(area.grow(3)) or Portal._intersects(area.grow(_spacing if toward < 0 else 3), reserved):
			continue
		if _intersects_approach(area.grow(3)):
			continue
		var h := int(_base.call(p.x, p.y)["height"])
		var access_radius := 2 if toward >= 0 else 1
		var access := Vector2i(p.x, area.position.y - access_radius - 1)
		if h < 2 or h + 6 >= _size.y or not _supported(area, h, _base, access, access_radius, index) or not _supported(area, h, _sample, access, access_radius, index):
			continue
		for z in range(area.position.y, area.end.y):
			for x in range(area.position.x, area.end.x):
				var natural := int(_sample.call(x, z)["height"])
				_pads[Vector2i(x, z)] = {"height": h, "base": mini(natural, h) - 1, "natural": natural, "orientation": -1}
		reserved.append(area)
		var site := {"id": id, "event": id, "origin": Vector3i(p.x, h, p.y), "footprint": area,
			"marker": Vector3(p.x + 0.5, h, p.y - 1.5), "access": access}
		sites.append(site)
		return site
	issues.append("No supported site for " + id)
	return {}


func _intersects_approach(area: Rect2i) -> bool:
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			if _approaches.has(Vector2i(x, z)):
				return true
	return false


func _supported(area: Rect2i, h: int, sample: Callable, access: Vector2i, radius: int, index: int) -> bool:
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var c: Dictionary = sample.call(x, z)
			if island(Vector2i(x, z)) != index or int(c["height"]) <= int(c["bottom"]) or int(c["bottom"]) >= h or absi(int(c["height"]) - h) > 3:
				return false
	var pad := Rect2i(access - Vector2i.ONE * radius, Vector2i.ONE * (radius * 2 + 1))
	if not Rect2i(0, 0, _size.x, _size.z).encloses(pad) or Portal._intersects(pad, reserved):
		return false
	for z in range(pad.position.y, pad.end.y):
		for x in range(pad.position.x, pad.end.x):
			var column: Dictionary = sample.call(x, z)
			if island(Vector2i(x, z)) != index or int(column["height"]) != h or int(column["bottom"]) >= h or column.has("transition") or column.get("passage", false):
				return false
	return true


func _dungeon(site: Dictionary, reference: String) -> String:
	var kit := _composer.dungeon(reference)
	if kit.has("error"):
		return kit.error
	var gate := _composer.asset("prefabs/dungeon-gate.json")
	if gate.is_empty() or not Portal.validate_prefab(gate).is_empty():
		return "Invalid dungeon gate."
	var plan := Dungeon.new().plan(kit, _seed + site.id)
	if plan.has("error"):
		return plan.error
	var bounds: Rect2i = plan.bounds
	var area := _void_site(plan)
	if not area.has_area() and mini(_size.x, _size.z) <= 256:
		for attempt in range(8):
			var alternative := Dungeon.new().plan(kit, _seed + site.id + ":" + str(attempt))
			if alternative.has("error"):
				continue
			area = _void_site(alternative)
			if area.has_area():
				plan = alternative
				bounds = plan.bounds
				break
	if not area.has_area():
		return "No isolated dungeon space for " + str(site.id)
	reserved.append(area)
	var offset := area.position + Vector2i.ONE * Room.HALF - bounds.position * Room.SIDE
	var start := Vector3i(offset.x, _size.y / 2, offset.y)
	var outside: Vector3i = site.origin
	var arrival := Prefab.coordinate(gate.markers.arrival) - Prefab.coordinate(gate.anchor)
	# The island approach points north. The first corridor runs east.
	var inside := Vector3(start + Prefab.rotate(arrival, 3)) + Vector3(0.5, 0, 0.5)
	var returning := Vector3(outside + arrival) + Vector3(0.5, 0, 0.5)
	_gate(site.id + "-in", gate, outside, 0, inside)
	var interior_start := _composer.placements.size()
	_gate(site.id + "-out", gate, start, 3, returning)
	site["interior"] = area
	site["gate"] = start
	site["floors"] = kit.floors
	var error := _interior(site, plan, start)
	for index in range(interior_start, _composer.placements.size()):
		_composer.placements[index]["dungeon_interior"] = true
	return error


func _interior(site: Dictionary, plan: Dictionary, start: Vector3i) -> String:
	site["rooms"] = plan.rooms.size()
	site["connections"] = plan.graph
	site["chambers"] = []
	site["passages"] = []
	site["drops"] = []
	for entry in plan.rooms:
		var center := start + Vector3i(entry.origin.x, entry.level, entry.origin.y) * Room.SIDE
		if center.y - 1 < 0 or center.y - 1 + Room.SIDE > _size.y:
			return "Room exceeds world height."
		for tile: Vector2i in entry.room.footprint:
			var delta := Room.rotate(tile, entry.turns)
			var origin := center + Vector3i(delta.x, 0, delta.y) * Room.SIDE
			var unit := Room.fit(entry.room, tile, entry.used, entry.get("openings", {}).has(tile))
			_composer.placements.append({"origin": origin, "prefab": unit, "turns": entry.turns, "in_void": true})
		site.chambers.append({"center": center, "prefab": entry.room.id, "turns": entry.turns,
			"doors": entry.used.size(), "units": entry.room.footprint.size(), "floor": entry.level,
			"access": center + Vector3i.RIGHT * 2 if entry.get("openings", {}).has(Vector2i.ZERO) else center})
	site["first_room"] = site.chambers.front().center
	site["objective"] = Vector3(site.chambers.back().center) + Vector3(0.5, 0, 0.5)
	for link in plan.edges:
		var direction: Vector2i = link.direction
		var point := start + Vector3i(link.at.x, link.level, link.at.y) * Room.SIDE
		var step := Vector3i(direction.x, 0, direction.y) * Room.SIDE
		site.passages.append({"at": point, "direction": direction, "from": link.from, "to": link.to, "rise": link.rise})
		var forward := Vector3i(direction.x, 0, direction.y)
		var first := Passage.tile([-forward, forward], 3 if link.rise else 0)
		_composer.placements.append({"origin": point + step, "prefab": first, "in_void": true})
		if link.rise:
			_composer.placements.append({"origin": point + step * 2 + Vector3i.UP * 3,
				"prefab": Passage.tile([-forward, forward], 4), "in_void": true})
	for drop in plan.drops:
		var top: Vector3i = start + drop.top * Room.SIDE
		var bottom: Vector3i = start + drop.bottom * Room.SIDE
		var ports: Array[Vector3i] = [Vector3i.UP]
		for exit in drop.exits:
			ports.append(Vector3i(-exit.direction.x, 0, -exit.direction.y))
		site.drops.append({"from": drop.from, "targets": drop.targets, "top": top, "bottom": bottom, "ports": ports})
		for y in range(bottom.y + Room.SIDE, top.y, Room.SIDE):
			_composer.placements.append({"origin": Vector3i(top.x, y, top.z),
				"prefab": Passage.tile([Vector3i.UP, Vector3i.DOWN]), "in_void": true})
		if not drop.exits.is_empty():
			_composer.placements.append({"origin": bottom, "prefab": Passage.tile(ports), "in_void": true})
	return ""


func _gate(id: String, gate: Dictionary, origin: Vector3i, turns: int, arrival: Vector3) -> void:
	_composer.placements.append({"origin": origin, "prefab": gate, "turns": turns})
	var cells: Array[Vector3i] = []
	for cell in Prefab.placement(gate, origin, turns):
		if cell.voxel == Portal.PORTAL_VOXEL:
			cells.append(Prefab.coordinate(cell.position))
	links.append({"id": id, "cells": cells, "arrival": arrival, "facing": Vector3.RIGHT if turns == 0 else Vector3.FORWARD})


func _void_site(plan: Dictionary) -> Rect2i:
	# Test only the units actually occupied. Small previews can fit an
	# irregular dungeon around a coastline even when its bounds touch land.
	var size: Vector2i = plan.bounds.size * Room.SIDE
	var gap := clampi(mini(_size.x, _size.z) / 24, 2, 192)
	var compact := mini(_size.x, _size.z) <= 256
	var checked: Dictionary = {}
	for row in range(1, mini(_size.z / 2, 256), 4 if compact else 10):
		for z in [row, _size.z - row - size.y]:
			for x in range(1, _size.x - size.x, 3 if compact else 8):
				var area := Rect2i(Vector2i(x, z), size)
				if not Rect2i(0, 0, _size.x, _size.z).encloses(area.grow(1)):
					continue
				if Portal._intersects(area.grow(gap), reserved):
					continue
				var clear := true
				for tile: Vector2i in plan.footprint:
					var corner: Vector2i = area.position + (tile - plan.bounds.position) * Room.SIDE
					if not _empty_tile(corner, checked):
						clear = false
						break
				if clear:
					return area
	return Rect2i()


func _empty_tile(corner: Vector2i, checked: Dictionary) -> bool:
	for x in range(corner.x - 1, corner.x + Room.SIDE + 1):
		for z in range(corner.y - 1, corner.y + Room.SIDE + 1):
			var p := Vector2i(x, z)
			if not checked.has(p):
				checked[p] = _base.call(x, z)["height"] == 0
			if not checked[p]:
				return false
	return true
