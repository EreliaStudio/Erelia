extends VBoxContainer

const Chunk = preload("res://shared/voxel/chunk.gd")
const WorldConfig = preload("res://shared/world_config.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")
const Example = preload("res://applications/content_studio/world_example.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const Flight = preload("res://applications/content_studio/world_flight.gd")

const WORLD_RESOLUTION := Vector2i(4096, 3072)
const CITY_RESOLUTION := Vector2i(2048, 1536)
const SAMPLE_LIMIT := 512

var _root := ""
var _status: Label
var _tabs := TabContainer.new()
var _templates := OptionButton.new()
var _city_catalog := OptionButton.new()
var _building_fields := VBoxContainer.new()
var _seed := LineEdit.new()
var _size_x := SpinBox.new()
var _size_z := SpinBox.new()
var _levels: Dictionary = {}
var _portal := OptionButton.new()
var _camps := SpinBox.new()
var _dungeons := SpinBox.new()
var _points := SpinBox.new()
var _generate := Button.new()
var _export_world_button := Button.new()
var _flight := Flight.new()
var _composed: Dictionary = {}
var _composition_key := ""
var _description := Label.new()
var _world_image := TextureRect.new()
var _city_image := TextureRect.new()
var _export := FileDialog.new()
var _images: Dictionary = {}
var _export_key := ""
var _viewport := SubViewport.new()
var _camera := Camera3D.new()
var _models := Node3D.new()
var _busy := false
var _scenario: Dictionary = {}


func configure(status: Label) -> void:
	_status = status


func _ready() -> void:
	name = "World Generation"
	_tabs.size_flags_vertical = SIZE_EXPAND_FILL
	add_child(_tabs)
	var settings := VBoxContainer.new()
	settings.name = "Configuration"
	_tabs.add_child(settings)
	_field(settings, "World template", _templates)
	_templates.item_selected.connect(func(_index: int) -> void: _refresh_levels())
	_field(settings, "City catalog override", _city_catalog)
	_city_catalog.item_selected.connect(func(_index: int) -> void: _refresh_levels())
	_seed.text = "preview-seed"
	_field(settings, "Server seed", _seed)
	_spin(_size_x, 4, 4096, 1024)
	_spin(_size_z, 4, 4096, 1024)
	_field(settings, "Width (chunks)", _size_x)
	_field(settings, "Depth (chunks)", _size_z)
	settings.add_child(_building_fields)
	_portal.add_item("Closed")
	_portal.add_item("Open")
	_field(settings, "Portal state (planned)", _portal)
	for item in [[_camps, "Monster camps (planned)"], [_dungeons, "Dungeons (planned)"], [_points, "Points of interest (planned)"]]:
		_spin(item[0], 0, 10000, 0)
		_field(settings, item[1], item[0])
	var hint := Label.new()
	hint.text = "Terrain and towns use game generation. Portal, camps, dungeons and points of interest are scenario parameters only until their generators exist. Level 0 means absent; Hall level 0 shows the installation cart."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings.add_child(hint)
	var actions := HBoxContainer.new()
	settings.add_child(actions)
	_generate.text = "Visualize"
	_generate.pressed.connect(_visualize)
	actions.add_child(_generate)
	_export_world_button.text = "Export isometric PNG"
	_export_world_button.pressed.connect(_export_world)
	actions.add_child(_export_world_button)
	_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings.add_child(_description)
	_tabs.add_child(_flight)
	_flight.export_requested.connect(_export_world)
	_add_preview("World", "world", _world_image)
	_add_preview("City", "city", _city_image)
	add_child(_export)
	_export.access = FileDialog.ACCESS_FILESYSTEM
	_export.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_export.add_filter("*.png", "PNG image")
	_export.file_selected.connect(_save_selected)
	add_child(_viewport)
	_viewport.world_3d = World3D.new()
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color("#141e2d")
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 0.7
	_viewport.add_child(environment)
	_viewport.add_child(_models)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -35, 0)
	light.light_energy = 0.9
	_viewport.add_child(light)
	_viewport.add_child(_camera)
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.current = true


func _spin(field: SpinBox, minimum: int, maximum: int, value: int) -> void:
	field.min_value = minimum
	field.max_value = maximum
	field.step = 1
	field.value = value


func _field(parent: Control, title: String, field: Control) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size.x = 250
	row.add_child(label)
	field.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(field)


func _add_preview(title: String, key: String, image: TextureRect) -> void:
	var page := VBoxContainer.new()
	page.name = title
	_tabs.add_child(page)
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.size_flags_vertical = SIZE_EXPAND_FILL
	page.add_child(image)
	var button := Button.new()
	button.text = "Export PNG"
	button.pressed.connect(_choose_export.bind(key))
	page.add_child(button)


func open_workspace(path: String) -> void:
	_flight.clear()
	_composed.clear()
	_composition_key = ""
	_root = path
	_images.clear()
	_world_image.texture = null
	_city_image.texture = null
	_scenario.clear()
	refresh_templates()


