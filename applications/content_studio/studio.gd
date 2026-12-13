extends Control

const JsonFile = preload("res://shared/content_json.gd")
const ServerConfig = preload("res://shared/server_config.gd")
const WorldConfig = preload("res://shared/world_config.gd")

var _root := "res://content"
var _server: Dictionary = {}
var _world: Dictionary = {}
var _server_dirty := false
var _world_dirty := false
var _rendering := false
var _selected_floor := -1
var _floor_dirty := false
var _servers := OptionButton.new()
var _server_name := LineEdit.new()
var _server_seed := LineEdit.new()
var _floors := ItemList.new()
var _floor_id := LineEdit.new()
var _world_ref := OptionButton.new()
var _flags: Dictionary = {}
var _world_files := ItemList.new()
var _world_id := LineEdit.new()
var _world_name := LineEdit.new()
var _world_seed := LineEdit.new()
var _generator := OptionButton.new()
var _dimensions: Array[SpinBox] = []
var _references: Dictionary = {}
var _prefabs := TextEdit.new()
var _status := Label.new()
var _workspace := Label.new()
var _dialog := FileDialog.new()
var _confirm := ConfirmationDialog.new()
var _action: Callable
var _creating := false
var _server_file := "official.json"
var _world_file := ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_window().title = "Erelia Content Studio"
	get_tree().auto_accept_quit = false
	var margin := MarginContainer.new()
	add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["top", "bottom", "left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	var layout := VBoxContainer.new()
	margin.add_child(layout)
	var heading := Label.new()
	heading.text = "ERELIA CONTENT STUDIO  |  0.0.4"
	heading.add_theme_font_size_override("font_size", 24)
	layout.add_child(heading)
	var toolbar := HBoxContainer.new()
	layout.add_child(toolbar)
	_button(toolbar, "Create workspace", _choose_workspace.bind(true))
	_button(toolbar, "Open workspace", _choose_workspace.bind(false))
	_workspace.size_flags_horizontal = SIZE_EXPAND_FILL
	_workspace.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	toolbar.add_child(_workspace)
	var tabs := TabContainer.new()
	tabs.name = "Editors"
	tabs.size_flags_vertical = SIZE_EXPAND_FILL
	layout.add_child(tabs)
	_build_servers(tabs)
	_build_worlds(tabs)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layout.add_child(_status)
	add_child(_dialog)
	_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_dialog.dir_selected.connect(_workspace_selected)
	add_child(_confirm)
	_confirm.confirmed.connect(_confirmed)
	_open_workspace("res://content")


func _button(parent: Control, title: String, action: Callable) -> void:
	var button := Button.new()
	button.text = title
	button.pressed.connect(action)
	parent.add_child(button)


func _label(parent: Control, title: String) -> void:
	var label := Label.new()
	label.text = title
	parent.add_child(label)


func _field(parent: Control, title: String, edit: LineEdit, world: bool) -> void:
	_label(parent, title)
	parent.add_child(edit)
	edit.text_changed.connect(func(_value: String) -> void: _changed(world))


func _page(tabs: TabContainer, title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	tabs.add_child(scroll)
	var layout := VBoxContainer.new()
	layout.size_flags_horizontal = SIZE_EXPAND_FILL
	layout.add_theme_constant_override("separation", 8)
	scroll.add_child(layout)
	return layout


func _build_servers(tabs: TabContainer) -> void:
	var page := _page(tabs, "Servers")
	var top := HBoxContainer.new()
	page.add_child(top)
	_servers.size_flags_horizontal = SIZE_EXPAND_FILL
	_servers.item_selected.connect(_select_server)
	top.add_child(_servers)
	_button(top, "New server", _new_server)
	_button(top, "Save server", _save_server)
	_field(page, "Server filename (ID without extension)", _server_name, false)
	_field(page, "Server seed (empty = host default)", _server_seed, false)
	var body := HBoxContainer.new()
	page.add_child(body)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 280
	body.add_child(left)
	_label(left, "FLOORS — ordered progression")
	_floors.custom_minimum_size.y = 250
	_floors.item_selected.connect(_select_floor)
	left.add_child(_floors)
	var order := HBoxContainer.new()
	left.add_child(order)
	_button(order, "New floor", _new_floor)
	_button(order, "Up", _move_floor.bind(-1))
	_button(order, "Down", _move_floor.bind(1))
	_button(left, "Remove floor", _remove_floor)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = SIZE_EXPAND_FILL
	body.add_child(right)
	_label(right, "FLOOR CONFIGURATION")
	_label(right, "Stable floor ID")
	right.add_child(_floor_id)
	_floor_id.text_changed.connect(func(_value: String) -> void: _floor_changed())
	_label(right, "World generation file")
	right.add_child(_world_ref)
	_world_ref.item_selected.connect(func(_index: int) -> void: _floor_changed())
	for key in ServerConfig.FEATURES:
		var flag := CheckBox.new()
		flag.text = key.replace("_", " ").capitalize()
		flag.toggled.connect(func(_value: bool) -> void: _floor_changed())
		right.add_child(flag)
		_flags[key] = flag
	_button(right, "Apply floor", _apply_floor)
	_label(page, "First floor starts unlocked. Grand Dungeon completion unlocks the next floor.")
	_label(page, "Generation flags are stored now; actual generation is not implemented.")


func _build_worlds(tabs: TabContainer) -> void:
	var page := _page(tabs, "Worlds")
	var body := HBoxContainer.new()
	page.add_child(body)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 240
	body.add_child(left)
	_label(left, "WORLD FILES")
	_world_files.custom_minimum_size.y = 400
	_world_files.item_selected.connect(_select_world)
	left.add_child(_world_files)
	_button(left, "New World", _new_world)
	_button(left, "Save World", _save_world)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = SIZE_EXPAND_FILL
	body.add_child(right)
	_field(right, "World ID (filename)", _world_id, true)
	_field(right, "Display name", _world_name, true)
	_field(right, "Fixed seed (empty = derived from floor)", _world_seed, true)
	_label(right, "Generator")
	_generator.add_item("flat")
	_generator.add_item("biome")
	_generator.item_selected.connect(func(_index: int) -> void: _changed(true))
	right.add_child(_generator)
	_label(right, "World size (X, Y, Z in voxels)")
	var sizes := HBoxContainer.new()
	right.add_child(sizes)
	for axis in range(3):
		var dimension := SpinBox.new()
		dimension.min_value = 1
		dimension.max_value = 65536
		dimension.size_flags_horizontal = SIZE_EXPAND_FILL
		dimension.value_changed.connect(func(_value: float) -> void: _changed(true))
		sizes.add_child(dimension)
		_dimensions.append(dimension)
	for pair in [["biomes", "Biomes (comma-separated file references)"], ["city", "City configuration"], ["minor_dungeons", "Minor dungeons (comma-separated)"], ["grand_dungeon", "Grand Dungeon"]]:
		var edit := LineEdit.new()
		_field(right, pair[1], edit, true)
		_references[pair[0]] = edit
	_label(right, "Prefabs by biome (JSON object: biome file → prefab file list)")
	_prefabs.custom_minimum_size.y = 88
	_prefabs.text_changed.connect(func() -> void: _changed(true))
	right.add_child(_prefabs)
	_label(page, "Generation parameters are authored now; terrain and referenced asset editors follow.")


func _changed(world: bool) -> void:
	if _rendering:
		return
	if world:
		_world_dirty = true
	else:
		_server_dirty = true


func _floor_changed() -> void:
	if not _rendering:
		_floor_dirty = true
		_server_dirty = true


func _json_files(folder: String) -> Array[String]:
	var result: Array[String] = []
	for filename in DirAccess.get_files_at(_root.path_join(folder)):
		if filename.ends_with(".json"):
			result.append(filename)
	result.sort()
	return result


func _choose_workspace(create: bool) -> void:
	_guard(func() -> void:
		_creating = create
		_dialog.popup_centered_ratio(0.7))


func _workspace_selected(path: String) -> void:
	if _creating:
		for folder in ["servers", "worlds"]:
			if DirAccess.make_dir_recursive_absolute(path.path_join(folder)) not in [OK, ERR_ALREADY_EXISTS]:
				_status.text = "Cannot create workspace directories."
				return
		var names := ["servers/official.json", "worlds/world-1.json", "worlds/world-2.json", "worlds/world-3.json"]
		for name in names:
			if FileAccess.file_exists(path.path_join(name)):
				_status.text = "Workspace already contains sample filenames; nothing overwritten."
				return
		for name in names:
			var source := JsonFile.read("res://content/" + name)
			if source.has("error") or not JsonFile.write(path.path_join(name), source["data"]).is_empty():
				_status.text = "Cannot create sample workspace."
				return
	_open_workspace(path)


func _open_workspace(path: String) -> void:
	_root = path
	_workspace.text = path
	_server_dirty = false
	_floor_dirty = false
	_world_dirty = false
	_server = {}
	_world = {}
	_server_file = ""
	_world_file = ""
	_refresh_files()
	if _servers.item_count > 0:
		_servers.select(0)
		_load_server(_servers.get_item_text(0))
	else:
		_new_server()
	if _world_files.item_count > 0:
		_world_files.select(0)
		_load_world(_world_files.get_item_text(0))
	else:
		_new_world()
	_status.text = "Bundled example — create a workspace to edit." if _root.begins_with("res://") else "Workspace opened."


func _refresh_files() -> void:
	_servers.clear()
	_world_files.clear()
	for filename in _json_files("servers"):
		_servers.add_item(filename)
		if filename == _server_file:
			_servers.select(_servers.item_count - 1)
	for filename in _json_files("worlds"):
		_world_files.add_item(filename)
		if filename == _world_file:
			_world_files.select(_world_files.item_count - 1)
	_refresh_world_refs()


func _refresh_world_refs() -> void:
	var previous := _world_ref.get_item_text(_world_ref.selected) if _world_ref.selected >= 0 else ""
	_world_ref.clear()
	for filename in _json_files("worlds"):
		_world_ref.add_item("worlds/" + filename)
		if "worlds/" + filename == previous:
			_world_ref.select(_world_ref.item_count - 1)


func _select_server(index: int) -> void:
	var filename := _servers.get_item_text(index)
	if _server_dirty:
		_ask("Discard unsaved server changes?", _load_server.bind(filename))
		return
	_load_server(filename)


func _load_server(filename: String) -> void:
	var result := ServerConfig.load_file(_root.path_join("servers").path_join(filename))
	if result.has("error"):
		_status.text = result["error"]
		return
	_server_file = filename
	_server = result["data"]
	_floor_dirty = false
	_rendering = true
	_server_name.text = filename.get_basename()
	_server_seed.text = _server["seed"]
	_render_floors(0)
	_rendering = false
	_server_dirty = false
	_floor_dirty = false
	_status.text = "Server configuration loaded."


func _new_server() -> void:
	if _server_dirty:
		_ask("Discard unsaved server changes?", func() -> void:
			_server_dirty = false
			_new_server())
		return
	_server_file = ""
	_floor_dirty = false
	_server = {"version": 1, "seed": "", "floors": []}
	_server_name.text = "new-server"
	_server_seed.clear()
	_render_floors(-1)
	_server_dirty = true


func _render_floors(index: int) -> void:
	_floors.clear()
	for i in range(_server.get("floors", []).size()):
		var entry: Dictionary = _server["floors"][i]
		_floors.add_item("%02d  %s  →  %s" % [i + 1, entry["id"], entry["world"].get_file()])
	if index >= 0 and index < _floors.item_count:
		_floors.select(index)
		_select_floor(index)
	else:
		_new_floor()


func _select_floor(index: int) -> void:
	if _floor_dirty and index != _selected_floor:
		_floors.deselect_all()
		if _selected_floor >= 0:
			_floors.select(_selected_floor)
		_status.text = "Apply the current floor before selecting another."
		return
	_selected_floor = index
	var entry: Dictionary = _server["floors"][index]
	_floor_id.text = entry["id"]
	_floor_id.editable = false
	_world_ref.select(-1)
	for i in range(_world_ref.item_count):
		if _world_ref.get_item_text(i) == entry["world"]:
			_world_ref.select(i)
	for key in _flags:
		_flags[key].set_pressed_no_signal(entry["features"][key])


func _new_floor() -> void:
	if _floor_dirty:
		_status.text = "Apply the current floor first."
		return
	_selected_floor = -1
	_floors.deselect_all()
	_floor_id.editable = true
	_floor_id.clear()
	if _world_ref.item_count > 0:
		_world_ref.select(0)
	for key in _flags:
		_flags[key].set_pressed_no_signal(key == "grand_dungeon")


func _apply_floor() -> void:
	if _world_ref.selected < 0:
		_status.text = "Select a saved World file."
		return
	var candidate := _server.duplicate(true)
	var entry := ServerConfig.floor(_floor_id.text, _world_ref.get_item_text(_world_ref.selected))
	for key in _flags:
		entry["features"][key] = _flags[key].button_pressed
	var index := _selected_floor
	if index < 0:
		candidate["floors"].append(entry)
		index = candidate["floors"].size() - 1
	else:
		candidate["floors"][index] = entry
	var error := ServerConfig.validate(candidate)
	if not error.is_empty():
		_status.text = error
		return
	_server = candidate
	_floor_dirty = false
	_server_dirty = true
	_render_floors(index)
	_status.text = "Floor applied. Save server to write changes."


func _move_floor(offset: int) -> void:
	if _floor_dirty:
		_status.text = "Apply the current floor before moving it."
		return
	var destination := _selected_floor + offset
	if _selected_floor < 0 or destination < 0 or destination >= _floors.item_count:
		return
	var item: Dictionary = _server["floors"].pop_at(_selected_floor)
	_server["floors"].insert(destination, item)
	_server_dirty = true
	_render_floors(destination)


func _remove_floor() -> void:
	if _floor_dirty:
		_status.text = "Apply the current floor before removing it."
		return
	if _selected_floor < 0:
		return
	var index := _selected_floor
	_ask("Remove this floor? Existing progression may become incompatible.", func() -> void:
		_server["floors"].remove_at(index)
		_server_dirty = true
		_render_floors(mini(index, _server["floors"].size() - 1)))


func _save_server() -> void:
	if _floor_dirty:
		_apply_floor()
		if _floor_dirty:
			return
	if not _writable() or not JsonFile.valid_id(_server_name.text):
		_status.text = "Create an external workspace and enter a valid server filename."
		return
	var filename := _server_name.text + ".json"
	var path := _root.path_join("servers").path_join(filename)
	if filename != _server_file and FileAccess.file_exists(path):
		_status.text = "Server filename already exists."
		return
	_server["seed"] = _server_seed.text
	var error := ServerConfig.save_file(path, _server)
	if not error.is_empty():
		_status.text = error
		return
	_server_file = filename
	_server_dirty = false
	_refresh_files()
	_status.text = "Server saved. Restart a test server to load it."


func _select_world(index: int) -> void:
	var filename := _world_files.get_item_text(index)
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
	_render_world()
	_world_dirty = true


func _render_world() -> void:
	_rendering = true
	_world_id.text = _world["id"]
	_world_id.editable = _world_file.is_empty()
	_world_name.text = _world["name"]
	_world_seed.text = _world["seed"]
	_generator.select(0 if _world["generator"] == "flat" else 1)
	for i in range(3):
		_dimensions[i].value = _world["size"][i]
	for key in _references:
		_references[key].text = ", ".join(_world[key]) if _world[key] is Array else _world[key]
	_prefabs.text = JSON.stringify(_world["prefabs"], "  ")
	_rendering = false
	_world_dirty = false


func _split(text: String) -> Array[String]:
	var result: Array[String] = []
	for value in text.split(","):
		if not value.strip_edges().is_empty():
			result.append(value.strip_edges())
	return result


func _save_world() -> void:
	if not _writable():
		_status.text = "Create an external workspace before saving."
		return
	var data := WorldConfig.create(_world_id.text, _world_name.text)
	data["seed"] = _world_seed.text
	data["generator"] = _generator.get_item_text(_generator.selected)
	data["size"] = [int(_dimensions[0].value), int(_dimensions[1].value), int(_dimensions[2].value)]
	data["biomes"] = _split(_references["biomes"].text)
	data["minor_dungeons"] = _split(_references["minor_dungeons"].text)
	data["city"] = _references["city"].text.strip_edges()
	data["grand_dungeon"] = _references["grand_dungeon"].text.strip_edges()
	data["prefabs"] = JSON.parse_string(_prefabs.text)
	var error := WorldConfig.validate(data)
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


func _writable() -> bool:
	return not _root.begins_with("res://")


func _guard(action: Callable) -> void:
	if _server_dirty or _world_dirty:
		_ask("Discard unsaved configuration changes?", action)
	else:
		action.call()


func _ask(message: String, action: Callable) -> void:
	_action = action
	_confirm.dialog_text = message
	_confirm.popup_centered()


func _confirmed() -> void:
	if _action.is_valid():
		var action := _action
		_action = Callable()
		action.call()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_guard(func() -> void: get_tree().quit())
