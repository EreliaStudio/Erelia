extends VBoxContainer

# A typed tree of controls for existing content schemas. Structural edits
# rebuild only this field; scalar edits update the detached draft in place.
signal changed
var value: Variant
var schema: Dictionary
var workspace := ""


func configure(root: String, description: Dictionary, initial: Variant) -> void:
	workspace = root
	schema = description
	value = _copy(initial)
	_rebuild()


func _copy(item: Variant) -> Variant:
	return item.duplicate(true) if item is Array or item is Dictionary else item


func _default(spec: Dictionary) -> Variant:
	return _copy(spec.get("default", null))


func _button(parent: Control, title: String, action: Callable) -> void:
	var item := Button.new()
	item.text = title
	item.pressed.connect(action)
	parent.add_child(item)


func _rebuild() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_edit(self, schema, value, func(next: Variant) -> void: value = next)


func _structural() -> void:
	_rebuild()
	changed.emit()


func _edit(parent: VBoxContainer, spec: Dictionary, current: Variant, assign: Callable) -> void:
	var kind: String = spec.type
	match kind:
		"object":
			var object: Dictionary = current
			for key in spec.fields:
				var child_spec: Dictionary = spec.fields[key]
				var field := _section(parent, str(key).capitalize())
				if not object.has(key):
					if child_spec.get("optional", false):
						_button(field, "Enable", func() -> void:
							object[key] = _default(child_spec)
							_structural())
						continue
					object[key] = _default(child_spec)
				if child_spec.get("optional", false):
					_button(field, "Remove optional field", func() -> void:
						object.erase(key)
						_structural())
				_edit(field, child_spec, object[key], func(next: Variant) -> void: object[key] = next)
		"array":
			var items: Array = current
			for i in range(items.size()):
				var field := _section(parent, "Entry %d" % (i + 1))
				var actions := HBoxContainer.new()
				field.add_child(actions)
				_button(actions, "Remove", func() -> void:
					items.remove_at(i)
					_structural())
				if i > 0:
					_button(actions, "Move up", func() -> void:
						var previous: Variant = items[i - 1]
						items[i - 1] = items[i]
						items[i] = previous
						_structural())
				_edit(field, spec.item, items[i], func(next: Variant) -> void: items[i] = next)
			if items.size() < int(spec.get("max", 64)):
				_button(parent, "Add entry", func() -> void:
					items.append(_default(spec.item))
					_structural())
		"map":
			var object: Dictionary = current
			for key in object.keys():
				var field := _section(parent, str(key))
				_button(field, "Remove entry", func() -> void:
					object.erase(key)
					_structural())
				_edit(field, spec.item, object[key], func(next: Variant) -> void: object[key] = next)
			var row := HBoxContainer.new()
			parent.add_child(row)
			var key_edit := LineEdit.new()
			key_edit.placeholder_text = str(spec.get("hint", "New key"))
			key_edit.size_flags_horizontal = SIZE_EXPAND_FILL
			row.add_child(key_edit)
			_button(row, "Add", func() -> void:
				var key := key_edit.text.strip_edges()
				if not key.is_empty() and not object.has(key):
					object[key] = _default(spec.item)
					_structural())
		"tuple":
			var items: Array = current
			for i in range(spec.items.size()):
				var field := _section(parent, str(spec.get("labels", ["X", "Y", "Z"])[i]))
				_edit(field, spec.items[i], items[i], func(next: Variant) -> void: items[i] = next)
		"bool":
			var check := CheckBox.new()
			check.text = "Enabled"
			check.button_pressed = current
			parent.add_child(check)
			check.toggled.connect(func(next: bool) -> void: assign.call(next); changed.emit())
		"int", "float":
			var number := SpinBox.new()
			number.min_value = spec.get("min", -1000000)
			number.max_value = spec.get("max", 1000000)
			number.step = 1.0 if kind == "int" else 0.01
			number.value = current
			parent.add_child(number)
			number.value_changed.connect(func(next: float) -> void:
				assign.call(int(next) if kind == "int" else next)
				changed.emit())
		"ref", "enum":
			var option := OptionButton.new()
			var choices: Array = []
			if kind == "enum":
				choices = spec.choices.duplicate()
			else:
				for folder in spec.folders:
					for file in DirAccess.get_files_at(workspace.path_join(folder)):
						if file.ends_with(".json"):
							choices.append(folder + "/" + file)
				choices.sort()
			if not choices.has(current):
				choices.push_front(current)
			for choice in choices:
				option.add_item(str(choice) if str(choice) != "" else "Select an asset")
				option.set_item_metadata(option.item_count - 1, choice)
			option.select(choices.find(current))
			option.fit_to_longest_item = false
			parent.add_child(option)
			option.item_selected.connect(func(index: int) -> void:
				assign.call(option.get_item_metadata(index)); changed.emit())
		_:
			var input := LineEdit.new()
			input.text = str(current)
			parent.add_child(input)
			input.text_changed.connect(func(next: String) -> void: assign.call(next); changed.emit())


func _section(parent: VBoxContainer, title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	var label := Label.new()
	label.text = title
	label.add_theme_color_override("font_color", Color("#a8c9ea"))
	box.add_child(label)
	parent.add_child(box)
	return box
