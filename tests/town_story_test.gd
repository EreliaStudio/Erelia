extends SceneTree

const ChatView = preload("res://applications/client/chat_view.gd")
const Fixtures = preload("res://tests/account_fixtures.gd")
const Probe = preload("res://tests/world_probe.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")

var _view: ChatView
var _peer: Probe
var _peer_chunks: Dictionary = {}
var _peer_city: Dictionary = {}
var _replies: Dictionary = {}
var _content: Dictionary
var _codes: Dictionary
var _elevation := 0


func _initialize() -> void:
	call_deferred("_run")


func _record(message: Dictionary) -> void:
	if message.get("type") == "response":
		_replies[message["id"]] = message


func _record_peer(message: Dictionary) -> void:
	if message.get("type") != "notification":
		return
	var data: Dictionary = message["data"]
	match message.get("event"):
		"city.changed":
			_peer_city = data["parcels"]
		"exploration.chunk":
			_peer_chunks[Chunk.point(data["coordinate"])] = Chunk.decode(data["cells"], _codes.size())
		"exploration.unload":
			_peer_chunks.erase(Chunk.point(data["coordinate"]))


func _run() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	if DisplayServer.get_name() != "headless":
		root.size = Vector2i(1440, 850)
	_content = Definition.load_file("res://content")
	_codes = Chunk.catalog("res://content")["codes"]
	if _content.has("error"):
		_fail(str(_content["error"]))
		return
	var restarting := OS.get_environment("TEST_TOWN_RESTART") == "1"
	if not restarting:
		_peer = Probe.new(root)
		_peer.client.received.connect(_record_peer)
		if not await _peer.join(root, 1, "A"):
			_fail("second client connection")
			return
		if not await _wait(func() -> bool: return not _peer.identity.is_empty(), "peer authenticated"):
			return
	var ticket := await Fixtures.ticket(root, 0, "A")
	_view = ChatView.new()
	_view.configure("ws://127.0.0.1:8765", ticket)
	root.add_child(_view)
	_view._connection.received.connect(_record)
	var exploration := _view._exploration
	if not await _wait(func() -> bool: return not _view._identity.is_empty(), "primary authenticated"):
		return
	if not restarting:
		var enter := _peer.request("exploration.enter", {"revision": Chunk.catalog("res://content")["revision"]})
		if not await _wait(func() -> bool: return _peer.replies.has(enter), "peer exploration"):
			return
		if not _peer.answered(enter, ""):
			_fail("peer exploration: " + str(_peer.replies[enter]))
			return
		var forbidden := _peer.request("command.execute", {"text": "/cityManager setLevel guild-hall 2"})
		if not await _wait(func() -> bool: return _peer.answered(forbidden, "permission_denied"), "admin permission"):
			return
	if not await _wait(func() -> bool: return exploration._ready_to_move and not exploration._city_markers.is_empty(), "city spawn"):
		return
	if restarting:
		if _level("forge") != 2 or _level("guild-hall") != 2 or _level("workshop") != 2 or _level("mage-tower") != 2:
			_fail("persisted city levels")
			return
		_elevation = roundi(exploration._city_markers["guild-hall:guild-desk"]["position"][1])
		if not await _wait(func() -> bool: return _prefab_matches("forge", 2, _view._exploration._chunk_bytes), "restored streamed forge"):
			return
		print("TOWN_RESTART_TEST_PASSED")
		quit(0)
		return
	_elevation = roundi(exploration._city_markers["cart:construction"]["position"][1])
	if not await _open():
		return
	if exploration._construction._entries.size() != 1 or exploration._construction._action.disabled:
		_fail("initial cart construction")
		return
	if not await _capture("01-cart-construction-menu"):
		return
	if not await _build("guild-hall", 1):
		return
	if not await _wait(func() -> bool: return exploration._city_markers.has("guild-hall:guild-desk") and not exploration._city_markers.has("cart:construction"), "cart replaced by guild desk"):
		return
	if not await _wait(func() -> bool: return _prefab_matches("guild-hall", 1, exploration._chunk_bytes), "Hall geometry"):
		return
	if not await _open():
		return
	var hall: Dictionary = exploration._construction._entries[0]
	if hall["id"] != "guild-hall" or hall["error"] != "missing_prerequisite":
		_fail("Hall requires other buildings")
		return
	var previous_yaw: float = exploration._yaw
	var previous_pitch: float = exploration._pitch
	exploration._first_person = true
	exploration._yaw = 0.0
	exploration._pitch = 0.15
	exploration._update_mode()
	if not await _capture("02-guild-desk-construction-menu"):
		return
	exploration._first_person = false
	exploration._yaw = previous_yaw
	exploration._pitch = previous_pitch
	exploration._update_mode()
	if not await _build("forge", 1):
		return
	var lot: Dictionary = exploration._city_parcels["forge"].duplicate(true)
	if not await _wait(func() -> bool: return _peer_city.get("forge", {}) == lot and _prefab_matches("forge", 1, exploration._chunk_bytes) and _prefab_matches("forge", 1, _peer_chunks), "forge replicated to both clients"):
		return
	var obsolete := _view._connection.send_request("city.build", {"building_id": "forge", "level": 1})
	if not await _wait(func() -> bool: return _replies.has(obsolete), "stale request"):
		return
	if _replies[obsolete].get("ok", true):
		_fail("stale build succeeded")
		return
	var center := Vector3(lot["position"][0] + lot["size"][0] * 0.5, int(lot["elevation"]) + 3, lot["position"][1] + lot["size"][1] * 0.5)
	exploration.set_physics_process(false)
	exploration._camera.position = center + Vector3(15, 14, 19)
	exploration._camera.look_at(center)
	if not await _admin("destroy forge", "forge", 0):
		return
	if not await _wait(func() -> bool: return _lot_loaded(lot, exploration._chunk_bytes) and not _peer_city.has("forge") and _lot_loaded(lot, _peer_chunks), "terrain restored after destruction"):
		return
	if not await _capture("03-forge-empty-parcel"):
		return
	if not await _admin("setLevel forge 1", "forge", 1):
		return
	if exploration._city_parcels["forge"]["position"] != lot["position"]:
		_fail("rebuild changed free parcel")
		return
	if not await _wait(func() -> bool: return _prefab_matches("forge", 1, exploration._chunk_bytes) and _prefab_matches("forge", 1, _peer_chunks), "level one geometry"):
		return
	if not await _capture("04-forge-level-1"):
		return
	if not await _admin("setLevel forge 2", "forge", 2):
		return
	if exploration._city_parcels["forge"]["position"] != lot["position"]:
		_fail("upgrade moved building")
		return
	if not await _wait(func() -> bool: return _prefab_matches("forge", 2, exploration._chunk_bytes) and _prefab_matches("forge", 2, _peer_chunks), "level two geometry"):
		return
	if not await _capture("05-forge-level-2"):
		return
	if not await _admin("setLevel forge 1", "forge", 1):
		return
	if not await _wait(func() -> bool: return _prefab_matches("forge", 1, exploration._chunk_bytes), "downgrade geometry"):
		return
	exploration.set_physics_process(true)
	for building in ["workshop", "mage-tower"]:
		if not await _open() or not await _build(building, 1):
			return
	if not await _open() or not await _build("guild-hall", 2):
		return
	for building in ["forge", "workshop", "mage-tower"]:
		if not await _open() or not await _build(building, 2):
			return
	for building in ["guild-hall", "forge", "workshop", "mage-tower"]:
		if not await _wait(func() -> bool: return _prefab_matches(building, 2, exploration._chunk_bytes), "final geometry " + building):
			return
	exploration.set_physics_process(false)
	var town := Rect2i()
	for building in exploration._city_parcels:
		var plot: Dictionary = exploration._city_parcels[building]
		var expected_size := 32 if building == "guild-hall" else 16
		if int(plot["size"][0]) != expected_size or int(plot["size"][1]) != expected_size:
			_fail("compact parcel: " + building)
			return
		var rect := Rect2i(int(plot["position"][0]), int(plot["position"][1]), int(plot["size"][0]), int(plot["size"][1]))
		town = rect if not town.has_area() else town.merge(rect)
	var center_point := town.get_center()
	var town_center := Vector3(center_point.x, _elevation + 3, center_point.y)
	var span := float(maxi(town.size.x, town.size.y))
	exploration._camera.position = town_center + Vector3(0.47, 0.73, 0.5) * span
	exploration._camera.look_at(town_center)
	if not await _capture("06-progressive-town-level-2"):
		return
	if exploration._city_exits.size() < 2:
		_fail("town has fewer than two natural exits")
		return
	var index := 0
	for exit in exploration._city_exits:
		var point := Vector3(exit["position"][0] + 0.5, exit["position"][1], exit["position"][2] + 0.5)
		var direction := Vector3(exit["direction"][0], 0, exit["direction"][1])
		var side := Vector3(-direction.z, 0, direction.x)
		exploration._camera.position = point + direction * 13 + side * 8 + Vector3.UP * 8
		exploration._camera.look_at(point + direction * 3)
		index += 1
		if not await _capture("07-town-exit-%d-%s" % [index, exit["style"]]):
			return
	print("TOWN_STORY_TEST_PASSED")
	quit(0)


