extends ItemList

signal selected_voxel(reference: String)
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const TextureAsset = preload("res://shared/voxel/texture.gd")


func _ready() -> void:
	custom_minimum_size.y = 140
	size_flags_vertical = SIZE_EXPAND_FILL
	max_columns = 1
	fixed_icon_size = Vector2i(32, 32)
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	item_selected.connect(func(index: int) -> void: selected_voxel.emit(get_item_metadata(index)))


func load_voxels(workspace: String) -> void:
	var previous := reference()
	clear()
	var names := DirAccess.get_files_at(workspace.path_join("voxels"))
	names.sort()
	for file in names:
		if not file.ends_with(".json"):
			continue
		var loaded := JsonFile.read(workspace.path_join("voxels").path_join(file))
		if loaded.has("error"):
			continue
		var resolved := Definition.resolve(workspace, loaded["data"])
		if resolved.has("error"):
			continue
		var materials: Dictionary = resolved["materials"]
		var key: String = "top" if materials.has("top") else materials.keys()[0]
		var image := TextureAsset.crop(workspace, materials[key]["texture"])
		var icon := ImageTexture.create_from_image(image) if image != null else null
		add_item(file.get_basename(), icon)
		set_item_metadata(item_count - 1, "voxels/" + file)
		if previous == "voxels/" + file:
			select(item_count - 1)
	add_item("Air (carve terrain)")
	set_item_metadata(item_count - 1, Prefab.AIR)
	if previous == Prefab.AIR:
		select(item_count - 1)
	if item_count > 0 and get_selected_items().is_empty():
		select(0)


func reference() -> String:
	var selected := get_selected_items()
	return "" if selected.is_empty() else str(get_item_metadata(selected[0]))
