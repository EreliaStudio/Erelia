extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Preview = preload("res://applications/content_studio/dungeon_preview.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := Studio.new()
	root.add_child(studio)
	var panel := studio._world_generation
	for i in range(panel._templates.item_count):
		if panel._templates.get_item_text(i) == "world-4.json":
			panel._templates.select(i)
			panel._template_changed(i)
			break
	panel._size_x.value = 48
	panel._size_z.value = 48
	panel._seed.text = "wild-coast"
	panel._city_enabled.button_pressed = false
	panel._portals.button_pressed = false
	panel._roads.button_pressed = false
	panel._camps.value = 0
	panel._dungeons.value = 1
	panel._grand_dungeon.button_pressed = true
	var scenario := panel._compose_selected()
	if scenario.has("error"):
		_fail(str(scenario))
		return
	if panel.show_dungeons(scenario) != "Preview of the exact generated dungeon chunks." or panel._dungeon_sites.size() != 2:
		_fail("Content Studio did not inspect the generated minor and grand dungeons.")
		return
	var folder := OS.get_environment("DUNGEON_PREVIEW_OUTPUT")
	if folder.is_empty():
		folder = OS.get_user_data_dir()
	DirAccess.make_dir_recursive_absolute(folder)
	for i in range(panel._dungeon_sites.size()):
		var site := panel._dungeon_sites[i]
		var result := Preview.world_placements(scenario.terrain, scenario.catalog.references, site)
		if result.has("error") or not _enclosed(result.placements, site):
			_fail("Unsealed exterior or missing generated voxel data: " + site.id)
			return
		if site.chambers.back().prefab != "composite-boss" or site.decorations.is_empty():
			_fail("World generation did not use the new production dungeon content.")
			return
		panel._dungeon_selector.select(i)
		if panel._select_dungeon(i) != "Preview of the exact generated dungeon chunks.":
			_fail("Dungeon selection failed.")
			return
		var preview := panel._dungeon_preview
		var name := "Erelia-Wild-Coast-" + ("Citadel" if site.id == "grand" else "Vault")
		if preview.export_png(folder.path_join(name + "-Cutaway.png")) != OK:
			_fail("Cutaway PNG export failed.")
			return
		if site.id == "grand":
			preview._cutaway.button_pressed = false
			preview.refresh()
			if preview.export_png(folder.path_join(name + "-Full.png")) != OK:
				_fail("Full geometry PNG export failed.")
				return
			preview._cutaway.button_pressed = true
			preview._floor.value = 0
			preview.refresh()
			if preview.export_png(folder.path_join(name + "-Ground.png")) != OK:
				_fail("Ground-floor PNG export failed.")
				return
		print("GENERATED_DUNGEON ", site.id, " definition=", site.definition, " rooms=", site.rooms, " floors=", site.floors, " modules=", site.modules.size(), " junctions=", site.junctions.size(), " decorations=", site.decorations.size(), " boss=", site.chambers.back().composite)
	print("GENERATED_DUNGEON_EXPORT_TEST_PASSED")
	quit()


# A full voxel-height walkable exterior edge must never face empty space.
# The legitimate openings are between modules, including elevated stairs.
# Check the actual server chunk cells rather than door metadata.
func _enclosed(placements: Array, site: Dictionary) -> bool:
	var domain: Dictionary = {}
	var cells: Dictionary = {}
	var triggers := 0
	for placement in placements:
		var min_corner: Vector3i = placement.origin - Vector3i(3, 1, 3)
		var size := Prefab.coordinate(placement.prefab.size)
		for y in range(size.y):
			for z in range(size.z):
				for x in range(size.x):
					domain[min_corner + Vector3i(x, y, z)] = true
		for voxel in Prefab.placement(placement.prefab, placement.origin, 0):
			var p := Prefab.coordinate(voxel.position)
			if cells.has(p):
				print("Overlapping decoded modules at ", p)
				return false
			cells[p] = voxel.voxel
			if voxel.voxel == "voxels/portal.json":
				triggers += 1
	if triggers != 12:
		return false
	# Walk from the real arrival, including known directed shaft transfers.
	var falls: Dictionary = {}
	for drop in site.drops + site.internal_drops:
		for direction: Vector3i in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
			falls[drop.top + direction * 2] = drop.bottom
	var start: Vector3i = site.gate + Vector3i.RIGHT * 2
	var pending: Array[Vector3i] = [start]
	var visited := {start: true}
	var cursor := 0
	while cursor < pending.size():
		var p := pending[cursor]
		cursor += 1
		var neighbors: Array[Vector3i] = []
		if falls.has(p):
			neighbors.append(falls[p])
		for direction: Vector3i in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
			var next := p + direction
			if not domain.has(next) and not domain.has(next + Vector3i.UP) and not domain.has(next + Vector3i.DOWN):
				print("Reachable edge to void at ", p, " direction=", direction, " site=", site.id)
				return false
			for dy in [0, 1, -1]:
				var candidate := next + Vector3i.UP * int(dy)
				if cells.has(candidate + Vector3i.DOWN) and not cells.has(candidate) and not cells.has(candidate + Vector3i.UP):
					neighbors.append(candidate)
					break
		for next in neighbors:
			if not visited.has(next):
				visited[next] = true
				pending.append(next)
	for chamber in site.chambers:
		if not visited.has(chamber.access):
			print("Unreachable chamber: ", chamber)
			return false

	return true


func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)
