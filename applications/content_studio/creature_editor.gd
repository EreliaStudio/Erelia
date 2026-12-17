extends HBoxContainer
const Creature = preload("res://shared/entities/creature_view.gd")
const Behavior = preload("res://shared/entities/monster_behavior.gd")
const JsonFile = preload("res://shared/content_json.gd")

var _root := ""
var _definition: Dictionary = {}
var _dirty := false
var _creature: Creature
var _scene := Node3D.new()
var _camera := Camera3D.new()
var _parts := OptionButton.new()
var _animations := OptionButton.new()
var _clip_names := OptionButton.new()
var _import_accessory := false
var _files := OptionButton.new()
var _scale: Array[SpinBox] = []
var _message := Label.new()
var _dialog := FileDialog.new()
var _id := LineEdit.new()
var _socket := LineEdit.new()
var _asset := LineEdit.new()
var _updating := false
var _behavior := TextEdit.new()
var _behavior_dirty := false


func _ready() -> void:
	name = "Creatures"
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.x = 320
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	var controls := VBoxContainer.new()
	controls.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(controls)
	_id.placeholder_text = "Creature ID"
	controls.add_child(_id)
	controls.add_child(_files)
	_files.item_selected.connect(_load_selected)
	_button(controls, "Import GLB / glTF", func() -> void: _import_accessory = false; _dialog.popup_centered_ratio(0.7))
	_button(controls, "Save creature", _save)
	_button(controls, "Discard edits", func() -> void: open_workspace(_root.get_base_dir()))
	controls.add_child(_parts)
	_parts.item_selected.connect(_select_part)
	for axis in ["Width (X)", "Height (Y)", "Depth (Z)"]:
		var spin := SpinBox.new()
		spin.prefix = axis + " "
		spin.min_value = 0.1
		spin.max_value = 4.0
		spin.step = 0.05
		spin.value = 1.0
		spin.value_changed.connect(_resize)
		controls.add_child(spin)
		_scale.append(spin)
	_socket.placeholder_text = "Socket ID"
	controls.add_child(_socket)
	_button(controls, "Define socket on selected node", _define_socket)
	_asset.placeholder_text = "Accessory GLB filename"
	controls.add_child(_asset)
	_button(controls, "Import accessory", func() -> void: _import_accessory = true; _dialog.popup_centered_ratio(0.7))
	_button(controls, "Assign accessory", _attach)
	_button(controls, "Remove accessory", func() -> void:
		if _creature != null:
			_creature.clear_attachment(_socket.text)
			_definition.get("attachments", {}).erase(_socket.text)
			_dirty = true)
	for state in Creature.STATES:
		_animations.add_item(state)
	controls.add_child(_animations)
	_animations.item_selected.connect(func(index: int) -> void:
		if _creature != null:
			_creature.play_state(Creature.STATES[index])
			_select_clip(index))
	controls.add_child(_clip_names)
	_clip_names.item_selected.connect(_map_clip)
	var behavior_label := Label.new()
	behavior_label.text = "Monster behavior (server configuration)"
	controls.add_child(behavior_label)
	_behavior.custom_minimum_size.y = 220
	_behavior.text_changed.connect(func() -> void: _behavior_dirty = true)
	controls.add_child(_behavior)
	_button(controls, "Save monster behavior", _save_behavior)
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	controls.add_child(_message)
	var container := SubViewportContainer.new()
	container.size_flags_horizontal = SIZE_EXPAND_FILL
	container.stretch = true
	add_child(container)
	var viewport := SubViewport.new()
	viewport.world_3d = World3D.new()
	container.add_child(viewport)
	viewport.add_child(_scene)
	_scene.add_child(_camera)
	_camera.position = Vector3(3, 2.2, 4)
	_camera.fov = 42.0
	_camera.look_at(Vector3(0, 0.9, 0))
	_camera.current = true
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-35, 35, 0)
	_scene.add_child(light)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color("#283647")
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 0.7
	_scene.add_child(env)
	add_child(_dialog)
	_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_dialog.filters = PackedStringArray(["*.glb, *.gltf ; Self-contained glTF"])
	_dialog.file_selected.connect(_import)


func _button(parent: Control, label: String, action: Callable) -> void:
	var button := Button.new()
	button.text = label
	button.pressed.connect(action)
	parent.add_child(button)


func is_dirty() -> bool:
	return _dirty or _behavior_dirty


func open_workspace(path: String) -> void:
	_root = path.path_join("creatures")
	var behavior := Behavior.load_config(path)
	_behavior.text = JSON.stringify(behavior, "  ")
	_behavior_dirty = false
	_dirty = false
	if _creature != null:
		_scene.remove_child(_creature)
		_creature.queue_free()
		_creature = null
	_definition.clear()
	_parts.clear()
	_files.clear()
	for filename in DirAccess.get_files_at(_root):
		if filename.ends_with(".json"):
			_files.add_item(filename.get_basename())
	if _files.item_count > 0:
		_load_selected(0)
	else:
		_message.text = "Import a model to begin."


func _load_selected(index: int) -> void:
	if _dirty:
		_message.text = "Save your edits before switching creatures."
		return
	_id.text = _files.get_item_text(index)
	_definition = Creature.load_definition(_root, _id.text)
	_preview()


