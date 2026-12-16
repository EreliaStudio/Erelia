extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Biome = preload("res://shared/voxel/biome.gd")
const Generator = preload("res://shared/voxel/biome_generator.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := Studio.new()
	root.add_child(studio)
	var workspace := OS.get_environment("TEST_STUDIO_ROOT")
	studio._creating = true
	studio._workspace_selected(workspace)
	var editor := studio._biome_editor
	if editor.files.item_count != 6:
		_fail("sample workspace")
		return
	var forest := Biome.load_file(workspace, "biomes/forest.json")
	if forest.has("error"):
		_fail(str(forest["error"]))
		return
	var dimensions := Vector3i(32, 48, 32)
	var original := Generator.generate(workspace, forest["data"], "12345", dimensions)
	if original.has("error") or original["cells"].is_empty() or original["placements"].is_empty():
		_fail("terrain and prefab generation")
		return
	if Generator.generate(workspace, forest["data"], "12345", dimensions) != original:
		_fail("same seed reproducibility")
		return
	var different := Generator.generate(workspace, forest["data"], "other seed", dimensions)
	if original["heights"] == different["heights"]:
		_fail("seed changes terrain")
		return
	var terrain: Dictionary = forest["data"].duplicate(true)
	terrain["prefabs"] = []
	var whole := Generator.generate(workspace, terrain, "12345", dimensions)
	var sub := Generator.generate(workspace, terrain, "12345", Vector3i(16, 48, 16), Vector2i(16, 16))
	for point in sub["cells"]:
		if whole["cells"].get(point + Vector3i(16, 0, 16)) != sub["cells"][point]:
			_fail("global coordinate terrain consistency")
			return

	var composite := Biome.load_file(workspace, "biomes/forest-region.json")
	if composite.has("error"):
		_fail(str(composite["error"]))
		return
	var mixed := Generator.generate(workspace, composite["data"], "12345", Vector3i(64, 64, 64))
	if mixed.has("error"):
		_fail(str(mixed["error"]))
		return
	var present: Dictionary = {}
	for column in mixed["dominant"]:
		present[mixed["dominant"][column]] = true
		var sum := 0.0
		for weight in mixed["influences"][column].values():
			sum += float(weight)
		if not is_equal_approx(sum, 1.0):
			_fail("normalized biome influences")
			return
	if present.size() < 2:
		_fail("multiple dominant biomes")
		return
	if Generator.generate(workspace, composite["data"], "12345", Vector3i(64, 64, 64)) != mixed:
		_fail("hierarchy reproducibility")
		return
	var mixed_sub := Generator.generate(workspace, composite["data"], "12345", Vector3i(16, 64, 16), Vector2i(16, 16))
	for column in mixed_sub["heights"]:
		if mixed_sub["heights"][column] != mixed["heights"][column + Vector2i(16, 16)] or mixed_sub["dominant"][column] != mixed["dominant"][column + Vector2i(16, 16)]:
			_fail("hierarchy terrain seam")
			return
	var nested := Biome.load_file(workspace, "biomes/highlands-region.json")
	if nested.has("error") or Biome.resolve(workspace, nested["data"])["definitions"].size() < 4:
		_fail("recursive graph")
		return
	var cycle: Dictionary = composite["data"].duplicate(true)
	cycle["sub_biomes"] = [{"biome": "biomes/highlands-region.json", "weight": 1, "frequency": 0.04, "transition": 4}]
	if Biome.validate(workspace, cycle).is_empty():
		_fail("indirect cycle accepted")
		return
	cycle["sub_biomes"][0]["biome"] = "biomes/missing.json"
	if Biome.validate(workspace, cycle).is_empty():
		_fail("missing child accepted")
		return
	var flat := Biome.create("flat-test")
	flat["height"]["minimum"] = 8
	flat["height"]["maximum"] = 8
	flat["strata"][1]["thickness"] = "fixed"
	flat["strata"][1]["minimum"] = 2
	flat["strata"][1]["maximum"] = 2
	var base := Generator.generate(workspace, flat, "test", Vector3i(12, 16, 12))
	if base["cells"].size() != 12 * 12 * 8 or base["cells"][Vector3i(0, 7, 0)]["voxel"] != "voxels/grass-block.json" or base["cells"][Vector3i.ZERO]["voxel"] != "voxels/stone-block.json":
		_fail("fixed and infinite strata")
		return
	# A prefab that buries a root and carves one neighboring underground cell.
	var buried := Prefab.create("buried")
	buried["size"] = [3, 3, 3]
	buried["anchor"] = [1, 2, 1]
	buried["cells"] = [
		{"position": [1, 2, 1], "voxel": "voxels/wood-block.json", "orientation": 0},
		{"position": [1, 1, 1], "voxel": "voxels/wood-block.json", "orientation": 0},
		{"position": [2, 1, 1], "voxel": "air", "orientation": 0}
	]
	if JsonFile.write(workspace.path_join("prefabs/buried.json"), buried, "", 0) != "":
		_fail("write underground fixture")
		return
	flat["prefabs"] = [{"choices": [{"prefab": "prefabs/buried.json", "weight": 1}], "spacing": 4, "jitter": 0, "probability": 1, "rotations": [1]}]
	var applied := Generator.generate(workspace, flat, "test", Vector3i(12, 16, 12))
	if applied.has("error") or applied["placements"].is_empty():
		_fail("underground prefab")
		return
	for entry in applied["placements"]:
		var anchor: Vector3i = entry["anchor"]
		if applied["cells"].get(anchor + Vector3i(0, -1, 0), {}).get("voxel") != "voxels/wood-block.json" or applied["cells"].has(anchor + Vector3i(0, -1, -1)):
			_fail("anchor and explicit air applied")
			return

	# The same finite world must be byte-for-byte identical when sampled in
	# independent 16-cubed chunks, even where an anchored prefab crosses
	# horizontal AND vertical chunk boundaries.
	flat["height"]["minimum"] = 16
	flat["height"]["maximum"] = 16
	var prepared := Generator.prepare(workspace, flat)
	if prepared.has("error"):
		_fail("prepare seam fixture")
		return
	var world_size := Vector3i(32, 32, 32)
	var bounds := AABB(Vector3.ZERO, Vector3(world_size))
	var complete := Generator.generate_region(prepared, "seams", world_size, Vector3i.ZERO, bounds)
	var codes: Dictionary = Chunk.catalog(workspace)["codes"]
	var count := 0
	for x in range(2):
		for y in range(2):
			for z in range(2):
				var origin := Vector3i(x, y, z) * 16
				var part := Generator.generate_region(prepared, "seams", Vector3i(16, 16, 16), origin, bounds)
				var packed := Generator.generate_region(prepared, "seams", Vector3i(16, 16, 16), origin, bounds,
					Callable(), Callable(), {}, Generator.ChunkBuffer.new(codes))
				if packed.get("bytes") != Chunk.encode(part["cells"], codes):
					_fail("packed output differs from authored strata or cross-chunk prefab carving")
					return
				count += part["cells"].size()
				for cell in part["cells"]:
					if complete["cells"].get(cell + origin) != part["cells"][cell]:
						_fail("prefab or terrain chunk seam")
						return
	if count != complete["cells"].size() or complete["cells"].has(Vector3i(16, 15, 15)) or complete["cells"].get(Vector3i(16, 16, 16), {}).get("voxel") != "voxels/wood-block.json":
		_fail("cross-boundary carving and anchored placement")
		return
	flat["prefabs"][0]["probability"] = 0
	if not Generator.generate(workspace, flat, "test", Vector3i(12, 16, 12))["placements"].is_empty():
		_fail("zero probability")
		return
	var portal_biome := Biome.create("portal-biome")
	portal_biome["portal_prefab"] = "prefabs/world-portal-wood.json"
	if not Biome.validate(workspace, portal_biome).is_empty():
		_fail("biome portal prefab validation")
		return
	portal_biome["portal_prefab"] = "prefabs/tree.json"
	if Biome.validate(workspace, portal_biome).is_empty():
		_fail("ordinary prefab accepted as portal")
		return
	var bad: Dictionary = forest["data"].duplicate(true)
	bad["strata"][0]["materials"][0]["voxel"] = "voxels/missing.json"
	if Biome.validate(workspace, bad).is_empty():
		_fail("missing voxel accepted")
		return
	bad = forest["data"].duplicate(true)
	bad["prefabs"][0]["choices"][0]["prefab"] = "prefabs/missing.json"
	if Biome.validate(workspace, bad).is_empty():
		_fail("missing prefab accepted")
		return
	bad = forest["data"].duplicate(true)
	bad["strata"][0]["thickness"] = "infinite"
	if Biome.validate(workspace, bad).is_empty():
		_fail("infinite stratum order")
		return
	editor.new_asset()
	editor.asset_id.text = "test-biome"
	var min_height := editor._fields.find_child("minimum", true, false) as SpinBox
	var max_height := editor._fields.find_child("maximum", true, false) as SpinBox
	min_height.value = 10
	max_height.value = 10
	editor.data["prefabs"] = [Biome.rule()]
	editor._fields.edit(workspace, editor.data)
	editor._region.select(1)
	editor._seed.text = "editor-seed"
	editor.regenerate()
	if editor._result.is_empty() or editor._result["heights"][Vector2i.ZERO] != 10 or editor._preview_dirty:
		_fail("unsaved parameters in actual preview")
		return
	editor.save()
	if editor.dirty or editor.filename != "test-biome.json":
		_fail("save biome")
		return
	editor.load_asset("test-biome.json")
	if int(editor.data["height"]["minimum"]) != 10 or editor.data["prefabs"].size() != 1:
		_fail("reload biome")
		return

	editor.load_asset("forest-region.json")
	editor._show_section(3)
	var child_section: Control = editor._fields._sections[3]
	var weight_field := child_section.find_child("weight", true, false) as SpinBox
	weight_field.value = 0.0
	editor.regenerate()
	if editor._result.is_empty() or editor._preview_dirty or float(editor.data["sub_biomes"][0]["weight"]) != 0.0:
		_fail("unsaved sub-biome controls")
		return
	for weights in editor._result["influences"].values():
		if float(weights.get("meadow", 0.0)) > 0.0:
			_fail("zero weight contributes")
			return
	for placement in editor._result["placements"]:
		if placement["biome"] == "meadow":
			_fail("disabled biome prefab")
			return
	editor.save()
	if editor.dirty or Biome.load_file(workspace, "biomes/forest-region.json")["data"]["sub_biomes"][0]["weight"] != 0.0:
		_fail("save sub-biome configuration")
		return
	# Restore the original demonstration asset for graphical evidence.
	if JsonFile.write(workspace.path_join("biomes/forest-region.json"), composite["data"]) != "":
		_fail("restore sample")
		return
	editor.load_asset("forest-region.json")
	if DisplayServer.get_name() != "headless":
		var tabs := studio.find_child("Editors", true, false) as TabContainer
		tabs.current_tab = 5
		editor._region.select(3)
		editor._show_section(3)
		editor._seed.text = "12345"
		for id in ["forest-region", "highlands-region", "meadow-region"]:
			editor.load_asset(id + ".json")
			editor.regenerate()
			await process_frame
			await RenderingServer.frame_post_draw
			if not await _capture("biome-" + id):
				return
			var available := Rect2(Vector2.ZERO, Vector2(root.size))
			var viewport_rect := editor._view.get_global_rect()
			print("BIOME_LAYOUT root=", available, " editor=", editor.get_global_rect(), " view=", viewport_rect)
			if not available.encloses(viewport_rect) or viewport_rect.size.x <= 300 or viewport_rect.size.y < 250:
				_fail("preview clipped")
				return
		editor.load_asset("forest-region.json")
		editor._map.button_pressed = true
		if not await _capture("biome-forest-region-map"):
			return
		editor._map.button_pressed = false
		editor._show_section(2)
		if not await _capture("biome-forest-region-prefabs"):
			return
		editor._show_section(0)
		editor._seed.text = "54321"
		editor.regenerate()
		if not await _capture("biome-forest-region-seed-54321"):
			return
		editor._show_section(1)
		editor._cut.button_pressed = true
		editor._cut_height.value = 8
		if not await _capture("biome-forest-region-strata"):
			return
	print("BIOMES_PASSED")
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
	push_error("Biome test: " + reason)
	quit(1)
