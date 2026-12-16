extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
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


static func _context(data: Dictionary, stream: String, patch_scale: float = 1.0) -> Dictionary:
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
		patches[child] = _noise(stream + ":patch:" + child, float(rule["frequency"]) / patch_scale, 2)
	return {"data": data, "stream": stream,
		"height": _noise(stream + ":height", height["frequency"], int(height["octaves"])),
		"thickness": thickness, "material": material, "patches": patches}


static func prepare(root: String, biome: Dictionary) -> Dictionary:
	var graph := Biome.resolve(root, biome)
	if graph.has("error"):
		return graph
	return prepare_graph(root, graph)


static func prepare_graph(root: String, graph: Dictionary) -> Dictionary:
	var cache: Dictionary = {}
	var radius := 0
	for definition in graph["definitions"].values():
		for rule in definition["prefabs"]:
			for choice in rule["choices"]:
				var reference: String = choice["prefab"]
				if cache.has(reference):
					continue
				var loaded := Prefab.load_file(root, reference)
				if loaded.has("error"):
					return loaded
				var data: Dictionary = loaded["data"]
				cache[reference] = data
				var anchor := Prefab.coordinate(data["anchor"])
				for cell in data["cells"]:
					var offset := Prefab.coordinate(cell["position"]) - anchor
					radius = maxi(radius, maxi(absi(offset.x), absi(offset.z)))
	return {"graph": graph, "prefabs": cache, "radius": radius}


static func contexts_for(prepared: Dictionary, seed: String) -> Dictionary:
	var graph: Dictionary = prepared["graph"]
	var contexts: Dictionary = {}
	var order: Array = graph["order"]
	for id in order:
		var stream: String = seed if id == order[0] else seed + ":biome:" + str(id)
		contexts[id] = _context(graph["definitions"][id], stream, float(prepared.get("patch_scale", 1.0)))
	return contexts


static func sample_column(graph: Dictionary, contexts: Dictionary, gx: int, gz: int, ceiling: int) -> Dictionary:
	var weights := _influences(graph, contexts, gx, gz)
	var elevation := 0.0
	var maximum := -1.0
	var selected: String = graph["order"][0]
	for id in weights:
		var context: Dictionary = contexts[id]
		var height: Dictionary = context["data"]["height"]
		var weight: float = weights[id]
		elevation += weight * lerpf(height["minimum"], height["maximum"], _normalized(context["height"], gx, gz))
		if weight > maximum:
			maximum = weight
			selected = id
	return {"height": clampi(roundi(elevation), 1, ceiling), "dominant": selected, "weights": weights, "elevation": elevation}


# Live chunks write each stratum straight to its final byte buffer. Previews
# retain their editable cells and sampling metadata. Both outputs use the
# same material selection, passage rules and global prefab arbitration.
class ChunkBuffer:
	var bytes := Chunk.empty()
	var codes: Dictionary
	var valid := true

	func _init(catalog: Dictionary) -> void:
		codes = catalog

	func fill(x: int, z: int, first: int, end: int, reference: String) -> void:
		var code := int(codes.get(reference, 0))
		if code == 0:
			valid = false
			return
		var offset := 2 * Chunk.index(Vector3i(x, first, z))
		for y in range(first, end):
			bytes.encode_u16(offset, code)
			offset += 2 * Chunk.SIDE * Chunk.SIDE

	func put(point: Vector3i, reference: String, orientation: int) -> void:
		var code := int(codes.get(reference, 0))
		if code == 0 and reference != Prefab.AIR:
			valid = false
			return
		bytes.encode_u16(Chunk.index(point) * 2, code + orientation if code != 0 else 0)


static func _column(cells: Dictionary, context: Dictionary, x: int, z: int, gx: int, gz: int, h: int, bottom: int, top: int, floor_limit: int, chunk: ChunkBuffer) -> String:
	if h <= bottom or floor_limit >= top:
		return ""
	var surface := ""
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
		var first := maxi(maxi(bottom, floor_limit), y - thickness + 1)
		var end := mini(top, y + 1)
		if end > first:
			var sample := _normalized(context["material"][index], gx, gz) if layer["distribution"] == "perlin" else _sample(stream + ":material:" + str(index), gx, gz)
			var reference := _choice(layer["materials"], sample, "voxel")
			if end == h:
				surface = reference
			if chunk == null:
				for height in range(first, end):
					cells[Vector3i(x, height - bottom, z)] = {"voxel": reference, "orientation": 0}
			else:
				chunk.fill(x, z, first - bottom, end - bottom, reference)
		y -= thickness
		if y < maxi(bottom, floor_limit):
			break
	return surface


static func generate(root: String, biome: Dictionary, seed: String, size: Vector3i, origin: Vector2i = Vector2i.ZERO) -> Dictionary:
	var prepared := prepare(root, biome)
	if prepared.has("error"):
		return prepared
	return generate_region(prepared, seed, size, Vector3i(origin.x, 0, origin.y),
		AABB(Vector3(origin.x, 0, origin.y), Vector3(size)))


