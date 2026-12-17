extends VBoxContainer

const Connection = preload("res://applications/client/connection.gd")

var _connection: Connection
var _members := Label.new()
var _candidates := OptionButton.new()
var _invite := Button.new()
var _incoming := Label.new()
var _accept := Button.new()
var _decline := Button.new()
var _leave := Button.new()
var _token := ""

func configure(connection: Connection) -> void:
	_connection = connection

func _ready() -> void:
	_members.text = "Not in a party"
	add_child(_members)
	var selector := HBoxContainer.new()
	add_child(selector)
	_candidates.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	selector.add_child(_candidates)
	_invite.text = "Invite"
	_invite.disabled = true
	_invite.pressed.connect(func() -> void:
		if _candidates.selected >= 0:
			_connection.send_request("party.invite", {"handle": _candidates.get_item_metadata(_candidates.selected)}))
	selector.add_child(_invite)
	add_child(_incoming)
	var decisions := HBoxContainer.new()
	add_child(decisions)
	_accept.text = "Accept"
	_decline.text = "Decline"
	_accept.pressed.connect(func() -> void: _respond(true))
	_decline.pressed.connect(func() -> void: _respond(false))
	decisions.add_child(_accept)
	decisions.add_child(_decline)
	_leave.text = "Leave party"
	_leave.pressed.connect(func() -> void: _connection.send_request("party.leave", {}))
	add_child(_leave)
	apply({})

func _respond(accept: bool) -> void:
	if not _token.is_empty():
		_connection.send_request("party.respond", {"token": _token, "accept": accept})

func apply(data: Dictionary) -> void:
	var members: Array = data.get("members", [])
	var names := PackedStringArray()
	for member in members:
		names.append("%s%s%s" % [member.name, " (leader)" if names.is_empty() else "", " — offline" if not member.online else ""])
	_members.text = "Not in a party" if names.is_empty() else "%d / 4 party members\n%s" % [names.size(), "\n".join(names)]
	_leave.disabled = members.is_empty()
	var previous: Variant = _candidates.get_item_metadata(_candidates.selected) if _candidates.selected >= 0 else null
	_candidates.clear()
	for candidate in data.get("candidates", []):
		_candidates.add_item("%s · %s" % [candidate.name, candidate.handle.left(6)])
		var index := _candidates.item_count - 1
		_candidates.set_item_metadata(index, candidate.handle)
		if candidate.handle == previous:
			_candidates.select(index)
	_invite.disabled = not data.get("leader", false) or _candidates.item_count == 0
	var invitation: Dictionary = data.get("invite", {})
	_token = invitation.get("token", "")
	_incoming.text = "" if _token.is_empty() else "Invitation from " + str(invitation.from.name)
	_accept.visible = not _token.is_empty()
	_decline.visible = not _token.is_empty()
