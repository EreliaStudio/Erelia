extends RefCounted

const Roads = preload("res://shared/voxel/road_network.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const Streets = preload("res://applications/server/world/city_streets.gd")
const State = preload("res://applications/server/world/city_state.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const WorldDefinition = preload("res://applications/server/world/world_definition.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Voxel = preload("res://shared/voxel/definition.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")
const Generator = preload("res://shared/voxel/biome_generator.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")

const COLORS := [Color("#80ae67"), Color("#b1c47b"), Color("#73899c"), Color("#6a9366"), Color("#c2a678")]
const DIRECTIONS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]


const PREVIEW_HEIGHT := 256


static func preview_config(template: Dictionary, width_chunks: int, depth_chunks: int, relief: int = 120) -> Dictionary:
	var data := template.duplicate(true)
	data["size"] = [width_chunks * Chunk.SIDE, PREVIEW_HEIGHT, depth_chunks * Chunk.SIDE]
	if data["generator"] == "floating":
		data["islands"]["altitude"] = 100
		data["islands"]["depth"] = 64
		data["islands"]["relief"] = clampi(relief, 0, 128)
		data["islands"]["roughness"] = 0.30
	return data


# This scenario uses the actual game rules and never opens a server database.
static func compose(root: String, config: Dictionary, server_seed: String, levels: Dictionary, options: Dictionary = {}) -> Dictionary:
	var catalog := Chunk.catalog(root)
	if catalog.has("error"):
		return catalog
	# First-floor previews must use the server floor ID, even when the
	# selected generation template has a different ID.
	var floor_id: String = "world-1" if options.get("role", -1) == 0 else config["id"]
	var world := WorldDefinition.new(floor_id, config["name"], server_seed, config)
	var terrain := Terrain.new()
	var error := terrain.configure(root, config, world.seed, catalog)
	if not error.is_empty():
		return {"error": error}
	var excluded: Dictionary = {}
	for reference in terrain.prepared.get("prefabs", {}):
		var vegetation := is_vegetation(terrain.prepared["prefabs"][reference])
		if not bool(options.get("vegetation" if vegetation else "natural_prefabs", true)):
			excluded[reference] = true
	terrain.prepared["excluded_prefabs"] = excluded
	if options.has("portals") or options.has("roads"):
		error = _place_sites(root, config, options, terrain)
		if not error.is_empty():
			return {"error": error}
	var spawn := terrain.spawn()
	var overlay := Overlay.new()
	if not bool(options.get("city", true)):
		overlay.spawn = spawn
		overlay.elevation = int(spawn.y)
		return _assemble(options, terrain, overlay, State.initial(), catalog)
	var content := Definition.for_world(root, config)
	if content.has("error"):
		return content
	var bounds := Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z)
	var hall := Layout.hall_site(bounds, Vector2i(floori(spawn.x), floori(spawn.z)))
	if not hall.has_area():
		return {"error": "World is too small for a town."}
	var state := State.initial()
	var elevation := clampi(int(spawn.y), 4, terrain.dimensions.y - 1)
	var cost := Layout.parcel_cost(terrain, elevation)
	var order: Array = content["data"]["buildings"].keys()
	order.erase(Definition.HALL)
	order.push_front(Definition.HALL)
	for id in order:
		var level := int(levels.get(id, 0))
		if level == 0:
			continue
		var previous := Overlay.new()
		if id != Definition.HALL:
			previous.compose(terrain, content, state, bool(options.get("walls", true)), true)
			_assemble(options, terrain, previous, state, catalog)
			cost = Layout.parcel_cost(terrain, elevation, previous.road_footprint())
		var candidate := State.set_level(state, content["data"], hall, bounds, id, level, cost, Streets.TERRACED_GAP if terrain.floating else 4)
		if id != Definition.HALL and candidate.has("state"):
			candidate["state"]["road_history"] = previous.growth_history()
		if candidate.has("error"):
			return {"error": "%s: %s" % [id, candidate["error"]]}
		state = candidate["state"]
	overlay.compose(terrain, content, state, bool(options.get("walls", true)), true)
	return _assemble(options, terrain, overlay, state, catalog)