func refresh_templates() -> void:
	_composed = {}
	_composition_key = ""
	var previous := _templates.get_item_text(_templates.selected) if _templates.selected >= 0 else ""
	_templates.clear()
	var files := DirAccess.get_files_at(_root.path_join("worlds"))
	files.sort()
	for file in files:
		if file.ends_with(".json"):
			_templates.add_item(file)
			if file == previous:
				_templates.select(_templates.item_count - 1)
	if _templates.selected < 0 and _templates.item_count > 0:
		_templates.select(0)
	_refresh_catalogs()
	_refresh_levels()


func _refresh_catalogs() -> void:
	var previous := _city_catalog.get_item_text(_city_catalog.selected) if _city_catalog.selected >= 0 else ""
	_city_catalog.clear()
	_city_catalog.add_item("From world template")
	_city_catalog.select(0)
	var files := DirAccess.get_files_at(_root.path_join("cities"))
	files.sort()
	for file in files:
		if file.ends_with(".json"):
			var reference := "cities/" + file
			_city_catalog.add_item(reference)
			if reference == previous:
				_city_catalog.select(_city_catalog.item_count - 1)


func _selected_world() -> Dictionary:
	if _templates.selected < 0:
		return {"error": "Select a world template."}
	var loaded := WorldConfig.load_file(_root.path_join("worlds").path_join(_templates.get_item_text(_templates.selected)))
	if loaded.has("error"):
		return loaded
	var data: Dictionary = loaded["data"].duplicate(true)
	if _city_catalog.selected > 0:
		data["city_definition"] = _city_catalog.get_item_text(_city_catalog.selected)
		data.erase("city_prefabs")
	return {"data": data}


func _refresh_levels() -> void:
	var previous: Dictionary = {}
	for id in _levels:
		previous[id] = int(_levels[id].value)
	_levels.clear()
	for child in _building_fields.get_children():
		_building_fields.remove_child(child)
		child.queue_free()
	var selected := _selected_world()
	if selected.has("error"):
		_description.text = str(selected["error"])
		return
	var content := Definition.for_world(_root, selected["data"])
	if content.has("error"):
		_description.text = str(content["error"])
		return
	var buildings: Dictionary = content["data"]["buildings"]
	var ids := buildings.keys()
	ids.sort()
	ids.erase(Definition.HALL)
	ids.push_front(Definition.HALL)
	for id in ids:
		var maximum: int = buildings[id].size()
		var field := SpinBox.new()
		_spin(field, 0, maximum, int(previous.get(id, maximum)))
		_levels[id] = field
		_field(_building_fields, id.replace("-", " ").capitalize() + " level", field)


func _configuration() -> Dictionary:
	var levels: Dictionary = {}
	for id in _levels:
		levels[id] = int(_levels[id].value)
	return {"levels": levels, "portal": _portal.get_item_text(_portal.selected), "camps": int(_camps.value), "dungeons": int(_dungeons.value), "points_of_interest": int(_points.value)}


# The two actions share a single immutable composed scenario. Flight uses
# actual generated chunks; the archive uses a fixed sampled global camera.
func _compose_selected() -> Dictionary:
	var loaded := _selected_world()
	if loaded.has("error"):
		return loaded
	var data: Dictionary = loaded["data"].duplicate(true)
	data["size"][0] = int(_size_x.value) * Chunk.SIDE
	data["size"][2] = int(_size_z.value) * Chunk.SIDE
	var configuration := _configuration()
	var key := JSON.stringify([_root, data, _seed.text, configuration], "", true)
	if key == _composition_key and not _composed.is_empty():
		return _composed
	var scenario := Example.compose(_root, data, _seed.text, configuration["levels"])
	if scenario.has("error"):
		return scenario
	_composition_key = key
	_composed = scenario
	_composed["configuration"] = configuration
	_composed["world"] = data
	return _composed


func _visualize() -> void:
	if _busy or _templates.selected < 0:
		return
	_busy = true
	_generate.disabled = true
	_export_world_button.disabled = true
	_description.text = "Generating playable terrain preview..."
	await get_tree().process_frame
	var scenario := _compose_selected()
	if scenario.has("error"):
		_finish(str(scenario["error"]))
		return
	var error := _flight.show_world(_root, scenario)
	if not error.is_empty():
		_finish(error)
		return
	_tabs.current_tab = 1
	_flight._view.grab_focus()
	_finish("Fly around the generated world. Exact voxel chunks load around the camera.")


func _export_world() -> void:
	if _busy:
		return
	await _generate_example()
	if _images.has("world"):
		_choose_export("world")


func _generate_example() -> void:
	if _busy or _templates.selected < 0:
		return
	_busy = true
	_generate.disabled = true
	_export_world_button.disabled = true
	_images.clear()
	_world_image.texture = null
	_city_image.texture = null
	_scenario.clear()
	_description.text = "Generating isometric archive..."
	await get_tree().process_frame
	var scenario := _compose_selected()
	if scenario.has("error"):
		_finish(str(scenario["error"]))
		return
	await render_archive(scenario)


