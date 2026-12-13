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


# Each node competes with its own base biome (weight 1). Noise creates coherent
# patches; weight biases their extent, not an exact coverage percentage.
static func _influences(graph: Dictionary, contexts: Dictionary, x: int, z: int) -> Dictionary:
	var order: Array = graph["order"]
	var pending: Dictionary = {order[0]: 1.0}
	var result: Dictionary = {}
	for id in order:
		var mass: float = pending.get(id, 0.0)
		if mass <= 0.0:
			continue
		var context: Dictionary = contexts[id]
		var scores: Dictionary = {id: 0.0}
		var bands: Dictionary = {id: 0.0}
		var peak := 0.0
		var winner: String = id
		for rule in context["data"].get("sub_biomes", []):
			if float(rule["weight"]) <= 0.0:
				continue
			var child: String = rule["biome"].get_file().get_basename()
			var noise: FastNoiseLite = context["patches"][child]
			var score := noise.get_noise_2d(x + 517, z + 109) + 0.18 * log(float(rule["weight"]))
			scores[child] = score
			bands[child] = clampf(float(rule["frequency"]) * float(rule["transition"]), 0.0, 2.0)
			if score > peak:
				peak = score
				winner = child
		var shares: Dictionary = {}
		var total := 0.0
		for candidate in scores:
			var band: float = maxf(bands[candidate], bands[winner])
			var share := 1.0 if candidate == winner else 0.0
			if band > 0.0:
				share = smoothstep(0.0, 1.0, clampf(1.0 - (peak - float(scores[candidate])) / band, 0.0, 1.0))
			shares[candidate] = share
			total += share
		for candidate in shares:
			var amount: float = mass * float(shares[candidate]) / total
			if amount <= 0.0:
				continue
			if candidate == id:
				result[id] = amount
			else:
				pending[candidate] = float(pending.get(candidate, 0.0)) + amount
	return result


static func _context(data: Dictionary, stream: String) -> Dictionary:
	var height: Dictionary = data["height"]
	var thickness: Array[FastNoiseLite] = []
	var material: Array[FastNoiseLite] = []
	for index in range(data["strata"].size()):
		var frequency: float = data["strata"][index]["frequency"]
		thickness.append(_noise(stream + ":thickness:" + str(index), frequency))
		material.append(_noise(stream + ":material:" + str(index), frequency))
	var patches: Dictionary = {}
	for rule in data.get("sub_biomes", []):
		var child: String = rule["biome"].get_file().get_basename()
		patches[child] = _noise(stream + ":patch:" + child, rule["frequency"], 2)
	return {"data": data, "stream": stream,
		"height": _noise(stream + ":height", height["frequency"], int(height["octaves"])),
		"thickness": thickness, "material": material, "patches": patches}


static func _column(cells: Dictionary, context: Dictionary, x: int, z: int, gx: int, gz: int, h: int) -> void:
	var y := h - 1
	var stream: String = context["stream"]
	var strata: Array = context["data"]["strata"]
	for index in range(strata.size()):
		var layer: Dictionary = strata[index]
		var thickness := int(layer["minimum"])
		if layer["thickness"] == "variable":
			thickness = mini(int(layer["maximum"]), thickness + floori(_normalized(context["thickness"][index], gx, gz) * (int(layer["maximum"]) - thickness + 1)))
		elif layer["thickness"] == "infinite":
			thickness = y + 1
		var sample := _sample(stream + ":material:" + str(index), gx, gz)
		if layer["distribution"] == "perlin":
			sample = _normalized(context["material"][index], gx, gz)
		var reference := _choice(layer["materials"], sample, "voxel")
		for depth in range(mini(thickness, y + 1)):
			cells[Vector3i(x, y - depth, z)] = {"voxel": reference, "orientation": 0}
		y -= thickness
		if y < 0:
			break