static func _place_sites(root: String, config: Dictionary, options: Dictionary, terrain: Terrain) -> String:
	var settings := config.duplicate(true)
	settings["camps"] = int(options.get("camps", config.get("camps", 0)))
	if options.has("dungeons"):
		var pool: Array = config["minor_dungeons"]
		settings["minor_dungeons"] = []
		for i in range(int(options["dungeons"])):
			settings["minor_dungeons"].append("dungeons/ruins.json" if pool.is_empty() else pool[i % pool.size()])
	var role := int(options.get("role", 1))
	var city := bool(options.get("city", true))
	var anchor: Dictionary = {}
	if city:
		var content := Definition.for_world(root, config)
		if content.has("error"):
			return str(content["error"])
		anchor = Overlay.new().initial_portal_anchor(terrain, content)
		if anchor.has("error"):
			return str(anchor["error"])
	return terrain.assemble(root, settings, "" if role == 0 else "previous", "" if role == 2 else "next", city, options.get("portals", true), anchor)


static func _assemble(options: Dictionary, terrain: Terrain, overlay: Overlay, state: Dictionary, catalog: Dictionary) -> Dictionary:
	var roads := Roads.new()
	if options.has("portals") or options.has("roads"):
		var events: Dictionary = {}
		if options.get("completed", false):
			for site in terrain.exterior.sites:
				events[site["event"]] = true
		if options.get("roads", true):
			roads.build(terrain, overlay, events, options.get("portal", "Closed") == "Open")
		else:
			terrain.exterior.apply_airports(overlay, events)
	overlay.finish_walls({})
	if not ((options.has("portals") or options.has("roads")) and options.get("roads", true)):
		roads.reserve_prefabs(terrain, overlay)
	return {"terrain": terrain, "overlay": overlay, "state": state, "catalog": catalog, "seed": terrain.seed, "roads": roads}


# Column envelopes are the large-scale view; never instantiate the million
# horizontal chunks. Fine city geometry comes from the same overlay patches
# as live chunk generation, not a second town layout implementation.
static func columns(overlay: Overlay) -> Dictionary:
	var result: Dictionary = {}
	for coordinate: Vector3i in overlay.patches:
		for local: Vector2i in overlay.patches[coordinate]["columns"]:
			result[Vector2i(coordinate.x, coordinate.z) * Chunk.SIDE + local] = overlay.patches[coordinate]["columns"][local]
	return result


static func city_region(terrain: Terrain, overlay: Overlay, profiles: Dictionary) -> Rect2i:
	if overlay.parcels.is_empty() and overlay.markers.is_empty():
		return Rect2i()
	var region := Rect2i(Vector2i(floori(overlay.spawn.x), floori(overlay.spawn.z)), Vector2i.ONE)
	for point: Vector2i in profiles:
		region = region.expand(point)
	for coordinate: Vector3i in overlay.patches:
		if overlay.patches[coordinate]["columns"].is_empty():
			continue
		region = region.merge(Rect2i(Vector2i(coordinate.x, coordinate.z) * Chunk.SIDE, Vector2i(Chunk.SIDE, Chunk.SIDE)))
	return region.grow(12).intersection(Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z))


# One representative per occupied coarse tile, indexed once for the archive.
# Prefer the road column nearest the normal sample, with stable tie-breaking.
static func archive_road_samples(roads: Dictionary, stride: int) -> Dictionary:
	var result: Dictionary = {}
	if stride <= 1:
		return result
	for point: Vector2i in roads:
		var tile := (point / stride) * stride
		if result.has(tile):
			var previous: Vector2i = result[tile]
			var center := tile + Vector2i.ONE * (stride / 2)
			var distance := point.distance_squared_to(center)
			var previous_distance := previous.distance_squared_to(center)
			if distance > previous_distance or (distance == previous_distance and (point.y > previous.y or (point.y == previous.y and point.x >= previous.x))):
				continue
		result[tile] = point
	return result


