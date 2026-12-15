extends RefCounted

const Dungeon = preload("res://shared/voxel/dungeon_layout.gd")
const Composer = preload("res://shared/voxel/site_composer.gd")
const Portal = preload("res://shared/voxel/portal_layout.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Overlay = preload("res://shared/voxel/road_overlay.gd")

var sites: Array[Dictionary] = []
var links: Array[Dictionary] = []
var airport_patches: Dictionary = {}
var patches: Dictionary = {}
var issues: Array[String] = []
var reserved: Array[Rect2i] = []
var _sample: Callable
var _base: Callable
var _centers: Array[Vector2] = []
var _radii: Array[Vector2] = []
var _size: Vector3i
var _spacing := 3
var _pads: Dictionary = {}
var _composer: Composer
var _seed: String


func configure(root: String, terrain: RefCounted, config: Dictionary, exclusions: Array[Rect2i]) -> String:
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
		reserved.append(portal["footprint"])
	if _centers.is_empty():
		_centers.append(Vector2(_size.x, _size.z) / 2.0)
		_radii.append(_centers[0])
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
	var airport_error := _airports(terrain.codes)
	if not airport_error.is_empty():
		return airport_error
	for entry in entrances:
		var error := _dungeon(entry["site"], entry["definition"])
		if not error.is_empty():
			return error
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
		var b := _place(pair + "-b", i, 7, closest)
		if a.is_empty() or b.is_empty():
			issues.append("No supported airport pair for " + pair)
			return issues.back()
		var pair_assets: Array[Dictionary] = []
		for end in [a, b]:
			end["event"] = pair
			end["arrival"] = (a if end == b else b)["marker"]
			pair_assets.append({"origin": end["origin"], "prefab": airport})
		airport_patches[pair] = Portal.patches(pair_assets, {}, codes)
	return ""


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
	var cells := Portal.patches(_composer.placements, {}, codes)
	for coordinate in cells:
		if not patches.has(coordinate):
			patches[coordinate] = {}
		patches[coordinate].merge(cells[coordinate], true)
	_sample = Callable()
	_base = Callable()
	_composer = null
	_pads.clear()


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
		var h := int(_base.call(p.x, p.y)["height"])
		if h < 2 or h + 6 >= _size.y or not _supported(area, h, _base) or not _supported(area, h, _sample):
			continue
		for z in range(area.position.y, area.end.y):
			for x in range(area.position.x, area.end.x):
				var natural := int(_sample.call(x, z)["height"])
				_pads[Vector2i(x, z)] = {"height": h, "base": mini(natural, h) - 1, "natural": natural, "orientation": -1}
		reserved.append(area)
		var site := {"id": id, "event": id, "origin": Vector3i(p.x, h, p.y), "footprint": area,
			"marker": Vector3(p.x + 0.5, h, p.y - 1.5), "access": Vector2i(p.x, area.position.y - 2)}
		sites.append(site)
		return site
	issues.append("No supported site for " + id)
	return {}


func _supported(area: Rect2i, h: int, sample: Callable) -> bool:
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var c: Dictionary = sample.call(x, z)
			if int(c["height"]) <= int(c["bottom"]) or int(c["bottom"]) >= h or absi(int(c["height"]) - h) > 3:
				return false
	var access := area.get_center() + Vector2i.UP * (area.size.y / 2 + 2)
	for z in range(-1, 2):
		for x in range(-1, 2):
			if int(sample.call(access.x + x, access.y + z)["height"]) != h:
				return false
	return true


func _dungeon(site: Dictionary, reference: String) -> String:
	var definition := _composer.dungeon(reference, _seed + site["id"])
	if definition.has("error"):
		return definition["error"]
	var rooms: Array = definition["rooms"]
	var gate := _composer.asset("prefabs/dungeon-gate.json")
	if gate.is_empty() or not Portal.validate_prefab(gate).is_empty():
		return "Invalid dungeon gate."
	var layout := Dungeon.plan(rooms.size(), _seed + site["id"])
	var bounds: Rect2i = layout["bounds"]
	var area := _void_site((bounds.size - Vector2i.ONE) * Dungeon.STEP + Vector2i(7, 7))
	if not area.has_area():
		return "No isolated dungeon space for " + str(site["id"])
	reserved.append(area)
	var origin_xz := area.position + Vector2i(3, 3) - bounds.position * Dungeon.STEP
	var first := Vector3i(origin_xz.x, _size.y / 2, origin_xz.y)
	var start := first + Vector3i.LEFT * Dungeon.STEP
	var outside: Vector3i = site["origin"]
	# The outside gate faces its northern approach. The return gate must
	# face east, directly into the first room's connecting corridor.
	var return_gate := _rotate_gate(gate, 3)
	var outside_arrival := _gate_arrival(gate, outside)
	var inside_arrival := _gate_arrival(return_gate, start)
	for origin: Vector3i in [outside, start]:
		var selected: Dictionary = gate if origin == outside else return_gate
		_composer.placements.append({"origin": origin, "prefab": selected})
		var cells: Array[Vector3i] = []
		for cell in Prefab.placement(selected, origin, 0):
			if cell["voxel"] == Portal.PORTAL_VOXEL:
				cells.append(Prefab.coordinate(cell["position"]))
		links.append({"id": site["id"] + ("-in" if origin == outside else "-out"), "cells": cells,
			"arrival": inside_arrival if origin == outside else outside_arrival})
	var graph: Dictionary = layout["graph"]
	var index := 0
	site["interior"] = area
	site["rooms"] = graph.size()
	site["first_room"] = first
	site["connections"] = graph
	for point: Vector2i in graph:
		var center := first + Vector3i(point.x, 0, point.y) * Dungeon.STEP
		var room: Dictionary
		if point == layout["last"]:
			room = rooms.back()
			site["objective"] = Vector3(center) + Vector3(0.5, 0, 0.5)
		else:
			room = rooms[index]
			index += 1
		_composer.placements.append({"origin": center, "prefab": Dungeon.fit_doors(room, point, graph[point])})
		for side: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN]:
			if point + side in graph[point]:
				_composer.placements.append({"origin": center + Vector3i(side.x, 0, side.y) * 5, "prefab": Dungeon.corridor(side)})
	_composer.placements.append({"origin": start + Vector3i.RIGHT * 5, "prefab": Dungeon.corridor(Vector2i.RIGHT)})
	return ""


