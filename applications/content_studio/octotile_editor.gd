extends "res://applications/content_studio/asset_editor.gd"

const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")

var _kind := OptionButton.new()
var _materials: Dictionary = {}
var _quadrants := TextEdit.new()
var _octants := TextEdit.new()


func _init() -> void:
	folder = "octotiles"
	name = "Octotiles"


func build_fields() -> void:
	label(inspector, "Octotile type")
	_kind.add_item("Corridor")
	_kind.add_item("Room")
	inspector.add_child(_kind)
	_kind.item_selected.connect(func(_index: int) -> void: changed())
	for field in ["floor", "wall", "ceiling", "rim"]:
		label(inspector, field.capitalize() + " voxel reference")
		var input := LineEdit.new()
		inspector.add_child(input)
		_materials[field] = input
		input.text_changed.connect(func(_value: String) -> void: changed())
	label(inspector, "Horizontal quadrants (corridors only): JSON mask → prefab variant list, e.g. door-closed. Size 3 × 7 × 3.")
	_json_field(_quadrants)
	label(inspector, "Vertical octants: JSON mask → prefab variant list, e.g. bottom-door-closed-open, shaft-bottom. Size 3 × 3 × 3.")
	_json_field(_octants)


func _json_field(field: TextEdit) -> void:
	field.custom_minimum_size.y = 130
	inspector.add_child(field)
	field.text_changed.connect(changed)


func default_data() -> Dictionary:
	var result := Octotile.default_profile("corridor")
	result.version = 1
	return result


func render_fields() -> void:
	_kind.select(0 if data.type == "corridor" else 1)
	for field in _materials:
		_materials[field].text = data.materials[field]
	_quadrants.text = JSON.stringify(data.get("quadrants", {}), "  ")
	_octants.text = JSON.stringify(data.get("octants", {}), "  ")


func collect() -> Dictionary:
	var result := data.duplicate(true)
	result.version = 1
	result.type = "corridor" if _kind.selected == 0 else "room"
	result.materials = {}
	for field in _materials:
		result.materials[field] = _materials[field].text.strip_edges()
	result.quadrants = JSON.parse_string(_quadrants.text)
	result.octants = JSON.parse_string(_octants.text)
	return result


func validate(candidate: Dictionary) -> String:
	return Octotile.validate_definition(workspace, candidate).get("error", "")
