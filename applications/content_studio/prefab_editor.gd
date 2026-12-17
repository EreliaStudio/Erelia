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
var _pick_anchor := Button.new()
var _brush_popup := PopupPanel.new()
var _brush_first: Array[SpinBox] = []
var _brush_last: Array[SpinBox] = []
const MarkerForm = preload("res://applications/content_studio/structured_json.gd")
const MarkerFields = preload("res://applications/content_studio/content_fields.gd")
var _marker_input := MarkerForm.new()
var _markers_popup := PopupPanel.new()


func _init() -> void:
	name = "Prefabs"
	folder = "prefabs"


func _ready() -> void:
	add_theme_constant_override("separation", 12)
	inspector.custom_minimum_size.x = 205
	add_child(inspector)
	_caption(inspector, "PREFABS")
	asset_actions(inspector)
	files.custom_minimum_size.y = 95
	files.item_selected.connect(_select)
	inspector.add_child(files)
	var file_actions := HBoxContainer.new()
	inspector.add_child(file_actions)
	button(file_actions, "New", _new)
	button(file_actions, "Save", save)
	_caption(inspector, "Stable asset ID")
	inspector.add_child(asset_id)
	asset_id.text_changed.connect(func(_value: String) -> void: changed())
	_caption(inspector, "VOXEL PALETTE")
	inspector.add_child(_palette)
	_palette.size_flags_vertical = SIZE_EXPAND_FILL
	build_fields()


func _caption(parent: Control, title: String, width: float = 0.0) -> void:
	var item := Label.new()
	item.text = title
	item.custom_minimum_size.x = width
	parent.add_child(item)


func _toolbar(parent: VBoxContainer) -> HBoxContainer:
	var row := HBoxContainer.new()
	parent.add_child(row)
	return row


func build_fields() -> void:
	var view_column := VBoxContainer.new()
	view_column.size_flags_horizontal = SIZE_EXPAND_FILL
	view_column.size_flags_vertical = SIZE_EXPAND_FILL
	add_child(view_column)
	var dimensions := _toolbar(view_column)
	_caption(dimensions, "Size X/Y/Z", 82)
	_size_fields = _vector_fields(dimensions, 1, Prefab.MAX_DIMENSION)
	button(dimensions, "Apply", _resize)
	var anchors := _toolbar(view_column)
	_caption(anchors, "Anchor", 82)
	_anchor_fields = _vector_fields(anchors, 0, Prefab.MAX_DIMENSION - 1)
	button(anchors, "Apply", _apply_prefab_anchor)
	_pick_anchor.text = "Pick voxel"
	_pick_anchor.toggle_mode = true
	_pick_anchor.toggled.connect(_anchor_mode)
	anchors.add_child(_pick_anchor)
	var markers := _toolbar(view_column)
	_caption(markers, "Markers", 82)
	button(markers, "Edit markers", func() -> void: _markers_popup.popup_centered(Vector2i(430, 480)))
	add_child(_markers_popup)
	var marker_scroll := ScrollContainer.new()
	_markers_popup.add_child(marker_scroll)
	marker_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var marker_box := VBoxContainer.new()
	marker_box.size_flags_horizontal = SIZE_EXPAND_FILL
	marker_scroll.add_child(marker_box)
	marker_box.add_child(_marker_input)
	button(marker_box, "Apply markers", func() -> void:
		_apply_markers()
		_markers_popup.hide())
	var paint := _toolbar(view_column)
	_caption(paint, "Orientation")
	for flip in range(2):
		for turn in range(4):
			_orientation.add_item("%d°%s" % [turn * 90, " inverted" if flip else ""])
	paint.add_child(_orientation)
	_caption(paint, "Layer Y")
	_layer.min_value = 0
	_layer.step = 1
	_layer.value_changed.connect(func(_value: float) -> void:
		if not rendering:
			_update_view())
	paint.add_child(_layer)
	_hide_upper.text = "Hide above"
	_hide_upper.toggled.connect(func(_value: bool) -> void: _update_view())
	paint.add_child(_hide_upper)
	var controls := _toolbar(view_column)
	_caption(controls, "Preview")
	for turn in range(4):
		_rotation.add_item("%d°" % (turn * 90))
	_rotation.item_selected.connect(func(_index: int) -> void:
		_update_view()
		_view.frame())
	controls.add_child(_rotation)
	button(controls, "Frame", _view.frame)
	button(controls, "Undo", _undo)
	button(controls, "Redo", _redo)
	button(controls, "Volume brush", _open_brush)
	add_child(_brush_popup)
	var brush := VBoxContainer.new()
	_brush_popup.add_child(brush)
	_caption(brush, "Inclusive voxel coordinates (X / Y / Z)")
	_caption(brush, "First corner")
	_brush_first = _vector_fields(brush, 0, Prefab.MAX_DIMENSION - 1)
	_caption(brush, "Opposite corner")
	_brush_last = _vector_fields(brush, 0, Prefab.MAX_DIMENSION - 1)
	_caption(brush, "Fill uses the selected palette voxel and orientation.")
	_caption(brush, "Erase removes cells; the Air palette entry carves.")
	var brush_actions := _toolbar(brush)
	button(brush_actions, "Fill volume", func() -> void: _apply_brush(false))
	button(brush_actions, "Erase volume", func() -> void: _apply_brush(true))
	view_column.add_child(_view)
	_view.custom_minimum_size = Vector2(320, 230)
	_caption(view_column, "LMB: place • RMB: erase • MMB: orbit • Shift+MMB: pan • Wheel: zoom")
	_summary.autowrap_mode = TextServer.AUTOWRAP_OFF
	view_column.add_child(_summary)
	_view.cell_requested.connect(_edit_cell)
	_view.anchor_requested.connect(_select_anchor)
	_view.hovered.connect(_hovered)


