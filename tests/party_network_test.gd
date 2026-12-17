extends SceneTree

const Probe = preload("res://tests/world_probe.gd")
var _peers: Array[Probe] = []

func _initialize() -> void:
	create_timer(60).timeout.connect(func() -> void: _fail("timeout"))
	call_deferred("_run")

func _fail(label: String) -> void:
	push_error("PARTY_NETWORK: " + label)
	quit(1)

func _wait(condition: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await process_frame
	_fail(label)
	return false

func _view(peer: Probe) -> Dictionary:
	for index in range(peer.events.size() - 1, -1, -1):
		if peer.events[index].get("event") == "party.changed":
			return peer.events[index].data
	return {}

func _run() -> void:
	for i in range(5):
		var peer := Probe.new(root)
		_peers.append(peer)
		if not await peer.join(root, i, "A") or not await _wait(func() -> bool: return not _view(peer).is_empty(), "welcome"):
			return
	var leader := _peers[0]
	if not await _wait(func() -> bool: return _view(leader).candidates.size() == 4, "directory"):
		return
	var handles: Array[String] = []
	for peer in _peers:
		handles.append(_view(peer).self)
	for i in range(1, 5):
		var request := leader.request("party.invite", {"handle": handles[i]})
		if not await _wait(func() -> bool: return leader.answered(request, "") and not _view(_peers[i]).invite.is_empty(), "invite"):
			return
	# All invites issued before filling the capacity; unrelated clients only see their own.
	var stolen: String = _view(_peers[1]).invite.token
	var spoof := _peers[4].request("party.respond", {"token": stolen, "accept": true})
	if not await _wait(func() -> bool: return _peers[4].answered(spoof, "invalid_invite"), "alien token"):
		return
	for i in [1, 2]:
		var request := _peers[i].request("party.respond", {"token": _view(_peers[i]).invite.token, "accept": true})
		if not await _wait(func() -> bool: return _peers[i].answered(request, ""), "first accepts"):
			return
	var last := _peers[3].request("party.respond", {"token": _view(_peers[3]).invite.token, "accept": true})
	var rival := _peers[4].request("party.respond", {"token": _view(_peers[4]).invite.token, "accept": true})
	if not await _wait(func() -> bool: return _peers[3].replies.has(last) and _peers[4].replies.has(rival), "capacity race replies"):
		return
	if _peers[3].answered(last, "") == _peers[4].answered(rival, ""):
		_fail("exactly one final-slot winner")
		return
	var loser := _peers[4] if _peers[3].answered(last, "") else _peers[3]
	if not await _wait(func() -> bool: return _view(leader).members.size() == 4 and _view(loser).members.is_empty(), "private membership"):
		return
	for peer in _peers:
		var data := _view(peer)
		for index in range(5):
			if JSON.stringify(data).contains(OS.get_environment("TEST_ACCOUNT_" + str(index))):
				_fail("private account ID leaked")
				return
	var old_handle := handles[1]
	_peers[1].client.socket.close()
	if not await _wait(func() -> bool:
		for member in _view(leader).members:
			if member.handle == old_handle:
				return not member.online
		return false, "disconnect grace"):
		return
	var reconnect := Probe.new(root)
	if not await reconnect.join(root, 1, "A") or not await _wait(func() -> bool: return _view(reconnect).get("self") == old_handle and _view(reconnect).members.size() == 4, "grace reconnect"):
		return
	var depart := leader.request("party.leave", {})
	if not await _wait(func() -> bool: return leader.answered(depart, "") and _view(leader).members.is_empty() and _view(reconnect).leader and _view(reconnect).members.size() == 3, "leader handoff"):
		return
	print("PARTY_NETWORK_PASSED")
	quit(0)
