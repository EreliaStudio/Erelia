extends ScrollContainer

const JsonFile = preload("res://shared/content_json.gd")
const ServerConfig = preload("res://shared/server_config.gd")

var _server: Dictionary = {}
var _server_dirty := false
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
var _server_file := "official.json"
var _root := "res://content"
var _status: Label
var _confirmation: Callable


func configure(status: Label, confirmation: Callable) -> void:
	_status = status
	_confirmation = confirmation


func _ask(message: String, action: Callable) -> void:
	_confirmation.call(message, action)


func _ready() -> void:
	name = "Servers"
	var page := VBoxContainer.new()
	page.size_flags_horizontal = SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 8)
	add_child(page)
	var top := HBoxContainer.new()
	page.add_child(top)
	_servers.size_flags_horizontal = SIZE_EXPAND_FILL
	_servers.item_selected.connect(_select_server)
	top.add_child(_servers)
	_button(top, "New server", _new_server)
	_button(top, "Save server", _save_server)
	_field(page, "Server filename (ID without extension)", _server_name)
	_field(page, "Server seed (empty = host default)", _server_seed)
	var body := HBoxContainer.new()
	page.add_child(body)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 280
	body.add_child(left)
	_label(left, "FLOORS — ordered progression")
	_floors.custom_minimum_size.y = 180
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
	var flags_grid := GridContainer.new()
	flags_grid.columns = 2
	right.add_child(flags_grid)
	for key in ServerConfig.FEATURES:
		var flag := CheckBox.new()
		flag.text = key.replace("_", " ").capitalize()
		flag.toggled.connect(func(_value: bool) -> void: _floor_changed())
		flags_grid.add_child(flag)
		_flags[key] = flag
	_button(right, "Apply floor", _apply_floor)
	_label(page, "First floor starts unlocked. Grand Dungeon completion unlocks the next floor.")
	_label(page, "Generation flags are stored now; actual generation is not implemented.")

func open_workspace(path: String) -> void:
	_root = path
	_server_dirty = false
	_floor_dirty = false
	_server = {}
	_server_file = ""
	_refresh_files()
	if _servers.item_count > 0:
		_servers.select(0)
		_load_server(_servers.get_item_text(0))
	else:
		_new_server()


func _refresh_files() -> void:
	_servers.clear()
	for filename in _json_files("servers"):
		_servers.add_item(filename)
		if filename == _server_file:
			_servers.select(_servers.item_count - 1)
	_refresh_world_refs()


func is_dirty() -> bool:
	return _server_dirty


func _changed() -> void:
	if not _rendering:
		_server_dirty = true

func _button(parent: Control, title: String, action: Callable) -> void:
	var button := Button.new()
	button.text = title
	button.pressed.connect(action)
	parent.add_child(button)


func _label(parent: Control, title: String) -> void:
	var label := Label.new()
	label.text = title
	parent.add_child(label)


func _field(parent: Control, title: String, edit: LineEdit) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size.x = 290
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


func _floor_changed() -> void:
	if not _rendering:
		_floor_dirty = true
		_server_dirty = true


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
	_floors.select(index)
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
