extends RefCounted

# Session-independent, server-local and deliberately unrelated to Hero ownership.
const MAX_MEMBERS := 4
const INVITE_MS := 30000
const GRACE_MS := 60000

var _players: Dictionary = {} # account -> private handle/name/connection state
var _handles: Dictionary = {}
var _parties: Dictionary = {} # party id -> ordered account ids (leader first)
var _membership: Dictionary = {}
var _invites: Dictionary = {} # recipient account -> one pending invitation
var _crypto := Crypto.new()

func _token() -> String:
	return _crypto.generate_random_bytes(16).hex_encode()

func connect_player(account: String, display_name: String, now: int) -> void:
	expire(now)
	if not _players.has(account):
		var handle := _token()
		_players[account] = {"handle": handle, "name": display_name, "until": 0}
		_handles[handle] = account
	_players[account].name = display_name
	_players[account].until = 0

func disconnect_player(account: String, now: int) -> void:
	if not _players.has(account):
		return
	_players[account].until = now + GRACE_MS
	_cancel_invites(account)
	if not _membership.has(account):
		_forget(account)

func _forget(account: String) -> void:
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
			leave(account)
			_forget(account)
			changed = true
	return changed

func invite(account: String, target_handle: String, now: int) -> String:
	expire(now)
	var target: String = _handles.get(target_handle, "")
	if not _online(account) or not _online(target) or account == target:
		return "invalid_player"
	if _membership.has(target):
		return "already_in_party"
	if _membership.has(account):
		var members: Array = _parties[_membership[account]]
		if members[0] != account:
			return "not_party_leader"
		if members.size() >= MAX_MEMBERS:
			return "party_full"
	if _invites.has(target):
		return "invite_pending"
	_invites[target] = {"sender": account, "token": _token(), "until": now + INVITE_MS}
	return ""

func respond(account: String, token: String, accept: bool, now: int) -> String:
	expire(now)
	if not _online(account) or not _invites.has(account) or _invites[account].token != token:
		return "invalid_invite"
	var sender: String = _invites[account].sender
	_invites.erase(account)
	if not accept:
		return ""
	if not _online(sender) or _membership.has(account):
		return "invalid_invite"
	var party: String = _membership.get(sender, "")
	if party.is_empty():
		party = _token()
		_membership[sender] = party
		_parties[party] = [sender]
	var members: Array = _parties[party]
	if members[0] != sender:
		return "invalid_invite"
	if members.size() >= MAX_MEMBERS:
		return "party_full"
	members.append(account)
	_membership[account] = party
	_cancel_invites(account)
	# Outstanding invitations to the last slot are no longer actionable.
	if members.size() == MAX_MEMBERS:
		_cancel_invites(sender)
	return ""

func leave(account: String) -> void:
	_cancel_invites(account)
	if not _membership.has(account):
		return
	var party: String = _membership[account]
	var members: Array = _parties[party]
	members.erase(account)
	_membership.erase(account)
	if members.size() <= 1:
		for member in members:
			_membership.erase(member)
			_cancel_invites(member)
		_parties.erase(party)

func _public_player(account: String) -> Dictionary:
	return {"handle": _players[account].handle, "name": _players[account].name, "online": _online(account)}

func view(account: String) -> Dictionary:
	var members: Array = []
	var candidates: Array = []
	var incoming: Dictionary = {}
	if not _online(account):
		return {}
	var party: String = _membership.get(account, "")
	var leader: bool = party.is_empty() or _parties[party][0] == account
	if not party.is_empty():
		for member in _parties[party]:
			members.append(_public_player(member))
	if leader and members.size() < MAX_MEMBERS:
		for target in _players:
			if target != account and _online(target) and not _membership.has(target):
				candidates.append(_public_player(target))
	if _invites.has(account):
		var invitation: Dictionary = _invites[account]
		incoming = {"from": _public_player(invitation.sender), "token": invitation.token}
	return {"self": _players[account].handle, "members": members, "leader": leader,
		"candidates": candidates, "invite": incoming}