# Coordinates are global for sampling and arbitration, local in the returned cells.
# A region can be a whole preview or an individual 16-cubed chunk.
static func generate_region(prepared: Dictionary, seed: String, size: Vector3i, origin: Vector3i, bounds: AABB, sampler: Callable = Callable(), reserve: Callable = Callable(), transitions: Dictionary = {}, chunk: ChunkBuffer = null) -> Dictionary:
	if size.x <= 0 or size.y <= 0 or size.z <= 0:
		return {"error": "Region dimensions must be positive."}
	if chunk != null and (size.x > Chunk.SIDE or size.y > Chunk.SIDE or size.z > Chunk.SIDE):
		return {"error": "Region exceeds a single chunk."}
	var graph: Dictionary = prepared["graph"]
	var contexts := contexts_for(prepared, seed)
	var cells: Dictionary = {}
	var heights: Dictionary = {}
	var dominant: Dictionary = {}
	var influences: Dictionary = {}
	var ceiling := int(bounds.end.y)
	for x in range(size.x):
		for z in range(size.z):
			var gx := origin.x + x
			var gz := origin.z + z
			var sample: Dictionary = sampler.call(gx, gz) if sampler.is_valid() else sample_column(graph, contexts, gx, gz, ceiling)
			if chunk == null:
				var column := Vector2i(x, z)
				heights[column] = sample["height"]
				dominant[column] = sample["dominant"]
				influences[column] = sample["weights"]
			if sample["height"] <= 0:
				continue
			var surface := _column(cells, contexts[sample["dominant"]], x, z, gx, gz, sample["height"], origin.y, origin.y + size.y, int(sample.get("bottom", 0)), chunk)
			if not surface.is_empty() and sample.has("transition") and not transitions.is_empty() and not (reserve.is_valid() and reserve.call(gx, gz)):
				var point := Vector3i(x, int(sample["height"]) - 1 - origin.y, z)
				if chunk == null:
					_apply_transition(cells, point, sample, transitions)
				else:
					chunk.put(point, _transition(surface, sample, transitions), int(sample["orientation"]))
	var placements := _place_prefabs(prepared, contexts, seed, size, origin, bounds, cells, sampler, reserve, chunk)
	if chunk != null:
		return {"bytes": chunk.bytes} if chunk.valid else {"error": "Unknown chunk voxel."}
	return {"cells": cells, "heights": heights, "placements": placements, "size": size,
		"origin": Vector2i(origin.x, origin.z), "dominant": dominant, "influences": influences}


# A candidate wins only if it has highest priority at EVERY occupied/carving
# cell. This local arbitration intentionally allows holes instead of recursively
# depending on arbitrarily distant candidates. A 3-radius halo includes every
# possible competitor of every candidate touching the requested region.
static func _place_prefabs(prepared: Dictionary, contexts: Dictionary, seed: String, size: Vector3i, origin: Vector3i, bounds: AABB, cells: Dictionary, sampler: Callable, reserve: Callable, chunk: ChunkBuffer) -> Array[Dictionary]:
	var halo: int = prepared["radius"] * 3
	var first := Vector2i(maxi(int(bounds.position.x), origin.x - halo), maxi(int(bounds.position.z), origin.z - halo))
	var last := Vector2i(mini(int(bounds.end.x) - 1, origin.x + size.x - 1 + halo), mini(int(bounds.end.z) - 1, origin.z + size.z - 1 + halo))
	var candidates: Array[Dictionary] = []
	var winners: Dictionary = {}
	var graph: Dictionary = prepared["graph"]
	var samples: Dictionary = {}
	for id in graph["order"]:
		var context: Dictionary = contexts[id]
		var biome: Dictionary = context["data"]
		for index in range(biome["prefabs"].size()):
			var rule: Dictionary = biome["prefabs"][index]
			var spacing := int(rule["spacing"])
			var jitter := int(rule["jitter"])
			var stream: String = context["stream"] + ":prefab:" + str(index)
			for grid_x in range(floori(float(first.x - jitter) / spacing), floori(float(last.x + jitter) / spacing) + 1):
				for grid_z in range(floori(float(first.y - jitter) / spacing), floori(float(last.y + jitter) / spacing) + 1):
					var site := _prefab_site(rule, stream, grid_x, grid_z)
					if site.is_empty():
						continue
					var column: Vector2i = site["column"]
					if column.x < first.x or column.x > last.x or column.y < first.y or column.y > last.y:
						continue
					if not samples.has(column):
						samples[column] = sampler.call(column.x, column.y) if sampler.is_valid() else sample_column(graph, contexts, column.x, column.y, int(bounds.end.y))
					var sample: Dictionary = samples[column]
					var selection := _prefab_selection(prepared, id, rule, stream, grid_x, grid_z, site, sample, reserve)
					if selection.is_empty():
						continue
					var reference: String = selection["prefab"]
					var turn: int = selection["rotation"]
					var anchor: Vector3i = selection["anchor"]
					var placed := Prefab.placement(prepared["prefabs"][reference], anchor, turn)
					if placed.is_empty():
						continue
					var valid := true
					for cell in placed:
						var point := Prefab.coordinate(cell["position"])
						if reserve.is_valid() and reserve.call(point.x, point.z):
							valid = false
							break
						if sampler.is_valid():
							var support: Dictionary = sampler.call(point.x, point.z)
							if support["height"] <= 0 or point.y < int(support["bottom"]) or support.get("passage", false):
								valid = false
								break
						if not _inside(point, Vector3i(bounds.position), Vector3i(bounds.size)):
							valid = false
							break
					if not valid:
						continue
					var identity := "%s:%d:%d" % [stream, grid_x, grid_z]
					var priority := (seed + ":priority:" + identity).sha256_text() + identity
					candidates.append({"priority": priority, "cells": placed, "prefab": reference, "anchor": anchor, "rotation": turn, "biome": id})
					for cell in placed:
						var point := Prefab.coordinate(cell["position"])
						if not winners.has(point) or priority < winners[point]:
							winners[point] = priority
	var placements: Array[Dictionary] = []
	for candidate in candidates:
		var accepted := true
		for cell in candidate["cells"]:
			if winners[Prefab.coordinate(cell["position"])] != candidate["priority"]:
				accepted = false
				break
		if not accepted:
			continue
		var touched := false
		for cell in candidate["cells"]:
			var point := Prefab.coordinate(cell["position"])
			if not _inside(point, origin, size):
				continue
			touched = true
			point -= origin
			if chunk != null:
				chunk.put(point, cell["voxel"], int(cell.get("orientation", 0)))
			elif cell["voxel"] == Prefab.AIR:
				cells.erase(point)
			else:
				cells[point] = {"voxel": cell["voxel"], "orientation": int(cell["orientation"])}
		if touched and chunk == null:
			placements.append({"prefab": candidate["prefab"], "anchor": candidate["anchor"] - origin,
				"rotation": candidate["rotation"], "biome": candidate["biome"]})
	return placements


