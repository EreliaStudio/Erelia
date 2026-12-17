extends HBoxContainer
signal text_changed(value: String)
var input := LineEdit.new()
var choices := OptionButton.new()
var _multiple := false
var text: String:
	get: return input.text
	set(value): input.text = value
var placeholder_text: String:
	get: return input.placeholder_text
	set(value): input.placeholder_text = value


func _ready() -> void:
	input.size_flags_horizontal = SIZE_EXPAND_FILL
	add_child(input)
	input.text_changed.connect(func(value: String) -> void: text_changed.emit(value))
	choices.fit_to_longest_item = false
	choices.custom_minimum_size.x = 105
	add_child(choices)
	choices.item_selected.connect(_choose)


func configure(workspace: String, folder: String, multiple: bool = false) -> void:
	_multiple = multiple
	choices.clear()
	choices.add_item("Choose asset…")
	choices.add_item("Clear")
	for filename in DirAccess.get_files_at(workspace.path_join(folder)):
		if filename.ends_with(".json"):
			choices.add_item(filename.get_basename())
			choices.set_item_metadata(choices.item_count - 1, folder + "/" + filename)
	choices.select(0)


func _choose(index: int) -> void:
	if index == 1:
		text = ""
	elif index > 1:
		var reference: String = choices.get_item_metadata(index)
		if not _multiple:
			text = reference
		else:
			var values := text.split(",", false)
			for i in range(values.size()):
				values[i] = values[i].strip_edges()
			if reference not in values:
				values.append(reference)
			text = ", ".join(values)
	choices.select(0)
	text_changed.emit(text)
