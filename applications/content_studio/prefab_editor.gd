extends "res://applications/content_studio/asset_editor.gd"

const Prefab = preload("res://shared/voxel/prefab.gd")
const Document = preload("res://applications/content_studio/prefab_document.gd")
const Palette = preload("res://applications/content_studio/prefab_palette.gd")
const View = preload("res://applications/content_studio/prefab_view.gd")

var _document := Document.new()
var _palette := Palette.new()
var _view := View.new()
var _size_fields: Array[SpinBox] = []
var _anchor_fields: Array[SpinBox] = []
var _layer := SpinBox.new()
var _hide_upper := CheckBox.new()
var _orientation := OptionButton.new()
var _rotation := OptionButton.new()
var _summary := Label.new()


func _init() -> void:
	name = "Prefabs"
	folder = "prefabs"


func build_fields() -> void:
	# Keep the inspector compact; the viewport is the main workspace.
	inspector.custom_minimum_size.x = 205
	label(inspector, "Dimensions X / Y / Z")
	_size_fields = _vector_fields(inspector, 1, Prefab.MAX_DIMENSION)
	button(inspector, "Apply dimensions", _resize)
	label(inspector, "Anchor X / Y / Z")
	_anchor_fields = _vector_fields(inspector, 0, Prefab.MAX_DIMENSION - 1)
	button(inspector, "Apply anchor", _apply_prefab_anchor)
	label(inspector, "Voxel palette")
	inspector.add_child(_palette)
	label(inspector, "Cell orientation")
	for flip in range(2):
		for turn in range(4):
			_orientation.add_item("%d°%s" % [turn * 90, " inverted" if flip else ""])
	inspector.add_child(_orientation)
	label(inspector, "Construction layer Y")
	_layer.min_value = 0
	_layer.step = 1
	_layer.value_changed.connect(func(_value: float) -> void:
		if not rendering:
			_update_view())
	inspector.add_child(_layer)
	_hide_upper.text = "Hide upper layers"
	_hide_upper.toggled.connect(func(_value: bool) -> void: _update_view())
	inspector.add_child(_hide_upper)
	var history := HBoxContainer.new()
	inspector.add_child(history)
	button(history, "Undo", _undo)
	button(history, "Redo", _redo)
	var view_column := VBoxContainer.new()
	view_column.size_flags_horizontal = SIZE_EXPAND_FILL
	view_column.size_flags_stretch_ratio = 3.0
	add_child(view_column)
	var controls := HBoxContainer.new()
	view_column.add_child(controls)
	label(controls, "Preview")
	for turn in range(4):
		_rotation.add_item("%d°" % (turn * 90))
	_rotation.item_selected.connect(func(_index: int) -> void:
		_update_view()
		_view.frame())
	controls.add_child(_rotation)
	button(controls, "Frame", _view.frame)
	view_column.add_child(_view)
	label(view_column, "Left: place / replace • Right: erase • Middle drag: orbit • Wheel: zoom")
	label(view_column, "Select a Y layer to build. Rotate preview to inspect; return to 0° to edit.")
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	view_column.add_child(_summary)
	_view.cell_requested.connect(_edit_cell)
	_view.hovered.connect(_hovered)


func _vector_fields(parent: Control, minimum: int, maximum: int) -> Array[SpinBox]:
	var result: Array[SpinBox] = []
	var row := HBoxContainer.new()
	parent.add_child(row)
	for axis in range(3):
		var field := SpinBox.new()
		field.min_value = minimum
		field.max_value = maximum
		field.step = 1
		field.custom_minimum_size.x = 60
		field.size_flags_horizontal = SIZE_EXPAND_FILL
		row.add_child(field)
		result.append(field)
	return result


func _read_vector(fields: Array[SpinBox]) -> Vector3i:
	return Vector3i(int(fields[0].value), int(fields[1].value), int(fields[2].value))


func serialization_indent() -> String:
	return ""


func default_data() -> Dictionary:
	return Prefab.create("new-prefab")


func validate(candidate: Dictionary) -> String:
	return Prefab.validate(workspace, candidate)


func render_fields() -> void:
	_document.load_data(data)
	_palette.load_voxels(workspace)
	_view.open_workspace(workspace)
	_rotation.select(0)
	_layer.value = 0
	_sync_fields()
	_update_view()
	_view.frame()


func collect() -> Dictionary:
	var result := _document.snapshot()
	result["id"] = asset_id.text
	return result


func _sync_fields() -> void:
	var previous := rendering
	rendering = true
	for axis in range(3):
		_size_fields[axis].value = _document.size[axis]
		_anchor_fields[axis].max_value = _document.size[axis] - 1
		_anchor_fields[axis].value = _document.anchor[axis]
	_layer.max_value = _document.size.y - 1
	rendering = previous


func _resize() -> void:
	if not _document.resize(_read_vector(_size_fields)):
		status.text = "Resize rejected: the anchor and all cells must remain inside."
		_sync_fields()
		return
	_modified()


func _apply_prefab_anchor() -> void:
	if _document.set_anchor(_read_vector(_anchor_fields)):
		_modified()


func _edit_cell(point: Vector3i, erase: bool) -> void:
	if _rotation.selected != 0:
		return
	var reference := _palette.reference()
	if erase:
		if _document.erase(point):
			_modified()
	elif not reference.is_empty() and _document.put(point, reference, _orientation.selected):
		_modified()


func _undo() -> void:
	if _document.undo():
		_modified()


func _redo() -> void:
	if _document.redo():
		_modified()


func _modified() -> void:
	changed()
	_sync_fields()
	_update_view()


func _update_view() -> void:
	_view.display(_document.snapshot(), int(_layer.value), maxi(0, _rotation.selected), _hide_upper.button_pressed)
	_summary.text = "%d cells | Layer %d | Anchor %s" % [_document.cells.size(), int(_layer.value), str(_document.anchor)]


func _hovered(point: Vector3i) -> void:
	if Prefab.in_bounds(point, _document.size):
		_summary.text = "%d cells | Cursor %s | Anchor %s" % [_document.cells.size(), str(point), str(_document.anchor)]


func refresh_dependencies() -> void:
	_palette.load_voxels(workspace)
	_view.open_workspace(workspace)
	_update_view()
