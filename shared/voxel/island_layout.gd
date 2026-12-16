extends RefCounted

const Generator = preload("res://shared/voxel/biome_generator.gd")

# Overlapping coastal regions in local island coordinates. A continuous
# domain warp moves their shared shores without splitting their joins.
const CAPES := [
	Vector4(-0.02, 0.02, 0.60, 0.54), Vector4(-0.35, -0.31, 0.37, 0.30),
	Vector4(-0.56, -0.58, 0.28, 0.36), Vector4(0.50, -0.15, 0.45, 0.21),
	Vector4(0.73, -0.34, 0.21, 0.23), Vector4(0.25, 0.54, 0.27, 0.41),
	Vector4(-0.51, 0.29, 0.41, 0.19), Vector4(0.13, -0.51, 0.16, 0.28)]
var _coastal := false
var entrance_terraces: Dictionary[String, Rect2i] = {}
var _turns: Array[float] = []
var dimensions: Vector3i
var settings: Dictionary
var seed: String
var centers: Array[Vector2] = []
var radii: Array[Vector2] = []


func configure(size: Vector3i, config: Dictionary, world_seed: String, has_castle: bool = false, has_fort: bool = false) -> void:
	dimensions = size
	settings = config.duplicate(true)
	seed = world_seed
	entrance_terraces.clear()
	_coastal = settings.get("outline", "") == "coastal"
	_turns.clear()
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
		if _coastal:
			_turns.append(floorf(4 * Generator._sample(seed + ":rotation", x, z)) * PI / 2)
			radii.append(tile * 0.43)
		else:
			radii.append(tile * (0.32 + Generator._sample(seed + ":island-size", x, z) * 0.035))

	# On compact islands the town can occupy almost all contiguous land.
	# Shape a headland before sampling so the required buildings have solid
	# ground outside the town. Both parcels still pass full site validation.
	if not _coastal and minf(radii[0].x, radii[0].y) < 120.0:
		if has_castle:
			var island := centers.size() - 1
			var offset := 52 if island == 0 else 8
			_terrace("grand", Vector2i(centers[island]) + Vector2i(-32, offset), 64)
		if has_fort:
			var island := mini(1, centers.size() - 1)
			var offset := Vector2i(60, -16) if island == 0 else Vector2i(-16, -45)
			_terrace("dungeon-0", Vector2i(centers[island]) + offset, 32)


func _terrace(id: String, start: Vector2i, side: int) -> void:
	var parcel := Rect2i(start, Vector2i.ONE * side)
	if Rect2i(0, 0, dimensions.x, dimensions.z).encloses(parcel.grow(3)):
		entrance_terraces[id] = parcel


func _terrace_weight(x: int, z: int) -> float:
	var weight := 0.0
	for parcel: Rect2i in entrance_terraces.values():
		var delta := (Vector2i(x, z) - parcel.get_center()).abs() - parcel.size / 2 + Vector2i(8, 8)
		weight = maxf(weight, 1.0 - smoothstep(13.0, 28.0, Vector2(delta.max(Vector2i.ZERO)).length()))
	return weight


func _scale() -> float:
	return maxf(1.0, float(mini(dimensions.x, dimensions.z)) / 256.0)


# Noise resources belong to the calling worker/preview, never shared across threads.
func context() -> Dictionary:
	var scale := _scale()
	return {"outline": Generator._noise(seed + ":outline", 0.045, 3),
		"relief": Generator._noise(seed + ":relief", 0.014 / scale, 3),
		"mountains": Generator._noise(seed + ":mountains", 0.009 / scale, 3),
		"ridges": Generator._noise(seed + ":ridges", 0.035 / scale, 4),
		"underside": Generator._noise(seed + ":underside", 0.035 / scale, 2)}


func footprint(noise: FastNoiseLite, x: int, z: int) -> float:
	if x < 0 or z < 0 or x >= dimensions.x or z >= dimensions.z:
		return 0.0
	var strength := 0.0 if entrance_terraces.is_empty() else _terrace_weight(x, z) * 0.65
	for i in range(centers.size()):
		var offset := (Vector2(x + 0.5, z + 0.5) - centers[i]) / radii[i]
		if _coastal:
			if maxf(absf(offset.x), absf(offset.y)) < 1.07:
				strength = maxf(strength, _coast(offset.rotated(_turns[i]), noise))
			continue
		var distance := offset.length()
		var contour := noise.get_noise_2d(x, z)
		if _scale() > 1.0:
			# One boundary radius for each angle: high-frequency radial
			# noise must not create detached bands outside the main island.
			var angle := centers[i] / _scale() + offset.normalized() * 48.0
			contour = clampf(noise.get_noise_2d(angle.x, angle.y) * 2.0, -1.0, 1.0)
		var boundary := 1.0 + contour * float(settings["roughness"])
		strength = maxf(strength, 1.0 - distance / boundary)
	return strength


