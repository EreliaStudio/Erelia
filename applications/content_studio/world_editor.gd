extends ScrollContainer

const JsonFile = preload("res://shared/content_json.gd")
const ReferenceInput = preload("res://applications/content_studio/reference_input.gd")
const Composer = preload("res://shared/voxel/site_composer.gd")
const Biome = preload("res://shared/voxel/biome.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Structured = preload("res://applications/content_studio/structured_json.gd")
const Fields = preload("res://applications/content_studio/content_fields.gd")
const ServerConfig = preload("res://shared/server_config.gd")
const WorldConfig = preload("res://shared/world_config.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Overview = preload("res://applications/content_studio/world_overview.gd")
const Camp = preload("res://shared/voxel/camp_definition.gd")
const CityDefinition = preload("res://applications/server/world/city_definition.gd")

var _policy: Dictionary = {}
var _city_interval := SpinBox.new()
var _floor_cities := Structured.new()
var _policy_dirty := false
var _world: Dictionary = {}
var _world_dirty := false
var _rendering := false
const References = preload("res://applications/content_studio/asset_references.gd")
var _world_files := ItemList.new()
var _world_filter := LineEdit.new()
var _world_id := LineEdit.new()
var _world_name := LineEdit.new()
var _world_seed := LineEdit.new()
var _generator := OptionButton.new()
var _camp_count := SpinBox.new()
var _camp_definition := ReferenceInput.new()
var _dimensions: Array[SpinBox] = []
var _coast := CheckBox.new()
var _islands := VBoxContainer.new()
var _island_fields: Dictionary = {}
var _preview_seed := LineEdit.new()
var _preview_dialog := PopupPanel.new()
var _overview := Overview.new()
var _references: Dictionary = {}
var _prefabs := Structured.new()
var _city_prefabs := Structured.new()
var _city_definition := ReferenceInput.new()
var _world_file := ""
var _root := "res://content"
var _status: Label
var _confirmation: Callable


func configure(status: Label, confirmation: Callable) -> void:
	_status = status
	_confirmation = confirmation


func _ask(message: String, action: Callable) -> void:
	_confirmation.call(message, action)


func _ready() -> void:
	name = "Worlds"
	var page := VBoxContainer.new()
	page.size_flags_horizontal = SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 8)
	add_child(page)
	var progression := HBoxContainer.new()
	page.add_child(progression)
	_label(progression, "Worlds without a city between cities")
	_city_interval.min_value = 0
	_city_interval.max_value = 100
	_city_interval.value_changed.connect(func(_value: float) -> void:
		if not _rendering:
			_policy_dirty = true)
	progression.add_child(_city_interval)
	_button(progression, "Save interval", _save_policy)
	_label(page, "City on floor 1, then every N + 1 floors. Every World supports cities.")
	_label(page, "City catalog by floor (overrides the selected terrain template)")
	_floor_cities.text_changed.connect(func() -> void:
		if not _rendering:
			_policy_dirty = true)
	page.add_child(_floor_cities)
	var body := HBoxContainer.new()
	page.add_child(body)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 240
	body.add_child(left)
	_label(left, "WORLD FILES")
	_world_filter.placeholder_text = "Filter worlds"
	_world_filter.text_changed.connect(func(_value: String) -> void: _refresh_files())
	left.add_child(_world_filter)
	_world_files.custom_minimum_size.y = 290
	_world_files.item_selected.connect(_select_world)
	left.add_child(_world_files)
	_button(left, "New World", _new_world)
	_button(left, "Save World", _save_world)
	_button(left, "Copy World", duplicate_world)
	_button(left, "Rename World", _request_world_rename)
	_button(left, "Delete World", _request_world_delete)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = SIZE_EXPAND_FILL
	body.add_child(right)
	_field(right, "World ID (filename)", _world_id)
	_field(right, "Display name", _world_name)
	_field(right, "Fixed seed (optional)", _world_seed)
	var generator_row := HBoxContainer.new()
	right.add_child(generator_row)
	var generator_label := Label.new()
	generator_label.text = "Generator"
	generator_label.custom_minimum_size.x = 215
	generator_row.add_child(generator_label)
	_generator.add_item("flat")
	_generator.add_item("biome")
	_generator.add_item("floating")
	_generator.item_selected.connect(func(_index: int) -> void:
		_islands.visible = _generator.selected == 2
		_changed())
	_generator.size_flags_horizontal = SIZE_EXPAND_FILL
	generator_row.add_child(_generator)
	var sizes := HBoxContainer.new()
	right.add_child(sizes)
	var size_label := Label.new()
	size_label.text = "Size X / Y / Z (voxels)"
	size_label.custom_minimum_size.x = 215
	sizes.add_child(size_label)
	for axis in range(3):
		var dimension := SpinBox.new()
		dimension.min_value = 1
		dimension.max_value = 256 if axis == 1 else 65536
		dimension.size_flags_horizontal = SIZE_EXPAND_FILL
		dimension.value_changed.connect(func(_value: float) -> void: _changed())
		sizes.add_child(dimension)
		_dimensions.append(dimension)
	var camps := HBoxContainer.new()
	right.add_child(camps)
	_label(camps, "Camp count")
	_camp_count.max_value = 64
	_camp_count.value_changed.connect(func(_value: float) -> void: _changed())
	camps.add_child(_camp_count)
	_camp_definition.placeholder_text = "camps/default.json"
	_camp_definition.size_flags_horizontal = SIZE_EXPAND_FILL
	_camp_definition.text_changed.connect(func(_value: String) -> void: _changed())
	camps.add_child(_camp_definition)
	right.add_child(_islands)
	_coast.text = "Indented coastline"
	_coast.toggled.connect(func(_value: bool) -> void: _changed())
	_islands.add_child(_coast)
	for key in ["count", "altitude", "depth", "relief", "roughness"]:
		var row := HBoxContainer.new()
		_islands.add_child(row)
		_label(row, "Island " + key.capitalize())
		var field := SpinBox.new()
		field.size_flags_horizontal = SIZE_EXPAND_FILL
		field.min_value = 0 if key in ["relief", "roughness"] else 1
		field.max_value = {"count": 9, "altitude": 65536, "depth": 65536, "relief": 128, "roughness": 0.35}[key]
		field.step = 0.01 if key == "roughness" else 1.0
		field.value = WorldConfig.island_defaults()[key]
		field.value_changed.connect(func(_value: float) -> void: _changed())
		row.add_child(field)
		_island_fields[key] = field
	_islands.hide()
	for pair in [["biomes", "Biome files (comma-separated)"], ["minor_dungeons", "Minor dungeon files"], ["grand_dungeon", "Grand Dungeon"]]:
		var edit := ReferenceInput.new()
		_field(right, pair[1], edit)
		_references[pair[0]] = edit
	_label(right, "Prefabs by biome")
	_prefabs.text_changed.connect(func() -> void: _changed())
	right.add_child(_prefabs)
	_field(right, "City catalog (optional)", _city_definition)
	_city_definition.placeholder_text = "cities/default.json"
	_label(right, "City prefab overrides (empty uses catalog defaults)")
	_city_prefabs.text_changed.connect(func() -> void: _changed())
	right.add_child(_city_prefabs)
	_button(right, "Load default city prefab lists", _default_city_prefabs)
	_label(right, "Preview server seed")
	_preview_seed.text = "preview-seed"
	right.add_child(_preview_seed)
	_button(right, "Preview whole world", _preview_world)
	add_child(_preview_dialog)
	_preview_dialog.add_child(_overview)
	_overview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_label(page, "City placement is independent of terrain. Generation and asset editors follow.")

func open_workspace(path: String) -> void:
	_root = path
	_world_filter.text = ""
	_refresh_reference_choices()
	_floor_cities.configure(path, Fields.map(Fields.ref(["cities"]), {}, "world-1"))
	var prefab_list := Fields.array(Fields.ref(["prefabs"]))
	_prefabs.configure(path, Fields.map(prefab_list, {}, "biomes/example.json"))
	var wall_fields: Dictionary = {}
	for kind in ["corner", "straight", "joint", "gate"]:
		wall_fields[kind] = Fields.optional(prefab_list)
	_city_prefabs.configure(path, Fields.object({"buildings": Fields.optional(Fields.map(Fields.array(prefab_list))),
		"walls": Fields.optional(Fields.array(Fields.object(wall_fields)))}))
	_policy = ServerConfig.defaults()
	var loaded := ServerConfig.load_file(_root.path_join("servers/official.json"))
	if not loaded.has("error"):
		_policy = loaded["data"]
	_rendering = true
	_city_interval.value = _policy["worlds_between_cities"]
	_floor_cities.text = JSON.stringify(_policy.get("city_definitions", {}), "  ")
	_rendering = false
	_policy_dirty = false
	_world_dirty = false
	_world = {}
	_world_file = ""
	_refresh_files()
	if _world_files.item_count > 0:
		_world_files.select(0)
		_load_world(_world_files.get_item_text(0))
	else:
		_new_world()


func _refresh_files() -> void:
	_world_files.clear()
	for filename in _json_files("worlds"):
		if not _world_filter.text.is_empty() and not _world_filter.text.to_lower() in filename.to_lower():
			continue
		_world_files.add_item(filename)
		if filename == _world_file:
			_world_files.select(_world_files.item_count - 1)


func is_dirty() -> bool:
	return _world_dirty or _policy_dirty


func _changed() -> void:
	if not _rendering:
		_world_dirty = true

func _button(parent: Control, title: String, action: Callable) -> void:
	var button := Button.new()
	button.text = title
	button.pressed.connect(action)
	parent.add_child(button)


func _label(parent: Control, title: String) -> void:
	var label := Label.new()
	label.text = title
	parent.add_child(label)


func _field(parent: Control, title: String, edit: Control) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size.x = 215
	row.add_child(label)
	edit.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(edit)
	edit.text_changed.connect(func(_value: String) -> void: _changed())


func _json_files(folder: String) -> Array[String]:
	var result: Array[String] = []
	for filename in DirAccess.get_files_at(_root.path_join(folder)):
		if filename.ends_with(".json"):
			result.append(filename)
	result.sort()
	return result


func _writable() -> bool:
	return not _root.begins_with("res://")


func _select_world(index: int) -> void:
	var filename := _world_files.get_item_text(index)
	_refresh_files()
	if _world_dirty:
		_ask("Discard unsaved World changes?", _load_world.bind(filename))
		return
	_load_world(filename)


func _load_world(filename: String) -> void:
	var result := WorldConfig.load_file(_root.path_join("worlds").path_join(filename))
	if result.has("error"):
		_status.text = result["error"]
		return
	_world_file = filename
	_world = result["data"]
	_render_world()
	_status.text = "World definition loaded."


func _new_world() -> void:
	if _world_dirty:
		_ask("Discard unsaved World changes?", func() -> void:
			_world_dirty = false
			_new_world())
		return
	_world_file = ""
	_world = WorldConfig.create("new-world", "New World")
	_world["generator"] = "floating"
	_world["islands"] = WorldConfig.island_defaults()
	_render_world()
	_world_dirty = true


func duplicate_world() -> void:
	if not _writable() or _world_file.is_empty() or _world_dirty:
		_status.text = "Save the current world in a writable workspace first."
		return
	var base := _world_file.get_basename().substr(0, 17)
	var id := base + "-copy"
	var suffix := 2
	while FileAccess.file_exists(_root.path_join("worlds/" + id + ".json")):
		id = base + "-" + str(suffix)
		suffix += 1
	_world = _world.duplicate(true)
	_world.id = id
	_world_file = ""
	_refresh_files()
	_render_world()
	_world_dirty = true
	_status.text = "Copy draft — choose an ID and save."


func _world_removal_error() -> String:
	if not _writable() or _world_file.is_empty() or _world_dirty or _policy_dirty:
		return "Save the selected world and server policy first."
	return References.removal_error(_root, "worlds/" + _world_file)


func _request_world_delete() -> void:
	var error := _world_removal_error()
	if not error.is_empty():
		_status.text = error
		return
	_ask("Delete " + _world_file + "? Template selection for new servers will change.", delete_world)


func delete_world() -> void:
	var error := _world_removal_error()
	if not error.is_empty():
		_status.text = error
		return
	if DirAccess.remove_absolute(_root.path_join("worlds/" + _world_file)) != OK:
		_status.text = "Cannot delete world."
		return
	open_workspace(_root)
	_status.text = "World deleted."


func _request_world_rename() -> void:
	var error := _world_removal_error()
	if not error.is_empty():
		_status.text = error
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = "Rename unreferenced world template"
	var field := LineEdit.new()
	field.text = _world_file.get_basename()
	dialog.add_child(field)
	add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		rename_world(field.text)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(380, 110))