# Shared candidate identity and selection. Archive sites are a deterministic
# subset of these candidates; full placement still validates every voxel
# and arbitrates overlaps below.
static func _prefab_site(rule: Dictionary, stream: String, grid_x: int, grid_z: int) -> Dictionary:
	var chance := _sample(stream + ":chance", grid_x, grid_z)
	if chance >= float(rule["probability"]):
		return {}
	var spacing := int(rule["spacing"])
	var jitter := int(rule["jitter"])
	var x := grid_x * spacing + floori(_sample(stream + ":x", grid_x, grid_z) * (2 * jitter + 1)) - jitter
	var z := grid_z * spacing + floori(_sample(stream + ":z", grid_x, grid_z) * (2 * jitter + 1)) - jitter
	return {"chance": chance, "column": Vector2i(x, z)}


static func _prefab_selection(prepared: Dictionary, id: String, rule: Dictionary, stream: String, grid_x: int, grid_z: int, site: Dictionary, sample: Dictionary, reserve: Callable) -> Dictionary:
	var column: Vector2i = site["column"]
	if int(sample["height"]) <= 0 or sample.get("passage", false) or (reserve.is_valid() and reserve.call(column.x, column.y)):
		return {}
	var influence: float = sample["weights"].get(id, 0.0)
	if float(site["chance"]) >= float(rule["probability"]) * influence:
		return {}
	var reference := _choice(rule["choices"], _sample(stream + ":choice", grid_x, grid_z), "prefab")
	if prepared.get("excluded_prefabs", {}).has(reference):
		return {}
	var rotations: Array = rule["rotations"]
	var turn := int(rotations[floori(_sample(stream + ":rotation", grid_x, grid_z) * rotations.size())])
	return {"prefab": reference, "anchor": Vector3i(column.x, sample["height"], column.y), "rotation": turn}


static func _inside(point: Vector3i, origin: Vector3i, size: Vector3i) -> bool:
	return Prefab.in_bounds(point - origin, size)


# Passage geometry is planned globally before any chunk or prefab is built.
# Unknown authored top materials use stone passage geometry rather than
# leaving a solid cube that would interrupt an otherwise continuous ramp.
static func _apply_transition(cells: Dictionary, point: Vector3i, sample: Dictionary, transitions: Dictionary) -> void:
	if not cells.has(point) or not sample.has("transition"):
		return
	var current: Dictionary = cells[point]
	cells[point] = {"voxel": _transition(current["voxel"], sample, transitions), "orientation": int(sample["orientation"])}


static func _transition(reference: String, sample: Dictionary, transitions: Dictionary) -> String:
	var choices: Array = transitions.get(reference, transitions["voxels/stone-block.json"])
	return choices[1] if sample["transition"] == "stair" else choices[0]
