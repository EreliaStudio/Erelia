extends SceneTree

const PortalTable = preload("res://shared/voxel/portal_table.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const JsonFile = preload("res://shared/content_json.gd")


func _initialize() -> void:
	var table := PortalTable.new()
	var cells: Array[Vector3i] = [Vector3i(15, 8, 3), Vector3i(16, 8, 3)]
	var arrival := Vector3(7.5, 8.0, 9.5)
	if table.register("forward", cells, "world-2", arrival) != OK:
		_fail("register progression portal")
		return
	if table.at(Vector3(15.5, 8.5, 3.5)) != "forward" or table.at(Vector3(16.5, 8.5, 3.5)) != "forward":
		_fail("one identity across chunk seam")
		return
	var outside := Vector3(15.5, 8.5, 2.5)
	var inside := Vector3(15.5, 8.5, 3.5)
	var destination := table.entry(outside, inside)
	if destination.get("world_id") != "world-2" or destination.get("position") != arrival:
		_fail("entry destination")
		return
	if not table.entry(outside, outside).is_empty() or not table.entry(inside, Vector3(16.5, 8.5, 3.5)).is_empty() or not table.entry(inside, outside).is_empty():
		_fail("nearby, standing inside, moving within or leaving must not trigger")
		return
	var overlap: Array[Vector3i] = [Vector3i(19, 8, 3), cells[0]]
	if table.register("overlap", overlap, "world-1", arrival) != ERR_ALREADY_EXISTS or table.at(Vector3(19.5, 8.5, 3.5)) != "":
		_fail("overlap rejection must be atomic")
		return
	var local_cells: Array[Vector3i] = [Vector3i(25, 8, 3)]
	if table.register("dungeon-entry", local_cells, "world-1", Vector3(100.5, 8.0, 100.5)) != OK or table.destination("dungeon-entry").get("world_id") != "world-1":
		_fail("same-world spatial link")
		return
	destination["world_id"] = "mutated"
	if table.destination("forward").get("world_id") != "world-2":
		_fail("returned destination mutates table")
		return
	var catalog := Chunk.catalog("res://content")
	var code := int(catalog["codes"]["voxels/portal.json"])
	var bytes := Chunk.empty()
	bytes.encode_u16(Chunk.index(Vector3i(1, 1, 1)) * 2, code)
	var collision := Geometry.new()
	if not collision.configure("res://content", catalog["references"]).is_empty() or not collision.faces(bytes).is_empty():
		_fail("portal voxel has blocking collision geometry")
		return
	var visual := Geometry.new()
	if not visual.configure("res://content", catalog["references"], false).is_empty() or visual.faces(bytes).is_empty():
		_fail("portal voxel must retain visual geometry")
		return
	var asset := JsonFile.read("res://content/voxels/portal.json")
	var resolved := Definition.resolve_geometry("res://content", asset["data"])
	if resolved.has("error") or not resolved["collision_shape"]["polygons"].is_empty():
		_fail("portal asset geometry")
		return
	print("PORTAL_TABLE_TEST_PASSED")
	quit()


func _fail(reason: String) -> void:
	push_error("Portal table: " + reason)
	quit(1)
