extends "res://applications/content_studio/catalog_editor.gd"

const City = preload("res://applications/server/world/city_definition.gd")
const Walls = preload("res://applications/server/world/city_walls.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")


func _init() -> void:
	folder = "cities"
	name = "Cities"


func build_fields() -> void:
	label(inspector, "Hall parcel: %s | Other buildings: %s. Wall and road levels follow the Guild Hall." % [Layout.HALL_SIZE, Layout.BUILDING_SIZE])
	super.build_fields()


func default_data() -> Dictionary:
	var initial: Dictionary = JsonFile.read("res://content/cities/default.json").data
	initial.id = "new-city"
	return initial


func field_schema() -> Dictionary:
	var prefab := Fields.ref(["prefabs"])
	var level := Fields.object({"prefabs": Fields.array(prefab, [""], 32), "requires": Fields.map(Fields.integer(1, 1, 16)), "cost": Fields.map(Fields.integer(1, 1, 1000000))})
	var wall_fields: Dictionary = {}
	for kind in Walls.SIZES:
		wall_fields[kind] = Fields.array(prefab, [""], 32)
	var road := Fields.object({"width": Fields.choices([3, 5], 3), "material": Fields.ref(["voxels"], "voxels/dirt-block.json")})
	return Fields.object({"cart": prefab, "buildings": Fields.map(Fields.array(level, [], 16)),
		"interactions": Fields.map(Fields.map(Fields.text(), {}, "Marker ID"), {}, "Building or cart ID"),
		"walls": Fields.array(Fields.object(wall_fields), [], 16), "roads": Fields.array(road, [], 16)})


func editable_data(source: Dictionary) -> Dictionary:
	var result := source.duplicate(true)
	for levels in result.buildings.values():
		for level in levels:
			level.prefabs = level.get("prefabs", [level.get("prefab", "")])
	if not result.has("roads"):
		var roads := City.validate_roads(workspace, result)
		result.roads = roads.get("data", [])
	result.interactions = result.get("interactions", {})
	return result


func collect() -> Dictionary:
	var result := super.collect()
	for levels in result.buildings.values():
		for level in levels:
			# The runtime's legacy single-reference path requires the first choice.
			level.prefab = level.prefabs[0] if not level.prefabs.is_empty() else ""
	return result


func validate(candidate: Dictionary) -> String:
	if not JsonFile.valid_id(candidate.get("id")):
		return "Invalid city ID."
	return City.validate(workspace, candidate).get("error", "")
