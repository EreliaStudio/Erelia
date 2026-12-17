extends Control

const JsonFile = preload("res://shared/content_json.gd")
const ShapeEditor = preload("res://applications/content_studio/shape_editor.gd")
const TextureEditor = preload("res://applications/content_studio/texture_editor.gd")
const VoxelEditor = preload("res://applications/content_studio/voxel_editor.gd")
const TextureAsset = preload("res://shared/voxel/texture.gd")
const PrefabEditor = preload("res://applications/content_studio/prefab_editor.gd")
const RoomEditor = preload("res://applications/content_studio/dungeon_room_editor.gd")
const BiomeEditor = preload("res://applications/content_studio/biome_editor.gd")
const WorldEditor = preload("res://applications/content_studio/world_editor.gd")
const WorldGeneration = preload("res://applications/content_studio/world_generation.gd")

const OctotileEditor = preload("res://applications/content_studio/octotile_editor.gd")
const DungeonDefinitionEditor = preload("res://applications/content_studio/dungeon_definition_editor.gd")

const CreatureEditor = preload("res://applications/content_studio/creature_editor.gd")
var _creature_editor := CreatureEditor.new()
var _city_editor := preload("res://applications/content_studio/city_editor.gd").new()
var _camp_editor := preload("res://applications/content_studio/camp_editor.gd").new()
var _behavior_editor := preload("res://applications/content_studio/behavior_editor.gd").new()
var _entity_editor := preload("res://applications/content_studio/entity_editor.gd").new()

var _octotile_editor := OctotileEditor.new()
var _dungeon_editor := DungeonDefinitionEditor.new()
var _world_editor := WorldEditor.new()
var _world_generation := WorldGeneration.new()
var _biome_editor := BiomeEditor.new()
var _prefab_editor := PrefabEditor.new()
var _room_editor := RoomEditor.new()
var _shape_editor := ShapeEditor.new()
var _texture_editor := TextureEditor.new()
var _voxel_editor := VoxelEditor.new()
var _status := Label.new()
var _workspace := Label.new()
var _dialog := FileDialog.new()
var _confirm := ConfirmationDialog.new()
var _action: Callable
var _creating := false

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
	heading.text = "ERELIA CONTENT STUDIO  |  %s" % ProjectSettings.get_setting("application/config/version")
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
	_world_editor.configure(_status, _ask)
	tabs.add_child(_world_editor)
	for editor in [_shape_editor, _texture_editor, _voxel_editor, _prefab_editor, _biome_editor]:
		editor.configure(_status, _ask)
		tabs.add_child(editor)
	_world_generation.configure(_status)
	tabs.add_child(_world_generation)
	_room_editor.configure(_status, _ask)
	tabs.add_child(_room_editor)
	for editor in [_octotile_editor, _dungeon_editor]:
		editor.configure(_status, _ask)
		tabs.add_child(editor)
	tabs.add_child(_creature_editor)
	for editor in [_city_editor, _camp_editor, _behavior_editor]:
		editor.configure(_status, _ask)
		tabs.add_child(editor)
	_entity_editor.configure(_status)
	tabs.add_child(_entity_editor)
	tabs.tab_changed.connect(_refresh_dependencies)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layout.add_child(_status)
	add_child(_dialog)
	_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_dialog.dir_selected.connect(_workspace_selected)
	add_child(_confirm)
	_confirm.confirmed.connect(_confirmed)
	_open_workspace("res://content")
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--studio-smoke-workspace="):
			_run_smoke.call_deferred(argument.trim_prefix("--studio-smoke-workspace="))


func _button(parent: Control, title: String, action: Callable) -> void:
	var button := Button.new()
	button.text = title
	button.pressed.connect(action)
	parent.add_child(button)


func _choose_workspace(create: bool) -> void:
	_guard(func() -> void:
		_creating = create
		_dialog.popup_centered_ratio(0.7))


