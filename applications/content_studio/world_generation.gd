extends VBoxContainer

const Chunk = preload("res://shared/voxel/chunk.gd")
const WorldConfig = preload("res://shared/world_config.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")
const Example = preload("res://applications/content_studio/world_example.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const DungeonPreview = preload("res://applications/content_studio/dungeon_preview.gd")
const Flight = preload("res://applications/content_studio/world_flight.gd")

const WORLD_RESOLUTION := Vector2i(16384, 9216)
const QUICK_RESOLUTION := Vector2i(2048, 1152)
const WORLD_TILE_GRID := Vector2i(8, 8)
const ARCHIVE_BLOCK := 128
const CITY_RESOLUTION := Vector2i(2048, 1536)
const SAMPLE_LIMIT := 2048

var _root := ""
var _status: Label
var _tabs := TabContainer.new()
var _templates := OptionButton.new()
var _city_catalog := OptionButton.new()
var _building_fields := VBoxContainer.new()
var _seed := LineEdit.new()
var _size_preset := OptionButton.new()
var _size_x := SpinBox.new()
var _size_z := SpinBox.new()
var _relief := SpinBox.new()
var _archive_resolution := OptionButton.new()
var _size_label := Label.new()
var _vegetation := CheckBox.new()
var _natural_prefabs := CheckBox.new()
var _city_enabled := CheckBox.new()
var _walls_enabled := CheckBox.new()
var _levels: Dictionary = {}
var _portals := CheckBox.new()
var _roads := CheckBox.new()
var _completed := CheckBox.new()
var _role := OptionButton.new()
var _portal := OptionButton.new()
var _camps := SpinBox.new()
var _dungeons := SpinBox.new()
var _grand_dungeon := CheckBox.new()
var _points := SpinBox.new()
var _generate := Button.new()
var _export_world_button := Button.new()
var _flight := Flight.new()
var _dungeon_selector := OptionButton.new()
var _dungeon_preview := DungeonPreview.new()
var _dungeon_scenario: Dictionary = {}
var _dungeon_sites: Array[Dictionary] = []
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
	var scroll := ScrollContainer.new()
	scroll.name = "Configuration"
	_tabs.add_child(scroll)
	var settings := VBoxContainer.new()
	settings.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(settings)
	_field(settings, "World template", _templates)
	_templates.item_selected.connect(_template_changed)
	_field(settings, "City catalog override", _city_catalog)
	_city_catalog.item_selected.connect(func(_index: int) -> void: _refresh_levels())
	_seed.text = "preview-seed"
	_field(settings, "Server seed", _seed)
	_size_preset.add_item("Custom", 0)
	for side in [4, 8, 16, 32, 64, 128, 150, 256, 300, 512, 1024]:
		_size_preset.add_item("%d × %d chunks" % [side, side], side)
	_field(settings, "World size preset", _size_preset)
	_spin(_size_x, 2, 4096, 1024)
	_spin(_size_z, 2, 4096, 1024)
	_field(settings, "Width (chunks)", _size_x)
	_field(settings, "Depth (chunks)", _size_z)
	settings.add_child(_size_label)
	_archive_resolution.add_item("Quick (2048 × 1152)", 0)
	_archive_resolution.add_item("HD (16384 × 9216)", 1)
	_archive_resolution.select(1)
	_field(settings, "World PNG resolution", _archive_resolution)
	_size_preset.item_selected.connect(_apply_size_preset)
	_size_x.value_changed.connect(_dimensions_changed)
	_size_z.value_changed.connect(_dimensions_changed)
	_dimensions_changed(0)
	_spin(_relief, 0, 128, 120)
	_field(settings, "Island relief (256-voxel world)", _relief)
	var features := VBoxContainer.new()
	settings.add_child(features)
	for entry in [[_portals, "Physical portals"], [_roads, "Exterior roads"], [_grand_dungeon, "Grand dungeon (64 × 64 castle)"], [_completed, "Completed sites and active airports"], [_vegetation, "Vegetation"], [_natural_prefabs, "Rocks and other natural prefabs"], [_city_enabled, "City (buildings, roads and terrain preparation)"], [_walls_enabled, "City walls and gates"]]:
		var checkbox: CheckBox = entry[0]
		checkbox.text = entry[1]
		checkbox.button_pressed = true
		features.add_child(checkbox)
	_completed.button_pressed = false
	_city_enabled.toggled.connect(_city_toggled)
	settings.add_child(_building_fields)
	_portal.add_item("Closed")
	_portal.add_item("Open")
	for role in ["First", "Intermediate", "Last"]:
		_role.add_item(role)
	_role.select(0)
	_field(settings, "World position", _role)
	_field(settings, "Exit portal state", _portal)
	for item in [[_camps, "Camps"], [_dungeons, "Minor dungeons"], [_points, "Points of interest (planned)"]]:
		_spin(item[0], 0, 64, 0 if item[0] == _points else 1)
		_field(settings, item[1], item[0])
	var hint := Label.new()
	hint.text = "Visualize streams game chunks. Generic points of interest are reserved. Level 0 means absent; Hall level 0 shows the installation cart."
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
	var inspect := Button.new()
	inspect.text = "Inspect generated dungeons"
	inspect.pressed.connect(_inspect_dungeons)
	actions.add_child(inspect)
	_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings.add_child(_description)
	_tabs.add_child(_flight)
	_flight.export_requested.connect(_export_world)
	_add_preview("World", "world", _world_image)
	_add_preview("City", "city", _city_image)
	var dungeon_page := VBoxContainer.new()
	dungeon_page.name = "Dungeons"
	_tabs.add_child(dungeon_page)
	_field(dungeon_page, "Generated dungeon", _dungeon_selector)
	_dungeon_selector.item_selected.connect(_select_dungeon)
	dungeon_page.add_child(_dungeon_preview)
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
	_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_camera.current = true


func _apply_size_preset(index: int) -> void:
	var side := _size_preset.get_item_id(index)
	if side <= 0:
		return
	_size_x.set_value_no_signal(side)
	_size_z.set_value_no_signal(side)
	_dimensions_changed(0)
	_archive_resolution.select(0 if side <= 128 else 1)


func _dimensions_changed(_value: float) -> void:
	var width := int(_size_x.value)
	var depth := int(_size_z.value)
	var index := _size_preset.get_item_index(width) if width == depth else -1
	_size_preset.select(index if index >= 0 else 0)
	_size_label.text = "%d × %d × 256 voxels | %d horizontal chunks" % [width * Chunk.SIDE, depth * Chunk.SIDE, width * depth]


func _selected_resolution() -> Vector2i:
	return QUICK_RESOLUTION if _archive_resolution.get_selected_id() == 0 else WORLD_RESOLUTION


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
	_dungeon_scenario.clear()
	_dungeon_sites.clear()
	_dungeon_selector.clear()
	_dungeon_preview.clear("Generate a world to inspect its dungeons.")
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


func _template_changed(_index: int) -> void:
	var selected := _selected_world()
	if selected.has("data"):
		var data: Dictionary = selected["data"]
		_camps.value = data.get("camps", 0)
		_dungeons.value = data["minor_dungeons"].size()
		_grand_dungeon.button_pressed = not data.get("grand_dungeon", "").is_empty()
		_size_x.value = ceili(float(data["size"][0]) / Chunk.SIDE)
		_size_z.value = ceili(float(data["size"][2]) / Chunk.SIDE)
		_relief.value = data.get("islands", {}).get("relief", 120)
	_refresh_levels()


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


func _city_toggled(enabled: bool) -> void:
	_building_fields.visible = enabled
	_city_catalog.disabled = not enabled
	_walls_enabled.disabled = not enabled


func _configuration() -> Dictionary:
	var levels: Dictionary = {}
	for id in _levels:
		levels[id] = int(_levels[id].value)
	return {"portals": _portals.button_pressed, "roads": _roads.button_pressed, "completed": _completed.button_pressed, "role": _role.selected, "levels": levels, "vegetation": _vegetation.button_pressed, "natural_prefabs": _natural_prefabs.button_pressed, "city": _city_enabled.button_pressed, "walls": _city_enabled.button_pressed and _walls_enabled.button_pressed, "portal": _portal.get_item_text(_portal.selected), "camps": int(_camps.value), "dungeons": int(_dungeons.value), "grand_dungeon": _grand_dungeon.button_pressed, "points_of_interest": int(_points.value)}


# The two actions share a single immutable composed scenario. Flight uses
# actual generated chunks; the archive uses a fixed sampled global camera.
func _compose_selected() -> Dictionary:
	var loaded := _selected_world()
	if loaded.has("error"):
		return loaded
	var data := Example.preview_config(loaded["data"], int(_size_x.value), int(_size_z.value), int(_relief.value))
	var configuration := _configuration()
	if data["generator"] == "floating":
		var island_error := WorldConfig.validate_islands(data["islands"], data["size"])
		if not island_error.is_empty():
			return {"error": island_error + " Increase the world dimensions or select a smaller island count."}
	var key := JSON.stringify([_root, data, _seed.text, configuration], "", true)
	if key == _composition_key and not _composed.is_empty():
		return _composed
	var scenario := Example.compose(_root, data, _seed.text, configuration["levels"], configuration)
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
	var warnings: Array = scenario["terrain"].exterior.issues.duplicate()
	warnings.append_array(scenario["roads"].issues)
	var wall_warning := _wall_warning(scenario["overlay"], bool(scenario["configuration"].get("walls", true)))
	if not wall_warning.is_empty():
		warnings.append(wall_warning)
	_finish("Fly around the generated world. Exact voxel chunks load around the camera." if warnings.is_empty() else " ".join(warnings))


func _inspect_dungeons() -> void:
	if _busy or _templates.selected < 0:
		return
	_busy = true
	_description.text = "Generating playable dungeon chunks..."
	await get_tree().process_frame
	var scenario := _compose_selected()
	if scenario.has("error"):
		_finish(str(scenario.error))
		return
	_finish(show_dungeons(scenario))


# The selection belongs to this immutable composed world; changing the
# configuration requires another inspection and never mixes two seeds.
func show_dungeons(scenario: Dictionary) -> String:
	_dungeon_scenario = scenario
	_dungeon_sites.clear()
	_dungeon_selector.clear()
	for site: Dictionary in scenario.terrain.exterior.sites:
		if not site.has("interior"):
			continue
		_dungeon_sites.append(site)
		_dungeon_selector.add_item("%s — %s (%d rooms)" % [site.id, site.definition.get_file().get_basename(), site.rooms])
	_tabs.current_tab = _tabs.get_tab_count() - 1
	if _dungeon_sites.is_empty():
		_dungeon_preview.clear("No dungeons in this generated world.")
		return "No dungeons in this generated world."
	_dungeon_selector.select(0)
	return _select_dungeon(0)


func _select_dungeon(index: int) -> String:
	if index < 0 or index >= _dungeon_sites.size():
		return "No dungeon selected."
	var error := _dungeon_preview.show_world_dungeon(_root, _dungeon_scenario.terrain, _dungeon_scenario.catalog.references, _dungeon_sites[index])
	var message := "Preview of the exact generated dungeon chunks." if error.is_empty() else error
	_status.text = message
	return message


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
	await render_archive(scenario, true, _selected_resolution())


# Shared archive renderer, also used for repeatable batch exports.
func render_archive(scenario: Dictionary, include_city: bool = true, resolution: Vector2i = WORLD_RESOLUTION) -> void:
	_images.clear()
	_world_image.texture = null
	_city_image.texture = null
	var data: Dictionary = scenario["world"]
	var configuration: Dictionary = scenario["configuration"]
	var terrain: Terrain = scenario["terrain"]
	var overlay: Overlay = scenario["overlay"]
	var profiles := Example.columns(overlay)
	var region := Example.city_region(terrain, overlay, profiles)
	if scenario.has("roads"):
		for point: Vector2i in scenario.roads.columns:
			if not profiles.has(point):
				var profile: Dictionary = scenario.roads.columns[point].duplicate()
				profile["code"] = terrain.codes[scenario.roads.material]
				profiles[point] = profile
	var bounds := Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z)
	var stride := maxi(1, ceili(float(maxi(bounds.size.x, bounds.size.y)) / SAMPLE_LIMIT))
	var road_samples := Example.archive_road_samples(scenario.roads.columns, stride) if scenario.has("roads") else {}
	# Replace coarse tiles around the city with an aligned, full-resolution region.
	var fine := Rect2i()
	if region.has_area():
		var start := Vector2i(region.position.x / stride, region.position.y / stride) * stride
		var end := Vector2i(ceili(float(region.end.x) / stride), ceili(float(region.end.y) / stride)) * stride
		fine = Rect2i(start, end - start).intersection(bounds)
	var origin := Vector3(bounds.get_center().x, 0, bounds.get_center().y)
	_clear_models()
	await get_tree().process_frame
	var coarse_node := Node3D.new()
	_models.add_child(coarse_node)
	var proxies := Example.prefab_proxies(terrain)
	var reserved := overlay.prefab_exclusion_columns()
	for site in terrain.exterior.sites:
		var area: Rect2i = site["footprint"]
		for z in range(area.position.y, area.end.y):
			for x in range(area.position.x, area.end.x):
				reserved[Vector2i(x, z)] = true
	for portal in terrain.portals:
		var area: Rect2i = portal.get("access_area", portal["footprint"])
		for z in range(area.position.y, area.end.y):
			for x in range(area.position.x, area.end.x):
				reserved[Vector2i(x, z)] = true
	var decoration_count := 0
	var block_size := ARCHIVE_BLOCK * stride
	for z in range(0, bounds.size.y, block_size):
		for x in range(0, bounds.size.x, block_size):
			var block := Rect2i(x, z, block_size, block_size).intersection(bounds)
			if fine.encloses(block):
				continue
			var halo := block.grow(stride).intersection(bounds)
			var samples := Example.sample_grid(terrain, halo, stride, profiles, road_samples)
			if samples.is_empty():
				continue
			var mesh := Example.terrain_mesh(terrain, halo, stride, samples, origin, fine, block)
			if mesh != null and mesh.get_surface_count() > 0:
				var node := MeshInstance3D.new()
				node.mesh = mesh
				coarse_node.add_child(node)
			var sites := Example.archive_sites(terrain, block, halo, stride, samples, proxies, fine, profiles, reserved)
			decoration_count += _add_proxies(coarse_node, sites, proxies, origin)
		await get_tree().process_frame
	var fine_samples := Example.sample_grid(terrain, fine, 1, profiles)
	var detail := Example.terrain_mesh(terrain, fine, 1, fine_samples, origin)
	var city := Example.city_meshes(_root, overlay, scenario["catalog"]["references"], origin, terrain)
	if city.has("error"):
		_finish(str(city["error"]))
		return
	_mesh(detail)
	if fine.has_area():
		var sites := Example.archive_sites(terrain, fine, fine, 1, fine_samples, proxies, Rect2i(), profiles, reserved)
		decoration_count += _add_proxies(_models, sites, proxies, origin)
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
	_scenario = {"configuration": configuration, "world": data, "seed": scenario["seed"], "parcels": overlay.parcels.duplicate(true), "stride": stride, "decoration_count": decoration_count}
	_tabs.set_tab_disabled(3, not region.has_area())
	if DisplayServer.get_name() != "headless":
		var frame := _world_frame(terrain, origin, resolution)
		await _capture("world", resolution, frame["target"], frame["extent"])
		if not _images.has("world"):
			return
		if include_city and region.has_area():
			var city_target := Vector3(region.get_center().x, overlay.elevation + 4, region.get_center().y) - origin
			await _capture("city", CITY_RESOLUTION, city_target, float(region.size.x + region.size.y) * 0.68 + 24.0)
			if not _images.has("city"):
				return
		_tabs.current_tab = 2
	var gate_count := 0
	for module in overlay.wall_modules:
		if module["kind"] == "gate":
			gate_count += 1
	var warning := _wall_warning(overlay, bool(configuration.get("walls", true)))
	if not warning.is_empty():
		warning = " | " + warning
	_finish("%d × %d chunks | %d voxel height | %d × %d PNG | %d voxel sample stride | %d buildings | %d gates%s. Natural assets use sampled proxies; exact voxels are available in Visualize." % [terrain.dimensions.x / Chunk.SIDE, terrain.dimensions.z / Chunk.SIDE, terrain.dimensions.y, resolution.x, resolution.y, stride, overlay.parcels.size(), gate_count, warning])


