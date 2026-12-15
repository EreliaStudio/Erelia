extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Shape = preload("res://shared/voxel/shape.gd")
const TextureAsset = preload("res://shared/voxel/texture.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")
const JsonFile = preload("res://shared/content_json.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := Studio.new()
	root.add_child(studio)
	var workspace := OS.get_environment("TEST_STUDIO_ROOT")
	studio._creating = true
	studio._workspace_selected(workspace)
	var shapes := studio._shape_editor
	var textures := studio._texture_editor
	var voxels := studio._voxel_editor
	if shapes.files.item_count != 4 or textures.files.item_count != 4 or voxels.files.item_count != 12:
		_fail("sample workspace")
		return
	for id in ["cube", "slab", "slope", "stair"]:
		var loaded := Shape.load_file(workspace.path_join("shapes/" + id + ".json"))
		if loaded.has("error"):
			_fail(id + ": " + str(loaded["error"]))
			return
		var shape: Dictionary = loaded["data"]
		var triangles := 0
		for polygon in shape["polygons"]:
			triangles += polygon["vertices"].size() - 2
		for orientation in range(8):
			var mesh := Builder.build(shape, "", {}, orientation)
			var count := 0
			for surface in range(mesh.get_surface_count()):
				var arrays := mesh.surface_get_arrays(surface)
				var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
				count += vertices.size()
				for index in range(0, vertices.size(), 3):
					var normal := (vertices[index + 1] - vertices[index]).cross(vertices[index + 2] - vertices[index]).normalized()
					if normal.dot(normals[index]) > -0.999:
						_fail("Godot clockwise winding " + id)
						return
				for point in vertices:
					if absf(point.x) > 0.50001 or absf(point.y) > 0.50001 or absf(point.z) > 0.50001:
						_fail("orientation bounds")
						return
			if count != triangles * 3:
				_fail("triangle count")
				return
	shapes.new_asset()
	shapes.asset_id.text = "custom-cube"
	shapes._slots.text = "side, top, bottom, accent"
	shapes._slot.text = "accent"
	shapes._vertices._rows[0][3].value = 0.75
	shapes._apply()
	shapes.save()
	if shapes.dirty or not FileAccess.file_exists(workspace.path_join("shapes/custom-cube.json")):
		_fail("shape slot authoring")
		return
	var authored := Shape.load_file(workspace.path_join("shapes/custom-cube.json"))
	if authored.has("error") or not is_equal_approx(float(authored["data"]["polygons"][0]["vertices"][0]["uv"][0]), 0.75):
		_fail("numeric UV edit")
		return
	var before := FileAccess.get_file_as_string(workspace.path_join("shapes/custom-cube.json"))
	shapes._vertices.set_vertices([])
	shapes.save()
	if before != FileAccess.get_file_as_string(workspace.path_join("shapes/custom-cube.json")):
		_fail("invalid geometry overwrote file")
		return
	shapes.load_asset("slope.json")
	var atlas := TextureAsset.load_image(workspace.path_join("textures/images/sample.png"))
	if atlas == null or atlas.get_size() != Vector2i(64, 16):
		_fail("PNG atlas")
		return
	textures.new_asset()
	textures.asset_id.text = "wood-detail"
	var external := workspace.path_join("imported.png")
	if DirAccess.copy_absolute(workspace.path_join("textures/images/sample.png"), external) != OK:
		_fail("import source fixture")
		return
	textures._import_png(external)
	if textures._image.text != "textures/images/imported.png" or FileAccess.get_sha256(external) != FileAccess.get_sha256(workspace.path_join(textures._image.text)):
		_fail("PNG import bytes")
		return
	textures._rect[0].value = 48
	textures._rect[2].value = 16
	textures._rect[3].value = 16
	textures.save()
	if textures.dirty:
		_fail("texture save")
		return
	var invalid_texture := textures.data.duplicate(true)
	invalid_texture["rect"] = [60, 0, 16, 16]
	if TextureAsset.validate(workspace, invalid_texture).is_empty():
		_fail("invalid region accepted")
		return
	var cropped := TextureAsset.crop(workspace, textures.data)
	if cropped == null or cropped.get_size() != Vector2i(16, 16) or cropped.get_pixel(4, 4) != atlas.get_pixel(52, 4):
		_fail("atlas crop")
		return
	voxels.new_asset()
	voxels.asset_id.text = "custom-voxel"
	for index in range(voxels._shape.item_count):
		if voxels._shape.get_item_text(index) == "shapes/custom-cube.json":
			voxels._shape.select(index)
	voxels._shape_selected(voxels._shape.selected)
	for slot in voxels._rows:
		var texture: OptionButton = voxels._rows[slot]["texture"]
		for index in range(texture.item_count):
			if texture.get_item_text(index) == "textures/wood-detail.json":
				texture.select(index)
	voxels._rows["accent"]["opacity"].value = 0.5
	voxels.save()
	if voxels.dirty:
		_fail("voxel save")
		return
	var resolved := Definition.resolve(workspace, voxels.data)
	if resolved.has("error"):
		_fail("voxel resolution")
		return
	var material_mesh := Builder.build(resolved["shape"], workspace, resolved["materials"])
	var transparent := false
	for i in range(material_mesh.get_surface_count()):
		var material := material_mesh.surface_get_material(i) as StandardMaterial3D
		if material.albedo_texture == null:
			_fail("missing surface texture")
			return
		if is_equal_approx(material.albedo_color.a, 0.5) and material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA:
			transparent = true
	if not transparent:
		_fail("opacity binding")
		return
	var broken := voxels.data.duplicate(true)
	broken["slots"].erase("accent")
	if not Definition.resolve(workspace, broken).has("error"):
		_fail("missing slot accepted")
		return
	broken = voxels.data.duplicate(true)
	broken["slots"]["accent"]["texture"] = "textures/missing.json"
	if not Definition.resolve(workspace, broken).has("error"):
		_fail("missing texture accepted")
		return
	if DisplayServer.get_name() != "headless":
		var tabs := studio.find_child("Editors", true, false) as TabContainer
		tabs.current_tab = 1
		studio._status.text = "Select a polygon to assign its slot or edit its vertices."
		if not await _capture("studio-shapes"):
			return
		tabs.current_tab = 2
		studio._status.text = "Select a rectangular region of the spritesheet."
		if not await _capture("studio-textures"):
			return
		tabs.current_tab = 3
		studio._status.text = "Assign one texture and opacity to every slot."
		voxels.load_asset("grass-slope.json")
		if not await _capture("studio-voxels"):
			return
		for id in ["grass-block", "stone-slab", "grass-slope", "wood-stair"]:
			voxels.load_asset(id + ".json")
			if not await _capture("voxel-" + id):
				return
	print("VOXEL_ASSETS_PASSED")
	quit()


func _capture(name: String) -> bool:
	await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png("res://build/evidence/" + name + ".png") != OK:
		_fail("capture " + name)
		return false
	return true


func _fail(reason: String) -> void:
	push_error("Voxel assets test: " + reason)
	quit(1)
