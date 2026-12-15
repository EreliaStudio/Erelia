extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Config = preload("res://shared/world_config.gd")
const Definition = preload("res://applications/server/world/world_definition.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const LIMIT := 1024
const MAX_APPROACH_DISTANCE := 64.0


func _initialize() -> void:
	var catalog := Chunk.catalog("res://content")
	if catalog.has("error"):
		push_error(str(catalog["error"]))
		quit(1)
		return
	var seeds: Dictionary = {}
	for index in range(LIMIT):
		var seed := "portal-matrix-%d" % index
		var source := _terrain("world-1", "Portal origin", seed, "", "world-2", catalog)
		if source == null:
			quit(1)
			return
		var portal: Dictionary = source.portals[0]
		var turns: int = portal["turns"]
		if seeds.has(turns) or source.spawn().distance_to(portal["arrival"]) > MAX_APPROACH_DISTANCE:
			continue
		var target := _terrain("world-2", "Portal destination", seed, "world-1", "", catalog)
		if target == null:
			quit(1)
			return
		if target.portals[0]["turns"] != turns:
			continue
		seeds[turns] = seed
		if seeds.size() == 4:
			for rotation in range(4):
				print("PORTAL_MATRIX_SEED %d %s" % [rotation, seeds[rotation]])
			print("PORTAL_MATRIX_SEEDS_PASSED")
			quit()
			return
	push_error("Missing deterministic network fixture seeds: %s" % str(seeds.keys()))
	quit(1)


# Use the same world definition and generator as the two-world network
# fixture. No portal coordinates or orientations are injected into the server.
func _terrain(id: String, label: String, seed: String, previous: String, following: String, catalog: Dictionary) -> Terrain:
	var config := Config.create(id, label)
	var definition := Definition.new(id, label, seed, config)
	var terrain := Terrain.new()
	var error := terrain.configure("res://content", definition.generation, definition.seed, catalog)
	if error.is_empty():
		error = terrain.assemble("res://content", definition.generation, previous, following, false)
	if not error.is_empty() or terrain.portals.size() != 1:
		push_error("Portal seed fixture %s/%s: %s" % [seed, id, error])
		return null
	return terrain
