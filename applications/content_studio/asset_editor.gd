extends HBoxContainer

const JsonFile = preload("res://shared/content_json.gd")

var workspace := ""
var folder := ""
var status: Label
var confirm: Callable
var dirty := false
var filename := ""
var data: Dictionary = {}
var rendering := false
var files := ItemList.new()
var asset_id := LineEdit.new()
var inspector: VBoxContainer:
	get:
		if inspector == null:
			inspector = VBoxContainer.new()
		return inspector


func configure(label: Label, confirmation: Callable) -> void:
	status = label
	confirm = confirmation


func _ready() -> void:
	add_theme_constant_override("separation", 12)
	var sidebar := VBoxContainer.new()
	sidebar.custom_minimum_size.x = 170
	add_child(sidebar)
	files.size_flags_vertical = SIZE_EXPAND_FILL
	files.item_selected.connect(_select)
	sidebar.add_child(files)
	button(sidebar, "New", _new)
	button(sidebar, "Save", save)
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = SIZE_EXPAND_FILL
	add_child(scroll)
	inspector.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(inspector)
	label(inspector, "Stable asset ID")
	inspector.add_child(asset_id)
	asset_id.text_changed.connect(func(_value: String) -> void: changed())
	build_fields()


func build_fields() -> void:
	pass


func label(parent: Control, title: String) -> void:
	var item := Label.new()
	item.text = title
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(item)


func button(parent: Control, title: String, action: Callable) -> void:
	var item := Button.new()
	item.text = title
	item.pressed.connect(action)
	parent.add_child(item)


func changed() -> void:
	if not rendering:
		dirty = true


func is_dirty() -> bool:
	return dirty


func list_files(directory: String) -> Array[String]:
	var result: Array[String] = []
	for item in DirAccess.get_files_at(workspace.path_join(directory)):
		if item.ends_with(".json"):
			result.append(item)
	result.sort()
	return result


func open_workspace(path: String) -> void:
	workspace = path
	dirty = false
	filename = ""
	refresh()
	if files.item_count > 0:
		load_asset(files.get_item_text(0))
	else:
		new_asset()


func refresh() -> void:
	files.clear()
	for item in list_files(folder):
		files.add_item(item)
		if item == filename:
			files.select(files.item_count - 1)


func _select(index: int) -> void:
	var target := files.get_item_text(index)
	refresh()
	if dirty:
		confirm.call("Discard unsaved asset changes?", load_asset.bind(target))
	else:
		load_asset(target)


func _new() -> void:
	if dirty:
		confirm.call("Discard unsaved asset changes?", new_asset)
	else:
		new_asset()


func new_asset() -> void:
	filename = ""
	data = default_data()
	dirty = false
	refresh()
	render()
	dirty = true


func default_data() -> Dictionary:
	return {}


func load_asset(target: String) -> void:
	var loaded := JsonFile.read(workspace.path_join(folder).path_join(target), file_size_limit())
	if loaded.has("error"):
		status.text = loaded["error"]
		return
	var candidate: Variant = loaded["data"]
	if not candidate is Dictionary or candidate.get("id") != target.get_basename():
		status.text = "Invalid asset ID."
		return
	var error := validate(candidate)
	if not error.is_empty():
		status.text = error
		return
	data = candidate
	filename = target
	dirty = false
	refresh()
	render()


func render() -> void:
	rendering = true
	asset_id.text = data["id"]
	asset_id.editable = filename.is_empty()
	render_fields()
	rendering = false


func render_fields() -> void:
	pass


func collect() -> Dictionary:
	return data.duplicate(true)


func validate(_candidate: Dictionary) -> String:
	return ""


func file_size_limit() -> int:
	return 262144


func serialization_indent() -> String:
	return "  "


func save() -> void:
	if workspace.begins_with("res://"):
		status.text = "Create an external workspace before editing."
		return
	var candidate := collect()
	if candidate.is_empty():
		return
	candidate["id"] = asset_id.text
	var error := validate(candidate)
	if not error.is_empty():
		status.text = error
		return
	var target: String = candidate["id"] + ".json"
	var directory := workspace.path_join(folder)
	if DirAccess.make_dir_recursive_absolute(directory) not in [OK, ERR_ALREADY_EXISTS]:
		status.text = "Cannot create asset directory."
		return
	var path := directory.path_join(target)
	if target != filename and FileAccess.file_exists(path):
		status.text = "Asset ID already exists."
		return
	error = JsonFile.write(path, candidate, serialization_indent(), file_size_limit())
	if not error.is_empty():
		status.text = error
		return
	data = candidate
	filename = target
	dirty = false
	refresh()
	render()
	status.text = "Saved " + target
