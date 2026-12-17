extends "res://applications/content_studio/asset_editor.gd"

const Biome = preload("res://shared/voxel/biome.gd")
const Generator = preload("res://shared/voxel/biome_generator.gd")
const Fields = preload("res://applications/content_studio/biome_fields.gd")
const Preview = preload("res://applications/content_studio/biome_preview.gd")

var _fields := Fields.new()
var _section_buttons := ButtonGroup.new()
var _scroll := ScrollContainer.new()
var _view := Preview.new()
var _seed := LineEdit.new()
var _region := OptionButton.new()
var _depth := OptionButton.new()
var _cut := CheckBox.new()
var _map := CheckBox.new()
var _legend := HFlowContainer.new()
var _cut_height := SpinBox.new()
var _summary := Label.new()
var _result: Dictionary = {}
var _preview_dirty := true


func _init() -> void:
	name = "Biomes"
	folder = "biomes"


func _ready() -> void:
	add_theme_constant_override("separation", 12)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 325
	add_child(left)
	var toolbar := HBoxContainer.new()
	left.add_child(toolbar)
	button(toolbar, "New", _new)
	button(toolbar, "Save", save)
	asset_actions(left)
	files.custom_minimum_size.y = 58
	files.item_selected.connect(_select)
	left.add_child(files)
	label(left, "Stable biome ID")
	left.add_child(asset_id)
	asset_id.text_changed.connect(func(_value: String) -> void: changed())
	var sections := HBoxContainer.new()
	left.add_child(sections)
	for index in range(4):
		var tab := Button.new()
		tab.text = ["Relief", "Strata", "Prefabs", "Sub-biomes"][index]
		tab.toggle_mode = true
		tab.button_group = _section_buttons
		tab.size_flags_horizontal = SIZE_EXPAND_FILL
		tab.button_pressed = index == 0
		tab.pressed.connect(_show_section.bind(index))
		sections.add_child(tab)
	_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(_scroll)
	_fields.size_flags_horizontal = SIZE_EXPAND_FILL
	_scroll.add_child(_fields)
	_fields.changed.connect(func() -> void:
		changed()
		_mark_preview())
	var right := VBoxContainer.new()
	right.size_flags_horizontal = SIZE_EXPAND_FILL
	right.size_flags_vertical = SIZE_EXPAND_FILL
	add_child(right)
	label(right, "TERRAIN PREVIEW")
	var seed_row := HBoxContainer.new()
	right.add_child(seed_row)
	_caption(seed_row, "Seed")
	_seed.text = "12345"
	_seed.max_length = 128
	_seed.size_flags_horizontal = SIZE_EXPAND_FILL
	_seed.text_changed.connect(func(_value: String) -> void: _mark_preview())
	_seed.text_submitted.connect(func(_value: String) -> void: regenerate())
	seed_row.add_child(_seed)
	button(seed_row, "Random", func() -> void:
		_seed.text = Crypto.new().generate_random_bytes(6).hex_encode()
		regenerate())
	button(seed_row, "Generate", regenerate)
	var options := HBoxContainer.new()
	right.add_child(options)
	_caption(options, "Size")
	for value in [16, 32, 48, 64]:
		_region.add_item("%d × %d" % [value, value], value)
	_region.select(2)
	_region.item_selected.connect(func(_index: int) -> void: _mark_preview())
	options.add_child(_region)
	_caption(options, "Height")
	for value in [32, 64, 128, 256]:
		_depth.add_item(str(value), value)
	_depth.select(1)
	_depth.item_selected.connect(func(_index: int) -> void: _mark_preview())
	options.add_child(_depth)
	button(options, "Frame", _view.frame)
	var section := HBoxContainer.new()
	right.add_child(section)
	_cut.text = "Cut at Y"
	_cut.toggled.connect(func(_value: bool) -> void: _display(false))
	section.add_child(_cut)
	_cut_height.max_value = 255
	_cut_height.custom_minimum_size.x = 75
	_cut_height.value = 8
	_cut_height.value_changed.connect(func(_value: float) -> void:
		if _cut.button_pressed:
			_display(false))
	section.add_child(_cut_height)
	_map.text = "Biome colors"
	_map.toggled.connect(func(_value: bool) -> void: _display(false))
	section.add_child(_map)
	_legend.visible = false
	right.add_child(_legend)
	right.add_child(_view)
	_caption(right, "MMB: orbit • Shift+MMB: pan • Wheel: zoom")
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_summary)


func _caption(parent: Control, title: String) -> void:
	var item := Label.new()
	item.text = title
	parent.add_child(item)


func _show_section(index: int) -> void:
	_fields.show_section(index)
	_scroll.scroll_vertical = 0


func default_data() -> Dictionary:
	return Biome.create("new-biome")


func validate(candidate: Dictionary) -> String:
	return Biome.validate(workspace, candidate)


func render_fields() -> void:
	_fields.edit(workspace, data)
	_scroll.scroll_vertical = 0
	_result.clear()
	_mark_preview()
	if is_visible_in_tree():
		regenerate()


func collect() -> Dictionary:
	var candidate := data.duplicate(true)
	candidate["id"] = asset_id.text
	return candidate


func _mark_preview() -> void:
	_preview_dirty = true
	_summary.text = "Parameters changed — Generate to preview the current values."


func refresh_dependencies() -> void:
	if data.is_empty():
		return
	_fields.edit(workspace, data)
	regenerate()


func regenerate() -> void:
	var width := _region.get_selected_id()
	var height := _depth.get_selected_id()
	var candidate := collect()
	var graph := Biome.resolve(workspace, candidate)
	if graph.has("error"):
		_summary.text = graph["error"]
		_preview_dirty = true
		return
	var maximum := 0
	for definition in graph["definitions"].values():
		maximum = maxi(maximum, int(definition["height"]["maximum"]))
	if maximum > height:
		_summary.text = "Preview height must cover the configured maximum terrain height."
		_preview_dirty = true
		return
	var result := Generator.generate(workspace, candidate, _seed.text, Vector3i(width, height, width))
	if result.has("error"):
		_summary.text = str(result["error"])
		_preview_dirty = true
		return
	_result = result
	_result["preview_seed"] = _seed.text
	_preview_dirty = false
	_display(true)


func _display(reframe: bool) -> void:
	if _result.is_empty():
		return
	var error := _view.display(workspace, _result, int(_cut_height.value) if _cut.button_pressed else -1, _map.button_pressed)
	if not error.is_empty():
		_summary.text = error
		return
	if reframe:
		_view.frame()
	var present: Dictionary = {}
	for id in _result["dominant"].values():
		present[id] = true
	_update_legend(present)
	_summary.text = "%d voxels • %d prefabs • %d biomes • Seed: %s%s" % [_result["cells"].size(), _result["placements"].size(), present.size(), _result["preview_seed"], " • stale preview" if _preview_dirty else ""]


func _update_legend(present: Dictionary) -> void:
	for child in _legend.get_children():
		_legend.remove_child(child)
		child.queue_free()
	_legend.visible = _map.button_pressed
	if not _legend.visible:
		return
	for id in present:
		var row := HBoxContainer.new()
		_legend.add_child(row)
		var swatch := ColorRect.new()
		swatch.custom_minimum_size = Vector2(12, 12)
		var digest: String = str(id).sha256_text()
		swatch.color = Color.from_hsv(float(digest.substr(0, 4).hex_to_int()) / 65536.0, 0.65, 0.85)
		row.add_child(swatch)
		_caption(row, str(id))
