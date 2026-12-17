extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Biome = preload("res://shared/voxel/biome.gd")
const Generator = preload("res://shared/voxel/biome_generator.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Passages = preload("res://shared/voxel/terrace_passages.gd")
const Portal = preload("res://shared/voxel/portal_layout.gd")
const PortalApproach = preload("res://shared/voxel/portal_approach.gd")
const Islands = preload("res://shared/voxel/island_layout.gd")
const WorldConfig = preload("res://shared/world_config.gd")
const JsonFile = preload("res://shared/content_json.gd")

var dimensions: Vector3i
var seed: String
var prepared: Dictionary = {}
var codes: Dictionary
var flat := true
var floating := false
var layout := Islands.new()
var _passages: Passages.PlanCache
var transitions: Dictionary = {}
const Sites = preload("res://shared/voxel/world_sites.gd")
var exterior := Sites.new()
var portals: Array[Dictionary] = []
var portal_approach_columns: Dictionary = {}
var portal_approach_routes: Array = []
var _portal_patches: Dictionary = {}
var _portal_prefabs: Dictionary = {}


func configure(root: String, config: Dictionary, world_seed: String, catalog: Dictionary) -> String:
	var validation := WorldConfig.validate(config)
	if not validation.is_empty():
		return validation
	prepared.clear()
	transitions.clear()
	layout = Islands.new()
	exterior = Sites.new()
	portals.clear()
	portal_approach_columns.clear()
	portal_approach_routes.clear()
	_portal_patches.clear()
	_portal_prefabs.clear()
	dimensions = Chunk.point(config["size"])
	seed = world_seed
	codes = catalog["codes"]
	flat = config["generator"] == "flat"
	floating = config["generator"] == "floating"
	_passages = Passages.PlanCache.new() if floating else null
	if floating:
		layout.configure(dimensions, config["islands"], seed, not config.get("grand_dungeon", "").is_empty(), not config.get("minor_dungeons", []).is_empty())
		transitions = {"voxels/grass-block.json": ["voxels/grass-slope.json", "voxels/stone-stair.json"],
			"voxels/stone-block.json": ["voxels/stone-slope.json", "voxels/stone-stair.json"]}
		for choices in transitions.values():
			for reference in choices:
				if not codes.has(reference):
					return "Missing terrain transition voxel: " + reference
	if flat:
		return "" if codes.has("voxels/grass-block.json") and codes.has("voxels/stone-block.json") else "Missing flat terrain voxels."
	var references: Array = config["biomes"]
	if references.is_empty():
		return "Biome generator requires at least one biome."
	var loaded := Biome.load_file(root, references[0])
	if loaded.has("error"):
		return str(loaded["error"])
	var base: Dictionary = loaded["data"].duplicate(true)
	if references.size() > 1:
		# Compose the authored roots under a transient root, using the first
		# root as the base and the others as coherent local alternatives.
		# The transient root must obey the same 24-character ID contract
		# and must not shadow any authored biome in the resolved graph.
		var transient := ""
		for attempt in range(256):
			var candidate := "world-" + JSON.stringify([config["id"], attempt]).sha256_text().substr(0, 18)
			if not FileAccess.file_exists(root.path_join("biomes/" + candidate + ".json")):
				transient = candidate
				break
		if transient.is_empty():
			return "Cannot allocate a transient World biome ID."
		base["id"] = transient
		var children: Array = base.get("sub_biomes", [])
		for i in range(1, references.size()):
			var exists := false
			for rule in children:
				if rule["biome"] == references[i]:
					exists = true
			if not exists:
				children.append({"biome": references[i], "weight": 1.0, "frequency": 0.025, "transition": 6})
		base["sub_biomes"] = children
	var graph := Biome.resolve(root, base)
	if graph.has("error"):
		return str(graph["error"])
	# World-level prefab lists supplement the referenced biome's own rules.
	for reference in config["prefabs"]:
		var id: String = reference.get_file().get_basename()
		if reference == references[0]:
			id = base["id"]
		if not graph["definitions"].has(id):
			return "Unknown biome in world prefab mapping: " + reference
		var choices: Array = []
		for asset in config["prefabs"][reference]:
			choices.append({"prefab": asset, "weight": 1})
		if not choices.is_empty():
			graph["definitions"][id]["prefabs"].append({"choices": choices, "spacing": 12, "jitter": 2, "probability": 0.7, "rotations": [0, 1, 2, 3]})
	prepared = Generator.prepare_graph(root, graph)
	if floating:
		prepared["patch_scale"] = maxf(1.0, float(mini(dimensions.x, dimensions.z)) / 512.0)
	return str(prepared.get("error", ""))


# Compose once before publishing the terrain to any chunk workers.
func configure_portals(root: String, previous: String, following: String, reserved: Array[Rect2i], separation: float, road_anchor: Dictionary = {}) -> String:
	if previous.is_empty() and following.is_empty():
		portals = []
		portal_approach_columns = {}
		portal_approach_routes = []
		_portal_patches = {}
		return ""
	var loaded := Prefab.load_file(root, Portal.DEFAULT_PREFAB)
	if loaded.has("error"):
		return str(loaded["error"])
	var prefab: Dictionary = loaded["data"]
	var trigger_refs := Portal.trigger_references(root)
	var selected: Dictionary = {}
	if not flat:
		var definitions: Dictionary = prepared["graph"]["definitions"]
		for id in definitions:
			var reference: String = definitions[id].get("portal_prefab", Portal.DEFAULT_PREFAB)
			if not _portal_prefabs.has(reference):
				var asset := Prefab.load_file(root, reference)
				if asset.has("error"):
					return str(asset["error"])
				var validation := Portal.validate_prefab(asset["data"], trigger_refs)
				if not validation.is_empty():
					return reference + ": " + validation
				_portal_prefabs[reference] = asset["data"]
			selected[id] = _portal_prefabs[reference]
	var base := column_sampler(false)
	var choose := func(x: int, z: int) -> Dictionary:
		var sample: Dictionary = base.call(x, z)
		return selected.get(sample.get("dominant", ""), prefab)
	var sample := column_sampler()
	var anchor := road_anchor
	if anchor.is_empty():
		var initial := spawn()
		anchor = {"point": Vector2i(floori(initial.x), floori(initial.z))}
	var airports: Array[Dictionary] = []
	var exclusions := reserved.duplicate()
	for site in exterior.sites:
		if not site["id"].begins_with("air-"):
			continue
		airports.append(site)
		exclusions.append(site["footprint"])
		var access: Vector2i = site["access"]
		exclusions.append(Rect2i(access - Vector2i.ONE * 2, Vector2i.ONE * 5))
	var obstacles := reserved.duplicate()
	if not obstacles.is_empty():
		obstacles.pop_front()
	var approach := PortalApproach.new()
	approach.configure(dimensions, sample, base, anchor, layout.centers, airports, obstacles)
	var result := Portal.plan(dimensions, seed, sample, previous, following, prefab, exclusions, separation, base, choose, trigger_refs, approach)
	if result.has("error"):
		return str(result["error"])
	portals = result["portals"]
	portal_approach_columns = result["approach_columns"]
	portal_approach_routes = result["approach_routes"]
	_portal_patches = Portal.patches(portals, prefab, codes)
	return ""


func assemble(root: String, config: Dictionary, previous: String, following: String, city: bool, show_portals: bool = true, road_anchor: Dictionary = {}) -> String:
	var initial := spawn()
	var center := Vector2i(floori(initial.x), floori(initial.z))
	var radius := 48 if city else 12
	var reserved: Array[Rect2i] = [Rect2i(center - Vector2i.ONE * radius, Vector2i.ONE * (2 * radius))]
	var diameter := float(mini(dimensions.x, dimensions.z))
	if floating:
		diameter = 2.0 * minf(layout.radii[0].x, layout.radii[0].y)
	for terrace: Rect2i in layout.entrance_terraces.values():
		reserved.append(terrace.grow(3))
	var error := exterior.prepare(root, self, config, reserved)
	if not error.is_empty():
		exterior.release_inputs()
		return error
	error = configure_portals(root, previous, following, reserved, diameter * 0.4, road_anchor)
	if not error.is_empty():
		exterior.release_inputs()
		return error
	if not show_portals:
		_portal_patches.clear()
	error = exterior.finish(self, config)
	exterior.release_inputs()
	return error


# Prefab candidates can start three radii beyond a chunk. Their occupied
# cells can reach one radius farther. Filter fixed reservations once per
# job instead of walking every camp and portal for every candidate voxel.
func reservation_filter(area: Rect2i, mask: Dictionary = {}) -> Callable:
	var nearby: Array[Rect2i] = []
	for site in exterior.sites:
		var footprint: Rect2i = site["footprint"]
		if area.intersects(footprint):
			nearby.append(footprint)
		var radius := 2 if str(site["id"]).begins_with("air-") else 1
		var access: Vector2i = site["access"]
		var landing := Rect2i(access - Vector2i.ONE * radius, Vector2i.ONE * (radius * 2 + 1))
		if area.intersects(landing):
			nearby.append(landing)
	for portal in portals:
		var footprint: Rect2i = portal.get("access_area", portal["footprint"])
		if area.intersects(footprint):
			nearby.append(footprint)
	if nearby.is_empty() and mask.is_empty():
		return layout.spawn_reserved if floating else Callable()
	return func(x: int, z: int) -> bool:
		var point := Vector2i(x, z)
		if mask.has(point) or (floating and layout.spawn_reserved(x, z)):
			return true
		for rect in nearby:
			if rect.has_point(point):
				return true
		return false


# The authored dimensions describe only the overworld. Runtime streaming
# also addresses the isolated dungeon interiors, without expanding islands,
# roads, city bounds or the overworld overview.
func extent() -> Vector3i:
	return Vector3i(maxi(dimensions.x, exterior.interior_extent.x), dimensions.y, maxi(dimensions.z, exterior.interior_extent.y))


func contains(coordinate: Vector3i) -> bool:
	return Prefab.in_bounds(coordinate * Chunk.SIDE, extent())


func spawn() -> Vector3:
	var x := int(dimensions.x / 2)
	var z := int(dimensions.z / 2)
	if floating:
		var column := layout.spawn_column()
		x = column.x
		z = column.y
	return Vector3(x + 0.5, surface_at(x, z), z + 0.5)


func surface_at(x: int, z: int) -> int:
	if not Rect2i(0, 0, dimensions.x, dimensions.z).has_point(Vector2i(x, z)):
		return 0
	if flat:
		return mini(8, dimensions.y)
	return int(column_sampler().call(x, z)["height"])


# Worker-only generation; published bytes are immutable.
func generate(coordinate: Vector3i, sampler: Callable = Callable(), mask: Dictionary = {}) -> PackedByteArray:
	return Portal.apply(_natural(coordinate, sampler, mask), exterior.patches.get(coordinate, {}))


func _natural(coordinate: Vector3i, sampler: Callable, mask: Dictionary) -> PackedByteArray:
	if not contains(coordinate):
		return PackedByteArray()
	var origin := coordinate * Chunk.SIDE
	if not Prefab.in_bounds(origin, dimensions):
		return Chunk.empty()
	var size := Vector3i(mini(Chunk.SIDE, dimensions.x - origin.x), mini(Chunk.SIDE, dimensions.y - origin.y), mini(Chunk.SIDE, dimensions.z - origin.z))
	if flat:
		var bytes := Chunk.empty()
		var height := mini(8, dimensions.y)
		for y in range(size.y):
			if origin.y + y >= height:
				break
			var code: int = codes["voxels/grass-block.json"] if origin.y + y == height - 1 else codes["voxels/stone-block.json"]
			for x in range(size.x):
				for z in range(size.z):
					bytes.encode_u16(Chunk.index(Vector3i(x, y, z)) * 2, code)
		return Portal.apply(bytes, _portal_patches.get(coordinate, {}))
	if floating and not sampler.is_valid():
		sampler = column_sampler()
	var area := Rect2i(origin.x, origin.z, size.x, size.z).grow(4 * int(prepared["radius"]))
	var reserve := reservation_filter(area, mask)
	var result := Generator.generate_region(prepared, seed, size, origin, AABB(Vector3.ZERO, Vector3(dimensions)), sampler, reserve, transitions, Generator.ChunkBuffer.new(codes))
	if result.has("error"):
		return PackedByteArray()
	return Portal.apply(result["bytes"], _portal_patches.get(coordinate, {}))


# One immutable layout and one local noise context per generation task.
func column_sampler(include_passages: bool = true) -> Callable:
	if flat:
		return func(x: int, z: int) -> Dictionary:
			if not Rect2i(0, 0, dimensions.x, dimensions.z).has_point(Vector2i(x, z)):
				return {"height": 0, "bottom": 0, "dominant": ""}
			return {"height": mini(8, dimensions.y), "bottom": 0, "dominant": "flat"}
	var contexts := Generator.contexts_for(prepared, seed)
	if floating:
		var noise := layout.context()
		if not include_passages:
			return func(x: int, z: int) -> Dictionary:
				return layout.sample(prepared["graph"], contexts, noise, x, z)
		var cache: Dictionary = {}
		var base := func(x: int, z: int) -> Dictionary:
			var point := Vector2i(x, z)
			if not cache.has(point):
				cache[point] = layout.sample(prepared["graph"], contexts, noise, x, z)
			return cache[point]
		var passages := Passages.new()
		passages.configure(base, layout.spawn_reserved, seed, _passages)
		# Capture the RefCounted planner, not just its method Callable.
		return func(x: int, z: int) -> Dictionary:
			return passages.sample(x, z)
	return func(x: int, z: int) -> Dictionary:
		if not Rect2i(0, 0, dimensions.x, dimensions.z).has_point(Vector2i(x, z)):
			return {"height": 0, "bottom": 0, "dominant": "", "weights": {}, "fractional": 0.0}
		var sample := Generator.sample_column(prepared["graph"], contexts, x, z, dimensions.y)
		sample["bottom"] = 0
		return sample