func _level(id: String) -> int:
	return int(_view._exploration._city_parcels.get(id, {}).get("level", 0))


func _open() -> bool:
	var exploration := _view._exploration
	if not await _wait(func() -> bool: return not exploration._nearby_marker().is_empty() and exploration._city_request.is_empty(), "reachable construction marker"):
		return false
	exploration._view.grab_focus()
	var key := InputEventKey.new()
	key.keycode = KEY_F
	key.pressed = true
	exploration._unhandled_key_input(key)
	return await _wait(func() -> bool: return exploration._construction.visible, "F opens construction")


func _build(id: String, target: int) -> bool:
	var panel := _view._exploration._construction
	for index in range(panel._entries.size()):
		if panel._entries[index]["id"] != id:
			continue
		panel._list.select(index)
		panel._update_selection()
		if panel._action.disabled:
			_fail("construction unavailable: " + id + " " + panel._detail.text)
			return false
		panel._action.pressed.emit()
		return await _wait(func() -> bool: return _level(id) == target and not panel.visible and _view._exploration._city_request.is_empty(), "construct " + id)
	_fail("missing project " + id)
	return false


func _admin(command: String, building: String, target: int) -> bool:
	var id := _view._connection.send_request("command.execute", {"text": "/cityManager " + command})
	if not await _wait(func() -> bool: return _replies.has(id), "admin " + command):
		return false
	if not _replies[id].get("ok", false):
		_fail("admin command failed: " + str(_replies[id]))
		return false
	return await _wait(func() -> bool: return _level(building) == target, "admin replicated " + building)


