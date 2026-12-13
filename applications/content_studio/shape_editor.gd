extends "res://applications/content_studio/asset_editor.gd"

const Shape = preload("res://shared/voxel/shape.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")

var _slots := LineEdit.new()
var _collision := OptionButton.new()
var _show_collision := CheckButton.new()
var _polygons := ItemList.new()
var _slot := LineEdit.new()
var _vertices := preload("res://applications/content_studio/vertex_table.gd").new()
var _preview := preload("res://applications/content_studio/voxel_preview.gd").new()
var _orientation := OptionButton.new()
var _selected := -1
var _polygon_dirty := false


func _init() -> void:
	name = "Shapes"
	folder = "shapes"


func build_fields() -> void:
	label(inspector, "Collision shape")
	inspector.add_child(_collision)
	_collision.item_selected.connect(func(_index: int) -> void:
		changed()
		_update_preview())
	_show_collision.text = "Preview collision geometry"
	_show_collision.toggled.connect(func(_enabled: bool) -> void: _update_preview())
	inspector.add_child(_show_collision)
	label(inspector, "Named slots (comma-separated)")
	inspector.add_child(_slots)
	_slots.text_changed.connect(func(_value: String) -> void: changed())
	label(inspector, "Polygons")
	_polygons.custom_minimum_size.y = 68
	_polygons.item_selected.connect(_select_polygon)
	inspector.add_child(_polygons)
	var actions := HBoxContainer.new()
	inspector.add_child(actions)
	button(actions, "Duplicate polygon", _duplicate_polygon)
	button(actions, "Remove", _remove_polygon)
	label(inspector, "Selected polygon slot")
	inspector.add_child(_slot)
	_slot.text_changed.connect(func(_value: String) -> void: _edit_polygon())
	label(inspector, "Vertices — position and UV (0–1)")
	_vertices.changed.connect(_edit_polygon)
	inspector.add_child(_vertices)
	button(inspector, "Apply polygon / slots", _apply)
	for flip in range(2):
		for turn in range(4):
			_orientation.add_item("%d°%s" % [turn * 90, " inverted" if flip else ""])
	_orientation.item_selected.connect(func(_index: int) -> void: _update_preview())
	inspector.add_child(_orientation)
	var view := VBoxContainer.new()
	add_child(view)
	label(view, "3D SHAPE • middle drag / wheel")
	view.add_child(_preview)


func default_data() -> Dictionary:
	var source := Shape.load_file("res://content/shapes/cube.json")
	var result: Dictionary = source["data"].duplicate(true)
	result["id"] = "new-shape"
	return result


func validate(candidate: Dictionary) -> String:
	var error := Shape.validate(candidate)
	if not error.is_empty():
		return error
	var collision := Shape.collision(workspace, candidate)
	if collision.has("error"):
		return str(collision["error"])
	if candidate.has("collision_shape"):
		for file in list_files("shapes"):
			var existing := Shape.load_file(workspace.path_join("shapes").path_join(file))
			if not existing.has("error") and existing["data"].get("collision_shape") == "shapes/" + candidate["id"] + ".json":
				return "Shape is already referenced as direct collision geometry by " + file
	# Do not leave existing voxels with missing or extra slot bindings.
	for file in list_files("voxels"):
		var loaded := JsonFile.read(workspace.path_join("voxels").path_join(file))
		if loaded.has("error") or not loaded["data"] is Dictionary:
			continue
		var voxel: Dictionary = loaded["data"]
		if voxel.get("shape") != "shapes/" + candidate["id"] + ".json":
			continue
		var slots: Variant = voxel.get("slots")
		if not slots is Dictionary or slots.size() != candidate["slots"].size():
			return "Slot change would invalidate " + file
		for slot in candidate["slots"]:
			if not slots.has(slot):
				return "Slot change would invalidate " + file
	return ""


func render_fields() -> void:
	_collision.clear()
	_collision.add_item("Use visual geometry")
	_collision.set_item_metadata(0, "")
	for file in list_files("shapes"):
		if file == str(data["id"]) + ".json":
			continue
		var loaded := Shape.load_file(workspace.path_join("shapes").path_join(file))
		if loaded.has("error") or loaded["data"].has("collision_shape"):
			continue
		_collision.add_item(file.get_basename())
		var index := _collision.item_count - 1
		var reference := "shapes/" + file
		_collision.set_item_metadata(index, reference)
		if data.get("collision_shape") == reference:
			_collision.select(index)
	_slots.text = ", ".join(data["slots"].keys())
	_polygon_dirty = false
	_render_polygons(0)


func _render_polygons(index: int) -> void:
	_polygons.clear()
	for i in range(data["polygons"].size()):
		_polygons.add_item("%02d • %s" % [i + 1, data["polygons"][i]["slot"]])
	_selected = -1
	if index >= 0 and index < _polygons.item_count:
		_select_polygon(index)
	_update_preview()


func _select_polygon(index: int) -> void:
	if _polygon_dirty and index != _selected:
		_polygons.deselect_all()
		_polygons.select(_selected)
		status.text = "Apply polygon changes before changing selection."
		return
	_selected = index
	_polygons.select(index)
	_slot.text = data["polygons"][index]["slot"]
	_vertices.set_vertices(data["polygons"][index]["vertices"])
	_polygon_dirty = false
	_update_preview()


func _edit_polygon() -> void:
	if not rendering:
		_polygon_dirty = true
		changed()


func collect() -> Dictionary:
	var candidate := data.duplicate(true)
	candidate["id"] = asset_id.text
	if _collision.selected > 0:
		candidate["collision_shape"] = _collision.get_item_metadata(_collision.selected)
	else:
		candidate.erase("collision_shape")
	var slots: Dictionary = {}
	for value in _slots.text.split(","):
		var slot := value.strip_edges()
		if slots.has(slot):
			status.text = "Duplicate slot."
			return {}
		slots[slot] = 1
	candidate["slots"] = slots
	if _selected >= 0:
		candidate["polygons"][_selected] = {"slot": _slot.text.strip_edges(), "vertices": _vertices.vertices()}
	return candidate


func _apply() -> void:
	var candidate := collect()
	if candidate.is_empty():
		return
	var error := validate(candidate)
	if not error.is_empty():
		status.text = error
		return
	data = candidate
	_polygon_dirty = false
	dirty = true
	_render_polygons(_selected)
	status.text = "Polygon and slots applied."


func _duplicate_polygon() -> void:
	if _polygon_dirty or _selected < 0:
		status.text = "Apply the current polygon first."
		return
	if data["polygons"].size() >= 128:
		return
	data["polygons"].append(data["polygons"][_selected].duplicate(true))
	dirty = true
	_render_polygons(data["polygons"].size() - 1)


func _remove_polygon() -> void:
	if _polygon_dirty or _selected < 0 or data["polygons"].size() <= 1:
		return
	data["polygons"].remove_at(_selected)
	dirty = true
	_render_polygons(mini(_selected, data["polygons"].size() - 1))


func _update_preview() -> void:
	if Shape.validate(data).is_empty():
		var selected_shape := data
		if _show_collision.button_pressed:
			var candidate := data.duplicate(true)
			candidate.erase("collision_shape")
			if _collision.selected > 0:
				candidate["collision_shape"] = _collision.get_item_metadata(_collision.selected)
			var loaded := Shape.collision(workspace, candidate)
			if loaded.has("error"):
				return
			selected_shape = loaded["data"]
		_preview.show_mesh(Builder.build(selected_shape, "", {}, _orientation.selected, -1 if _show_collision.button_pressed else _selected))
