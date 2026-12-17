extends Node

const Protocol = preload("res://shared/protocol.gd")
const Session = preload("res://applications/server/session.gd")
const Router = preload("res://applications/server/request_router.gd")
const Commands = preload("res://applications/server/commands.gd")
const CityCommands = preload("res://applications/server/city_commands.gd")
const Accounts = preload("res://shared/account_api.gd")
const ContentRoot = preload("res://shared/content_root.gd")
const Exploration = preload("res://applications/server/world/exploration_stream.gd")
const WorldRegistry = preload("res://applications/server/world/world_registry.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Parties = preload("res://applications/server/party_registry.gd")
const Metrics = preload("res://applications/server/runtime_metrics.gd")
const Offline = preload("res://shared/offline_session.gd")
const MAX_CONNECTIONS := 64
const LOCAL_HEARTBEAT_TIMEOUT_MS := 20000
const HANDSHAKE_TIMEOUT_MS := 15000
const SESSION_POLL_BUDGET_USEC := 4000
const MAX_DEFERRED_PER_POLL := 4

var _listener := TCPServer.new()
var _sessions: Array[Session] = []
var _poll_cursor := 0
var _server_id := OS.get_environment("ERELIA_SERVER_ID")
var _server_secret := OS.get_environment("ERELIA_SERVER_SECRET")
var _local_owner := ""
var _local_auth_owner := ""
var _offline_secret := ""
var _offline_claimed := false
var _local_control := ""
var _heartbeat := ""
var _heartbeat_seen := 0
var _heartbeat_checked := 0
var _shutdown_requested := false
var _portal_transfers := 0
var _local_ready := false
var _router := Router.new()
var _commands: Commands
var _city_commands: CityCommands
var _worlds := WorldRegistry.new()
var _exploration := Exploration.new()
var _metrics := Metrics.new()
var _parties := Parties.new()
var _party_check_at := 0


func start(port: int, address: String, local_id: String = "", local_state: String = "", local_owner: String = "", local_control: String = "", offline: bool = false, local_auth_owner: String = "") -> Error:
	if address != "127.0.0.1":
		push_error("A loopback listener is required. Use a WSS reverse proxy for remote access.")
		return ERR_INVALID_PARAMETER
	if not local_auth_owner.is_empty() and (local_id.is_empty() or offline or local_auth_owner == Offline.OWNER):
		return ERR_INVALID_PARAMETER
	if not offline and local_owner == Offline.OWNER and local_auth_owner.is_empty():
		return ERR_INVALID_PARAMETER
	_local_auth_owner = local_auth_owner if not local_auth_owner.is_empty() else local_owner
	if offline:
		# Only a client-launched private server may use offline authority.
		if port != 0 or local_id.is_empty() or local_state.is_empty() or not DirAccess.dir_exists_absolute(local_control):
			return ERR_INVALID_PARAMETER
		var key_path := local_control.path_join("offline.key")
		var key := FileAccess.open(key_path, FileAccess.READ)
		if key == null or key.get_length() != 64:
			return ERR_INVALID_PARAMETER
		_offline_secret = key.get_as_text()
		key.close()
		if not Offline.valid_hex(_offline_secret) or DirAccess.remove_absolute(key_path) != OK:
			return ERR_INVALID_PARAMETER
	_local_owner = local_owner
	_local_control = local_control
	if not local_id.is_empty():
		if local_state.is_empty() or local_owner.is_empty() or not DirAccess.dir_exists_absolute(local_control):
			return ERR_INVALID_PARAMETER
		_heartbeat = FileAccess.get_file_as_string(local_control.path_join("heartbeat"))
		if _heartbeat.is_empty():
			return ERR_INVALID_PARAMETER
		_heartbeat_seen = Time.get_ticks_msec()
		_server_id = local_id
		_server_secret = ""
	if _server_id.is_empty():
		_server_id = "dedicated-" + str(port)
	var config := OS.get_environment("ERELIA_SERVER_CONFIG")
	if config.is_empty():
		config = OS.get_environment("ERELIA_WORLD_CONFIG")
	if config.is_empty():
		config = ContentRoot.installed().path_join("servers/official.json")
	var state_path := local_state if not local_state.is_empty() else OS.get_environment("ERELIA_WORLD_STATE")
	if state_path.is_empty():
		state_path = "user://servers/" + _server_id.sha256_text() + "/world-state.sqlite3"
	var seed := local_id if not local_id.is_empty() else OS.get_environment("ERELIA_SERVER_SEED")
	if seed.is_empty():
		seed = _server_id
	var world_error := _worlds.initialize(config, state_path, _server_id, seed)
	if world_error != OK:
		push_error("Cannot initialize world state: " + error_string(world_error))
		return world_error
	var content_root := ContentRoot.installed()
	if config.get_base_dir().get_file() == "servers":
		content_root = config.get_base_dir().get_base_dir()
	var exploration_error := _exploration.configure(content_root)
	if not exploration_error.is_empty():
		push_error(exploration_error)
		return ERR_INVALID_DATA
	_commands = Commands.new(_player_names)
	_city_commands = CityCommands.new(_worlds, content_root, OS.get_environment("ERELIA_ADMIN_ACCOUNT_IDS"))
	_commands.register("cityManager", _city_commands.execute)
	_router.register("chat.send", _chat)
	_router.register("command.execute", _commands.execute)
	_router.register("exploration.enter", _enter_exploration)
	_router.register("exploration.input", _exploration_input)
	_router.register("squad.select", _select_hero)
	_router.register("squad.mode", _hero_mode)
	_router.register("squad.active", _hero_active)
	_router.register("party.invite", _party_invite)
	_router.register("party.respond", _party_respond)
	_router.register("party.leave", _party_leave)
	_router.register("city.open", _city_open)
	_router.register("site.interact", _site_interact)
	_router.register("city.build", _city_build)
	var result := _listener.listen(port, address)
	if result != OK:
		push_error("Listen failed: %s" % error_string(result))
	else:
		# Avoid busy-polling a headless server thousands of times per second.
		# Keep socket polling more frequent than the 60 Hz simulation.
		if Engine.max_fps == 0 or Engine.max_fps > 120:
			Engine.max_fps = 120
		var actual_port := _listener.get_local_port()
		if not _local_control.is_empty():
			var ready_error := JsonFile.write(_local_control.path_join("ready.json"),
				{"pid": OS.get_process_id(), "port": actual_port})
			if not ready_error.is_empty():
				_listener.stop()
				push_error(ready_error)
				return ERR_CANT_CREATE
			_local_ready = true
		print("SERVER_READY %s:%d" % [address, actual_port])
	return result


func _process(_delta: float) -> void:
	if _local_ready:
		_poll_local_control()
		if _shutdown_requested:
			# Physical transfers persist asynchronously, independently of RPCs.
			if _portal_transfers > 0:
				return
			for session in _sessions:
				if session.authenticating or session.request_pending:
					return
			get_tree().quit()
			return
	while _listener.is_connection_available():
		var stream := _listener.take_connection()
		if _sessions.size() >= MAX_CONNECTIONS:
			stream.disconnect_from_host()
			break
		var socket := WebSocketPeer.new()
		socket.inbound_buffer_size = 16384
		socket.outbound_buffer_size = 65536
		if socket.accept_stream(stream) == OK:
			_sessions.append(Session.new(socket))
	var roster := _sessions.duplicate()
	var deadline := Time.get_ticks_usec() + SESSION_POLL_BUDGET_USEC
	for i in range(roster.size()):
		var session: Session = roster[_poll_cursor % roster.size()]
		_poll_cursor = (_poll_cursor + 1) % roster.size()
		_poll_session(session)
		if Time.get_ticks_usec() >= deadline:
			break
	_exploration.service(_worlds, _send)
	var now := Time.get_ticks_msec()
	if now >= _party_check_at:
		_party_check_at = now + 1000
		if _parties.expire(now):
			_publish_parties()


func _poll_local_control() -> void:
	if _shutdown_requested:
		return
	var now := Time.get_ticks_msec()
	if now - _heartbeat_checked < 250:
		return
	_heartbeat_checked = now
	var current := FileAccess.get_file_as_string(_local_control.path_join("heartbeat"))
	if not current.is_empty() and current != _heartbeat:
		_heartbeat = current
		_heartbeat_seen = now
	if FileAccess.file_exists(_local_control.path_join("stop")) or now - _heartbeat_seen > LOCAL_HEARTBEAT_TIMEOUT_MS:
		_shutdown_requested = true
		_listener.stop()


func _physics_process(_delta: float) -> void:
	if not _shutdown_requested:
		var started := Time.get_ticks_usec() if _metrics.enabled else 0
		_exploration.simulate(_sessions, _worlds, _send, _travel_portal)
		_metrics.record(started, _exploration, _sessions)


func _exit_tree() -> void:
	_exploration.shutdown(_worlds)
	_worlds.flush_positions()
	if _local_ready:
		JsonFile.write(_local_control.path_join("stopped.json"), {"pid": OS.get_process_id()})


func _session_for(account_id: String) -> Session:
	for session in _sessions:
		if session.opened and session.account_id == account_id:
			return session
	return null


func _enter_exploration(account_id: String, id: String, params: Dictionary) -> Dictionary:
	if params.size() != 1 or not params.get("revision") is String or params["revision"].length() != 64:
		return Protocol.failure(id, "invalid_arguments", "Expected shared content revision.")
	var session := _session_for(account_id)
	if session == null:
		return Protocol.failure(id, "disconnected", "Session unavailable.")
	if not _exploration.matches_content(params["revision"]):
		return Protocol.failure(id, "content_mismatch", "Content revision mismatch.")
	var member := _worlds.player(account_id)
	if member == null:
		return Protocol.failure(id, "disconnected", "Player unavailable.")
	var world_id: String = member.world_id
	var world := _worlds.world(world_id)
	var preparation := await _exploration.prepare(world, _worlds, get_tree())
	if preparation.is_empty() and not await _exploration.await_entry_slot(session, get_tree()):
		return Protocol.failure(id, "disconnected", "Session unavailable.")
	if _session_for(account_id) != session or _worlds.player(account_id) == null:
		return Protocol.failure(id, "disconnected", "Session unavailable.")
	if _worlds.player(account_id).world_id != world_id:
		return Protocol.failure(id, "world_changed", "World changed during preparation.")
	if not preparation.is_empty():
		push_warning(preparation)
		return Protocol.failure(id, "invalid_terrain", preparation)
	var error := _exploration.enter(session, world, params["revision"], _send, _worlds.player(account_id).saved_position, _worlds, _parties.active_mask(account_id))
	if error.is_empty():
		_parties.set_controlled(account_id, _exploration.squad_controlled_slot(session))
	return Protocol.response(id, {}) if error.is_empty() else Protocol.failure(id, error, error.replace("_", " "))


func _exploration_input(account_id: String, id: String, params: Dictionary) -> Dictionary:
	var session := _session_for(account_id)
	if session == null:
		return Protocol.failure(id, "disconnected", "Session unavailable.")
	var error := _exploration.input(session, params)
	return Protocol.response(id, {}) if error.is_empty() else Protocol.failure(id, error, error.replace("_", " "))


func _select_hero(account_id: String, id: String, params: Dictionary) -> Dictionary:
	var session := _session_for(account_id)
	if session == null:
		return Protocol.failure(id, "disconnected", "Session unavailable.")
	var error := _exploration.select_hero(session, params)
	if error.is_empty():
		_parties.set_controlled(account_id, _exploration.squad_controlled_slot(session))
	return Protocol.response(id, {}) if error.is_empty() else Protocol.failure(id, error, error.replace("_", " "))


func _hero_mode(account_id: String, id: String, params: Dictionary) -> Dictionary:
	var session := _session_for(account_id)
	if session == null:
		return Protocol.failure(id, "disconnected", "Session unavailable.")
	var error := _exploration.set_hero_mode(session, params)
	return Protocol.response(id, {}) if error.is_empty() else Protocol.failure(id, error, error.replace("_", " "))


# Capacity check, entity state change and party mask commit share one
# synchronous authoritative dispatch; there is no await between them.
func _hero_active(account_id: String, id: String, params: Dictionary) -> Dictionary:
	var session := _session_for(account_id)
	if session == null:
		return Protocol.failure(id, "disconnected", "Session unavailable.")
	var permits := func(mask: int) -> bool: return _parties.can_set_mask(account_id, mask)
	var error := _exploration.set_hero_active(session, params, permits)
	if not error.is_empty():
		return Protocol.failure(id, error, error.replace("_", " "))
	var committed := _parties.set_mask(account_id, _exploration.squad_mask(session))
	assert(committed)
	_exploration.checkpoint_squad(session, _worlds)
	_publish_parties()
	return Protocol.response(id, {})


func _site_interact(account_id: String, id: String, params: Dictionary) -> Dictionary:
	var session := _session_for(account_id)
	if session == null or not params.is_empty():
		return Protocol.failure(id, "invalid_interaction", "Expected an in-world interaction.")
	_portal_transfers += 1
	var error := await _exploration.interact_site(session, _worlds, _send)
	_portal_transfers -= 1
	if not error.is_empty():
		return Protocol.failure(id, error, "Site interaction failed.")
	_broadcast(_catalog_notification())
	return Protocol.response(id, {})


func _city_open(account_id: String, id: String, params: Dictionary) -> Dictionary:
	return await _city_request(account_id, id, params, false)


func _city_build(account_id: String, id: String, params: Dictionary) -> Dictionary:
	return await _city_request(account_id, id, params, true)


func _city_request(account_id: String, id: String, params: Dictionary, build: bool) -> Dictionary:
	var session := _session_for(account_id)
	var player := _worlds.player(account_id)
	if session == null or player == null:
		return Protocol.failure(id, "disconnected", "Session unavailable.")
	var world := _worlds.world(player.world_id)
	var result := _exploration.construction(session, world, params, build)
	if result.has("error"):
		var reason: String = result["error"]
		return Protocol.failure(id, reason, reason.replace("_", " ").capitalize() + ".")
	if not build:
		return Protocol.response(id, result)
	var error := await _worlds.save_city(world.definition.id, result["state"])
	if error == ERR_BUSY:
		return Protocol.failure(id, "city_update_pending", "Another city project is being committed.")
	if error != OK:
		return Protocol.failure(id, "storage_unavailable", "Cannot save the city.")
	return Protocol.response(id, {})


func _poll_session(session: Session) -> void:
	var socket := session.socket
	socket.poll()
	match socket.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			if not session.challenge_sent:
				session.challenge_sent = true
				_send(session, Protocol.make_notification("session.challenge", {"challenge": session.proof.sha256_text()}))
			if not session.opened and Time.get_ticks_msec() - session.created_at > HANDSHAKE_TIMEOUT_MS:
				socket.close(1008, "Authentication timeout")
				return
			var budget := 20
			var deferred_budget := MAX_DEFERRED_PER_POLL
			while session.opened and not session.request_pending and not session.deferred_requests.is_empty() and deferred_budget > 0:
				_dispatch(session, session.deferred_requests.pop_front())
				budget -= 1
				deferred_budget -= 1
			for index in range(mini(socket.get_available_packet_count(), budget)):
				var packet := socket.get_packet()
				if _metrics.enabled:
					_metrics.received_bytes += packet.size()
					session.metrics_rx += packet.size()
					session.metrics_rx_messages += 1
				var oversized := packet.size() > Protocol.MAX_PACKET_BYTES
				var message := Protocol.decode(packet) if not oversized and socket.was_string_packet() else {}
				if not session.allow_request(message):
					socket.close(1008, "Rate limit")
					break
				if oversized:
					_send(session, Protocol.failure("", "packet_too_large", "Packet exceeds limit."))
					continue
				if session.opened:
					if session.request_pending or not session.deferred_requests.is_empty():
						# Authenticated movement must not wait behind disk or layout RPCs.
						# The observer still rejects unavailable, stale or relocating input.
						if Protocol.valid_request(message) and message.get("method") == "command.execute" and message.get("params") == {"text": "/ping"}:
							_dispatch_ping(session, message)
						elif not session.preparing_exploration and Session._valid_movement_request(message):
							_send(session, _exploration_input(session.account_id, message["id"], message["params"]))
						elif session.deferred_requests.size() >= 64:
							socket.close(1008, "Too many pending requests")
							break
						else:
							session.deferred_requests.append(message)
					else:
						_dispatch(session, message)
				else:
					_handle_join(session, message)
		WebSocketPeer.STATE_CONNECTING:
			if Time.get_ticks_msec() - session.created_at > HANDSHAKE_TIMEOUT_MS:
				_remove(session)
		WebSocketPeer.STATE_CLOSED:
			_remove(session)


func _dispatch_ping(session: Session, message: Dictionary) -> void:
	var response := await _router.dispatch(session.account_id, message)
	if _sessions.has(session):
		_send(session, response)


func _dispatch(session: Session, message: Dictionary) -> void:
	session.request_pending = true
	session.preparing_exploration = message.get("method") == "exploration.enter"
	var response := await _router.dispatch(session.account_id, message)
	session.preparing_exploration = false
	session.request_pending = false
	if _sessions.has(session):
		_send(session, response)


func _handle_join(session: Session, message: Dictionary) -> void:
	var id := Protocol.request_id(message)
	if not Protocol.valid_request(message) or message.get("method") != "session.join":
		_send(session, Protocol.failure(id, "authentication_required", "Join with a valid ticket first."))
		return
	var params: Dictionary = message["params"]
	var result: Dictionary
	if not _offline_secret.is_empty():
		# All other players are rejected, including a valid online account.
		if session.authenticating or _offline_claimed or params.size() != 1 or not Offline.matches(_offline_secret, session.proof.sha256_text(), params.get("offline_proof")):
			_send(session, Protocol.failure(id, "offline_mode", "This server is in offline mode and does not accept other players."))
			return
		_offline_claimed = true
		result = {"account_id": _local_owner, "name": Offline.NAME}
	else:
		var ticket: Variant = params.get("ticket")
		var direct: bool = params.get("direct", false) == true
		if session.authenticating or params.size() != (2 if direct else 1) or not ticket is String or ticket.length() != 43 or (not direct and _server_secret.is_empty()):
			_send(session, Protocol.failure(id, "invalid_ticket", "Invalid join request."))
			return
		session.authenticating = true
		if direct:
			result = await Accounts.post(self, "/direct-redeem", {"proof": session.proof, "ticket": ticket})
		else:
			result = await Accounts.post(self, "/redeem", {"server_id": _server_id, "ticket": ticket}, _server_secret)
		session.authenticating = false
		if not _sessions.has(session) or session.socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
			return
		if result.has("error") or not result.get("account_id") is String or not result.get("name") is String:
			_send(session, Protocol.failure(id, "invalid_ticket", "Ticket rejected or authority unavailable."))
			return
	if not _local_owner.is_empty():
		if _offline_secret.is_empty() and result["account_id"] != _local_auth_owner:
			_send(session, Protocol.failure(id, "access_denied", "This local game is private."))
			return
		# Private local worlds keep their original persistent player key when
		# switching between offline and verified online launch modes.
		result["account_id"] = _local_owner
	for other in _sessions:
		if other.opened and other.account_id == result["account_id"]:
			_send(session, Protocol.failure(id, "already_connected", "Account already connected."))
			return
	session.account_id = result["account_id"]
	session.name = result["name"]
	session.authenticating = true
	session.request_pending = true
	var result_code := await _worlds.join(session.account_id, session.name)
	session.authenticating = false
	session.request_pending = false
	if not _sessions.has(session) or session.socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		if result_code == OK:
			_worlds.leave(session.account_id)
		return
	if result_code != OK:
		_send(session, Protocol.failure(id, "storage_unavailable", "Cannot restore player state."))
		return
	session.opened = true
	_parties.connect_player(session.account_id, session.name, Time.get_ticks_msec(), _worlds.player(session.account_id).saved_active_mask if _exploration._squad_enabled else 1)
	_send(session, Protocol.response(id, {}))
	_send(session, Protocol.make_notification("session.welcome", {"name": session.name}))
	_send(session, _catalog_notification())
	_send_current_world(session)
	_broadcast_presence(_worlds.player(session.account_id).world_id)
	_broadcast(Protocol.make_notification("players.changed", {"players": Array(_player_names())}))
	_publish_parties()


func _remove(session: Session) -> void:
	_exploration.leave(session, _worlds)
	_sessions.erase(session)
	if session.opened:
		_parties.disconnect_player(session.account_id, Time.get_ticks_msec())
		_publish_parties()
		var previous := _worlds.leave(session.account_id)
		if not previous.is_empty():
			_broadcast_presence(previous)
		_broadcast(Protocol.make_notification("players.changed", {"players": Array(_player_names())}))


# Party methods are synchronous, so two final-slot accepts cannot interleave.
func _publish_parties() -> void:
	for session in _sessions:
		if session.opened:
			var view := _parties.view(session.account_id)
			if view != session.party_view:
				session.party_view = view
				_send(session, Protocol.make_notification("party.changed", view))


func _party_result(id: String, error: String) -> Dictionary:
	_publish_parties()
	return Protocol.response(id, {}) if error.is_empty() else Protocol.failure(id, error, "Party request rejected.")


func _party_invite(account_id: String, id: String, params: Dictionary) -> Dictionary:
	if params.size() != 1 or not params.get("handle") is String or params.handle.length() != 32:
		return Protocol.failure(id, "invalid_arguments", "Expected a player handle.")
	return _party_result(id, _parties.invite(account_id, params.handle, Time.get_ticks_msec()))


func _party_respond(account_id: String, id: String, params: Dictionary) -> Dictionary:
	if params.size() != 2 or not params.get("token") is String or params.token.length() != 32 or not params.get("accept") is bool:
		return Protocol.failure(id, "invalid_arguments", "Expected an invitation token and decision.")
	return _party_result(id, _parties.respond(account_id, params.token, params.accept, Time.get_ticks_msec(), _apply_party_trim))


# Validate all affected squads before removing any companions. The party
# registry then commits the merged membership and masks on this same stack.
func _apply_party_trim(changes: Dictionary) -> String:
	for account in changes:
		var session := _session_for(account)
		if session != null and not _exploration.can_trim_squad(session, int(changes[account])):
			return "squad_busy"
	for account in changes:
		var session := _session_for(account)
		if session != null:
			_exploration.trim_squad(session, int(changes[account]))
		_worlds.checkpoint_squad_selection(account, int(changes[account]))
	return ""


func _party_leave(account_id: String, id: String, params: Dictionary) -> Dictionary:
	if not params.is_empty():
		return Protocol.failure(id, "invalid_arguments", "Leave expects no parameters.")
	_parties.leave(account_id)
	return _party_result(id, "")


func _player_names() -> PackedStringArray:
	var names := PackedStringArray()
	for session in _sessions:
		if session.opened and session.socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
			names.append(session.name)
	return names


func _chat(account_id: String, id: String, params: Dictionary) -> Dictionary:
	if params.size() != 1 or not Protocol.valid_text(params.get("text")):
		return Protocol.failure(id, "invalid_arguments", "Expected a non-empty chat message (512 characters maximum).")
	var text: String = params["text"]
	if text.begins_with("/"):
		return Protocol.failure(id, "invalid_arguments", "Use command.execute for commands.")
	_broadcast(Protocol.make_notification("chat.message", {"sender": _worlds.player(account_id).display_name, "text": text}))
	return Protocol.response(id, {})


# Called only by authoritative movement into a registered trigger.
func _travel_portal(session: Session, link: Dictionary) -> void:
	var member := _worlds.player(session.account_id)
	if member == null:
		return
	var previous := member.world_id
	var destination: String = link["world_id"]
	if not _worlds.is_unlocked(destination):
		_send(session, Protocol.make_notification("portal.failed", {"world_id": previous, "code": "world_locked"}))
		return
	_portal_transfers += 1
	var preparation := await _exploration.prepare(_worlds.world(destination), _worlds, get_tree())
	if not preparation.is_empty() or _session_for(session.account_id) != session or _worlds.player(session.account_id) == null or _worlds.player(session.account_id).world_id != previous:
		_portal_transfers -= 1
		if not preparation.is_empty():
			push_warning(preparation)
			_send(session, Protocol.make_notification("portal.failed", {"world_id": previous, "code": "invalid_terrain"}))
		return
	var failure := await _worlds.travel(session.account_id, destination, link["position"])
	_portal_transfers -= 1
	if not failure.is_empty():
		_send(session, Protocol.make_notification("portal.failed", {"world_id": previous, "code": failure}))
		return
	_send_current_world(session)
	_broadcast_presence(previous)
	_broadcast_presence(destination)


func complete_grand_dungeon(world_id: String) -> Dictionary:
	var result := await _worlds.complete_grand_dungeon(world_id)
	if result.has("unlocked"):
		_broadcast(_catalog_notification())
	return result


func _catalog_notification() -> Dictionary:
	return Protocol.make_notification("world.catalog", {"worlds": _worlds.catalog()})


func _send_current_world(session: Session) -> void:
	var world_id := _worlds.player(session.account_id).world_id
	_send(session, Protocol.make_notification("world.changed", {"world_id": world_id}))


func _broadcast_presence(world_id: String) -> void:
	var message := Protocol.make_notification("world.presence", {
		"world_id": world_id, "players": _worlds.presence(world_id)})
	for session in _sessions:
		if session.opened and _worlds.player(session.account_id).world_id == world_id:
			_send(session, message)


func _send(session: Session, message: Dictionary) -> void:
	if session.socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
		var payload := JSON.stringify(message, "", false)
		if session.socket.send_text(payload) != OK:
			session.socket.close(1008, "Output buffer full")
		elif _metrics.enabled:
			var size := payload.to_utf8_buffer().size()
			_metrics.sent_bytes += size
			session.metrics_tx += size
			session.metrics_tx_messages += 1


func _broadcast(message: Dictionary) -> void:
	for session in _sessions:
		if session.opened:
			_send(session, message)