func _wall_warning(overlay: Overlay, enabled: bool) -> String:
	if not enabled:
		return ""
	if overlay.wall_metrics.get("omitted", false):
		return "No feasible wall enclosure."
	var gaps := int(overlay.wall_metrics.get("open_perimeter_columns", 0))
	if gaps > 0:
		return "%d uncovered wall columns (%d reserved road columns)" % [gaps, int(overlay.wall_metrics["unframed_road_columns"])]
	return ""


func _add_proxies(parent: Node3D, sites: Dictionary, proxies: Dictionary, origin: Vector3) -> int:
	var count := 0
	for reference in sites:
		var positions: Array = sites[reference]
		count += positions.size()
		for part in proxies[reference]:
			var mesh := MultiMesh.new()
			mesh.transform_format = MultiMesh.TRANSFORM_3D
			mesh.mesh = part["mesh"]
			mesh.instance_count = positions.size()
			for i in range(positions.size()):
				var transform: Transform3D = positions[i]
				transform.origin += transform.basis * Vector3(part["offset"]) - origin
				mesh.set_instance_transform(i, transform)
			var node := MultiMeshInstance3D.new()
			node.multimesh = mesh
			parent.add_child(node)
	return count


func _mesh(mesh: ArrayMesh) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	_models.add_child(node)
	return node