func _workspace_selected(path: String) -> void:
	if _creating:
		for folder in ["servers", "worlds", "shapes", "textures", "textures/images", "voxels", "prefabs", "biomes", "cities", "dungeons", "rooms", "camps", "octotiles", "creatures", "behaviors", "entities"]:
			if DirAccess.make_dir_recursive_absolute(path.path_join(folder)) not in [OK, ERR_ALREADY_EXISTS]:
				_status.text = "Cannot create workspace directories."
				return
		var names: Array[String] = ["servers/official.json"]
		for folder in ["worlds", "shapes", "textures", "voxels", "prefabs", "biomes", "cities", "dungeons", "rooms", "camps", "octotiles", "creatures", "behaviors", "entities"]:
			for filename in DirAccess.get_files_at("res://content/" + folder):
				if filename.ends_with(".json"):
					names.append(folder + "/" + filename)
		if FileAccess.file_exists(path.path_join("textures/images/sample.png")):
			_status.text = "Sample image already exists; nothing overwritten."
			return
		for name in names:
			if FileAccess.file_exists(path.path_join(name)):
				_status.text = "Workspace already contains sample filenames; nothing overwritten."
				return
		for name in names:
			var limit := 0 if name.begins_with("prefabs/") else 262144
			var source := JsonFile.read("res://content/" + name, limit)
			if source.has("error") or not JsonFile.write(path.path_join(name), source["data"], "  ", limit).is_empty():
				_status.text = "Cannot create sample workspace."
				return
		for filename in DirAccess.get_files_at("res://content/creatures"):
			if filename.get_extension() in ["glb", "gltf"] or filename.ends_with(".gltf.txt"):
				var source := FileAccess.open("res://content/creatures/" + filename, FileAccess.READ)
				var destination := path.path_join("creatures/" + filename)
				if source == null or FileAccess.file_exists(destination):
					_status.text = "Cannot copy creature asset."
					return
				var target := FileAccess.open(destination, FileAccess.WRITE)
				if target == null:
					_status.text = "Cannot write creature asset."
					return
				target.store_buffer(source.get_buffer(source.get_length()))
		var image := TextureAsset.load_image("res://content/textures/images/sample.png")
		if image == null or image.save_png(path.path_join("textures/images/sample.png")) != OK:
			_status.text = "Cannot copy sample atlas."
			return
	_open_workspace(path)


func _guard(action: Callable) -> void:
	if _entity_editor.is_dirty() or _city_editor.is_dirty() or _camp_editor.is_dirty() or _behavior_editor.is_dirty() or _creature_editor.is_dirty() or _world_editor.is_dirty() or _shape_editor.is_dirty() or _texture_editor.is_dirty() or _voxel_editor.is_dirty() or _prefab_editor.is_dirty() or _biome_editor.is_dirty() or _room_editor.is_dirty() or _octotile_editor.is_dirty() or _dungeon_editor.is_dirty():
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

func _open_workspace(path: String) -> void:
	_workspace.text = path
	_world_editor.open_workspace(path)
	_shape_editor.open_workspace(path)
	_texture_editor.open_workspace(path)
	_voxel_editor.open_workspace(path)
	_prefab_editor.open_workspace(path)
	_biome_editor.open_workspace(path)
	_world_generation.open_workspace(path)
	_room_editor.open_workspace(path)
	_octotile_editor.open_workspace(path)
	_dungeon_editor.open_workspace(path)
	_creature_editor.open_workspace(path)
	_city_editor.open_workspace(path)
	_camp_editor.open_workspace(path)
	_behavior_editor.open_workspace(path)
	_entity_editor.open_workspace(path)
	_status.text = "Bundled example — create a workspace to edit." if path.begins_with("res://") else "Workspace opened."


func _refresh_dependencies(index: int) -> void:
	if index == 0:
		_world_editor._refresh_reference_choices()
	if index == 3 and not _voxel_editor.is_dirty() and not _voxel_editor.filename.is_empty():
		_voxel_editor.load_asset(_voxel_editor.filename)
	if index == 4:
		_prefab_editor.refresh_dependencies()
	if index == 5:
		_biome_editor.refresh_dependencies()
	if index == 6:
		_world_generation.refresh_templates()
	if index == 7:
		_room_editor.refresh_dependencies()

	if index == 14 and not _entity_editor.is_dirty():
		_entity_editor.open_workspace(_workspace.text)


func _run_smoke(path: String) -> void:
	var error := preload("res://applications/content_studio/workspace_smoke.gd").run(self, path)
	if error.is_empty():
		print("STUDIO_EXPORTED_SMOKE_PASSED")
	else:
		push_error(error)
	get_tree().quit(0 if error.is_empty() else 1)
