extends "res://applications/content_studio/asset_editor.gd"

const Fields = preload("res://applications/content_studio/content_fields.gd")
const Structured = preload("res://applications/content_studio/structured_json.gd")
const Composer = preload("res://shared/voxel/site_composer.gd")
const Sites = preload("res://shared/voxel/world_sites.gd")
const Preview = preload("res://applications/content_studio/dungeon_preview.gd")
const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")

var _fields: Dictionary = {}
var _numbers: Dictionary = {}
var _junctions := CheckBox.new()
var _seed := LineEdit.new()
var _preview := Preview.new()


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
		"entrance": "Entrance room variants (optional)",
		"required": "Required room slots (one room per slot)",
		"rooms": "Filler rooms",
		"end": "Final / boss room variants",
		"sequence": "Ordered legacy rooms",
		"corridors": "Corridor Octotile definitions",
		"room_octotiles": "Room Octotile definitions",
		"decoration": "Decoration profiles by slot / room ID / default (prefabs, count, probability, surfaces, rotations, spacing, clearance, points, regions, excluded, protected_regions)",
	}
	for field in labels:
		label(inspector, labels[field])
		var input := Structured.new()
		inspector.add_child(input)
		input.text_changed.connect(changed)
		_fields[field] = input
	_junctions.text = "Allow corridors to branch at existing flat passages"
	inspector.add_child(_junctions)
	_junctions.toggled.connect(func(_value: bool) -> void: changed())
	label(inspector, "Dungeon preview seed")
	_seed.text = "composite-0"
	inspector.add_child(_seed)
	button(inspector, "Generate dungeon preview", generate_preview)
	_preview.size_flags_horizontal = SIZE_EXPAND_FILL
	_preview.custom_minimum_size.x = 320
	add_child(_preview)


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
	var room := Fields.ref(["rooms", "prefabs"])
	var pool := Fields.array(room, [], 128)
	for name in ["entrance", "rooms", "end", "sequence"]:
		_fields[name].configure(workspace, pool)
	_fields.required.configure(workspace, Fields.array(Fields.object({"id": Fields.text("slot"), "variants": pool})))
	for name in ["corridors", "room_octotiles"]:
		_fields[name].configure(workspace, Fields.array(Fields.ref(["octotiles"]), [], 32))
	var axis := Fields.integer(0, 0, 6)
	var point := Fields.tuple([axis, axis, axis], [0, 0, 0], ["X", "Y", "Z"])
	var region := Fields.object({"min": point, "max": point})
	_fields.decoration.configure(workspace, Fields.map(Fields.object({
		"prefabs": Fields.array(Fields.ref(["prefabs"])), "count": Fields.integer(1, 0, 32),
		"probability": Fields.real(1.0, 0.0, 1.0), "spacing": Fields.integer(0, 0, 6),
		"clearance": Fields.integer(0, 0, 2), "automatic": Fields.toggle(true),
		"surfaces": Fields.array(Fields.choices(["floor", "ceiling", "west", "east", "north", "south"], "floor"), ["floor"]),
		"rotations": Fields.array(Fields.choices([0, 1, 2, 3], 0), [0, 1, 2, 3], 4),
		"points": Fields.array(point), "excluded": Fields.array(point),
		"regions": Fields.array(region, [], 32), "protected_regions": Fields.array(region, [], 32)})))
	for field in _numbers:
		_numbers[field].value = data.get(field, 1)
	for field in ["entrance", "required", "rooms", "end", "sequence"]:
		var value: Variant = data.get(field, [])
		_fields[field].text = JSON.stringify([value] if value is String else value, "  ")
	_junctions.button_pressed = data.get("junctions", false)
	_fields.decoration.text = JSON.stringify(data.get("decoration", {}), "  ")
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
	for field in ["entrance", "required", "rooms", "end", "sequence"]:
		result[field] = JSON.parse_string(_fields[field].text)
	result.junctions = _junctions.button_pressed
	result.decoration = JSON.parse_string(_fields.decoration.text)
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


func generate_preview() -> void:
	var candidate := collect()
	var kit := Composer.new(workspace).dungeon_definition(candidate)
	if kit.has("error"):
		_preview.clear(kit.error)
		status.text = kit.error
		return
	var result := Sites.new().preview_dungeon(workspace, kit, _seed.text)
	if result.has("error"):
		_preview.clear(result.error)
		status.text = result.error
		return
	var site: Dictionary = result.site
	_preview.show_placements(workspace, result.placements,
		"Seed %s | %d rooms | %d junctions | %d decorations | %d rejected placements | Final composite: %s" % [_seed.text, site.rooms, site.junctions.size(), site.decorations.size(), site.decoration_rejected, str(site.chambers.back().composite)])
	status.text = "Dungeon preview generated."
