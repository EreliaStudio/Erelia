extends RefCounted

# Every connected account belongs to a party, even when alone. Membership
# is server-local and independent of individual Hero ownership.
const Squad = preload("res://applications/server/world/hero_squad.gd")
const MAX_HEROES := 12
const MAX_PLAYERS := 12
const INVITE_MS := 30000
const GRACE_MS := 60000

var _players: Dictionary = {}
var _handles: Dictionary = {}
var _parties: Dictionary = {}
var _membership: Dictionary = {}
var _invites: Dictionary = {}
var _crypto := Crypto.new()

func _token() -> String:
	return _crypto.generate_random_bytes(16).hex_encode()

func _first_slot(mask: int) -> int:
	for slot in range(Squad.SIZE):
		if (mask & (1 << slot)) != 0:
			return slot
	return 0

func _solo(account: String) -> void:
	var party := _token()
	_membership[account] = party
	_parties[party] = [account]

func connect_player(account: String, display_name: String, now: int, mask: int = 7) -> void:
	expire(now)
	if not _players.has(account):
		var handle := _token()
		mask = mask if mask in range(1, 8) else 7
		_players[account] = {"handle": handle, "name": display_name, "until": 0, "mask": mask, "controlled": _first_slot(mask)}
		_handles[handle] = account
		_solo(account)
	_players[account].name = display_name
	_players[account].until = 0

func disconnect_player(account: String, now: int) -> void:
	if not _players.has(account):
		return
	_players[account].until = now + GRACE_MS
	_cancel_invites(account)
	if _parties[_membership[account]].size() == 1:
		_forget(account)

func _forget(account: String) -> void:
	_detach(account)
	_handles.erase(_players[account].handle)
	_players.erase(account)

func _online(account: String) -> bool:
	return _players.has(account) and int(_players[account].until) == 0

func _cancel_invites(account: String) -> void:
	for target in _invites.keys():
		if target == account or _invites[target].sender == account:
			_invites.erase(target)

func expire(now: int) -> bool:
	var changed := false
	for target in _invites.keys():
		if int(_invites[target].until) <= now:
			_invites.erase(target)
			changed = true
	for account in _players.keys():
		var until := int(_players[account].until)
		if until != 0 and until <= now:
			_forget(account)
			changed = true
	return changed

func active_mask(account: String) -> int:
	return int(_players.get(account, {}).get("mask", 7))

func set_controlled(account: String, slot: int) -> void:
	if _players.has(account) and slot >= 0 and slot < Squad.SIZE and (active_mask(account) & (1 << slot)) != 0:
		_players[account].controlled = slot

func _hero_count(members: Array) -> int:
	var count := 0
	for member in members:
		count += Squad.count_mask(active_mask(member))
	return count

func can_set_mask(account: String, mask: int) -> bool:
	if not _online(account) or mask < 1 or mask > 7 or (mask & (1 << int(_players[account].controlled))) == 0:
		return false
	var members: Array = _parties[_membership[account]]
	return _hero_count(members) - Squad.count_mask(active_mask(account)) + Squad.count_mask(mask) <= MAX_HEROES

func set_mask(account: String, mask: int) -> bool:
	if not can_set_mask(account, mask):
		return false
	_players[account].mask = mask
	return true

func invite(account: String, target_handle: String, now: int) -> String:
	expire(now)
	var target: String = _handles.get(target_handle, "")
	if not _online(account) or not _online(target) or _membership[account] == _membership[target]:
		return "invalid_player"
	var source: Array = _parties[_membership[account]]
	var destination: Array = _parties[_membership[target]]
	if source[0] != account:
		return "not_party_leader"
	# Inviting any member addresses the destination leader, who consents
	# for that party. A disconnected leader cannot accept on its behalf.
	var recipient: String = destination[0]
	if not _online(recipient):
		return "party_leader_offline"
	if source.size() + destination.size() > MAX_PLAYERS:
		return "party_full"
	if _invites.has(recipient):
		return "invite_pending"
	_invites[recipient] = {"sender": account, "token": _token(), "until": now + INVITE_MS}
	return ""

