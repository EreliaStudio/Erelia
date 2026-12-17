extends ScrollContainer

const Fixtures = preload("res://shared/entities/fixture_catalog.gd")
const Fields = preload("res://applications/content_studio/content_fields.gd")
const Form = preload("res://applications/content_studio/structured_field.gd")
const Behavior = preload("res://shared/entities/monster_behavior.gd")
const Creature = preload("res://shared/entities/creature_view.gd")
const JsonFile = preload("res://shared/content_json.gd")
var form := Form.new()
var status: Label
var workspace := ""
var dirty := false


func configure(label: Label) -> void:
	status = label


func _ready() -> void:
	name = "Entities"
	var body := VBoxContainer.new()
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	add_child(body)
	var hint := Label.new()
	hint.text = "Select model definitions for the existing Hero, stationary NPC and mobile monster fixtures. Only the monster supports a custom physical profile; Hero collision stays fixed for client prediction."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(hint)
	var save := Button.new()
	save.text = "Save fixture catalog"
	save.pressed.connect(save_catalog)
	body.add_child(save)
	body.add_child(form)
	form.changed.connect(func() -> void: dirty = true)


func is_dirty() -> bool:
	return dirty


func open_workspace(path: String) -> void:
	workspace = path
	var loaded := Fixtures.load_config(path)
	if loaded.has("error"):
		status.text = loaded.error
		loaded = Fixtures.defaults()
	var schema: Dictionary = {}
	var models: Array = []
	for file in DirAccess.get_files_at(path.path_join("creatures")):
		if file.ends_with(".json"):
			models.append(file.get_basename())
	models.sort()
	for kind in Fixtures.KINDS:
		schema[kind] = Fields.object({"model_id": Fields.choices(models, kind), "display_name": Fields.text(kind.capitalize())})
	schema.monster_behavior = Fields.ref(["behaviors"], "behaviors/monster.json")
	schema.monster_profile = Fields.object({"radius": Fields.real(0.26, 0.1, 0.75), "height": Fields.real(1.8, 0.2, 3.0),
		"step_height": Fields.real(1.0, 0.0, 1.0), "floor_normal": Fields.real(0.6427876, 0.6427876, 1.0)})
	form.configure(path, Fields.object(schema), loaded)
	dirty = false


func save_catalog() -> void:
	if workspace.begins_with("res://"):
		status.text = "Create an external workspace before editing."
		return
	var candidate: Dictionary = form.value
	var error := Fixtures.validate(candidate)
	if error.is_empty():
		error = Behavior.load_config(workspace, candidate.monster_behavior).get("error", "")
	if error.is_empty():
		for kind in Fixtures.KINDS:
			var view := Creature.new()
			add_child(view)
			error = view.configure(workspace.path_join("creatures"), Creature.load_definition(workspace.path_join("creatures"), candidate[kind].model_id), false)
			view.free()
			if not error.is_empty():
				break
	if error.is_empty():
		DirAccess.make_dir_recursive_absolute(workspace.path_join("entities"))
		error = JsonFile.write(workspace.path_join(Fixtures.PATH), candidate)
	if error.is_empty():
		dirty = false
	status.text = "Entity fixtures saved." if error.is_empty() else error
