extends SceneTree

const Probe = preload("res://tests/world_probe.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const ContentRoot = preload("res://shared/content_root.gd")
var _peers: Array[Probe] = []

func _initialize() -> void:
	create_timer(100).timeout.connect(func() -> void: _fail("timeout"))
	call_deferred("_run")

func _fail(label: String) -> void:
	push_error("PARTY_NETWORK: " + label)
	quit(1)

func _wait(condition: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await process_frame
	_fail(label)
	return false

func _event(peer: Probe, event: String) -> Dictionary:
	for index in range(peer.events.size() - 1, -1, -1):
		if peer.events[index].get("event") == event:
			return peer.events[index].data
	return {}

func _view(peer: Probe) -> Dictionary:
	return _event(peer, "party.changed")

func _snapshot(peer: Probe) -> Dictionary:
	return _event(peer, "exploration.players")

func _merge(sender: Probe, member: Probe, leader: Probe) -> bool:
	var request := sender.request("party.invite", {"handle": _view(member).self})
	if not await _wait(func() -> bool: return sender.answered(request, "") and not _view(leader).invite.is_empty(), "invite group leader"):
		return false
	var accept := leader.request("party.respond", {"token": _view(leader).invite.token, "accept": true})
	return await _wait(func() -> bool: return leader.answered(accept, ""), "accept merge")

func _run() -> void:
	var catalog := Chunk.catalog(ContentRoot.installed())
	# Five real clients in the world: two independent parties with 15 Heroes.
	for i in range(5):
		var peer := Probe.new(root)
		_peers.append(peer)
		if not await peer.join(root, i, "B") or not await _wait(func() -> bool: return _view(peer).get("members", []).size() == 1, "solo welcome"):
			return
		var enter := peer.request("exploration.enter", {"revision": catalog.revision})
		if not await _wait(func() -> bool: return peer.answered(enter, "") and _snapshot(peer).get("ready", false), "real hero entry"):
			return
	if not await _merge(_peers[0], _peers[1], _peers[1]) or not await _merge(_peers[0], _peers[2], _peers[2]) or not await _merge(_peers[3], _peers[4], _peers[4]):
		return
	# Preserve a nonzero controlled slot during automatic retirement.
	var select := _peers[4].request("squad.select", {"slot": 2, "revision": _snapshot(_peers[4]).squad.revision})
	if not await _wait(func() -> bool: return _peers[4].answered(select, "") and _snapshot(_peers[4]).squad.controlled_slot == 2, "switch before merge"):
		return
	var own_id: String = _snapshot(_peers[4]).squad.slots[2].entity_id
	if not await _merge(_peers[0], _peers[4], _peers[3]):
		return
	if not await _wait(func() -> bool:
		var count := 0
		for peer in _peers:
			var view := _view(peer)
			var snap := _snapshot(peer)
			if view.members.size() != 5 or view.heroes != 12:
				return false
			for slot in snap.squad.slots:
				if slot.active and slot.ready:
					count += 1
				elif slot.active or slot.ready:
					return false
		return count == 12 and _snapshot(_peers[4]).entity_id == own_id, "auto-trim physical roster and preserve controlled hero"):
		return
	var retired := -1
	for slot in _snapshot(_peers[4]).squad.slots:
		if not slot.active:
			retired = int(slot.slot)
	if retired < 0:
		_fail("incoming member should have a retired companion")
		return
	var blocked := _peers[4].request("squad.active", {"slot": retired, "active": true, "revision": _snapshot(_peers[4]).squad.revision})
	if not await _wait(func() -> bool: return _peers[4].answered(blocked, "party_full"), "cannot reactivate above cap"):
		return
	for peer in _peers:
		for index in range(5):
			if JSON.stringify(_view(peer)).contains(OS.get_environment("TEST_ACCOUNT_" + str(index))):
				_fail("private account ID leaked")
				return
	var leaving := _peers[0].request("party.leave", {})
	if not await _wait(func() -> bool: return _peers[0].answered(leaving, "") and _view(_peers[0]).members.size() == 1 and _view(_peers[1]).leader, "leave becomes solo and leadership handoff"):
		return
	print("PARTY_NETWORK_PASSED")
	quit(0)