# Shared archive renderer, also used for repeatable batch exports.
func render_archive(scenario: Dictionary, include_city: bool = true) -> void:
	_images.clear()
	_world_image.texture = null
	_city_image.texture = null
	var data: Dictionary = scenario["world"]
	var configuration: Dictionary = scenario["configuration"]
	var terrain: Terrain = scenario["terrain"]
	var overlay: Overlay = scenario["overlay"]
	var profiles := Example.columns(overlay)
	var region := Example.city_region(terrain, overlay, profiles)
	var bounds := Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z)
	var stride := maxi(1, ceili(float(maxi(bounds.size.x, bounds.size.y)) / SAMPLE_LIMIT))
	# Replace coarse tiles around the city with an aligned, full-resolution region.
	var start := Vector2i(region.position.x / stride, region.position.y / stride) * stride
	var end := Vector2i(ceili(float(region.end.x) / stride), ceili(float(region.end.y) / stride)) * stride
	var fine := Rect2i(start, end - start).intersection(bounds)
	var origin := Vector3(bounds.get_center().x, 0, bounds.get_center().y)
	var coarse_samples := Example.sample_grid(terrain, bounds, stride, {})
	var fine_samples := Example.sample_grid(terrain, fine, 1, profiles)
	var coarse := Example.terrain_mesh(terrain, bounds, stride, coarse_samples, origin, fine)
	var detail := Example.terrain_mesh(terrain, fine, 1, fine_samples, origin)
	var city := Example.city_meshes(_root, overlay, scenario["catalog"]["references"], origin)
	if city.has("error"):
		_finish(str(city["error"]))
		return
	_clear_models()
	var coarse_node := _mesh(coarse)
	_mesh(detail)
	for group in city["groups"].values():
		var mesh := MultiMesh.new()
		mesh.transform_format = MultiMesh.TRANSFORM_3D
		mesh.mesh = group["mesh"]
		mesh.instance_count = group["positions"].size()
		for i in range(mesh.instance_count):
			mesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, group["positions"][i]))
		var node := MultiMeshInstance3D.new()
		node.multimesh = mesh
		_models.add_child(node)
	_scenario = {"configuration": configuration, "world": data, "seed": scenario["seed"], "parcels": overlay.parcels.duplicate(true), "stride": stride}
	if DisplayServer.get_name() != "headless":
		var world_target := Vector3(bounds.get_center().x, terrain.dimensions.y * 0.4, bounds.get_center().y) - origin
		await _capture("world", WORLD_RESOLUTION, world_target, float(bounds.size.x + bounds.size.y) * 0.58 + terrain.dimensions.y)
		if include_city:
			coarse_node.hide()
			var city_target := Vector3(region.get_center().x, overlay.elevation + 4, region.get_center().y) - origin
			await _capture("city", CITY_RESOLUTION, city_target, float(region.size.x + region.size.y) * 0.55 + 12.0)
			coarse_node.show()
		_tabs.current_tab = 2
	_finish("%d × %d chunks | world sample stride %d voxels | %d buildings | %d gates. Natural passage details are omitted at overview scale; city structures use the generated voxel assets. Planned features are not rendered." % [int(_size_x.value), int(_size_z.value), stride, overlay.parcels.size(), overlay.exits.size()])


func _mesh(mesh: ArrayMesh) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	_models.add_child(node)
	return node


func _clear_models() -> void:
	for child in _models.get_children():
		_models.remove_child(child)
		child.queue_free()


func _capture(key: String, resolution: Vector2i, target: Vector3, extent: float) -> void:
	_viewport.size = resolution
	_camera.size = maxf(8.0, extent)
	var distance := maxf(100.0, extent * 2.0)
	_camera.near = maxf(0.1, distance / 10000.0)
	_camera.far = distance * 3.0
	_camera.position = target + Vector3(1, 1, 1).normalized() * distance
	_camera.look_at(target)
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var image := _viewport.get_texture().get_image()
	if image != null and not image.is_empty():
		_images[key] = image
		var control := _world_image if key == "world" else _city_image
		control.texture = ImageTexture.create_from_image(image)


func _finish(message: String) -> void:
	_busy = false
	_generate.disabled = false
	_export_world_button.disabled = false
	_description.text = message
	_status.text = message


func _choose_export(key: String) -> void:
	if not _images.has(key):
		_status.text = "Generate an example first."
		return
	_export_key = key
	_export.current_file = "erelia-" + key + ".png"
	_export.popup_centered_ratio(0.6)


func _save_selected(path: String) -> void:
	var error := export_png(_export_key, path)
	_status.text = "PNG exported: " + path if error == OK else "Cannot export PNG."


func export_png(key: String, path: String) -> Error:
	if not _images.has(key):
		return ERR_UNCONFIGURED
	var image: Image = _images[key]
	return image.save_png(path if path.to_lower().ends_with(".png") else path + ".png")
