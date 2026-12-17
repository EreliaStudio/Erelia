extends "res://applications/content_studio/asset_editor.gd"

const Fields = preload("res://applications/content_studio/content_fields.gd")
const Structured = preload("res://applications/content_studio/structured_json.gd")
const Preview = preload("res://applications/content_studio/dungeon_preview.gd")
const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")

var _kind := OptionButton.new()
var _materials: Dictionary = {}
var _quadrants := Structured.new()
var _octants := Structured.new()
var _pattern := OptionButton.new()
var _seed := LineEdit.new()
var _preview := Preview.new()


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
	label(inspector, "Horizontal quadrants (corridors only): Mask → prefab variant list, e.g. door-closed. Size 3 × 7 × 3.")
	_json_field(_quadrants)
	label(inspector, "Vertical octants: Mask → prefab variant list, e.g. bottom-door-closed-open, shaft-bottom. Size 3 × 3 × 3.")
	_json_field(_octants)
	label(inspector, "Preview assembled connectivity")
	for pattern in ["Closed", "Straight", "Corner", "T-junction", "Cross", "Downward opening", "Vertical shaft", "Open room"]:
		_pattern.add_item(pattern)
	inspector.add_child(_pattern)
	_seed.text = "octotile-preview"
	inspector.add_child(_seed)
	button(inspector, "Preview Octotile", generate_preview)
	_preview.size_flags_horizontal = SIZE_EXPAND_FILL
	_preview.custom_minimum_size.x = 320
	add_child(_preview)


func _json_field(field: Control) -> void:
	inspector.add_child(field)
	field.text_changed.connect(changed)


func default_data() -> Dictionary:
	var result := Octotile.default_profile("corridor")
	result.version = 1
	return result


func render_fields() -> void:
	var variants := Fields.map(Fields.array(Fields.ref(["prefabs"]), [], 32), {}, "Connectivity mask")
	_quadrants.configure(workspace, variants)
	_octants.configure(workspace, variants)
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


func generate_preview() -> void:
	var profile := Octotile.validate_definition(workspace, collect())
	if profile.has("error"):
		_preview.clear(profile.error)
		status.text = profile.error
		return
	var faces: Dictionary = {}
	var patterns := [[], [Vector3i.LEFT, Vector3i.RIGHT], [Vector3i.RIGHT, Vector3i.FORWARD],
		[Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD], Octotile.SIDES,
		[Vector3i.LEFT, Vector3i.DOWN], [Vector3i.UP, Vector3i.DOWN], Octotile.SIDES]
	for direction: Vector3i in patterns[_pattern.selected]:
		faces[direction] = "open" if direction.y != 0 or _pattern.selected == 7 else "door"
	var volume: bool = profile.type == "room" or _pattern.selected in [5, 6]
	var prefab := Octotile.compose(profile, faces, _seed.text, volume, _pattern.selected == 6)
	_preview.show_placements(workspace, [{"origin": Vector3i.ZERO, "prefab": prefab}], profile.id + " | " + _pattern.get_item_text(_pattern.selected))
