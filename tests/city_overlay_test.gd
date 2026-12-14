extends SceneTree

const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const WorldConfig = preload("res://shared/world_config.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const State = preload("res://applications/server/world/city_state.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")


func _initialize() -> void:
	var catalog := Chunk.catalog("res://content")
	var content := Definition.load_file("res://content")
	var terrain := Terrain.new()
	var config := WorldConfig.create("overlay", "Overlay")
	if content.has("error") or not terrain.configure("res://content", config, "overlay", catalog).is_empty():
		_fail("content")
		return
	var initial := Overlay.new()
	initial.compose(terrain, content, State.initial())
	if not initial.markers.has("cart:construction") or not initial.parcels.is_empty():
		_fail("cart state")
		return
	var hall := Layout.hall_site(Rect2i(0, 0, 256, 256), Vector2i(128, 128))
	var state := State.set_level(State.initial(), content["data"], hall, Rect2i(0, 0, 256, 256), Definition.HALL, 2)["state"] as Dictionary
	var first := Overlay.new()
	first.compose(terrain, content, state)
	if first.markers.has("cart:construction") or not first.markers.has("guild-hall:guild-desk"):
		_fail("guild desk replaces cart")
		return
	var codes: Dictionary = catalog["codes"]
	if _cell(first, terrain, Vector3i(hall.position.x - 1, first.elevation - 1, hall.get_center().y)) == codes["voxels/dirt-block.json"]:
		_fail("no constructed streets for solitary Hall")
		return
	var position := Vector2i(hall.end.x + 36, hall.position.y)
	state["buildings"]["forge"] = {"level": 1, "position": [position.x, position.y]}
	var detached := Overlay.new()
	detached.compose(terrain, content, state)
	var middle := Vector3i(hall.end.x + 18, detached.elevation - 1, hall.get_center().y)
	if _cell(detached, terrain, middle) != codes["voxels/dirt-block.json"] or _cell(detached, terrain, middle + Vector3i.UP) != 0:
		_fail("road corridor after removal of intervening parcel")
		return
	for id in ["forge", "workshop", "mage-tower"]:
		var candidate := State.set_level(state, content["data"], hall, Rect2i(0, 0, 256, 256), id, 2)
		if candidate.has("error"):
			_fail("level two placement")
			return
		state = candidate["state"]
	var complete := Overlay.new()
	complete.compose(terrain, content, state)
	var repeat := Overlay.new()
	repeat.compose(terrain, content, state)
	if complete.patches != repeat.patches:
		_fail("deterministic overlay")
		return
	for id in state["buildings"]:
		var size := Layout.HALL_SIZE if id == Definition.HALL else Layout.BUILDING_SIZE
		var lot := State.rectangle(state["buildings"][id], size)
		var center := lot.get_center()
		var reference: String = content["data"]["buildings"][id][1]["prefab"]
		var origin := Vector3i(center.x, complete.elevation, center.y)
		var cached: Dictionary = {}
		for cell in Prefab.placement(content["prefabs"][reference], origin, 0):
			var point := Prefab.coordinate(cell["position"])
			var coordinate := Chunk.coordinate(Vector3(point))
			if not cached.has(coordinate):
				cached[coordinate] = Overlay.apply(terrain.generate(coordinate), coordinate, complete.patches.get(coordinate, {}))
			var expected := 0 if cell["voxel"] == Prefab.AIR else int(codes[cell["voxel"]]) + int(cell["orientation"])
			if Chunk.cell(cached[coordinate], point - coordinate * Chunk.SIDE) != expected:
				_fail("prefab chunk boundary: " + id)
				return
	var removed := Overlay.new()
	removed.compose(terrain, content, State.destroy(state, content["data"], "forge")["state"])
	if removed.parcels.has("forge") or removed.markers.has("forge:anvil"):
		_fail("destroy clears marker and parcel")
		return
	print("CITY_OVERLAY_TEST_PASSED")
	quit(0)


func _cell(overlay: Overlay, terrain: Terrain, point: Vector3i) -> int:
	var coordinate := Chunk.coordinate(Vector3(point))
	var bytes := Overlay.apply(terrain.generate(coordinate), coordinate, overlay.patches.get(coordinate, {}))
	return Chunk.cell(bytes, point - coordinate * Chunk.SIDE)


func _fail(reason: String) -> void:
	push_error("City overlay: " + reason)
	quit(1)
