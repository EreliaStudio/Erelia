extends RefCounted

# A World owns one table. Chunk lifetime never affects its links.
var _links: Dictionary = {}
var _cells: Dictionary[Vector3i, String] = {}


func register(id: String, cells: Array[Vector3i], destination_world: String, arrival: Vector3) -> Error:
	if id.is_empty() or cells.is_empty() or destination_world.is_empty() or not arrival.is_finite():
		return ERR_INVALID_PARAMETER
	if _links.has(id):
		return ERR_ALREADY_EXISTS
	var unique: Dictionary[Vector3i, bool] = {}
	for cell in cells:
		if _cells.has(cell) or unique.has(cell):
			return ERR_ALREADY_EXISTS
		unique[cell] = true
	_links[id] = {"id": id, "world_id": destination_world, "position": arrival}
	for cell in cells:
		_cells[cell] = id
	return OK


func at(position: Vector3) -> String:
	if not position.is_finite():
		return ""
	return _cells.get(Vector3i(floori(position.x), floori(position.y), floori(position.z)), "")


# Sample the authoritative character position after movement. Multiple
# neighboring trigger voxels belong to one instance, not separate entries.
func entry(previous: Vector3, current: Vector3) -> Dictionary:
	var id := at(current)
	if id.is_empty() or at(previous) == id:
		return {}
	return _links[id].duplicate()


func destination(id: String) -> Dictionary:
	return _links.get(id, {}).duplicate()
