extends VBoxContainer

signal changed
var _table := GridContainer.new()
var _rows: Array[Array] = []
var _rendering := false


func _ready() -> void:
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 144
	add_child(scroll)
	_table.columns = 6
	_table.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(_table)
	var actions := HBoxContainer.new()
	add_child(actions)
	var add := Button.new()
	add.text = "Add vertex"
	add.pressed.connect(_add)
	actions.add_child(add)
	var remove := Button.new()
	remove.text = "Remove last"
	remove.pressed.connect(_remove)
	actions.add_child(remove)


func set_vertices(vertices: Array) -> void:
	_rendering = true
	for child in _table.get_children():
		_table.remove_child(child)
		child.queue_free()
	_rows.clear()
	for title in ["#", "X", "Y", "Z", "U", "V"]:
		var label := Label.new()
		label.text = title
		_table.add_child(label)
	for vertex in vertices:
		_append(vertex)
	_rendering = false


func _append(vertex: Dictionary) -> void:
	var index := Label.new()
	index.text = str(_rows.size() + 1)
	_table.add_child(index)
	var fields: Array[SpinBox] = []
	for component in vertex["position"] + vertex["uv"]:
		var field := SpinBox.new()
		field.min_value = 0
		field.max_value = 1
		field.step = 0.0001
		field.custom_minimum_size.x = 64
		field.size_flags_horizontal = SIZE_EXPAND_FILL
		field.value = component
		field.value_changed.connect(func(_value: float) -> void:
			if not _rendering:
				changed.emit())
		_table.add_child(field)
		fields.append(field)
	_rows.append(fields)


func vertices() -> Array:
	var result: Array = []
	for fields in _rows:
		result.append({"position": [fields[0].value, fields[1].value, fields[2].value],
			"uv": [fields[3].value, fields[4].value]})
	return result


func _add() -> void:
	if _rows.size() >= 32:
		return
	_append({"position": [0.0, 0.0, 0.0], "uv": [0.0, 0.0]})
	changed.emit()


func _remove() -> void:
	if _rows.size() <= 3:
		return
	var current := vertices()
	current.pop_back()
	set_vertices(current)
	changed.emit()
