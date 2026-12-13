extends RefCounted

const Biome = preload("res://shared/voxel/biome.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")


static func _seed(value: String) -> int:
	return value.sha256_text().substr(0, 8).hex_to_int() & 0x7fffffff


static func _sample(seed: String, x: int, z: int) -> float:
	return float(_seed("%s:%d:%d" % [seed, x, z])) / 2147483648.0


static func _noise(seed: String, frequency: float, octaves: int = 1) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = _seed(seed)
	noise.noise_type = FastNoiseLite.TYPE_PERLIN
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = octaves
	noise.frequency = frequency
	return noise


static func _normalized(noise: FastNoiseLite, x: int, z: int) -> float:
	return clampf(noise.get_noise_2d(x, z) * 0.5 + 0.5, 0.0, 0.999999)


static func _choice(choices: Array, sample: float, key: String) -> String:
	var total := 0.0
	for choice in choices:
		total += float(choice["weight"])
	var target := sample * total
	var last := ""
	for choice in choices:
		if choice["weight"] > 0:
			last = choice[key]
			target -= float(choice["weight"])
			if target < 0:
				return last
	return last


# Finite region sampler. The seed streams and global column coordinates are
# independent of editor state. Cross-region prefab arbitration is future work.
static func generate(root: String, biome: Dictionary, seed: String, size: Vector3i, origin: Vector2i = Vector2i.ZERO) -> Dictionary:
	var error := Biome.validate(root, biome)
	if not error.is_empty():
		return {"error": error}
	if size.x <= 0 or size.y <= 0 or size.z <= 0:
		return {"error": "Region dimensions must be positive."}
	var cells: Dictionary = {}
	var heights: Dictionary = {}
	var height: Dictionary = biome["height"]
	var height_noise := _noise(seed + ":height", height["frequency"], int(height["octaves"]))
	var thickness_noises: Array[FastNoiseLite] = []
	var material_noises: Array[FastNoiseLite] = []
	for index in range(biome["strata"].size()):
		var frequency: float = biome["strata"][index]["frequency"]
		thickness_noises.append(_noise(seed + ":thickness:" + str(index), frequency))
		material_noises.append(_noise(seed + ":material:" + str(index), frequency))
	for x in range(size.x):
		for z in range(size.z):
			var gx := origin.x + x
			var gz := origin.y + z
			var h := clampi(roundi(lerpf(height["minimum"], height["maximum"], _normalized(height_noise, gx, gz))), 1, size.y)
			heights[Vector2i(x, z)] = h
			var y := h - 1
			for index in range(biome["strata"].size()):
				var layer: Dictionary = biome["strata"][index]
				var thickness := int(layer["minimum"])
				if layer["thickness"] == "variable":
					thickness = mini(int(layer["maximum"]), thickness + floori(_normalized(thickness_noises[index], gx, gz) * (int(layer["maximum"]) - thickness + 1)))
				elif layer["thickness"] == "infinite":
					thickness = y + 1
				var sample := _sample(seed + ":material:" + str(index), gx, gz)
				if layer["distribution"] == "perlin":
					sample = _normalized(material_noises[index], gx, gz)
				var reference := _choice(layer["materials"], sample, "voxel")
				for depth in range(mini(thickness, y + 1)):
					cells[Vector3i(x, y - depth, z)] = {"voxel": reference, "orientation": 0}
				y -= thickness
				if y < 0:
					break
	var placements: Array[Dictionary] = []
	var reserved: Dictionary = {}
	var cache: Dictionary = {}
	for index in range(biome["prefabs"].size()):
		var rule: Dictionary = biome["prefabs"][index]
		var spacing := int(rule["spacing"])
		var jitter := int(rule["jitter"])
		var stream := seed + ":prefab:" + str(index)
		for grid_x in range(floori(float(origin.x - jitter) / spacing), floori(float(origin.x + size.x - 1 + jitter) / spacing) + 1):
			for grid_z in range(floori(float(origin.y - jitter) / spacing), floori(float(origin.y + size.z - 1 + jitter) / spacing) + 1):
				if _sample(stream + ":chance", grid_x, grid_z) >= float(rule["probability"]):
					continue
				var x := grid_x * spacing + floori(_sample(stream + ":x", grid_x, grid_z) * (2 * jitter + 1)) - jitter - origin.x
				var z := grid_z * spacing + floori(_sample(stream + ":z", grid_x, grid_z) * (2 * jitter + 1)) - jitter - origin.y
				var column := Vector2i(x, z)
				if not heights.has(column):
					continue
				var reference := _choice(rule["choices"], _sample(stream + ":choice", grid_x, grid_z), "prefab")
				if not cache.has(reference):
					var loaded := Prefab.load_file(root, reference)
					if loaded.has("error"):
						return loaded
					cache[reference] = loaded["data"]
				var rotations: Array = rule["rotations"]
				var turn := int(rotations[floori(_sample(stream + ":rotation", grid_x, grid_z) * rotations.size())])
				var anchor := Vector3i(x, heights[column], z)
				var placed := Prefab.placement(cache[reference], anchor, turn)
				if placed.is_empty():
					continue
				var valid := true
				for cell in placed:
					var point := Prefab.coordinate(cell["position"])
					if not Prefab.in_bounds(point, size) or reserved.has(point):
						valid = false
						break
				if not valid:
					continue
				for cell in placed:
					var point := Prefab.coordinate(cell["position"])
					reserved[point] = true
					if cell["voxel"] == Prefab.AIR:
						cells.erase(point)
					else:
						cells[point] = {"voxel": cell["voxel"], "orientation": int(cell["orientation"])}
				placements.append({"prefab": reference, "anchor": anchor, "rotation": turn})
	return {"cells": cells, "heights": heights, "placements": placements, "size": size, "origin": origin}
