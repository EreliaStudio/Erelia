extends SceneTree

const Registry = preload("res://applications/server/party_registry.gd")

func _initialize() -> void:
	var p := Registry.new()
	for i in range(13):
		p.connect_player(str(i), "Same name", 0)
	if not _check(p.view("0").members.size() == 1 and p.view("0").heroes == 3 and p.view("0").self != p.view("1").self, "solo party and opaque handles"):
		return
	if not _check(_merge(p, "0", "1", 1) and _merge(p, "2", "3", 2) and _merge(p, "0", "3", 3), "redirect member invitation and merge two parties"):
		return
	if not _check(p.view("0").members.size() == 4 and p.view("0").heroes == 12, "four full squads"):
		return
	p.set_controlled("4", 2)
	if not _check(p.invite("0", p.view("4").self, 4).is_empty(), "invite despite hero cap"):
		return
	var token: String = p.view("4").invite.token
	if not _check(p.respond("5", token, true, 5) == "invalid_invite", "alien token"):
		return
	var reject := func(_changes: Dictionary) -> String: return "squad_busy"
	if not _check(p.respond("4", token, true, 6, reject) == "squad_busy" and p.view("0").members.size() == 4 and p.view("4").heroes == 3, "reject trim atomically"):
		return
	if not _check(_merge(p, "0", "4", 7) and p.view("0").heroes == 12 and p.view("0").members.size() == 5 and (p.active_mask("4") & 4) != 0, "automatic fair trim preserves controlled slot"):
		return
	if not _check(not p.can_set_mask("4", 7) and not p.set_mask("4", 7), "capacity blocks activation"):
		return
	for i in range(5, 11):
		if not _check(_merge(p, "0", str(i), 8 + i), "grow party"):
			return
	if not _check(p.view("0").members.size() == 11 and p.view("0").heroes == 12, "eleven player capacity"):
		return
	for i in [11, 12]:
		if not _check(p.invite("0", p.view(str(i)).self, 20).is_empty(), "parallel final player invite"):
			return
	var rival: String = p.view("12").invite.token
	if not _check(p.respond("11", p.view("11").invite.token, true, 21).is_empty() and p.respond("12", rival, true, 21) == "party_full", "concurrent final player cap"):
		return
	if not _check(p.view("0").heroes == 12 and p.view("0").members.size() == 12 and p.view("12").members.size() == 1, "12 distinct players and thirteen rejected"):
		return
	for member in p.view("0").members:
		if not _check(member.heroes == 1, "all twelve have one Hero"):
			return
	p.disconnect_player("0", 22)
	if not _check(not p.view("1").members[0].online, "offline leader retained"):
		return
	p.connect_player("0", "Same name", 23, 7)
	if not _check(p.view("0").heroes == 12 and p.active_mask("0") == 1, "grace holds composition"):
		return
	p.leave("11")
	if not _check(p.view("11").members.size() == 1 and p.view("0").members.size() == 11, "leave creates solo party"):
		return
	if not _check(p.set_mask("1", 3) and not p.set_mask("2", 3), "last Hero slot race"):
		return
	p.disconnect_player("0", 30)
	p.expire(30 + Registry.GRACE_MS)
	if not _check(p.view("1").leader, "leader handoff"):
		return
	if not _check(p.invite("1", p.view("12").self, 70000).is_empty(), "invite after handoff"):
		return
	token = p.view("12").invite.token
	if not _check(p.respond("12", token, true, 70000 + Registry.INVITE_MS) == "invalid_invite", "expiry"):
		return
	p.invite("1", p.view("12").self, 110000)
	if not _check(p.respond("12", p.view("12").invite.token, false, 110001).is_empty() and p.view("12").members.size() == 1, "decline remains solo"):
		return
	print("PARTY_REGISTRY_PASSED")
	quit(0)

func _merge(p: Registry, sender: String, member: String, now: int) -> bool:
	if not p.invite(sender, p.view(member).self, now).is_empty():
		return false
	var leader: String = p.view(member).members[0].handle
	for account in range(13):
		var view := p.view(str(account))
		if view.get("self") == leader:
			return p.respond(str(account), view.invite.token, true, now).is_empty()
	return false

func _check(condition: bool, label: String) -> bool:
	if not condition:
		push_error("PARTY_REGISTRY: " + label)
		quit(1)
	return condition
