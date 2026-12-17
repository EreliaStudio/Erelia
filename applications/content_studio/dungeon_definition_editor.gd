extends "res://applications/content_studio/asset_editor.gd"

const Composer = preload("res://shared/voxel/site_composer.gd")
const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")

var _fields: Dictionary = {}
var _numbers: Dictionary = {}


func _init() -> void:
	folder = "dungeons"
	name = "Dungeon Definitions"


func build_fields() -> void:
	for field in ["room_count", "floors"]:
		label(inspector, field.capitalize())
		var number := SpinBox.new()
		number.min_value = 1
		number.max_value = 64
		number.step = 1
		inspector.add_child(number)
		number.value_changed.connect(func(_value: float) -> void: changed())
		_numbers[field] = number
	var labels := {
		"required": "Required room slots (JSON array of {id, variants}; one room per entry)",
		"rooms": "Filler rooms (JSON reference list)",
		"end": "Final / boss room variants (JSON reference list)",
		"sequence": "Ordered legacy rooms (JSON reference list)",
		"corridors": "Corridor Octotile definitions (JSON reference list)",
		"room_octotiles": "Room Octotile definitions (JSON reference list)",
	}
	for field in labels:
		label(inspector, labels[field])
		var input := TextEdit.new()
		input.custom_minimum_size.y = 90
		inspector.add_child(input)
		input.text_changed.connect(changed)
		_fields[field] = input


func default_data() -> Dictionary:
	return {"id": "new-dungeon", "room_count": 5, "floors": 1, "required": [],
		"rooms": ["prefabs/room-hall.json"], "end": ["prefabs/room-end.json"], "sequence": []}


# Historical dungeon definitions use their filename as ID.
func load_asset(target: String) -> void:
	var loaded := JsonFile.read(workspace.path_join(folder).path_join(target))
	var candidate: Variant = loaded.get("data")
	if not candidate is Dictionary or candidate.get("id", target.get_basename()) != target.get_basename():
		status.text = "Invalid dungeon definition."
		return
	var error := validate(candidate)
	if not error.is_empty():
		status.text = error
		return
	data = candidate
	data.id = target.get_basename()
	filename = target
	dirty = false
	refresh()
	render()


func render_fields() -> void:
	for field in _numbers:
		_numbers[field].value = data.get(field, 1)
	for field in ["required", "rooms", "end", "sequence"]:
		var value: Variant = data.get(field, [])
		_fields[field].text = JSON.stringify([value] if value is String else value, "  ")
	var pools: Dictionary = data.get("octotiles", {})
	_fields.corridors.text = JSON.stringify(pools.get("corridors", _available("corridor")), "  ")
	_fields.room_octotiles.text = JSON.stringify(pools.get("rooms", _available("room")), "  ")


func _available(kind: String) -> Array:
	var result: Array = []
	for reference in Octotile.DEFAULTS[kind]:
		if FileAccess.file_exists(workspace.path_join(reference)):
			result.append(reference)
	return result


func collect() -> Dictionary:
	var result := data.duplicate(true)
	for field in _numbers:
		result[field] = int(_numbers[field].value)
	for field in ["required", "rooms", "end", "sequence"]:
		result[field] = JSON.parse_string(_fields[field].text)
	result.octotiles = {}
	for field in ["corridors", "room_octotiles"]:
		var value: Variant = JSON.parse_string(_fields[field].text)
		if value is Array and value.is_empty() and _available("corridor" if field == "corridors" else "room").is_empty():
			continue # Retain legacy fallback for older external workspaces.
		result.octotiles["corridors" if field == "corridors" else "rooms"] = value
	return result


func validate(candidate: Dictionary) -> String:
	if not JsonFile.valid_id(candidate.get("id", "legacy")):
		return "Invalid dungeon ID."
	return Composer.new(workspace).dungeon_definition(candidate).get("error", "")
