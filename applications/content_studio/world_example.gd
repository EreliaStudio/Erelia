extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const State = preload("res://applications/server/world/city_state.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const WorldDefinition = preload("res://applications/server/world/world_definition.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Voxel = preload("res://shared/voxel/definition.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")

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
static func compose(root: String, config: Dictionary, server_seed: String, levels: Dictionary) -> Dictionary:
	var catalog := Chunk.catalog(root)
	var content := Definition.for_world(root, config)
	if catalog.has("error") or content.has("error"):
		return {"error": str(catalog.get("error", content.get("error", "")))}
	var world := WorldDefinition.new(config["id"], config["name"], server_seed, config)
	var terrain := Terrain.new()
	var error := terrain.configure(root, config, world.seed, catalog)
	if not error.is_empty():
		return {"error": error}
	var bounds := Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z)
	var spawn := terrain.spawn()
	var hall := Layout.hall_site(bounds, Vector2i(floori(spawn.x), floori(spawn.z)))
	if not hall.has_area():
		return {"error": "World is too small for a town."}
	var state := State.initial()
	var sample := terrain.column_sampler()
	var elevation := clampi(int(spawn.y), 4, terrain.dimensions.y - 1)
	var cost := func(parcel: Rect2i) -> int: return Layout.preparation_cost(parcel, sample, elevation)
	var order: Array = content["data"]["buildings"].keys()
	order.erase(Definition.HALL)
	order.push_front(Definition.HALL)
	for id in order:
		var level := int(levels.get(id, 0))
		if level == 0:
			continue
		var candidate := State.set_level(state, content["data"], hall, bounds, id, level, cost)
		if candidate.has("error"):
			return {"error": "%s: %s" % [id, candidate["error"]]}
		state = candidate["state"]
	var overlay := Overlay.new()
	overlay.compose(terrain, content, state)
	return {"terrain": terrain, "overlay": overlay, "state": state, "catalog": catalog, "seed": world.seed}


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
	var region := Rect2i(Vector2i(floori(overlay.spawn.x), floori(overlay.spawn.z)), Vector2i.ONE)
	for point: Vector2i in profiles:
		region = region.expand(point)
	for coordinate: Vector3i in overlay.patches:
		region = region.merge(Rect2i(Vector2i(coordinate.x, coordinate.z) * Chunk.SIDE, Vector2i(Chunk.SIDE, Chunk.SIDE)))
	return region.grow(12).intersection(Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z))


static func sample_grid(terrain: Terrain, region: Rect2i, stride: int, profiles: Dictionary) -> Dictionary:
	var sampler := terrain.column_sampler(false)
	var grid := Vector2i(ceili(float(region.size.x) / stride), ceili(float(region.size.y) / stride))
	var samples: Dictionary = {}
	for z in range(grid.y):
		for x in range(grid.x):
			var point := region.position + Vector2i(x, z) * stride
			var gx := mini(region.end.x - 1, point.x + stride / 2)
			var gz := mini(region.end.y - 1, point.y + stride / 2)
			var column: Dictionary = sampler.call(gx, gz)
			if stride == 1 and profiles.has(Vector2i(gx, gz)):
				var profile: Dictionary = profiles[Vector2i(gx, gz)]
				column = column.duplicate()
				column["height"] = profile["height"]
				column["bottom"] = mini(int(column["bottom"]), maxi(0, int(profile["height"]) - 4)) if int(column["height"]) > 0 and int(column["bottom"]) > 0 else maxi(0, int(profile["height"]) - 4)
				column["code"] = profile["code"]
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
		var h := float(column["height"])
		var b := float(column["bottom"])
		var color := _terrain_color(str(column.get("dominant", "")), h, terrain.dimensions.y)
		if column.has("code"):
			color = Color("#ad8d65") if int(column["code"]) == int(terrain.codes["voxels/dirt-block.json"]) else Color("#80ae67")
			if int(column["code"]) not in [int(terrain.codes["voxels/dirt-block.json"]), int(terrain.codes["voxels/grass-block.json"])]:
				color = Color("#96999d")
		var corners := [Vector3(x, h, z), Vector3(right, h, z), Vector3(right, h, back), Vector3(x, h, back)]
		_quad(surface, corners, Vector3.UP, color, origin)
		faces += 1
		for i in range(4):
			var neighbor: Dictionary = samples.get(point + DIRECTIONS[i], {})
			var low := b if neighbor.is_empty() else maxf(b, float(neighbor["height"]))
			if low >= h:
				continue
			var a: Vector3 = corners[i]
			var c: Vector3 = corners[(i + 1) % 4]
			var normal := Vector3(DIRECTIONS[i].x, 0, DIRECTIONS[i].y)
			_quad(surface, [a, c, Vector3(c.x, low, c.z), Vector3(a.x, low, a.z)], normal, Color("#897865"), origin)
	if faces == 0:
		return ArrayMesh.new()
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 1.0
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	surface.set_material(material)
	return surface.commit()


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


static func city_meshes(root: String, overlay: Overlay, references: Array, origin: Vector3) -> Dictionary:
	var groups: Dictionary = {}
	for coordinate: Vector3i in overlay.patches:
		for index in overlay.patches[coordinate]["cells"]:
			var code := int(overlay.patches[coordinate]["cells"][index])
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
	return {"groups": groups}
