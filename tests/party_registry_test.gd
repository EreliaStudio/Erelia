extends SceneTree

const Registry = preload("res://applications/server/party_registry.gd")

func _initialize() -> void:
	var p := Registry.new()
	for i in range(5):
		p.connect_player(str(i), "Same name", 0)
	var handles: Array[String] = []
	for i in range(5):
		handles.append(p.view(str(i)).self)
	if not _check(handles[0] != handles[1], "opaque distinct handles"):
		return
	if not _check(p.invite("0", handles[1], 0).is_empty(), "first invite"):
		return
	var token: String = p.view("1").invite.token
	if not _check(p.view("2").invite.is_empty() and p.respond("2", token, true, 1) == "invalid_invite", "private token"):
		return
	if not _check(p.respond("1", token, true, 2).is_empty() and p.respond("1", token, true, 3) == "invalid_invite", "one-shot accept"):
		return
	if not _check(p.invite("1", handles[2], 4) == "not_party_leader", "leader authority"):
		return
	for i in range(2, 5):
		if not _check(p.invite("0", handles[i], 4).is_empty(), "parallel invite"):
			return
	var losing: String = p.view("4").invite.token
	for i in [2, 3]:
		if not _check(p.respond(str(i), p.view(str(i)).invite.token, true, 5).is_empty(), "successful accept"):
			return
	if not _check(not p.respond("4", losing, true, 6).is_empty() and p.view("0").members.size() == 4 and p.view("4").members.is_empty(), "capacity race"):
		return
	p.disconnect_player("0", 10)
	if not _check(not p.view("1").members[0].online, "offline leader retained"):
		return
	p.connect_player("0", "Same name", 20)
	if not _check(p.view("0").self == handles[0] and p.view("0").members.size() == 4, "grace reconnect"):
		return
	p.disconnect_player("0", 30)
	p.expire(30 + Registry.GRACE_MS)
	if not _check(p.view("1").leader and p.view("1").members.size() == 3, "leader handoff on timeout"):
		return
	if not _check(p.invite("1", handles[4], 70000).is_empty(), "invite after handoff"):
		return
	token = p.view("4").invite.token
	if not _check(p.respond("4", token, true, 70000 + Registry.INVITE_MS) == "invalid_invite", "expiry"):
		return
	p.invite("1", handles[4], 110000)
	if not _check(p.respond("4", p.view("4").invite.token, false, 110001).is_empty() and p.view("4").members.is_empty(), "decline"):
		return
	p.leave("2")
	p.leave("3")
	if not _check(p.view("1").members.is_empty(), "dissolve final member"):
		return
	print("PARTY_REGISTRY_PASSED")
	quit(0)

func _check(condition: bool, label: String) -> bool:
	if not condition:
		push_error("PARTY_REGISTRY: " + label)
		quit(1)
	return condition
