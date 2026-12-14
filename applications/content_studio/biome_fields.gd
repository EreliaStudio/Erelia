extends VBoxContainer

const Portal = preload("res://shared/voxel/portal_layout.gd")

signal changed
var _root := ""
var _data: Dictionary = {}
var _body := VBoxContainer.new()
var _sections: Array[VBoxContainer] = []
var _selected_section := 0


func _ready() -> void:
	add_child(_body)


func edit(root: String, data: Dictionary) -> void:
	_root = root
	_data = data
	_data.get_or_add("sub_biomes", [])
	_rebuild()


func show_section(index: int) -> void:
	_selected_section = index
	for i in range(_sections.size()):
		_sections[i].visible = i == index


func _label(parent: Control, title: String) -> void:
	var item := Label.new()
	item.text = title
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(item)


func _button(parent: Control, title: String, action: Callable) -> void:
	var item := Button.new()
	item.text = title
	item.pressed.connect(action)
	parent.add_child(item)


func _row(parent: Control, title: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	parent.add_child(row)
	if not title.is_empty():
		var item := Label.new()
		item.text = title
		item.custom_minimum_size.x = 86
		row.add_child(item)
	return row


func _number(parent: Control, title: String, target: Dictionary, key: String, minimum: float, maximum: float, step: float) -> void:
	var row := _row(parent, title)
	var field := SpinBox.new()
	field.name = key
	field.min_value = minimum
	field.max_value = maximum
	field.step = step
	field.size_flags_horizontal = SIZE_EXPAND_FILL
	field.value = target[key]
	row.add_child(field)
	field.value_changed.connect(func(value: float) -> void:
		target[key] = int(value) if step == 1 else value
		changed.emit())


func _option(parent: Control, title: String, target: Dictionary, key: String, choices: Array) -> void:
	var row := _row(parent, title)
	var field := OptionButton.new()
	field.name = key
	field.fit_to_longest_item = false
	field.custom_minimum_size.x = 92
	field.size_flags_horizontal = SIZE_EXPAND_FILL
	field.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	for value in choices:
		field.add_item(value.get_file().get_basename() if value.contains("/") else value)
		if value == target[key]:
			field.select(field.item_count - 1)
	if not target[key] in choices:
		field.add_item(str(target[key]) + " (missing)")
		field.select(field.item_count - 1)
	row.add_child(field)
	field.item_selected.connect(func(index: int) -> void:
		if index < choices.size():
			target[key] = choices[index]
			changed.emit())


func _references(folder: String) -> Array:
	var choices: Array = []
	for file in DirAccess.get_files_at(_root.path_join(folder)):
		if file.ends_with(".json"):
			choices.append(folder + "/" + file)
	choices.sort()
	return choices


func _refresh() -> void:
	_rebuild()
	changed.emit()


func _move(entries: Array, index: int, offset: int) -> void:
	if index + offset < 0 or index + offset >= entries.size():
		return
	var item: Variant = entries.pop_at(index)
	entries.insert(index + offset, item)
	_refresh()


func _remove(entries: Array, index: int) -> void:
	entries.remove_at(index)
	_refresh()


func _weighted(parent: Control, entries: Array, key: String, folder: String) -> void:
	var choices := _references(folder)
	for index in range(entries.size()):
		var entry: Dictionary = entries[index]
		_option(parent, key.capitalize(), entry, key, choices)
		var row := _row(parent, "")
		row.size_flags_horizontal = SIZE_EXPAND_FILL
		_number(row, "Weight", entry, "weight", 0, 1000000, 0.1)
		_button(row, "−", _remove.bind(entries, index))
	_button(parent, "+ " + key, func() -> void:
		if not choices.is_empty():
			entries.append({key: choices[0], "weight": 1})
			_refresh())


func _section(parent: Control, title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	parent.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["top", "bottom", "left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 6)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	margin.add_child(box)
	_label(box, title)
	return box


func _rebuild() -> void:
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	_sections.clear()
	for index in range(4):
		var column := VBoxContainer.new()
		_body.add_child(column)
		_sections.append(column)
	var height := _section(_sections[0], "RELIEF • Perlin FBM")
	_number(height, "Min height", _data["height"], "minimum", 1, 65536, 1)
	_number(height, "Max height", _data["height"], "maximum", 1, 65536, 1)
	_number(height, "Frequency", _data["height"], "frequency", 0.00001, 1, 0.00001)
	_number(height, "Octaves", _data["height"], "octaves", 1, 8, 1)
	_label(_sections[1], "STRATA • top to bottom")
	var strata: Array = _data["strata"]
	for index in range(strata.size()):
		var layer: Dictionary = strata[index]
		var section := _section(_sections[1], "Stratum %d" % (index + 1))
		var order := _row(section, "")
		_button(order, "Up", _move.bind(strata, index, -1))
		_button(order, "Down", _move.bind(strata, index, 1))
		_button(order, "Remove", _remove.bind(strata, index))
		_option(section, "Thickness", layer, "thickness", ["fixed", "variable", "infinite"])
		_number(section, "Minimum", layer, "minimum", 1, 65536, 1)
		_number(section, "Maximum", layer, "maximum", 1, 65536, 1)
		_number(section, "Frequency", layer, "frequency", 0.00001, 1, 0.00001)
		_option(section, "Distribution", layer, "distribution", ["weighted", "perlin"])
		_weighted(section, layer["materials"], "voxel", "voxels")
	_button(_sections[1], "+ Stratum", func() -> void:
		var refs := _references("voxels")
		if refs.is_empty():
			return
		var index := strata.size()
		if index > 0 and strata[index - 1]["thickness"] == "infinite":
			index -= 1
		strata.insert(index, {"thickness": "fixed", "minimum": 1, "maximum": 1, "frequency": 0.08, "distribution": "weighted", "materials": [{"voxel": refs[0], "weight": 1}]})
		_refresh())
	_label(_sections[2], "WORLD PORTAL")
	var portal_choices := _references("prefabs")
	if not portal_choices.is_empty():
		var selection := {"portal_prefab": _data.get("portal_prefab", Portal.DEFAULT_PREFAB)}
		var row := _row(_sections[2], "Portal")
		var field := OptionButton.new()
		field.size_flags_horizontal = SIZE_EXPAND_FILL
		for reference in portal_choices:
			field.add_item(reference.get_file().get_basename())
			if reference == selection["portal_prefab"]:
				field.select(field.item_count - 1)
		row.add_child(field)
		field.item_selected.connect(func(index: int) -> void:
			_data["portal_prefab"] = portal_choices[index]
			changed.emit())
	_label(_sections[2], "PREFAB DISTRIBUTION")
	var rules: Array = _data["prefabs"]
	for index in range(rules.size()):
		var rule: Dictionary = rules[index]
		var section := _section(_sections[2], "Rule %d" % (index + 1))
		var order := _row(section, "")
		_button(order, "Up", _move.bind(rules, index, -1))
		_button(order, "Down", _move.bind(rules, index, 1))
		_button(order, "Remove", _remove.bind(rules, index))
		_number(section, "Spacing", rule, "spacing", 1, 65536, 1)
		_number(section, "Jitter", rule, "jitter", 0, 65535, 1)
		_number(section, "Probability", rule, "probability", 0, 1, 0.01)
		var rotations := _row(section, "")
		for turn in range(4):
			var flag := CheckBox.new()
			flag.text = "%d°" % (turn * 90)
			flag.button_pressed = turn in rule["rotations"]
			rotations.add_child(flag)
			flag.toggled.connect(func(active: bool) -> void:
				if active:
					rule["rotations"].append(turn)
					rule["rotations"].sort()
				else:
					rule["rotations"].erase(turn)
				changed.emit())
		_weighted(section, rule["choices"], "prefab", "prefabs")
	_button(_sections[2], "+ Prefab rule", func() -> void:
		var refs := _references("prefabs")
		if refs.is_empty():
			return
		rules.append({"choices": [{"prefab": refs[0], "weight": 1}], "spacing": 8, "jitter": 2, "probability": 0.7, "rotations": [0, 1, 2, 3]})
		_refresh())

	_label(_sections[3], "SUB-BIOMES • local variations")
	_label(_sections[3], "Base biome weight: 1. Transition in voxels.")
	var children: Array = _data["sub_biomes"]
	var references := _references("biomes")
	references.erase("biomes/" + str(_data["id"]) + ".json")
	for index in range(children.size()):
		var child: Dictionary = children[index]
		var section := _section(_sections[3], "Sub-biome %d" % (index + 1))
		_button(section, "Remove", _remove.bind(children, index))
		_option(section, "Biome", child, "biome", references)
		_number(section, "Weight", child, "weight", 0, 1000000, 0.05)
		_number(section, "Frequency", child, "frequency", 0.00001, 1, 0.00001)
		_number(section, "Transition", child, "transition", 0, 65536, 1)
	_button(_sections[3], "+ Sub-biome", func() -> void:
		for reference in references:
			var used := false
			for child in children:
				if child["biome"] == reference:
					used = true
			if not used:
				children.append({"biome": reference, "weight": 1.0, "frequency": 0.045, "transition": 4})
				_refresh()
				return)
	show_section(_selected_section)