func _coast(point: Vector2, noise: FastNoiseLite) -> float:
	var p := point * 48.0
	var warp := Vector2(noise.get_noise_2d(p.x, p.y), noise.get_noise_2d(p.x + 98, p.y - 143))
	var local := point + warp.limit_length(1.0) * float(settings["roughness"]) * 0.33
	var nearest := 1.0
	for cape: Vector4 in CAPES:
		var dx := (local.x - cape.x) / cape.z
		var dz := (local.y - cape.y) / cape.w
		nearest = minf(nearest, dx * dx + dz * dz)
	return 1.0 - sqrt(nearest)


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
	if _scale() > 1.0:
		var mountain_noise: FastNoiseLite = noise["mountains"]
		var ridge_noise: FastNoiseLite = noise["ridges"]
		var mountain := smoothstep(-0.18, 0.28, mountain_noise.get_noise_2d(x, z))
		var ridge := pow(1.0 - absf(ridge_noise.get_noise_2d(x, z)), 3.0)
		var variation := relief.get_noise_2d(x, z) * 0.85 + mountain * ridge * 0.95 - 0.18
		var inland := smoothstep(0.025, 0.20, strength)
		height = clampf(float(settings["altitude"]) + variation * float(settings["relief"]) * inland + (local - 12.0) * 0.6 * inland, 4.0, dimensions.y - 12.0)
	var spawn_distance := Vector2(x + 0.5, z + 0.5).distance_to(centers[0])
	# Compact, high-relief islands need enough level ground outside the
	# twelve-cell spawn exclusion for two distinct portal landings.
	# Keep the rest of the island mountainous, including its shore.
	var clearing_radius := 4.0
	var transition_width := 4.0
	if mini(dimensions.x, dimensions.z) <= 512 and float(settings["relief"]) >= 64.0:
		clearing_radius = maxf(4.0, minf(32.0, minf(radii[0].x, radii[0].y) * 0.55))
		transition_width = 12.0
	height = lerpf(float(settings["altitude"]), height, smoothstep(clearing_radius, clearing_radius + transition_width, spawn_distance))
	# Keep the artificial spawn clearing from introducing a cliff too
	# steep for a five-wide road to leave. Preserve the natural terrain
	# wherever its elevation already fits the transition envelope.
	var spawn_altitude := float(settings["altitude"])
	var maximum_delta := maxf(3.0, (spawn_distance - clearing_radius) * 0.375)
	height = clampf(height, spawn_altitude - maximum_delta, spawn_altitude + maximum_delta)
	if not entrance_terraces.is_empty():
		height = lerpf(height, spawn_altitude, _terrace_weight(x, z))
	var thickness := maxi(2, roundi(float(settings["depth"]) * pow(strength, 0.65) * (0.85 + 0.15 * underside.get_noise_2d(x, z))))
	# Quantize the surface relative to the configured altitude. All natural
	# plateaus differ by a multiple of three voxels; the underside stays irregular.
	var base := int(settings["altitude"])
	var minimum := ceili((4.0 - base) / 3.0)
	var maximum := floori((float(dimensions.y - 12) - base) / 3.0)
	var level := base + 3 * clampi(roundi((height - base) / 3.0), minimum, maximum)
	biome["height"] = level
	biome["bottom"] = maxi(1, level - thickness)
	if _scale() > 1.0:
		# Mountains grow out of the island mass, rather than lifting a
		# thin slice of ground into the air above neighboring columns.
		biome["bottom"] = maxi(1, mini(level - 4, base - thickness))
	return biome


func spawn_column() -> Vector2i:
	return Vector2i(centers[0])


# Reserve the initial spawn clearing; only its inner four meters are flat.
# City and portal placement are separate future generation stages.
func spawn_reserved(x: int, z: int) -> bool:
	return Vector2(x, z).distance_to(centers[0]) < 8.0