func _vector_fields(parent: Control, minimum: int, maximum: int) -> Array[SpinBox]:
	var result: Array[SpinBox] = []
	var row := HBoxContainer.new()
	row.size_flags_horizontal = SIZE_EXPAND_FILL
	parent.add_child(row)
	for axis in range(3):
		var field := SpinBox.new()
		field.min_value = minimum
		field.max_value = maximum
		field.step = 1
		field.custom_minimum_size.x = 75
		field.size_flags_horizontal = SIZE_EXPAND_FILL
		row.add_child(field)
		result.append(field)
	return result


func _read_vector(fields: Array[SpinBox]) -> Vector3i:
	return Vector3i(int(fields[0].value), int(fields[1].value), int(fields[2].value))


func file_size_limit() -> int:
	return 0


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
	_pick_anchor.set_pressed_no_signal(false)
	_view.anchor_mode = false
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
	var axis := MarkerFields.integer(0, 0, Prefab.MAX_DIMENSION - 1)
	_marker_input.configure(workspace, MarkerFields.map(MarkerFields.tuple([axis, axis, axis], [0, 0, 0], ["X", "Y", "Z"]), {}, "Marker ID"))
	_marker_input.text = JSON.stringify(_document.markers)
	rendering = previous


func _apply_markers() -> void:
	var value: Variant = JSON.parse_string(_marker_input.text)
	if not value is Dictionary:
		status.text = "Expected a marker ID to coordinate mapping."
		return
	var candidate := _document.snapshot()
	candidate["markers"] = value
	var error := Prefab.validate(workspace, candidate)
	if not error.is_empty():
		status.text = error
		return
	if _document.set_markers(value):
		_modified()


func _resize() -> void:
	if not _document.resize(_read_vector(_size_fields)):
		status.text = "Resize rejected: the anchor and all cells must remain inside."
		_sync_fields()
		return
	_modified()


func _apply_prefab_anchor() -> void:
	if _document.set_anchor(_read_vector(_anchor_fields)):
		_modified()


func _anchor_mode(active: bool) -> void:
	_view.anchor_mode = active
	if active:
		_rotation.select(0)
		_update_view()
		status.text = "Click a visible solid voxel to set the placement anchor."


func _select_anchor(point: Vector3i) -> void:
	if not _document.cells.has(point) or _document.cells[point]["voxel"] == Prefab.AIR:
		status.text = "Select an occupied voxel, not an empty or carving cell."
		return
	if _document.set_anchor(point):
		_modified()
	_pick_anchor.set_pressed_no_signal(false)
	_view.anchor_mode = false
	status.text = "Anchor set to " + str(point)


func _edit_cell(point: Vector3i, erase: bool) -> void:
	if _rotation.selected != 0:
		return
	var reference := _palette.reference()
	if erase:
		if _document.erase(point):
			_modified()
	elif not reference.is_empty() and _document.put(point, reference, _orientation.selected):
		_modified()


func _open_brush() -> void:
	if _rotation.selected != 0:
		status.text = "Return to the unrotated preview before editing."
		return
	for axis in range(3):
		_brush_first[axis].max_value = _document.size[axis] - 1
		_brush_last[axis].max_value = _document.size[axis] - 1
	_brush_first[1].value = _layer.value
	_brush_last[1].value = _layer.value
	_brush_popup.popup_centered(Vector2i(440, 250))


func _apply_brush(remove: bool) -> void:
	if _rotation.selected != 0:
		return
	var error := _document.edit_volume(_read_vector(_brush_first), _read_vector(_brush_last), _palette.reference(), _orientation.selected, remove)
	if not error.is_empty():
		status.text = error
		return
	_modified()
	_brush_popup.hide()
	status.text = "Volume updated. Undo restores the entire operation."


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
	_view.display(_document.snapshot(false), int(_layer.value), maxi(0, _rotation.selected), _hide_upper.button_pressed)
	_summary.text = "%d cells | Layer %d | Anchor %s" % [_document.cells.size(), int(_layer.value), str(_document.anchor)]
	if _rotation.selected != 0:
		_summary.text += " | Rotated preview (read-only)"


func _hovered(point: Vector3i) -> void:
	if Prefab.in_bounds(point, _document.size):
		_summary.text = "%d cells | Cursor %s | Anchor %s" % [_document.cells.size(), str(point), str(_document.anchor)]


func refresh_dependencies() -> void:
	_palette.load_voxels(workspace)
	_view.open_workspace(workspace)
	_update_view()
