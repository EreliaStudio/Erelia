extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Portal = preload("res://shared/voxel/portal_layout.gd")


static func create(id: String) -> Dictionary:
	return {"version": 1, "id": id, "height": {"minimum": 8, "maximum": 16, "frequency": 0.035, "octaves": 3},
		"strata": [
			{"thickness": "fixed", "minimum": 1, "maximum": 1, "frequency": 0.08,
				"distribution": "weighted", "materials": [{"voxel": "voxels/grass-block.json", "weight": 1}]},
			{"thickness": "variable", "minimum": 2, "maximum": 4, "frequency": 0.08,
				"distribution": "perlin", "materials": [{"voxel": "voxels/dirt-block.json", "weight": 1}]},
			{"thickness": "infinite", "minimum": 1, "maximum": 1, "frequency": 0.08,
				"distribution": "weighted", "materials": [{"voxel": "voxels/stone-block.json", "weight": 1}]}
		], "prefabs": [], "sub_biomes": []}


static func rule() -> Dictionary:
	return {"choices": [{"prefab": "prefabs/tree.json", "weight": 1}], "spacing": 8,
		"jitter": 2, "probability": 0.7, "rotations": [0, 1, 2, 3]}


static func _number(value: Variant, low: float, high: float) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= low and value <= high


static func _integer(value: Variant, low: int, high: int) -> bool:
	return _number(value, low, high) and value == int(value)


static func _choices(root: String, choices: Variant, key: String, folder: String, checked: Dictionary) -> String:
	if not choices is Array or choices.is_empty() or choices.size() > 128:
		return "Expected 1–128 weighted choices."
	var total := 0.0
	for choice in choices:
		if not choice is Dictionary or choice.size() != 2 or not JsonFile.valid_reference(choice.get(key), folder) or not _number(choice.get("weight"), 0, 1000000):
			return "Invalid " + key + " choice."
		var reference: String = choice[key]
		total += float(choice["weight"])
		if checked.has(reference):
			continue
		var loaded := Prefab.load_file(root, reference) if key == "prefab" else JsonFile.read(root.path_join(reference))
		if loaded.has("error"):
			return str(loaded["error"])
		if key == "voxel":
			if not loaded["data"] is Dictionary or loaded["data"].get("id") != reference.get_file().get_basename():
				return "Invalid voxel ID."
			var resolved := Definition.resolve_geometry(root, loaded["data"])
			if resolved.has("error"):
				return str(resolved["error"])
		checked[reference] = true
	return "" if total > 0 else "At least one weight must be positive."