# Finite region sampler. Global column coordinates preserve terrain seams.
# Cross-region prefab arbitration remains a separate future concern.
static func generate(root: String, biome: Dictionary, seed: String, size: Vector3i, origin: Vector2i = Vector2i.ZERO) -> Dictionary:
	var graph := Biome.resolve(root, biome)
	if graph.has("error"):
		return graph
	if size.x <= 0 or size.y <= 0 or size.z <= 0:
		return {"error": "Region dimensions must be positive."}
	var contexts: Dictionary = {}
	for id in graph["order"]:
		var stream: String = seed if id == biome["id"] else seed + ":biome:" + str(id)
		contexts[id] = _context(graph["definitions"][id], stream)
	var cells: Dictionary = {}
	var heights: Dictionary = {}
	var dominant: Dictionary = {}
	var influences: Dictionary = {}
	for x in range(size.x):
		for z in range(size.z):
			var gx := origin.x + x
			var gz := origin.y + z
			var weights := _influences(graph, contexts, gx, gz)
			var elevation := 0.0
			var maximum := -1.0
			var selected: String = biome["id"]
			for id in weights:
				var context: Dictionary = contexts[id]
				var height: Dictionary = context["data"]["height"]
				var weight: float = weights[id]
				elevation += weight * lerpf(height["minimum"], height["maximum"], _normalized(context["height"], gx, gz))
				if weight > maximum:
					maximum = weight
					selected = id
			var h := clampi(roundi(elevation), 1, size.y)
			var column := Vector2i(x, z)
			heights[column] = h
			dominant[column] = selected
			influences[column] = weights
			_column(cells, contexts[selected], x, z, gx, gz, h)
	var placements: Array[Dictionary] = []
	var reserved: Dictionary = {}
	var cache: Dictionary = {}
	for id in graph["order"]:
		var error := _place_prefabs(root, contexts[id], size, origin, cells, heights, influences, reserved, cache, placements)
		if not error.is_empty():
			return {"error": error}
	return {"cells": cells, "heights": heights, "placements": placements, "size": size, "origin": origin,
		"dominant": dominant, "influences": influences}


static func _place_prefabs(root: String, context: Dictionary, size: Vector3i, origin: Vector2i, cells: Dictionary, heights: Dictionary, influences: Dictionary, reserved: Dictionary, cache: Dictionary, placements: Array[Dictionary]) -> String:
	var biome: Dictionary = context["data"]
	var seed: String = context["stream"]
	for index in range(biome["prefabs"].size()):
		var rule: Dictionary = biome["prefabs"][index]
		var spacing := int(rule["spacing"])
		var jitter := int(rule["jitter"])
		var stream := seed + ":prefab:" + str(index)
		for grid_x in range(floori(float(origin.x - jitter) / spacing), floori(float(origin.x + size.x - 1 + jitter) / spacing) + 1):
			for grid_z in range(floori(float(origin.y - jitter) / spacing), floori(float(origin.y + size.z - 1 + jitter) / spacing) + 1):
				var x := grid_x * spacing + floori(_sample(stream + ":x", grid_x, grid_z) * (2 * jitter + 1)) - jitter - origin.x
				var z := grid_z * spacing + floori(_sample(stream + ":z", grid_x, grid_z) * (2 * jitter + 1)) - jitter - origin.y
				var column := Vector2i(x, z)
				if not heights.has(column):
					continue
				var influence: float = influences[column].get(biome["id"], 0.0)
				if _sample(stream + ":chance", grid_x, grid_z) >= float(rule["probability"]) * influence:
					continue
				var reference := _choice(rule["choices"], _sample(stream + ":choice", grid_x, grid_z), "prefab")
				if not cache.has(reference):
					var loaded := Prefab.load_file(root, reference)
					if loaded.has("error"):
						return str(loaded["error"])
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
				placements.append({"prefab": reference, "anchor": anchor, "rotation": turn, "biome": biome["id"]})
	return ""
