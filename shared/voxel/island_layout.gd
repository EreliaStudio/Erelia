extends RefCounted

const Generator = preload("res://shared/voxel/biome_generator.gd")

var dimensions: Vector3i
var settings: Dictionary
var seed: String
var centers: Array[Vector2] = []
var radii: Array[Vector2] = []


func configure(size: Vector3i, config: Dictionary, world_seed: String) -> void:
	dimensions = size
	settings = config.duplicate(true)
	seed = world_seed
	centers.clear()
	radii.clear()
	var grid := ceili(sqrt(float(settings["count"])))
	var tile := Vector2(size.x, size.z) / grid
	for i in range(int(settings["count"])):
		var x := i % grid
		var z := int(i / grid)
		var offset := Vector2(Generator._sample(seed + ":island-x", x, z) - 0.5,
			Generator._sample(seed + ":island-z", x, z) - 0.5) * 0.08
		centers.append((Vector2(x + 0.5, z + 0.5) + offset) * tile)
		radii.append(tile * (0.32 + Generator._sample(seed + ":island-size", x, z) * 0.035))


# Noise resources belong to the calling worker/preview, never shared across threads.
func context() -> Dictionary:
	return {"outline": Generator._noise(seed + ":outline", 0.045, 3),
		"relief": Generator._noise(seed + ":relief", 0.014, 3),
		"underside": Generator._noise(seed + ":underside", 0.035, 2)}


func footprint(noise: FastNoiseLite, x: int, z: int) -> float:
	if x < 0 or z < 0 or x >= dimensions.x or z >= dimensions.z:
		return 0.0
	var strength := 0.0
	for i in range(centers.size()):
		var distance := ((Vector2(x + 0.5, z + 0.5) - centers[i]) / radii[i]).length()
		var boundary := 1.0 + noise.get_noise_2d(x, z) * float(settings["roughness"])
		strength = maxf(strength, 1.0 - distance / boundary)
	return strength


func sample(graph: Dictionary, contexts: Dictionary, noise: Dictionary, x: int, z: int) -> Dictionary:
	var strength := footprint(noise["outline"], x, z)
	if strength <= 0.0:
		return {"height": 0, "bottom": 0, "weights": {}, "dominant": "", "fractional": 0.0}
	var biome := Generator.sample_column(graph, contexts, x, z, dimensions.y)
	var local := float(biome["elevation"])
	var relief: FastNoiseLite = noise["relief"]
	var underside: FastNoiseLite = noise["underside"]
	var height := clampf(float(settings["altitude"]) + relief.get_noise_2d(x, z) * float(settings["relief"]) + (local - 12.0) * 0.6,
		4.0, dimensions.y - 12.0)
	var spawn_distance := Vector2(x + 0.5, z + 0.5).distance_to(centers[0])
	height = lerpf(float(settings["altitude"]), height, smoothstep(4.0, 8.0, spawn_distance))
	var thickness := maxi(2, roundi(float(settings["depth"]) * pow(strength, 0.65) * (0.85 + 0.15 * underside.get_noise_2d(x, z))))
	# Quantize the surface relative to the configured altitude. All natural
	# plateaus differ by a multiple of three voxels; the underside stays irregular.
	var base := int(settings["altitude"])
	var minimum := ceili((4.0 - base) / 3.0)
	var maximum := floori((float(dimensions.y - 12) - base) / 3.0)
	var level := base + 3 * clampi(roundi((height - base) / 3.0), minimum, maximum)
	biome["height"] = level
	biome["bottom"] = maxi(1, level - thickness)
	return biome


func spawn_column() -> Vector2i:
	return Vector2i(centers[0])


# Reserve the initial spawn clearing; only its inner four meters are flat.
# City and portal placement are separate future generation stages.
func spawn_reserved(x: int, z: int) -> bool:
	return Vector2(x, z).distance_to(centers[0]) < 8.0