func rename_world(id: String) -> void:
	var error := _world_removal_error()
	if not error.is_empty():
		_status.text = error
		return
	if not JsonFile.valid_id(id):
		_status.text = "Invalid world ID."
		return
	var target := _root.path_join("worlds/" + id + ".json")
	if FileAccess.file_exists(target):
		_status.text = "World ID already exists."
		return
	var candidate := _world.duplicate(true)
	candidate.id = id
	error = WorldConfig.save_file(target, candidate)
	if not error.is_empty():
		_status.text = error
		return
	if DirAccess.remove_absolute(_root.path_join("worlds/" + _world_file)) != OK:
		DirAccess.remove_absolute(target)
		_status.text = "Cannot remove old world template."
		return
	_load_world(id + ".json")
	_refresh_files()
	_status.text = "World renamed."


func _render_world() -> void:
	_rendering = true
	_world_id.text = _world["id"]
	_world_id.editable = _world_file.is_empty()
	_world_name.text = _world["name"]
	_world_seed.text = _world["seed"]
	_camp_count.value = _world.get("camps", 0)
	_camp_definition.text = _world.get("camp_definition", "")
	_generator.select(["flat", "biome", "floating"].find(_world["generator"]))
	_islands.visible = _generator.selected == 2
	var island_settings: Dictionary = _world.get("islands", WorldConfig.island_defaults())
	_coast.button_pressed = island_settings.get("outline", "") == "coastal"
	for key in _island_fields:
		_island_fields[key].value = island_settings[key]
	for i in range(3):
		_dimensions[i].value = _world["size"][i]
	for key in _references:
		_references[key].text = ", ".join(_world[key]) if _world[key] is Array else _world[key]
	_prefabs.text = JSON.stringify(_world["prefabs"], "  ")
	_city_prefabs.text = JSON.stringify(_world.get("city_prefabs", {}), "  ")
	_city_definition.text = _world.get("city_definition", "")
	_rendering = false
	_world_dirty = false


