extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Shape = preload("res://shared/voxel/shape.gd")
const TextureAsset = preload("res://shared/voxel/texture.gd")


static func resolve(root: String, data: Variant) -> Dictionary:
	if not data is Dictionary or data.size() != 3 or not JsonFile.valid_id(data.get("id")) or not JsonFile.valid_reference(data.get("shape"), "shapes") or not data.get("slots") is Dictionary:
		return {"error": "Invalid Voxel schema."}
	var result := Shape.load_file(root.path_join(data["shape"]))
	if result.has("error"):
		return result
	var shape: Dictionary = result["data"]
	if data["slots"].size() != shape["slots"].size():
		return {"error": "Every shape slot needs exactly one binding."}
	var materials: Dictionary = {}
	for slot in shape["slots"]:
		var binding: Variant = data["slots"].get(slot)
		if not binding is Dictionary or binding.size() != 2:
			return {"error": "Missing binding for " + slot}
		var opacity: Variant = binding.get("opacity")
		if not (opacity is int or opacity is float) or not is_finite(float(opacity)) or opacity < 0 or opacity > 1:
			return {"error": "Invalid opacity."}
		if not binding.get("texture") is String:
			return {"error": "Missing texture."}
		var loaded := TextureAsset.load_file(root, binding["texture"])
		if loaded.has("error"):
			return loaded
		materials[slot] = {"texture": loaded["data"], "opacity": opacity}
	return {"shape": shape, "materials": materials}
