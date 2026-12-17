extends "res://applications/content_studio/asset_editor.gd"

const Fields = preload("res://applications/content_studio/content_fields.gd")
const Form = preload("res://applications/content_studio/structured_field.gd")
var form := Form.new()


func build_fields() -> void:
	inspector.add_child(form)
	form.changed.connect(changed)


func load_asset(target: String) -> void:
	var loaded := JsonFile.read(workspace.path_join(folder).path_join(target))
	var candidate: Variant = loaded.get("data")
	if not candidate is Dictionary:
		status.text = loaded.get("error", "Invalid catalog.")
		return
	candidate.id = target.get_basename()
	var error := validate(candidate)
	if not error.is_empty():
		status.text = error
		return
	data = candidate
	filename = target
	dirty = false
	refresh()
	render()


func render_fields() -> void:
	form.configure(workspace, field_schema(), editable_data(data))


func field_schema() -> Dictionary:
	return Fields.object({})


func editable_data(source: Dictionary) -> Dictionary:
	return source.duplicate(true)


func collect() -> Dictionary:
	var result: Dictionary = form.value.duplicate(true)
	result.id = asset_id.text
	return result


func payload(candidate: Dictionary) -> Dictionary:
	var result := candidate.duplicate(true)
	result.erase("id")
	return result
