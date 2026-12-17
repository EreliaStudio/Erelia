extends SceneTree

const ChatView = preload("res://applications/client/chat_view.gd")
const Probe = preload("res://tests/world_probe.gd")
const Accounts = preload("res://tests/account_fixtures.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const ContentRoot = preload("res://shared/content_root.gd")

var _remote: Dictionary = {}
var _replies: Dictionary = {}


func _initialize() -> void:
	create_timer(75.0).timeout.connect(func() -> void: _fail("suite timeout"))
	call_deferred("_run")


func _fail(reason: String) -> void:
	push_error("SQUAD_NETWORK_TEST: " + reason)
	quit(1)


func _wait(condition: Callable, label: String, timeout_ms: int = 15000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await process_frame
	_fail(label)
	return false


func _record(message: Dictionary) -> void:
	if message.get("event") == "exploration.players":
		_remote = message["data"]


func _remote_position(id: String) -> Variant:
	for entity in _remote.get("players", []):
		if entity.get("entity_id") == id:
			return Vector3(entity.position[0], entity.position[1], entity.position[2])
	return null


func _run() -> void:
	var ticket := await Accounts.ticket(root, 0, "A")
	if ticket.is_empty():
		_fail("first ticket")
		return
	var view := ChatView.new()
	view.configure("ws://127.0.0.1:8765", ticket)
	root.add_child(view)
	var peer := Probe.new(root)
	peer.client.received.connect(_record)
	if not await peer.join(root, 1, "A") or not await _wait(func() -> bool: return not peer.identity.is_empty(), "second welcome"):
		return
	var catalog := Chunk.catalog(ContentRoot.installed())
	var enter := peer.request("exploration.enter", {"revision": catalog["revision"]})
	if not await _wait(func() -> bool: return peer.answered(enter, ""), "peer enter"):
		return
	view._connection.received.connect(func(message: Dictionary) -> void:
		if message.get("type") == "response":
			_replies[message["id"]] = message)
	var local = view._exploration
	if not await _wait(func() -> bool: return local._ready_to_move and local._squad_slots.size() == 3 and _remote.get("ready", false) and _remote.get("squad", {}).get("slots", []).size() == 3, "three-Hero entry"):
		return
	var ids: Array[String] = []
	for slot in local._squad_slots:
		ids.append(slot.entity_id)
	if ids.size() != 3 or ids[0] == ids[1] or ids[0] == ids[2] or ids[1] == ids[2]:
		_fail("distinct own slots")
		return
	if not await _wait(func() -> bool:
		for id in ids:
			if not local._avatars.has(id) or _remote_position(id) == null:
				return false
		return true, "all owned Heroes visible on both clients"):
		return
	var initial := {}
	for id in ids:
		initial[id] = _remote_position(id)
	if initial[ids[0]].distance_to(initial[ids[1]]) < 0.6 or initial[ids[0]].distance_to(initial[ids[2]]) < 0.6 or initial[ids[1]].distance_to(initial[ids[2]]) < 0.6:
		_fail("overlapping squad placement")
		return
	var prior_epoch: String = local._prediction.epoch
	var prior_revision: int = local._squad_revision
	local._select_hero(1)
	if not await _wait(func() -> bool: return local._local_entity_id == ids[1] and local._prediction.epoch != prior_epoch and local._ready_to_move, "client control selection"):
		return
	if local._squad_revision <= prior_revision or not local._avatars.has(ids[0]) or not local._avatars.has(ids[2]):
		_fail("control revision or view handoff")
		return
	for id in ids:
		var point: Variant = _remote_position(id)
		if point == null or point.distance_to(initial[id]) > 0.1:
			_fail("selection teleported Hero")
			return
	var stale: String = view._connection.send_request("exploration.input", {"epoch": prior_epoch, "sequence": 1, "x": 1.0, "z": 0.0, "jump": false})
	if stale.is_empty():
		_fail("stale input test not sent")
		return
	if not await _wait(func() -> bool: return _replies.get(stale, {}).get("error", {}).get("code") == "stale_movement", "reject previous control epoch"):
		return
	var obsolete: String = view._connection.send_request("squad.select", {"slot": 0, "revision": prior_revision})
	if not await _wait(func() -> bool: return _replies.get(obsolete, {}).get("error", {}).get("code") == "stale_squad", "reject previous squad revision"):
		return
	var invalid := peer.request("squad.select", {"slot": 3, "revision": _remote.squad.revision})
	if not await _wait(func() -> bool: return peer.answered(invalid, "invalid_arguments"), "reject fourth Hero"):
		return
	var spoof := peer.request("squad.select", {"slot": 0, "revision": _remote.squad.revision, "entity_id": ids[0]})
	if not await _wait(func() -> bool: return peer.answered(spoof, "invalid_arguments"), "reject alien id"):
		return
	local._select_hero(2)
	if not await _wait(func() -> bool: return local._local_entity_id == ids[2] and local._ready_to_move, "third-Hero control"):
		return
	print("SQUAD_NETWORK_TEST_PASSED")
	quit()