static func sample_grid(terrain: Terrain, region: Rect2i, stride: int, profiles: Dictionary, road_samples: Dictionary = {}) -> Dictionary:
	var sampler := terrain.column_sampler(stride == 1)
	var grid := Vector2i(ceili(float(region.size.x) / stride), ceili(float(region.size.y) / stride))
	var samples: Dictionary = {}
	for z in range(grid.y):
		for x in range(grid.x):
			var point := region.position + Vector2i(x, z) * stride
			var gx := mini(region.end.x - 1, point.x + stride / 2)
			var gz := mini(region.end.y - 1, point.y + stride / 2)
			var selected := Vector2i(gx, gz)
			var priority := stride > 1 and road_samples.has(point)
			if priority:
				selected = road_samples[point]
			var column: Dictionary = sampler.call(selected.x, selected.y)
			if (stride == 1 or priority) and profiles.has(selected):
				var profile: Dictionary = profiles[selected]
				column = column.duplicate()
				column["height"] = profile["height"]
				column["bottom"] = mini(int(column["bottom"]), int(profile.get("base", maxi(0, int(profile["height"]) - 4)))) if int(column["bottom"]) > 0 else int(profile.get("base", maxi(0, int(profile["height"]) - 4)))
				column["code"] = profile["code"]
				column.erase("transition")
				column.erase("orientation")
				if priority:
					column["archive_road"] = true
			if int(column["height"]) > 0:
				samples[Vector2i(x, z)] = column
	return samples


static func terrain_mesh(terrain: Terrain, region: Rect2i, stride: int, samples: Dictionary, origin: Vector3, exclude: Rect2i = Rect2i(), clip: Rect2i = Rect2i()) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := 0
	for point: Vector2i in samples:
		var p := region.position + point * stride
		if (exclude.has_area() and exclude.has_point(p)) or (clip.has_area() and not clip.has_point(p)):
			continue
		var column: Dictionary = samples[point]
		var x := float(p.x)
		var z := float(p.y)
		var right := minf(x + stride, region.end.x)
		var back := minf(z + stride, region.end.y)
		var h := _archive_surface(terrain, column)
		var b := float(column["bottom"])
		var color := _terrain_color(str(column.get("dominant", "")), h, terrain.dimensions.y)
		if column.has("code"):
			color = Color("#ad8d65") if int(column["code"]) == int(terrain.codes["voxels/dirt-block.json"]) else Color("#80ae67")
			if int(column["code"]) not in [int(terrain.codes["voxels/dirt-block.json"]), int(terrain.codes["voxels/grass-block.json"])]:
				color = Color("#96999d")
		var corners := [Vector3(x, h, z), Vector3(right, h, z), Vector3(right, h, back), Vector3(x, h, back)]
		var normal := Vector3.UP
		if column.get("transition", "") == "slope":
			# Same +X rise and quarter-turn convention as the voxel slope.
			var direction: Vector2i = [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN][int(column["orientation"])]
			for i in range(4):
				var vertex: Vector3 = corners[i]
				var local := Vector2(vertex.x - x, vertex.z - z)
				vertex.y += local.x if direction == Vector2i.RIGHT else (1.0 - local.x if direction == Vector2i.LEFT else (local.y if direction == Vector2i.DOWN else 1.0 - local.y))
				corners[i] = vertex
			normal = Vector3(-direction.x, 1, -direction.y).normalized()
		_quad(surface, corners, normal, color, origin)
		faces += 1
		for i in range(4):
			var neighbor: Dictionary = samples.get(point + DIRECTIONS[i], {})
			var low := b if neighbor.is_empty() else maxf(b, _archive_surface(terrain, neighbor))
			var a: Vector3 = corners[i]
			var c: Vector3 = corners[(i + 1) % 4]
			if low >= maxf(a.y, c.y):
				continue
			a.y = maxf(a.y, low)
			c.y = maxf(c.y, low)
			var side_normal := Vector3(DIRECTIONS[i].x, 0, DIRECTIONS[i].y)
			_quad(surface, [a, c, Vector3(c.x, low, c.z), Vector3(a.x, low, a.z)], side_normal, Color("#897865"), origin)
	if faces == 0:
		return ArrayMesh.new()
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 1.0
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	surface.set_material(material)
	return surface.commit()


static func _archive_surface(terrain: Terrain, column: Dictionary) -> float:
	var code := int(column.get("code", 0))
	var stair := int(terrain.codes["voxels/stone-stair.json"])
	return float(column["height"]) - (1.0 if (code >= stair and code < stair + 8) or column.get("transition", "") == "slope" else 0.0)


static func _terrain_color(biome: String, height: float, ceiling: int) -> Color:
	var color: Color = COLORS[absi(biome.hash()) % COLORS.size()]
	if biome.begins_with("forest"):
		color = Color("#477650")
	elif biome.begins_with("meadow"):
		color = Color("#a1ba6d")
	elif biome.begins_with("highlands"):
		color = Color("#849198")
	# Altitude is actual generated height, not a geometric exaggeration.
	return color.darkened(0.24).lerp(color.lightened(0.34), clampf(height / ceiling, 0.0, 1.0))


