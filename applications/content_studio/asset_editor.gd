extends HBoxContainer

const Dependencies = preload("res://applications/content_studio/dependency_validation.gd")
const References = preload("res://applications/content_studio/asset_references.gd")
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
var _search := LineEdit.new()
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
	asset_actions(sidebar)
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
	_search.text = ""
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
		if not _search.text.is_empty() and not _search.text.to_lower() in item.to_lower():
			continue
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


func payload(candidate: Dictionary) -> Dictionary:
	return candidate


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
	error = Dependencies.check(workspace, folder + "/" + target, payload(candidate))
	if not error.is_empty():
		status.text = error
		return
	error = JsonFile.write(path, payload(candidate), serialization_indent(), file_size_limit())
	if not error.is_empty():
		status.text = error
		return
	data = candidate
	filename = target
	dirty = false
	refresh()
	render()
	status.text = "Saved " + target


func asset_actions(parent: Control) -> void:
	_search.placeholder_text = "Filter assets"
	_search.text_changed.connect(func(_value: String) -> void: refresh())
	parent.add_child(_search)
	var row := HBoxContainer.new()
	parent.add_child(row)
	button(row, "Copy", duplicate_draft)
	button(row, "Rename", _request_rename)
	button(row, "Delete", _request_delete)


func duplicate_draft() -> void:
	if workspace.begins_with("res://") or filename.is_empty() or dirty:
		status.text = "Save the current asset in a writable workspace before copying."
		return
	var base := filename.get_basename().substr(0, 17)
	var candidate_id := base + "-copy"
	var suffix := 2
	while FileAccess.file_exists(workspace.path_join(folder).path_join(candidate_id + ".json")):
		candidate_id = base + "-" + str(suffix)
		suffix += 1
	data = data.duplicate(true)
	data.id = candidate_id
	filename = ""
	refresh()
	render()
	dirty = true
	status.text = "Copy draft — choose an ID and save."


func _removal_error() -> String:
	if workspace.begins_with("res://") or filename.is_empty() or dirty:
		return "Save the selected asset in a writable workspace first."
	return References.removal_error(workspace, folder + "/" + filename)


func _request_delete() -> void:
	var error := _removal_error()
	if not error.is_empty():
		status.text = error
		return
	confirm.call("Delete unreferenced asset " + filename + "?", delete_asset)


func delete_asset() -> void:
	var error := _removal_error()
	if not error.is_empty():
		status.text = error
		return
	if DirAccess.remove_absolute(workspace.path_join(folder).path_join(filename)) != OK:
		status.text = "Cannot delete asset."
		return
	open_workspace(workspace)
	status.text = "Asset deleted."


func _request_rename() -> void:
	var error := _removal_error()
	if not error.is_empty():
		status.text = error
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = "Rename unreferenced asset"
	var input := LineEdit.new()
	input.text = filename.get_basename()
	dialog.add_child(input)
	add_child(dialog)
	dialog.confirmed.connect(func() -> void:
		rename_asset(input.text)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(340, 112))


func rename_asset(next_id: String) -> void:
	var error := _removal_error()
	if not error.is_empty():
		status.text = error
		return
	if not JsonFile.valid_id(next_id):
		status.text = "Invalid asset ID."
		return
	var directory := workspace.path_join(folder)
	var target := next_id + ".json"
	if FileAccess.file_exists(directory.path_join(target)):
		status.text = "Asset ID already exists."
		return
	var candidate := data.duplicate(true)
	candidate.id = next_id
	error = validate(candidate)
	if error.is_empty():
		error = JsonFile.write(directory.path_join(target), payload(candidate), serialization_indent(), file_size_limit())
	if not error.is_empty():
		status.text = error
		return
	if DirAccess.remove_absolute(directory.path_join(filename)) != OK:
		DirAccess.remove_absolute(directory.path_join(target))
		status.text = "Cannot remove old asset; rename canceled."
		return
	load_asset(target)
	status.text = "Asset renamed."
