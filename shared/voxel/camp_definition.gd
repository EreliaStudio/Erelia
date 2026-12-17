extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const WFC = preload("res://shared/voxel/prefab_wfc.gd")
const DEFAULT := "camps/default.json"


static func load_file(root: String, reference: String = DEFAULT) -> Dictionary:
	if not JsonFile.valid_reference(reference, "camps"):
		return {"error": "Invalid camp definition reference."}
	var path := root.path_join(reference)
	# Existing external content workspaces predate camp definitions.
	if reference == DEFAULT and not FileAccess.file_exists(path):
		path = "res://content/" + DEFAULT
	var loaded := JsonFile.read(path)
	if loaded.has("error"):
		return loaded
	return validate(root, loaded.data)


static func validate(root: String, data: Variant) -> Dictionary:
	if not data is Dictionary or data.get("version") != 1 or not data.get("grid") is Array or data.grid.size() != 2 or not Prefab._integer(data.get("slot_size"), 2, 16) or not Prefab._integer(data.get("height"), 4, 16):
		return {"error": "Invalid camp dimensions."}
	for dimension in data.grid:
		if not Prefab._integer(dimension, 1, 8) or int(dimension) * int(data.slot_size) >= 32:
			return {"error": "Camp footprint exceeds supported bounds."}
	var grid := Vector2i(int(data.grid[0]), int(data.grid[1]))
	var side := int(data.slot_size)
	var size := grid * side
	var height := int(data.height)
	var area := Rect2i(-size / 2, size)
	var aisle := -1
	if not data.get("candidates") is Array or data.candidates.is_empty() or data.candidates.size() > 64 or not data.get("required", []) is Array or not data.get("different_neighbors", false) is bool:
		return {"error": "Invalid camp candidates or constraints."}
	var ids: Dictionary = {}
	var variants: Array = []
	for candidate in data.candidates:
		if not candidate is Dictionary or not JsonFile.valid_id(candidate.get("id")) or ids.has(candidate.id) or not JsonFile.valid_reference(candidate.get("prefab"), "prefabs") or not Prefab._integer(candidate.get("weight"), 1, 100000) or not candidate.get("rotations") is Array or candidate.rotations.is_empty() or not candidate.get("faces") is Array or candidate.faces.size() != 4:
			return {"error": "Invalid camp candidate."}
		ids[candidate.id] = true
		for face in candidate.faces:
			if not JsonFile.valid_id(face):
				return {"error": "Invalid WFC face label."}
		var loaded := Prefab.load_file(root, candidate.prefab)
		if loaded.has("error"):
			return loaded
		var asset: Dictionary = loaded.data
		var extent := Prefab.coordinate(asset.size)
		if extent.x > side or extent.z > side or extent.y > height or int(asset.anchor[1]) != 1:
			return {"error": "Camp candidate exceeds slot or has invalid floor anchor."}
		var seen: Dictionary = {}
		for turns in candidate.rotations:
			if not Prefab._integer(turns, 0, 3) or seen.has(int(turns)):
				return {"error": "Invalid or duplicate camp rotation."}
			seen[int(turns)] = true
			var anchor := Prefab.coordinate(asset.anchor)
			var minimum := Vector3i.ZERO
			for x in [0, extent.x - 1]:
				for z in [0, extent.z - 1]:
					minimum = minimum.min(Prefab.rotate(Vector3i(x, 1, z) - anchor, int(turns)))
			var faces := []
			for direction in range(4):
				faces.append(candidate.faces[posmod(direction - int(turns), 4)])
			variants.append({"id": candidate.id, "prefab": asset, "turns": int(turns), "offset": -minimum, "faces": faces, "weight": float(candidate.weight) / candidate.rotations.size()})
	var required: Array = data.get("required", [])
	for id in required:
		if not ids.has(id):
			return {"error": "Unknown required camp candidate."}
	var domains: Array = []
	for z in range(grid.y):
		for x in range(grid.x):
			var minimum := Vector3i(area.position.x + x * side, 0, area.position.y + z * side)
			var allowed: Array[int] = []
			for i in range(variants.size()):
				var variant: Dictionary = variants[i]
				var origin: Vector3i = minimum + variant.offset
				var blocked := false
				for cell in Prefab.placement(variant.prefab, origin, variant.turns):
					var p := Prefab.coordinate(cell.position)
					if p.x == aisle and p.y >= 0 and p.y < 3 and cell.voxel != Prefab.AIR:
						blocked = true
						break
					if p.x == aisle and p.y == -1 and cell.voxel == Prefab.AIR:
						blocked = true
						break
				if not blocked:
					allowed.append(i)
			if allowed.is_empty():
				return {"error": "Unsatisfiable camp definition: no module leaves the access aisle clear."}
			domains.append(allowed)
	return {"grid": grid, "side": side, "height": height, "area": area, "variants": variants, "domains": domains, "required": required, "different": data.get("different_neighbors", false)}


static func compose(kit: Dictionary, origin: Vector3i, seed: String) -> Dictionary:
	var result := WFC.new().solve(kit.grid, kit.variants, kit.domains, kit.required, kit.different, seed)
	if result.has("error"):
		return result
	var placements: Array[Dictionary] = []
	for i in range(result.choices.size()):
		var variant: Dictionary = kit.variants[result.choices[i]]
		var grid: Vector2i = kit.grid
		var tile: Vector2i = kit.area.position + Vector2i(i % grid.x, i / grid.x) * int(kit.side)
		placements.append({"origin": origin + Vector3i(tile.x, 0, tile.y) + variant.offset, "prefab": variant.prefab, "turns": variant.turns})
	return {"placements": placements}