# Dungeon gates have a square footprint and a centered horizontal anchor.
# Rotate a private copy so stamping and trigger registration share geometry.
static func _rotate_gate(gate: Dictionary, turns: int) -> Dictionary:
	var result := gate.duplicate(true)
	var anchor := Prefab.coordinate(gate["anchor"])
	result["cells"] = Prefab.placement(gate, anchor, turns)
	for id in gate["markers"]:
		var offset := Prefab.coordinate(gate["markers"][id]) - anchor
		result["markers"][id] = Prefab.components(anchor + Prefab.rotate(offset, turns))
	return result


static func _gate_arrival(gate: Dictionary, origin: Vector3i) -> Vector3:
	var offset := Prefab.coordinate(gate["markers"]["arrival"]) - Prefab.coordinate(gate["anchor"])
	return Vector3(origin + offset) + Vector3(0.5, 0, 0.5)


func _void_site(size: Vector2i) -> Rect2i:
	# Separate interiors beyond the streamed radius on large maps.
	var gap := clampi(mini(_size.x, _size.z) / 24, 2, 192)
	for row in range(1, mini(_size.z / 2, 256), 10):
		for z in [row, _size.z - row - size.y]:
			for x in range(2, _size.x - size.x, 8):
				var area := Rect2i(Vector2i(x, z), size)
				if not Rect2i(0, 0, _size.x, _size.z).encloses(area.grow(1)):
					continue
				if Portal._intersects(area.grow(gap), reserved):
					continue
				var clear := true
				for u in range(x - 1, area.end.x + 1):
					for v in range(z - 1, area.end.y + 1):
						if _base.call(u, v)["height"] != 0:
							clear = false
							break
					if not clear:
						break
				if clear:
					return area
	return Rect2i()
