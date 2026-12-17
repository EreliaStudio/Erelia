extends RefCounted

# Fixture selection only: no procedural population or player roster system.
const JsonFile = preload("res://shared/content_json.gd")
const Definition = preload("res://shared/entities/entity_definition.gd")
const Behavior = preload("res://shared/entities/monster_behavior.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
const KINDS := ["hero", "npc", "monster"]
const PATH := "entities/fixtures.json"


static func defaults() -> Dictionary:
	var profile := Profile.new()
	var result := {"version": 1, "monster_behavior": "behaviors/monster.json", "monster_profile": {
		"radius": profile.radius, "height": profile.height, "step_height": profile.step_height, "floor_normal": profile.floor_normal}}
	for kind in KINDS:
		result[kind] = {"model_id": kind, "display_name": kind.capitalize()}
	return result


static func profile(data: Dictionary) -> Profile:
	var raw: Variant = data.get("monster_profile")
	if not raw is Dictionary or raw.size() != 4:
		return null
	for key in ["radius", "height", "step_height", "floor_normal"]:
		var value: Variant = raw.get(key)
		if not (value is int or value is float) or not is_finite(float(value)):
			return null
	var result := Profile.new(raw.radius, raw.height, raw.step_height, raw.floor_normal)
	return result if result.valid() else null


static func definition(data: Dictionary, kind: String) -> Definition:
	return Definition.new(kind, kind, data[kind].model_id, data[kind].display_name)


static func validate(data: Variant) -> String:
	if not data is Dictionary or data.get("version") != 1 or data.size() != 6:
		return "Invalid entity fixture catalog."
	for kind in KINDS:
		var raw: Variant = data.get(kind)
		if not raw is Dictionary or raw.size() != 2 or not JsonFile.valid_id(raw.get("model_id")) or not JsonFile.valid_name(raw.get("display_name")):
			return "Invalid entity fixture: " + kind
	if profile(data) == null:
		return "Invalid monster physical profile. Height must accommodate the capsule diameter."
	if not JsonFile.valid_reference(data.get("monster_behavior"), "behaviors"):
		return "Invalid monster behavior reference."
	return ""


static func load_config(root: String) -> Dictionary:
	var path := root.path_join(PATH)
	if not FileAccess.file_exists(path):
		return defaults()
	var loaded := JsonFile.read(path)
	if loaded.has("error"):
		return loaded
	var error := validate(loaded.data)
	return loaded.data if error.is_empty() else {"error": error}