func _lot_loaded(lot: Dictionary, chunks: Dictionary) -> bool:
	var height := int(lot["elevation"])
	var start := Chunk.coordinate(Vector3(lot["position"][0] + 3, height - 1, lot["position"][1] + 2))
	var end := Chunk.coordinate(Vector3(lot["position"][0] + lot["size"][0] - 4, height + 12, lot["position"][1] + lot["size"][1] - 4))
	for z in range(start.z, end.z + 1):
		for x in range(start.x, end.x + 1):
			for y in range(start.y, end.y + 1):
				if not chunks.has(Vector3i(x, y, z)):
					return false
	return true


func _prefab_matches(id: String, level: int, chunks: Dictionary) -> bool:
	var parcels: Dictionary = _view._exploration._city_parcels
	if not parcels.has(id) or _level(id) != level:
		return false
	var lot: Dictionary = parcels[id]
	var origin := Vector3i(int(lot["position"][0]) + int(lot["size"][0]) / 2, int(lot["elevation"]), int(lot["position"][1]) + int(lot["size"][1]) / 2)
	var reference: String = _content["data"]["buildings"][id][level - 1]["prefab"]
	var cells := Prefab.placement(_content["prefabs"][reference], origin, 0)
	for cell in cells:
		var point := Prefab.coordinate(cell["position"])
		var coordinate := Chunk.coordinate(Vector3(point))
		if not chunks.has(coordinate):
			return false
		var expected := 0 if cell["voxel"] == Prefab.AIR else int(_codes[cell["voxel"]]) + int(cell["orientation"])
		if Chunk.cell(chunks[coordinate], point - coordinate * Chunk.SIDE) != expected:
			return false
	return true


func _wait(condition: Callable, reason: String) -> bool:
	var deadline := Time.get_ticks_msec() + 90000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not condition.call():
		_fail(reason)
		return false
	print("TOWN_STAGE " + reason)
	return true


func _capture(filename: String) -> bool:
	if DisplayServer.get_name() == "headless":
		return true
	if not await _wait(func() -> bool: return _view._exploration._dirty_chunks.is_empty(), "render queue"):
		return false
	await process_frame
	await RenderingServer.frame_post_draw
	await create_timer(0.35).timeout
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png("res://build/town-evidence/" + filename + ".png") != OK:
		_fail("capture " + filename)
		return false
	print("TOWN_CAPTURE " + filename)
	return true


func _fail(reason: String) -> void:
	if _view != null:
		print("TOWN_DIAGNOSTIC position=", _view._exploration._position, " markers=", _view._exploration._city_markers, " parcels=", _view._exploration._city_parcels, " chunks=", _view._exploration._chunk_bytes.size(), " dirty=", _view._exploration._dirty_chunks.size(), " peer_chunks=", _peer_chunks.size())
	push_error("Town story: " + reason)
	quit(1)