func _clear_models() -> void:
	for child in _models.get_children():
		_models.remove_child(child)
		child.queue_free()


# Fit the archive to generated geometry, including authored decorations.
func _world_frame(terrain: Terrain, origin: Vector3, resolution: Vector2i = WORLD_RESOLUTION) -> Dictionary:
	var basis := Basis.looking_at(-Vector3.ONE.normalized())
	var right := basis.x
	var up := basis.y
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	# Geometry is already expressed relative to the world origin. Project
	# each visible mesh bound separately to avoid fitting empty world height
	# or the empty corners of a single merged bounding box.
	var pending: Array[Node] = [_models]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		pending.append_array(node.get_children())
		if not node is GeometryInstance3D or not node.visible:
			continue
		var bounds: AABB = node.get_aabb()
		if not bounds.has_surface():
			continue
		for i in range(8):
			var point: Vector3 = node.transform * bounds.get_endpoint(i)
			var projected := Vector2(point.dot(right), point.dot(up))
			low = low.min(projected)
			high = high.max(projected)
	if low.x == INF:
		# A valid but empty terrain must still produce a finite camera frame.
		for x in [0, terrain.dimensions.x]:
			for y in [0, terrain.dimensions.y]:
				for z in [0, terrain.dimensions.z]:
					var point := Vector3(x, y, z) - origin
					var projected := Vector2(point.dot(right), point.dot(up))
					low = low.min(projected)
					high = high.max(projected)
	var center := (low + high) * 0.5
	var span := high - low
	var aspect := float(resolution.x) / resolution.y
	return {"target": right * center.x + up * center.y, "extent": maxf(span.y, span.x / aspect) * 1.10}