static func _validate_local(root: String, data: Variant) -> String:
	if not data is Dictionary or data.size() != 5 + int(data.has("sub_biomes")) + int(data.has("portal_prefab")) or data.get("version") != 1 or not JsonFile.valid_id(data.get("id")):
		return "Invalid Biome schema."
	var height: Variant = data.get("height")
	if not height is Dictionary or height.size() != 4 or not _integer(height.get("minimum"), 1, 65536) or not _integer(height.get("maximum"), 1, 65536) or height["minimum"] > height["maximum"] or not _number(height.get("frequency"), 0.00001, 1) or not _integer(height.get("octaves"), 1, 8):
		return "Invalid height range or noise."
	var strata: Variant = data.get("strata")
	if not strata is Array or strata.is_empty() or strata.size() > 64:
		return "Expected 1–64 strata."
	var checked: Dictionary = {}
	for index in range(strata.size()):
		var layer: Variant = strata[index]
		if not layer is Dictionary or layer.size() != 6 or not layer.get("thickness") in ["fixed", "variable", "infinite"] or not layer.get("distribution") in ["weighted", "perlin"] or not _number(layer.get("frequency"), 0.00001, 1):
			return "Invalid stratum."
		if not _integer(layer.get("minimum"), 1, 65536) or not _integer(layer.get("maximum"), 1, 65536) or layer["minimum"] > layer["maximum"]:
			return "Invalid stratum thickness range."
		if layer["thickness"] == "infinite" and index != strata.size() - 1:
			return "Only the final stratum may be infinite."
		var error := _choices(root, layer.get("materials"), "voxel", "voxels", checked)
		if not error.is_empty():
			return error
	var rules: Variant = data.get("prefabs")
	if not rules is Array or rules.size() > 64:
		return "Expected up to 64 prefab rules."
	for entry in rules:
		if not entry is Dictionary or entry.size() != 5 or not _integer(entry.get("spacing"), 1, 65536) or not _integer(entry.get("jitter"), 0, int(entry["spacing"]) - 1) or not _number(entry.get("probability"), 0, 1):
			return "Invalid prefab spacing, jitter or probability."
		var rotations: Variant = entry.get("rotations")
		if not rotations is Array or rotations.is_empty() or rotations.size() > 4:
			return "Select at least one rotation."
		var seen: Dictionary = {}
		for rotation in rotations:
			if not _integer(rotation, 0, 3) or seen.has(int(rotation)):
				return "Invalid or duplicate rotation."
			seen[int(rotation)] = true
		var error := _choices(root, entry.get("choices"), "prefab", "prefabs", checked)
		if not error.is_empty():
			return error
	if data.has("portal_prefab"):
		var reference: Variant = data["portal_prefab"]
		if not JsonFile.valid_reference(reference, "prefabs"):
			return "Invalid portal prefab reference."
		var portal := Prefab.load_file(root, reference)
		if portal.has("error"):
			return str(portal["error"])
		var error := Portal.validate_prefab(portal["data"], Portal.trigger_references(root))
		if not error.is_empty():
			return error
	var children: Variant = data.get("sub_biomes", [])
	if not children is Array or children.size() > 64:
		return "Expected up to 64 sub-biomes."
	var references: Dictionary = {}
	for child in children:
		if not child is Dictionary or child.size() != 4 or not JsonFile.valid_reference(child.get("biome"), "biomes") or not _number(child.get("weight"), 0, 1000000) or not _number(child.get("frequency"), 0.00001, 1) or not _number(child.get("transition"), 0, 65536):
			return "Invalid sub-biome rule."
		if references.has(child["biome"]):
			return "Duplicate sub-biome reference."
		references[child["biome"]] = true
	return ""


static func validate(root: String, data: Variant) -> String:
	return resolve(root, data).get("error", "")


# Resolve each file once; postorder is reversed for parent-first propagation.
static func resolve(root: String, data: Variant) -> Dictionary:
	var definitions: Dictionary = {}
	var active: Dictionary = {}
	var order: Array[String] = []
	var error := _visit(root, data, definitions, active, order, 0)
	if not error.is_empty():
		return {"error": error}
	order.reverse()
	return {"definitions": definitions, "order": order}


static func _visit(root: String, data: Variant, definitions: Dictionary, active: Dictionary, order: Array[String], depth: int) -> String:
	if not data is Dictionary or not JsonFile.valid_id(data.get("id")):
		return "Invalid biome identity."
	var id: String = data["id"]
	if active.has(id):
		return "Circular sub-biome reference: " + id
	if definitions.has(id):
		return ""
	if depth > 32 or definitions.size() >= 256:
		return "Biome hierarchy exceeds the supported graph complexity."
	var error := _validate_local(root, data)
	if not error.is_empty():
		return id + ": " + error
	active[id] = true
	definitions[id] = data
	for rule in data.get("sub_biomes", []):
		var reference: String = rule["biome"]
		var child_id := reference.get_file().get_basename()
		if active.has(child_id):
			return "Circular sub-biome reference: " + child_id
		if definitions.has(child_id):
			continue
		var loaded := JsonFile.read(root.path_join(reference))
		if loaded.has("error"):
			return str(loaded["error"])
		if not loaded["data"] is Dictionary or loaded["data"].get("id") != child_id:
			return "Biome ID must match filename: " + reference
		error = _visit(root, loaded["data"], definitions, active, order, depth + 1)
		if not error.is_empty():
			return error
	active.erase(id)
	order.append(id)
	return ""


static func load_file(root: String, reference: String) -> Dictionary:
	if not JsonFile.valid_reference(reference, "biomes"):
		return {"error": "Invalid Biome reference."}
	var loaded := JsonFile.read(root.path_join(reference))
	if loaded.has("error"):
		return loaded
	var error := validate(root, loaded["data"])
	if error.is_empty() and loaded["data"]["id"] != reference.get_file().get_basename():
		error = "Biome ID must match filename."
	return loaded if error.is_empty() else {"error": error}
