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
	# Freeze the three slots through the actual authenticated mode command
	# before measuring independent possession and conservative position checks.
	for index in range(3):
		var revision: int = local._squad_revision
		var request: String = view._connection.send_request("squad.mode", {"slot": index, "mode": 1, "revision": revision})
		if not await _wait(func() -> bool: return _replies.get(request, {}).get("ok", false) and local._squad_revision > revision and local._squad_slots[index].get("mode") == 1, "set Stay"):
			return
	await create_timer(0.25).timeout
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
	# Drive the same prediction path as the real exploration input handler.
	# Keep the other two Heroes idle; only slot 3 may change its position.
	var movement_count := 0
	var movement_deadline := Time.get_ticks_msec() + 5000
	while movement_count < 30 and Time.get_ticks_msec() < movement_deadline:
		await physics_frame
		if not local._region_known(local._prediction.motion.position):
			continue
		var command: Dictionary = local._prediction.command(Vector2(1.0, 0.0), false)
		if command.is_empty():
			continue
		if view._connection.send_request("exploration.input", command).is_empty():
			_fail("predicted movement not sent")
			return
		local._prediction.record(command, local._region_known, local._collision_revision)
		movement_count += 1
	if movement_count != 30:
		_fail("predicted movement budget")
		return
	if not await _wait(func() -> bool:
		var actual: Variant = _remote_position(ids[2])
		return actual is Vector3 and actual.distance_to(initial[ids[2]]) > 0.8 and local._prediction.pending.is_empty(), "authoritative movement and acknowledged prediction"):
		return
	var moved: Vector3 = _remote_position(ids[2])
	for index in range(2):
		if _remote_position(ids[index]).distance_to(initial[ids[index]]) > 0.1:
			_fail("movement affected another owned Hero")
			return
	local._select_hero(0)
	if not await _wait(func() -> bool: return local._local_entity_id == ids[0] and local._ready_to_move, "switch back after movement"):
		return
	if _remote_position(ids[2]).distance_to(moved) > 0.1:
		_fail("previously controlled Hero did not retain its position")
		return
	# Restore Follow for both companions. Move the leader and confirm the
	# remote observer sees each independently move, not a local animation.
	for index in [1, 2]:
		var revision: int = local._squad_revision
		var request: String = view._connection.send_request("squad.mode", {"slot": index, "mode": 0, "revision": revision})
		if not await _wait(func() -> bool: return _replies.get(request, {}).get("ok", false) and local._squad_revision > revision and local._squad_slots[index].get("mode") == 0, "resume Follow"):
			return
	var follower_start := [_remote_position(ids[1]), _remote_position(ids[2])]
	movement_count = 0
	movement_deadline = Time.get_ticks_msec() + 7000
	while movement_count < 90 and Time.get_ticks_msec() < movement_deadline:
		await physics_frame
		if not local._region_known(local._prediction.motion.position):
			continue
		var command: Dictionary = local._prediction.command(Vector2(0, 1.0), false)
		if command.is_empty():
			continue
		if view._connection.send_request("exploration.input", command).is_empty():
			_fail("follow movement not sent")
			return
		local._prediction.record(command, local._region_known, local._collision_revision)
		movement_count += 1
	if movement_count != 90:
		_fail("follow movement budget")
		return
	if not await _wait(func() -> bool:
		var leader: Variant = _remote_position(ids[0])
		var first: Variant = _remote_position(ids[1])
		var second: Variant = _remote_position(ids[2])
		return leader is Vector3 and first is Vector3 and second is Vector3 and first.distance_to(follower_start[0]) > 1.0 and second.distance_to(follower_start[1]) > 1.0 and first.distance_to(leader) < 3.0 and second.distance_to(leader) < 3.0, "both remote followers catch up", 15000):
		return
	# Retire through the actual HUD and verify the remote entity disappears.
	var invalid_retire: String = view._connection.send_request("squad.active", {"slot": 0, "active": false, "revision": local._squad_revision})
	if not await _wait(func() -> bool: return _replies.get(invalid_retire, {}).get("error", {}).get("code") == "controlled_hero_required", "controlled hero cannot retire"):
		return
	local._toggle_hero_active(2)
	if not await _wait(func() -> bool: return not local._squad_slots[2].get("active", true) and _remote_position(ids[2]) == null and not local._avatars.has(ids[2]), "retire companion"):
		return
	local._toggle_hero_active(2)
	if not await _wait(func() -> bool: return local._squad_slots[2].get("active", false) and local._squad_slots[2].entity_id == ids[2] and _remote_position(ids[2]) != null, "reactivate same slot"):
		return
	for index in [1, 2]:
		local._toggle_hero_active(index)
		if not await _wait(func() -> bool: return not local._squad_slots[index].get("active", true) and _remote_position(ids[index]) == null, "retire to single hero"):
			return
	view._connection.disconnect_from_server()
	if not await _wait(func() -> bool:
		for id in ids:
			if _remote_position(id) != null:
				return false
		return true, "disconnect removes all three runtime entities"):
		return
	var reconnect := Probe.new(root)
	if not await reconnect.join(root, 0, "A") or not await _wait(func() -> bool: return not reconnect.identity.is_empty(), "reconnect welcome"):
		_fail("reconnect")
		return
	var reenter := reconnect.request("exploration.enter", {"revision": catalog["revision"]})
	if not await _wait(func() -> bool: return reconnect.answered(reenter, ""), "re-enter after disconnect"):
		return
	var new_snapshot: Dictionary = {}
	reconnect.client.received.connect(func(message: Dictionary) -> void:
		if message.get("event") == "exploration.players":
			new_snapshot.clear()
			new_snapshot.merge(message["data"]))
	if not await _wait(func() -> bool: return new_snapshot.get("ready", false) and new_snapshot.get("squad", {}).get("slots", []).size() == 3, "new three-Hero lifetime"):
		return
	for slot in new_snapshot.squad.slots:
		if slot.entity_id in ids or bool(slot.ready) != (int(slot.slot) == 0) or bool(slot.active) != (int(slot.slot) == 0):
			_fail("reconnect resurrected a stale lifetime or failed to place a Hero")
			return
	# Restore default roster for the subsequent existing party test.
	for index in [1, 2]:
		var req := reconnect.request("squad.active", {"slot": index, "active": true, "revision": new_snapshot.squad.revision})
		if not await _wait(func() -> bool: return reconnect.answered(req, "") and new_snapshot.squad.slots[index].active, "reactivate after reconnect"):
			return
	print("SQUAD_NETWORK_TEST_PASSED")
	quit()