# Render an exact orthographic sub-frustum per tile. All tiles share the
# camera basis and pixel density. The assembled RGB image remains on the
# CPU; only the 2048-pixel-wide preview becomes a GPU texture.
func _capture(key: String, resolution: Vector2i, target: Vector3, extent: float) -> void:
	var grid := WORLD_TILE_GRID if key == "world" and resolution == WORLD_RESOLUTION else Vector2i.ONE
	var tile_size := resolution / grid
	var preview_divisor := 8 if grid == WORLD_TILE_GRID else 1
	var tile_preview_size := tile_size / preview_divisor
	var result := Image.create_empty(resolution.x, resolution.y, false, Image.FORMAT_RGB8)
	var preview := Image.create_empty(tile_preview_size.x * grid.x, tile_preview_size.y * grid.y, false, Image.FORMAT_RGB8)
	_viewport.size = tile_size
	var distance := maxf(100.0, extent * 2.0)
	_camera.near = maxf(0.1, distance / 10000.0)
	_camera.far = distance * 3.0
	_camera.position = target + Vector3.ONE.normalized() * distance
	_camera.look_at(target)
	var base := _camera.position
	var right := _camera.basis.x
	var up := _camera.basis.y
	var height := maxf(8.0, extent)
	var width := height * float(resolution.x) / resolution.y
	_camera.size = height / grid.y
	for y in range(grid.y):
		for x in range(grid.x):
			var offset_x := (float(x) + 0.5) / grid.x - 0.5
			var offset_y := 0.5 - (float(y) + 0.5) / grid.y
			_camera.position = base + right * offset_x * width + up * offset_y * height
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
			await RenderingServer.frame_post_draw
			var tile := _viewport.get_texture().get_image()
			if tile == null or tile.is_empty() or tile.get_size() != tile_size:
				_finish("Archive tile capture failed.")
				return
			tile.convert(Image.FORMAT_RGB8)
			result.blit_rect(tile, Rect2i(Vector2i.ZERO, tile_size), Vector2i(x, y) * tile_size)
			if tile.get_size() != tile_preview_size:
				tile.resize(tile_preview_size.x, tile_preview_size.y, Image.INTERPOLATE_LANCZOS)
			preview.blit_rect(tile, Rect2i(Vector2i.ZERO, tile_preview_size), Vector2i(x, y) * tile_preview_size)
		_description.text = "Rendering archive tiles: %d / %d" % [(y + 1) * grid.x, grid.x * grid.y]
	_images[key] = result
	var control := _world_image if key == "world" else _city_image
	control.texture = ImageTexture.create_from_image(preview)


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
	var size: Array = _scenario["world"]["size"]
	_export.current_file = "erelia-%s-%dx%d-chunks.png" % [key, int(size[0]) / Chunk.SIDE, int(size[2]) / Chunk.SIDE]
	_export.popup_centered_ratio(0.6)


func _save_selected(path: String) -> void:
	var error := export_png(_export_key, path)
	_status.text = "PNG exported: " + path if error == OK else "Cannot export PNG."


func export_png(key: String, path: String) -> Error:
	if not _images.has(key):
		return ERR_UNCONFIGURED
	var image: Image = _images[key]
	return image.save_png(path if path.to_lower().ends_with(".png") else path + ".png")