func _split(text: String) -> Array[String]:
	var result: Array[String] = []
	for value in text.split(","):
		if not value.strip_edges().is_empty():
			result.append(value.strip_edges())
	return result


func _default_city_prefabs() -> void:
	var reference := _city_definition.text.strip_edges()
	var loaded := CityDefinition.load_file(_root, {}, CityDefinition.DEFAULT_REFERENCE if reference.is_empty() else reference)
	if loaded.has("error"):
		_status.text = str(loaded["error"])
		return
	var definition: Dictionary = loaded["data"]
	var buildings: Dictionary = {}
	for id in definition["buildings"]:
		var levels: Array = []
		for rule in definition["buildings"][id]:
			levels.append(rule.get("prefabs", [rule["prefab"]]))
		buildings[id] = levels
	_city_prefabs.text = JSON.stringify({"buildings": buildings, "walls": definition["walls"]}, "  ")
	_changed()


func _collect_world() -> Dictionary:
	var data := WorldConfig.create(_world_id.text, _world_name.text)
	data["seed"] = _world_seed.text
	if _camp_count.value > 0 or _world.has("camps"):
		data["camps"] = int(_camp_count.value)
	if not _camp_definition.text.strip_edges().is_empty():
		data["camp_definition"] = _camp_definition.text.strip_edges()
	data["generator"] = _generator.get_item_text(_generator.selected)
	data["size"] = [int(_dimensions[0].value), int(_dimensions[1].value), int(_dimensions[2].value)]
	data["biomes"] = _split(_references["biomes"].text)
	data["minor_dungeons"] = _split(_references["minor_dungeons"].text)
	data["grand_dungeon"] = _references["grand_dungeon"].text.strip_edges()
	data["prefabs"] = JSON.parse_string(_prefabs.text)
	var reference := _city_definition.text.strip_edges()
	if not reference.is_empty():
		data["city_definition"] = reference
	var city: Variant = JSON.parse_string(_city_prefabs.text)
	if city != {}:
		data["city_prefabs"] = city
	if data["generator"] == "floating":
		var settings: Dictionary = {}
		for key in _island_fields:
			settings[key] = _island_fields[key].value if key == "roughness" else int(_island_fields[key].value)
		if _coast.button_pressed:
			settings["outline"] = "coastal"
		data["islands"] = settings
	return data


