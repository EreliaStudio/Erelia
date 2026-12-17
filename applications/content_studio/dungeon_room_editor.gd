extends "res://applications/content_studio/asset_editor.gd"

const Room = preload("res://shared/voxel/dungeon_room.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Document = preload("res://applications/content_studio/prefab_document.gd")
const Palette = preload("res://applications/content_studio/prefab_palette.gd")
const Preview = preload("res://applications/content_studio/dungeon_preview.gd")
const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")
const View = preload("res://applications/content_studio/prefab_view.gd")

var _unit := LineEdit.new()
var _units := ItemList.new()
var _openings := ItemList.new()
var _coords: Array[SpinBox] = []
var _face := OptionButton.new()
var _document := Document.new()
var _palette := Palette.new()
var _view := View.new()
var _layer := SpinBox.new()
var _orientation := OptionButton.new()
var _hide_upper := CheckBox.new()
var _cells: Array = []
var _faces: Array = []
var _embedded := false
var _base_geometry: Dictionary = {}
var _unit_overrides: Dictionary = {}
var _selected_cell := Vector3i.ZERO
var _version := 2
var _unit_reference := ""
var _category := LineEdit.new()
const Fields = preload("res://applications/content_studio/content_fields.gd")
const Structured = preload("res://applications/content_studio/structured_json.gd")
var _recipe := Structured.new()
var _procedural := Structured.new()
var _variant := SpinBox.new()
var _preview := Preview.new()
var _show_sockets := CheckBox.new()


func _init() -> void:
	name = "Dungeon Rooms"
	folder = "rooms"


func build_fields() -> void:
	label(inspector, "Occupancy cells (7 × 7 × 7 voxels) and exposed face openings")
	var row := HBoxContainer.new()
	inspector.add_child(row)
	for axis in ["X", "Y", "Z"]:
		label(row, axis)
		var field := SpinBox.new()
		field.min_value = -64
		field.max_value = 64
		field.step = 1
		field.size_flags_horizontal = SIZE_EXPAND_FILL
		row.add_child(field)
		_coords.append(field)
	button(row, "Add cell", _add_unit)
	button(row, "Remove cell", _remove_unit)
	var lists := HBoxContainer.new()
	inspector.add_child(lists)
	for list in [_units, _openings]:
		var column := VBoxContainer.new()
		column.size_flags_horizontal = SIZE_EXPAND_FILL
		lists.add_child(column)
		label(column, "Occupied cells" if list == _units else "Openings")
		list.custom_minimum_size.y = 110
		column.add_child(list)
	_units.item_selected.connect(func(index: int) -> void: _select_cell(Prefab.coordinate(_cells[index])))
	_openings.item_selected.connect(func(index: int) -> void:
		_set_coords(Prefab.coordinate(_faces[index].slice(0, 3)))
		_face.select(Room.FACES.keys().find(_faces[index][3])))
	var faces := HBoxContainer.new()
	inspector.add_child(faces)
	for direction in Room.FACES:
		_face.add_item(direction)
	faces.add_child(_face)
	button(faces, "Add opening", _add_opening)
	button(faces, "Remove opening", _remove_opening)
	button(faces, "Validate room", _validate_current)
	label(inspector, "Internal shared faces open automatically. Vertical internal connections are downward shafts; exposed vertical faces may connect to matching shaft sockets.")
	var reference := HBoxContainer.new()
	inspector.add_child(reference)
	label(reference, "Unit prefab")
	_unit.placeholder_text = "prefabs/room-floor.json"
	_unit.size_flags_horizontal = SIZE_EXPAND_FILL
	reference.add_child(_unit)
	_unit.text_changed.connect(func(_value: String) -> void: changed())
	button(reference, "Load unit", _load_unit)
	var paint := HBoxContainer.new()
	inspector.add_child(paint)
	label(paint, "Voxel layer Y")
	_layer.min_value = 0
	_layer.max_value = 6
	_layer.step = 1
	paint.add_child(_layer)
	_layer.value_changed.connect(func(_value: float) -> void: _update_view())
	for flip in range(2):
		for turn in range(4):
			_orientation.add_item("%d°%s" % [turn * 90, " inverted" if flip else ""])
	paint.add_child(_orientation)
	_hide_upper.text = "Hide above"
	paint.add_child(_hide_upper)
	_hide_upper.toggled.connect(func(_value: bool) -> void: _update_view())
	button(paint, "Undo", _undo)
	button(paint, "Redo", _redo)
	button(paint, "Frame", _view.frame)
	var geometry := HBoxContainer.new()
	inspector.add_child(geometry)
	_palette.custom_minimum_size.x = 170
	geometry.add_child(_palette)
	_view.custom_minimum_size = Vector2(300, 330)
	geometry.add_child(_view)
	_view.cell_requested.connect(_edit_cell)
	label(inspector, "Select an occupied cell to edit its 7-voxel geometry with LMB / RMB. Changes are private to the room; the original prefab is not overwritten.")
	label(inspector, "Optional room category (decoration profile)")
	inspector.add_child(_category)
	_category.text_changed.connect(func(_value: String) -> void: changed())
	label(inspector, "Composite recipe: slots with id, at, optional, candidates (room and rotations), exclusive_group. Leave empty for a fixed room.")
	inspector.add_child(_recipe)
	_recipe.text_changed.connect(changed)
	label(inspector, "Optional procedural bounds: min_cells, max_cells, min_levels, max_levels")
	inspector.add_child(_procedural)
	_procedural.text_changed.connect(changed)
	label(inspector, "Resolved room variant / procedural seed")
	_variant.min_value = 0
	_variant.max_value = 255
	_variant.step = 1
	inspector.add_child(_variant)
	_show_sockets.text = "Show potential sockets (authoring only)"
	inspector.add_child(_show_sockets)
	_show_sockets.toggled.connect(func(_value: bool) -> void: preview_room())
	button(inspector, "Preview resolved room", preview_room)
	inspector.add_child(_preview)


func default_data() -> Dictionary:
	return {"version": 2, "id": "new-room", "unit": "prefabs/room-floor.json", "occupied_cells": [[0, 0, 0]], "openings": [[0, 0, 0, "west"]]}


func validate(candidate: Dictionary) -> String:
	return Room.load_definition(workspace, candidate).get("error", "")


func render_fields() -> void:
	var axis := Fields.integer(0, -64, 64)
	var slot := Fields.object({"id": Fields.text("slot"), "at": Fields.tuple([axis, axis, axis], [0, 0, 0], ["X", "Y", "Z"]),
		"optional": Fields.toggle(false), "exclusive_group": Fields.text(),
		"candidates": Fields.array(Fields.object({"room": Fields.ref(["rooms"]), "rotations": Fields.array(Fields.choices([0, 1, 2, 3], 0), [0], 4)}))})
	_recipe.configure(workspace, Fields.object({"slots": Fields.array(slot, [], 16)}, {"slots": []}), true)
	_procedural.configure(workspace, Fields.object({"min_cells": Fields.integer(1, 1, 32), "max_cells": Fields.integer(2, 1, 32),
		"min_levels": Fields.integer(1, 1, 4), "max_levels": Fields.integer(1, 1, 4)}, {"min_cells": 1, "max_cells": 2}), true)
	_category.text = data.get("category", "")
	_recipe.text = JSON.stringify(data.composite, "  ") if data.has("composite") else ""
	_procedural.text = JSON.stringify(data.procedural, "  ") if data.has("procedural") else ""
	_version = int(data.get("version", 1))
	_unit_reference = data.unit
	_unit.text = _unit_reference
	_embedded = data.has("geometry")
	var room := Room.load_definition(workspace, data)
	if room.has("error"):
		status.text = room.error
		return
	_cells = room.occupied.map(Prefab.components)
	_faces.clear()
	if _version == 2:
		_faces = data.openings.duplicate(true)
	else:
		for door in room.doors:
			_faces.append([door.at.x, 0, door.at.y, Room.DIRECTIONS.find_key(door.direction)])
	_base_geometry = room.asset
	_unit_overrides = room.get("tiles", {}).duplicate(true)
	_selected_cell = Vector3i.ZERO
	_document.load_data(_unit_overrides.get(_selected_cell, _base_geometry))
	_palette.load_voxels(workspace)
	_view.open_workspace(workspace)
	_layer.value = 0
	_refresh_lists()
	_update_view()
	_view.frame()


func collect() -> Dictionary:
	# Leave legacy rooms untouched until the user actually edits them.
	if _version == 1 and not dirty:
		return data.duplicate(true)
	var result := {"version": 2, "id": asset_id.text, "unit": _unit.text.strip_edges(),
		"occupied_cells": _cells.duplicate(true), "openings": _faces.duplicate(true)}
	if not _category.text.strip_edges().is_empty():
		result["category"] = _category.text.strip_edges()
	if not _procedural.text.strip_edges().is_empty():
		result["procedural"] = JSON.parse_string(_procedural.text)
	if not _recipe.text.strip_edges().is_empty():
		result["composite"] = JSON.parse_string(_recipe.text)
	if _embedded:
		result["geometry"] = _base_geometry
	if not _unit_overrides.is_empty():
		var overrides: Array = []
		for cell in _cells:
			var point := Prefab.coordinate(cell)
			if _unit_overrides.has(point):
				overrides.append({"at": cell, "geometry": _unit_overrides[point]})
		result["unit_geometry"] = overrides
	return result


func _point() -> Vector3i:
	return Vector3i(int(_coords[0].value), int(_coords[1].value), int(_coords[2].value))


func _set_coords(point: Vector3i) -> void:
	for axis in range(3):
		_coords[axis].value = point[axis]


func _refresh_lists() -> void:
	_units.clear()
	_openings.clear()
	for cell in _cells:
		_units.add_item(str(Prefab.coordinate(cell)))
		if Prefab.coordinate(cell) == _selected_cell:
			_units.select(_units.item_count - 1)
	for face in _faces:
		_openings.add_item("%s / %s" % [str(Prefab.coordinate(face.slice(0, 3))), face[3]])


func _select_cell(point: Vector3i) -> void:
	_selected_cell = point
	_set_coords(point)
	_document.load_data(_unit_overrides.get(point, _base_geometry))
	_layer.value = 0
	_update_view()
	_view.frame()


func _add_unit() -> void:
	var cell := _point()
	if Prefab.components(cell) in _cells or _cells.size() >= 128:
		status.text = "Duplicate cell or room cell limit reached."
		return
	var touches := false
	for direction: Vector3i in Room.FACES.values():
		if Prefab.components(cell + direction) in _cells:
			touches = true
	if not touches:
		status.text = "New cells must touch an occupied face."
		return
	for face in _faces:
		if Prefab.coordinate(face.slice(0, 3)) + Room.FACES[face[3]] == cell:
			status.text = "Remove the exposed opening before adding its neighboring cell."
			return
	_cells.append(Prefab.components(cell))
	changed()
	_refresh_lists()


func _remove_unit() -> void:
	var cell := _point()
	if cell == Vector3i.ZERO:
		status.text = "The origin cell is required."
		return
	for face in _faces:
		if Prefab.coordinate(face.slice(0, 3)) == cell:
			status.text = "Remove the cell's openings first."
			return
	var value := Prefab.components(cell)
	if value not in _cells:
		return
	var remaining: Dictionary = {}
	for row in _cells:
		if row != value:
			remaining[Prefab.coordinate(row)] = true
	if Room._reachable(remaining, Vector3i.ZERO, true).size() != remaining.size():
		status.text = "Removing this cell would disconnect the room."
		return
	_cells.erase(value)
	_unit_overrides.erase(cell)
	if _selected_cell == cell:
		_select_cell(Vector3i.ZERO)
	changed()
	_refresh_lists()


func _add_opening() -> void:
	var cell := _point()
	var direction := _face.get_item_text(_face.selected)
	var value := [cell.x, cell.y, cell.z, direction]
	if Prefab.components(cell) not in _cells or Prefab.components(cell + Room.FACES[direction]) in _cells or value in _faces:
		status.text = "An opening must occupy a unique exposed face."
		return
	_faces.append(value)
	changed()
	_refresh_lists()


func _remove_opening() -> void:
	var cell := _point()
	var value := [cell.x, cell.y, cell.z, _face.get_item_text(_face.selected)]
	if value in _faces:
		_faces.erase(value)
		changed()
		_refresh_lists()


func _validate_current() -> void:
	var error := validate(collect())
	if _unit.text.strip_edges() != _unit_reference:
		error = "Load the selected unit prefab before saving."
	status.text = "Room definition valid." if error.is_empty() else error


func save() -> void:
	if _unit.text.strip_edges() != _unit_reference:
		status.text = "Load the selected unit prefab before saving."
		return
	super.save()


func _load_unit() -> void:
	var reference := _unit.text.strip_edges()
	var result := Prefab.load_file(workspace, reference)
	if result.has("error"):
		status.text = result.error
		return
	if Prefab.coordinate(result.data.size) != Vector3i.ONE * Room.SIDE or Prefab.coordinate(result.data.anchor) != Vector3i(3, 1, 3):
		status.text = "The unit must measure 7 × 7 × 7 with anchor [3,1,3]."
		return
	if _embedded or not _unit_overrides.is_empty():
		confirm.call("Replace base geometry and reset all edited cells?", _apply_unit.bind(reference, result.data))
	else:
		_apply_unit(reference, result.data)


func _apply_unit(reference: String, asset: Dictionary) -> void:
	_unit_reference = reference
	_unit.text = reference
	_base_geometry = asset
	_unit_overrides.clear()
	_document.load_data(asset)
	_embedded = false
	changed()
	_update_view()
	_view.frame()


func _edit_cell(point: Vector3i, erase: bool) -> void:
	if erase:
		if _document.erase(point):
			_modified()
	elif not _palette.reference().is_empty() and _document.put(point, _palette.reference(), _orientation.selected):
		_modified()


func _modified() -> void:
	_unit_overrides[_selected_cell] = _document.snapshot()
	changed()
	_update_view()


func _undo() -> void:
	if _document.undo():
		_modified()


func _redo() -> void:
	if _document.redo():
		_modified()


func _update_view() -> void:
	_view.display(_document.snapshot(false), int(_layer.value), 0, _hide_upper.button_pressed)


func refresh_dependencies() -> void:
	_palette.load_voxels(workspace)
	_view.open_workspace(workspace)
	_update_view()


func preview_room() -> void:
	var room := Room.load_definition(workspace, collect())
	if room.has("error"):
		_preview.clear(room.error)
		status.text = room.error
		return
	var summary := ""
	if room.has("composite_variants"):
		var variants: Array = room.composite_variants
		var selected := int(_variant.value) % variants.size()
		summary = "%d compatible variants; %d incompatible combinations. Variant %d: " % [variants.size(), room.composite_diagnostics.size(), selected]
		room = variants[selected]
	elif room.has("procedural"):
		room = Room.generate(room, str(int(_variant.value)))
		if room.has("error"):
			_preview.clear(room.error)
			return
	var used: Dictionary = {}
	if _show_sockets.button_pressed:
		for door in room.doors:
			used[door.key] = true
	var placements: Array = []
	for cell: Vector3i in room.occupied:
		var down: bool = _show_sockets.button_pressed and room.has("volume") and Room.permits_drop(room, cell, Vector3i.DOWN)
		var up: bool = _show_sockets.button_pressed and room.has("volume") and Room.permits_drop(room, cell, Vector3i.UP)
		placements.append({"origin": cell * Room.SIDE, "prefab": Room.fit_cell(room, cell, used, down, up)})
	_preview.show_placements(workspace, placements, summary + "%d cells | %d horizontal sockets | %s" % [room.occupied.size(), room.doors.size(), str(room.get("composite_selection", {}))] + (" | Potential sockets open (authoring only)" if _show_sockets.button_pressed else " | Unconnected sockets sealed") + " | Exposed sockets: " + str(room.get("sockets", [])))
