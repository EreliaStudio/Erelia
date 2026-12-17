extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const HERO := "hero"
const NPC := "npc"
const MONSTER := "monster"

var id: String
var kind: String
var model_id: String
var display_name: String


func _init(identifier: String, entity_kind: String, model: String, label: String) -> void:
	id = identifier
	kind = entity_kind
	model_id = model
	display_name = label


func is_valid() -> bool:
	return validate({"id": id, "kind": kind, "model_id": model_id, "display_name": display_name}).is_empty()


static func validate(value: Variant) -> String:
	if not value is Dictionary or value.size() != 4:
		return "Expected an entity definition with four fields."
	if not JsonFile.valid_id(value.get("id")) or not JsonFile.valid_id(value.get("model_id")):
		return "Invalid entity or model identifier."
	if value.get("kind") not in [HERO, NPC, MONSTER]:
		return "Unknown entity kind."
	if not JsonFile.valid_name(value.get("display_name")):
		return "Invalid entity display name."
	return ""


static func load_file(path: String) -> Dictionary:
	var result := JsonFile.read(path)
	if result.has("error"):
		return result
	var data: Variant = result["data"]
	var error := validate(data)
	if not error.is_empty():
		return {"error": error}
	return {"data": data}