func _save_world() -> void:
	if not _writable():
		_status.text = "Create an external workspace before saving."
		return
	var data := _collect_world()
	var error := WorldConfig.validate(data)
	if not error.is_empty():
		_status.text = error
		return
	for reference in data.biomes:
		var biome := Biome.load_file(_root, reference)
		if biome.has("error"):
			_status.text = str(biome.error)
			return
	for references in data.prefabs.values():
		for reference in references:
			var prefab := Prefab.load_file(_root, reference)
			if prefab.has("error"):
				_status.text = str(prefab.error)
				return
	var dungeons: Array = data.minor_dungeons.duplicate()
	if not data.grand_dungeon.is_empty():
		dungeons.append(data.grand_dungeon)
	for reference in dungeons:
		var loaded := JsonFile.read(_root.path_join(reference))
		if loaded.has("error") or not loaded.get("data") is Dictionary:
			_status.text = "Invalid dungeon reference: " + reference
			return
		var definition := Composer.new(_root).dungeon_definition(loaded.data)
		if definition.has("error"):
			_status.text = str(definition.error)
			return
	if data.has("camp_definition"):
		var campaign := Camp.load_file(_root, data.camp_definition)
		if campaign.has("error"):
			_status.text = str(campaign.error)
			return
	if data.has("city_prefabs") or data.has("city_definition"):
		var content := CityDefinition.for_world(_root, data)
		if content.has("error"):
			_status.text = str(content["error"])
			return
	var catalog := Chunk.catalog(_root)
	if catalog.has("error"):
		_status.text = str(catalog.error)
		return
	error = Terrain.new().configure(_root, data, data.seed, catalog)
	if not error.is_empty():
		_status.text = error
		return
	var filename: String = data["id"] + ".json"
	var path := _root.path_join("worlds").path_join(filename)
	if filename != _world_file and FileAccess.file_exists(path):
		_status.text = "World ID already exists."
		return
	error = WorldConfig.save_file(path, data)
	if not error.is_empty():
		_status.text = error
		return
	_world = data
	_world_file = filename
	_render_world()
	_refresh_files()
	_status.text = "World saved."


