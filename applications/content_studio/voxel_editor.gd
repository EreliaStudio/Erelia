extends "res://applications/content_studio/asset_editor.gd"

const Shape = preload("res://shared/voxel/shape.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")

var _shape := OptionButton.new()
var _portal_trigger := CheckBox.new()
var _collision_view := CheckBox.new()
var _bindings := VBoxContainer.new()
var _rows: Dictionary = {}
var _preview := preload("res://applications/content_studio/voxel_preview.gd").new()
var _orientation := OptionButton.new()


func _init() -> void:
	name = "Voxels"
	folder = "voxels"


func build_fields() -> void:
	label(inspector, "Shape")
	inspector.add_child(_shape)
	_shape.item_selected.connect(_shape_selected)
	_portal_trigger.text = "Portal trigger (non-blocking)"
	inspector.add_child(_portal_trigger)
	_portal_trigger.toggled.connect(func(_active: bool) -> void: changed())
	label(inspector, "SLOT → TEXTURE / OPACITY")
	inspector.add_child(_bindings)
	_collision_view.text = "Show physical collision geometry"
	_collision_view.toggled.connect(func(_value: bool) -> void: _update_preview())
	inspector.add_child(_collision_view)
	button(inspector, "Refresh preview", _update_preview)
	for flip in range(2):
		for turn in range(4):
			_orientation.add_item("%d°%s" % [turn * 90, " inverted" if flip else ""])
	_orientation.item_selected.connect(func(_index: int) -> void: _update_preview())
	inspector.add_child(_orientation)
	var view := VBoxContainer.new()
	add_child(view)
	label(view, "3D VOXEL • middle drag / wheel")
	view.add_child(_preview)


func default_data() -> Dictionary:
	var result := JsonFile.read("res://content/voxels/grass-block.json")
	var candidate: Dictionary = result["data"].duplicate(true)
	candidate["id"] = "new-voxel"
	return candidate


func validate(candidate: Dictionary) -> String:
	return Definition.resolve(workspace, candidate).get("error", "")


func render_fields() -> void:
	_shape.clear()
	for file in list_files("shapes"):
		_shape.add_item("shapes/" + file)
		if "shapes/" + file == data["shape"]:
			_shape.select(_shape.item_count - 1)
	_portal_trigger.set_pressed_no_signal(data.get("trigger", "") == "portal")
	_rebuild_bindings(data["slots"])
	_update_preview()


func _shape_selected(_index: int) -> void:
	var current := collect()
	_rebuild_bindings(current.get("slots", {}))
	changed()
	_update_preview()


func _rebuild_bindings(previous: Dictionary) -> void:
	for child in _bindings.get_children():
		_bindings.remove_child(child)
		child.queue_free()
	_rows.clear()
	if _shape.selected < 0:
		return
	var result := Shape.load_file(workspace.path_join(_shape.get_item_text(_shape.selected)))
	if result.has("error"):
		status.text = result["error"]
		return
	var texture_files := list_files("textures")
	for slot in result["data"]["slots"]:
		label(_bindings, slot)
		var row := HBoxContainer.new()
		_bindings.add_child(row)
		var texture := OptionButton.new()
		texture.size_flags_horizontal = SIZE_EXPAND_FILL
		row.add_child(texture)
		var binding: Dictionary = previous.get(slot, {})
		for file in texture_files:
			texture.add_item("textures/" + file)
			if "textures/" + file == binding.get("texture", ""):
				texture.select(texture.item_count - 1)
		var opacity := SpinBox.new()
		opacity.max_value = 1
		opacity.step = 0.05
		opacity.value = binding.get("opacity", 1.0)
		row.add_child(opacity)
		texture.item_selected.connect(func(_i: int) -> void: changed())
		opacity.value_changed.connect(func(_value: float) -> void: changed())
		_rows[slot] = {"texture": texture, "opacity": opacity}


func collect() -> Dictionary:
	var slots: Dictionary = {}
	for key in _rows:
		var texture: OptionButton = _rows[key]["texture"]
		var opacity: SpinBox = _rows[key]["opacity"]
		slots[key] = {"texture": texture.get_item_text(texture.selected) if texture.selected >= 0 else "", "opacity": opacity.value}
	var candidate := {"id": asset_id.text, "shape": _shape.get_item_text(_shape.selected) if _shape.selected >= 0 else "", "slots": slots}
	if _portal_trigger.button_pressed:
		candidate["trigger"] = "portal"
	return candidate


func _update_preview() -> void:
	if _collision_view.button_pressed:
		var geometry := Definition.resolve_geometry(workspace, collect())
		if geometry.has("error"):
			status.text = geometry.error
			_preview.show_mesh(null)
		else:
			var collision: Dictionary = geometry.collision_shape
			_preview.show_mesh(null if collision.polygons.is_empty() else Builder.build(collision, "", {}, _orientation.selected))
		return
	var result := Definition.resolve(workspace, collect())
	if result.has("error"):
		_preview.show_mesh(null)
		status.text = result["error"]
		return
	_preview.show_mesh(Builder.build(result["shape"], workspace, result["materials"], _orientation.selected))