static func _quad(surface: SurfaceTool, points: Array, normal: Vector3, color: Color, origin: Vector3) -> void:
	var cross: Vector3 = (points[1] - points[0]).cross(points[2] - points[0])
	var indices := [0, 2, 1, 0, 3, 2] if cross.dot(normal) > 0 else [0, 1, 2, 0, 2, 3]
	for index in indices:
		surface.set_normal(normal)
		surface.set_color(color)
		surface.add_vertex(points[index] - origin)


# Current authored vegetation assets contain leaf voxels. Classification is
# independent of the filename; other natural prefabs retain their own toggle.
static func is_vegetation(prefab: Dictionary) -> bool:
	for cell in prefab["cells"]:
		if cell["voxel"] == "voxels/leaf-block.json":
			return true
	return false


static func prefab_proxies(terrain: Terrain) -> Dictionary:
	var result: Dictionary = {}
	for reference in terrain.prepared.get("prefabs", {}):
		if terrain.prepared.get("excluded_prefabs", {}).has(reference):
			continue
		var prefab: Dictionary = terrain.prepared["prefabs"][reference]
		var anchor := Prefab.coordinate(prefab["anchor"])
		var parts: Dictionary = {}
		for cell in prefab["cells"]:
			var voxel: String = cell["voxel"]
			if voxel == Prefab.AIR:
				continue
			var key := "leaf" if voxel == "voxels/leaf-block.json" else ("wood" if voxel == "voxels/wood-block.json" else "stone")
			var point := Vector3(Prefab.coordinate(cell["position"]) - anchor)
			var box := AABB(point, Vector3.ONE)
			parts[key] = box if not parts.has(key) else parts[key].merge(box)
		var meshes: Array = []
		for key in parts:
			var box: AABB = parts[key]
			var mesh := BoxMesh.new()
			mesh.size = box.size
			var material := StandardMaterial3D.new()
			material.albedo_color = {"leaf": Color("#355d32"), "wood": Color("#77563c"), "stone": Color("#89877e")}[key]
			material.roughness = 1.0
			mesh.material = material
			meshes.append({"mesh": mesh, "offset": box.get_center()})
		if not meshes.is_empty():
			result[reference] = meshes
	return result


# Sample the same seeded candidate grids as the chunk generator, at bounded
# density. These are representative prefab proxies, not exact arbitration,
# passage validation or a full-world voxel mesh.
static func archive_sites(terrain: Terrain, region: Rect2i, sample_region: Rect2i, stride: int, samples: Dictionary, proxies: Dictionary, exclude: Rect2i, profiles: Dictionary, reserved: Dictionary = {}) -> Dictionary:
	var result: Dictionary = {}
	if proxies.is_empty() or samples.is_empty() or terrain.flat:
		return result
	var prepared := terrain.prepared
	var contexts := Generator.contexts_for(prepared, terrain.seed)
	var reserve: Callable = terrain._reserved
	var sampler := terrain.column_sampler(false)
	for id in prepared["graph"]["order"]:
		var context: Dictionary = contexts[id]
		var rules: Array = context["data"]["prefabs"]
		for index in range(rules.size()):
			var rule: Dictionary = rules[index]
			var available := false
			for choice in rule["choices"]:
				if proxies.has(choice["prefab"]):
					available = true
					break
			if not available:
				continue
			var spacing := int(rule["spacing"])
			var jitter := int(rule["jitter"])
			var step := maxi(1, ceili(float(stride * 2) / spacing)) if stride > 1 else 1
			var stream: String = context["stream"] + ":prefab:" + str(index)
			var first_x := ceili(float(region.position.x - jitter) / spacing)
			var first_z := ceili(float(region.position.y - jitter) / spacing)
			first_x += posmod(-first_x, step)
			first_z += posmod(-first_z, step)
			var last_x := floori(float(region.end.x - 1 + jitter) / spacing)
			var last_z := floori(float(region.end.y - 1 + jitter) / spacing)
			for gx in range(first_x, last_x + 1, step):
				for gz in range(first_z, last_z + 1, step):
					var site := Generator._prefab_site(rule, stream, gx, gz)
					if site.is_empty():
						continue
					var point: Vector2i = site["column"]
					if not region.has_point(point) or exclude.has_point(point):
						continue
					var grid := (point - sample_region.position) / stride
					if not samples.has(grid) or samples[grid].get("archive_road", false):
						continue
					var occupied := false
					if not profiles.is_empty() or not reserved.is_empty():
						var radius := int(prepared["radius"])
						for z in range(point.y - radius, point.y + radius + 1):
							for x in range(point.x - radius, point.x + radius + 1):
								if profiles.has(Vector2i(x, z)) or reserved.has(Vector2i(x, z)):
									occupied = true
									break
							if occupied:
								break
					if occupied:
						continue
					var actual: Dictionary = samples[grid] if stride == 1 else sampler.call(point.x, point.y)
					if stride == 1:
						var radius := int(prepared["radius"])
						for dz in range(-radius, radius + 1):
							for dx in range(-radius, radius + 1):
								if samples.get(grid + Vector2i(dx, dz), {}).get("passage", false):
									occupied = true
									break
							if occupied:
								break
					if occupied:
						continue
					var choice := Generator._prefab_selection(prepared, id, rule, stream, gx, gz, site, actual, reserve)
					if choice.is_empty() or not proxies.has(choice["prefab"]):
						continue
					# Attach the proxy to the sampled render surface so that
					# coarse terrain cannot make it appear to float.
					var at := Vector3(point.x + 0.5, samples[grid]["height"], point.y + 0.5)
					var basis := Basis(Vector3.UP, -int(choice["rotation"]) * PI / 2.0)
					var reference: String = choice["prefab"]
					if not result.has(reference):
						result[reference] = []
					result[reference].append(Transform3D(basis, at))
	return result


