extends RefCounted

# Explicit opt-in validation for an exported Studio; the workspace must be
# an existing empty directory. Uses the same controls and saves as normal UI.
static func run(studio: Control, workspace: String) -> String:
	if not DirAccess.dir_exists_absolute(workspace) or not DirAccess.get_files_at(workspace).is_empty() or not DirAccess.get_directories_at(workspace).is_empty():
		return "Smoke test requires an empty directory."
	studio._creating = true
	studio._workspace_selected(workspace)
	if studio._workspace.text != workspace:
		return "Cannot create workspace."
	for editor in [studio._shape_editor, studio._texture_editor, studio._voxel_editor, studio._prefab_editor,
		studio._biome_editor, studio._room_editor, studio._octotile_editor, studio._dungeon_editor,
		studio._city_editor, studio._camp_editor, studio._behavior_editor]:
		if editor.filename.is_empty():
			return "Cannot load " + str(editor.name) + ": " + studio._status.text
		editor.save()
		if editor.dirty or not studio._status.text.begins_with("Saved "):
			return "Cannot save " + str(editor.name) + ": " + studio._status.text
	studio._entity_editor.save_catalog()
	if not FileAccess.file_exists(workspace.path_join("entities/fixtures.json")) or studio._status.text != "Entity fixtures saved.":
		return "Cannot save fixture catalog: " + studio._status.text
	studio._creature_editor._save()
	if studio._creature_editor._message.text != "Saved.":
		return "Cannot save creature: " + studio._creature_editor._message.text
	studio._camp_editor.generate_preview()
	if studio._camp_editor.preview._image == null:
		return "Cannot compose camp: " + studio._status.text
	return ""