# Deterministic fair trimming: reduce the largest squads first, incoming
# members break ties, highest noncontrolled slot first. Never remove a controlled Hero
# or any player's controlled Hero. Each account keeps at least one.
func _trim_plan(members: Array) -> Dictionary:
	var changes: Dictionary = {}
	var excess := _hero_count(members) - MAX_HEROES
	while excess > 0:
		var chosen := ""
		var largest := 1
		for i in range(members.size() - 1, -1, -1):
			var member: String = members[i]
			var count := Squad.count_mask(int(changes.get(member, active_mask(member))))
			if count > largest:
				chosen = member
				largest = count
		assert(not chosen.is_empty())
		var mask := int(changes.get(chosen, active_mask(chosen)))
		for slot in range(Squad.SIZE - 1, -1, -1):
			if slot != int(_players[chosen].controlled) and (mask & (1 << slot)) != 0:
				changes[chosen] = mask & ~(1 << slot)
				break
		excess -= 1
	return changes

func respond(account: String, token: String, accept: bool, now: int, apply_trim: Callable = Callable()) -> String:
	expire(now)
	if not _online(account) or not _invites.has(account) or _invites[account].token != token:
		return "invalid_invite"
	var sender: String = _invites[account].sender
	_invites.erase(account)
	if not accept:
		return ""
	if not _online(sender) or _membership[sender] == _membership[account]:
		return "invalid_invite"
	var party: String = _membership[sender]
	var absorbed: String = _membership[account]
	var source: Array = _parties[party]
	var destination: Array = _parties[absorbed]
	if source[0] != sender or destination[0] != account:
		return "invalid_invite"
	if source.size() + destination.size() > MAX_PLAYERS:
		return "party_full"
	var combined := source + destination
	var changes := _trim_plan(combined)
	# The callback prevalidates every affected live squad before mutating
	# any of them, and must not await. No capacity operation can interleave.
	if not changes.is_empty() and apply_trim.is_valid():
		var error: String = apply_trim.call(changes)
		if not error.is_empty():
			return error
	for member in changes:
		_players[member].mask = changes[member]
	for member in destination:
		_membership[member] = party
		_cancel_invites(member)
	_parties[party] = combined
	_parties.erase(absorbed)
	return ""

func _detach(account: String) -> void:
	_cancel_invites(account)
	if not _membership.has(account):
		return
	var party: String = _membership[account]
	var members: Array = _parties[party]
	members.erase(account)
	_membership.erase(account)
	if members.is_empty():
		_parties.erase(party)

func leave(account: String) -> void:
	if not _players.has(account):
		return
	_detach(account)
	_solo(account)

func _public_player(account: String) -> Dictionary:
	return {"handle": _players[account].handle, "name": _players[account].name, "online": _online(account), "heroes": Squad.count_mask(active_mask(account))}

func view(account: String) -> Dictionary:
	var members: Array = []
	var candidates: Array = []
	var incoming: Dictionary = {}
	if not _online(account):
		return {}
	var party: String = _membership[account]
	var roster: Array = _parties[party]
	var leader: bool = roster[0] == account
	for member in roster:
		members.append(_public_player(member))
	var used := _hero_count(roster)
	if leader and roster.size() < MAX_PLAYERS:
		for target in _players:
			if not _online(target) or _membership[target] == party:
				continue
			var other: Array = _parties[_membership[target]]
			if roster.size() + other.size() <= MAX_PLAYERS and _online(other[0]):
				var candidate := _public_player(target)
				candidate["party_players"] = other.size()
				candidate["party_heroes"] = _hero_count(other)
				candidates.append(candidate)
	if _invites.has(account):
		var invitation: Dictionary = _invites[account]
		var sender: String = invitation.sender
		var other: Array = _parties[_membership[sender]]
		var from := _public_player(sender)
		from["party_players"] = other.size()
		from["party_heroes"] = _hero_count(other)
		incoming = {"from": from, "token": invitation.token, "trim": maxi(0, used + _hero_count(other) - MAX_HEROES)}
	return {"self": _players[account].handle, "members": members, "leader": leader,
		"candidates": candidates, "invite": incoming, "heroes": used, "capacity": MAX_HEROES}