static func city_meshes(root: String, overlay: Overlay, references: Array, origin: Vector3, terrain: Terrain = null) -> Dictionary:
	var groups: Dictionary = {}
	var edits: Dictionary = {}
	if terrain != null:
		edits = terrain.exterior.surface_patches.duplicate(true)
		for coordinate in terrain._portal_patches:
			if not edits.has(coordinate):
				edits[coordinate] = {}
			edits[coordinate].merge(terrain._portal_patches[coordinate], true)
	for coordinate: Vector3i in overlay.patches:
		var patch: Dictionary = overlay.patches[coordinate]
		if not edits.has(coordinate):
			edits[coordinate] = {}
		edits[coordinate].merge(patch.get("road", {}), true)
		edits[coordinate].merge(patch["cells"], true)
	for coordinate: Vector3i in edits:
		for index in edits[coordinate]:
			var code := int(edits[coordinate][index])
			if code <= 0:
				continue
			var n := int(index)
			var local := Vector3i(n % Chunk.SIDE, n / (Chunk.SIDE * Chunk.SIDE), (n / Chunk.SIDE) % Chunk.SIDE)
			var point := Vector3(coordinate * Chunk.SIDE + local) + Vector3(0.5, 0.5, 0.5) - origin
			if not groups.has(code):
				var reference: String = references[(code - 1) / 8]
				var loaded := JsonFile.read(root.path_join(reference))
				if loaded.has("error"):
					return loaded
				var resolved := Voxel.resolve(root, loaded["data"])
				if resolved.has("error"):
					return resolved
				groups[code] = {"mesh": Builder.build(resolved["shape"], root, resolved["materials"], (code - 1) % 8), "positions": []}
			groups[code]["positions"].append(point)
	# Column overlays are not explicit prefab cells. Add their true stair
	# meshes once per horizontal position, at the same height as live chunks.
	var catalog := Chunk.catalog(root)
	var stair: int = catalog["codes"]["voxels/stone-stair.json"]
	var profiles := columns(overlay)
	for point: Vector2i in profiles:
		var profile: Dictionary = profiles[point]
		var code := int(profile["code"])
		if code < stair or code >= stair + 8:
			continue
		if not groups.has(code):
			var loaded := JsonFile.read(root.path_join(references[(code - 1) / 8]))
			if loaded.has("error"):
				return loaded
			var resolved := Voxel.resolve(root, loaded["data"])
			if resolved.has("error"):
				return resolved
			groups[code] = {"mesh": Builder.build(resolved["shape"], root, resolved["materials"], (code - 1) % 8), "positions": []}
		groups[code]["positions"].append(Vector3(point.x + 0.5, int(profile["height"]) - 0.5, point.y + 0.5) - origin)
	return {"groups": groups}
