extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Biome = preload("res://shared/voxel/biome.gd")
const Generator = preload("res://shared/voxel/biome_generator.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")

var dimensions: Vector3i
var seed: String
var prepared: Dictionary = {}
var codes: Dictionary
var flat := true


func configure(root: String, config: Dictionary, world_seed: String, catalog: Dictionary) -> String:
	dimensions = Chunk.point(config["size"])
	seed = world_seed
	codes = catalog["codes"]
	flat = config["generator"] == "flat"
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
		base["id"] = "world-composition-" + str(config["id"]).sha256_text().substr(0, 20)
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
	return str(prepared.get("error", ""))


func contains(coordinate: Vector3i) -> bool:
	return Prefab.in_bounds(coordinate * Chunk.SIDE, dimensions)


func spawn() -> Vector3:
	var x := int(dimensions.x / 2)
	var z := int(dimensions.z / 2)
	return Vector3(x + 0.5, surface_at(x, z), z + 0.5)


func surface_at(x: int, z: int) -> int:
	if flat:
		return mini(8, dimensions.y)
	var contexts := Generator.contexts_for(prepared, seed)
	return int(Generator.sample_column(prepared["graph"], contexts, x, z, dimensions.y)["height"])


# Worker-only generation; published bytes are immutable.
func generate(coordinate: Vector3i) -> PackedByteArray:
	if not contains(coordinate):
		return PackedByteArray()
	var origin := coordinate * Chunk.SIDE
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
		return bytes
	var result := Generator.generate_region(prepared, seed, size, origin, AABB(Vector3.ZERO, Vector3(dimensions)))
	if result.has("error"):
		return PackedByteArray()
	return Chunk.encode(result["cells"], codes)