func _save_policy() -> void:
	if not _writable():
		_status.text = "Create an external workspace before saving."
		return
	var candidate := _policy.duplicate(true)
	candidate["worlds_between_cities"] = int(_city_interval.value)
	var cities: Variant = JSON.parse_string(_floor_cities.text)
	if not cities is Dictionary:
		_status.text = "Expected a JSON map of city catalogs by floor."
		return
	candidate.erase("city_definitions")
	if not cities.is_empty():
		candidate["city_definitions"] = cities
	var validation := ServerConfig.validate(candidate)
	if not validation.is_empty():
		_status.text = validation
		return
	for reference in cities.values():
		var loaded := CityDefinition.load_file(_root, {}, reference)
		if loaded.has("error"):
			_status.text = str(loaded["error"])
			return
	var folder := _root.path_join("servers")
	if DirAccess.make_dir_recursive_absolute(folder) not in [OK, ERR_ALREADY_EXISTS]:
		_status.text = "Cannot create policy directory."
		return
	var error := ServerConfig.save_file(folder.path_join("official.json"), candidate)
	if error.is_empty():
		_policy = candidate
		_policy_dirty = false
	_status.text = "City progression policy saved for new servers." if error.is_empty() else error


func _preview_world() -> void:
	var data := _collect_world()
	var error := WorldConfig.validate(data)
	if not error.is_empty():
		_status.text = error
		return
	var catalog := Chunk.catalog(_root)
	if catalog.has("error"):
		_status.text = str(catalog["error"])
		return
	var seed := JSON.stringify([_preview_seed.text, data["id"]]).sha256_text() if data["seed"].is_empty() else JSON.stringify(["fixed", data["seed"]]).sha256_text()
	var terrain := Terrain.new()
	error = terrain.configure(_root, data, seed, catalog)
	if not error.is_empty():
		_status.text = error
		return
	_overview.generate(terrain)
	if DisplayServer.get_name() != "headless":
		_preview_dialog.popup_centered(Vector2i(850, 580))
	_status.text = "World overview generated from the same column sampler as the server."


func _refresh_reference_choices() -> void:
	_camp_definition.configure(_root, "camps")
	_city_definition.configure(_root, "cities")
	for field in _references:
		_references[field].configure(_root, "biomes" if field == "biomes" else "dungeons", field != "grand_dungeon")