func _preview() -> void:
	var next := Creature.new()
	_scene.add_child(next)
	var error := next.configure(_root, _definition, false, true)
	if not error.is_empty():
		next.queue_free()
		_message.text = error
		return
	if _creature != null:
		_scene.remove_child(_creature)
		_creature.queue_free()
	_creature = next
	_parts.clear()
	for path in next.parts:
		_parts.add_item(path)
	if _parts.item_count > 0:
		_select_part(0)
	_clip_names.clear()
	for clip in next.player.get_animation_list():
		_clip_names.add_item(clip)
	_select_clip(_animations.selected)
	_message.text = "Preview ready."


func _import(path: String) -> void:
	if _root.begins_with("res://") or (_dirty and not _import_accessory):
		_message.text = "Open a writable workspace and save any edits first."
		return
	if not JsonFile.valid_id(path.get_file().get_basename()):
		_message.text = "Use a short lowercase model filename."
		return
	DirAccess.make_dir_recursive_absolute(_root)
	var source := FileAccess.open(path, FileAccess.READ)
	if source == null or source.get_length() > Creature.MAX_ASSET_BYTES:
		_message.text = "Invalid or oversized asset."
		return
	var destination := _root.path_join(path.get_file())
	if FileAccess.file_exists(destination) or DirAccess.copy_absolute(path, destination) != OK:
		_message.text = "Cannot import: model already exists or copy failed."
		return
	if _import_accessory:
		var candidate := Creature._asset(_root, path.get_file(), false)
		if candidate == null:
			DirAccess.remove_absolute(destination)
			_message.text = "Cannot import accessory."
			return
		candidate.free()
		_asset.text = path.get_file()
		_message.text = "Accessory imported. Select a socket to assign it."
		return
	var imported := Creature.default_definition()
	imported["model"] = path.get_file()
	var candidate := Creature.new()
	_scene.add_child(candidate)
	var error := candidate.configure(_root, imported, false, true)
	candidate.queue_free()
	if not error.is_empty():
		DirAccess.remove_absolute(destination)
		_message.text = error
		return
	_definition = imported
	_id.text = path.get_file().get_basename().to_lower()
	_dirty = true
	_preview()


func _select_part(index: int) -> void:
	_updating = true
	var path := _parts.get_item_text(index)
	var value: Array = _definition.get("parts", {}).get(path, [1.0, 1.0, 1.0])
	for i in range(3):
		_scale[i].value = value[i]
	_updating = false


func _resize(_value: float) -> void:
	if _updating or _creature == null or _parts.selected < 0:
		return
	var path := _parts.get_item_text(_parts.selected)
	var value := [_scale[0].value, _scale[1].value, _scale[2].value]
	_definition["parts"][path] = value
	_creature.set_part_scale(path, value)
	_dirty = true


func _define_socket() -> void:
	if _creature == null or _parts.selected < 0 or not JsonFile.valid_id(_socket.text):
		_message.text = "Select a node and provide a valid socket ID."
		return
	var path := _parts.get_item_text(_parts.selected)
	_definition["sockets"][_socket.text] = path
	_creature.sockets[_socket.text] = _creature.parts[path]
	_dirty = true


func _attach() -> void:
	if _creature != null:
		var error := _creature.set_attachment(_socket.text, _root, _asset.text)
		_message.text = "Accessory assigned." if error.is_empty() else error
		if error.is_empty():
			if not _definition.has("attachments"):
				_definition["attachments"] = {}
			_definition["attachments"][_socket.text] = _asset.text
			_dirty = true


func _select_clip(index: int) -> void:
	if index < 0:
		return
	var current: String = _definition.get("clips", {}).get(Creature.STATES[index], "")
	_clip_names.select(-1)
	for i in range(_clip_names.item_count):
		if _clip_names.get_item_text(i) == current:
			_clip_names.select(i)
			break


func _map_clip(index: int) -> void:
	if _creature == null or _animations.selected < 0:
		return
	var state: String = Creature.STATES[_animations.selected]
	var clip := _clip_names.get_item_text(index)
	_definition["clips"][state] = clip
	_dirty = true
	_preview()


func _save() -> void:
	if _root.begins_with("res://") or not JsonFile.valid_id(_id.text):
		_message.text = "Writable workspace and valid ID required."
		return
	var validation := Creature.new()
	_scene.add_child(validation)
	var error := validation.configure(_root, _definition, false)
	validation.queue_free()
	if error.is_empty():
		error = JsonFile.write(_root.path_join(_id.text + ".json"), _definition)
	_message.text = "Saved." if error.is_empty() else error
	if error.is_empty():
		_dirty = false
		var found := false
		for i in range(_files.item_count):
			if _files.get_item_text(i) == _id.text:
				_files.select(i)
				found = true
				break
		if not found:
			_files.add_item(_id.text)
			_files.select(_files.item_count - 1)


func _save_behavior() -> void:
	if _root.begins_with("res://"):
		_message.text = "Writable workspace required."
		return
	var parser := JSON.new()
	if parser.parse(_behavior.text) != OK:
		_message.text = "Invalid behavior JSON."
		return
	var error := Behavior.validate(parser.data)
	if error.is_empty():
		var directory := _root.get_base_dir().path_join("behaviors")
		DirAccess.make_dir_recursive_absolute(directory)
		error = JsonFile.write(directory.path_join("monster.json"), parser.data)
	if error.is_empty():
		_behavior_dirty = false
	_message.text = "Monster behavior saved." if error.is_empty() else error
