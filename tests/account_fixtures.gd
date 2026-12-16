extends RefCounted

const Accounts = preload("res://shared/account_api.gd")
const Connection = preload("res://applications/client/connection.gd")


static func ticket(parent: Node, index: int, server: String) -> String:
	var result := await Accounts.post(parent, "/ticket", {"server_id": OS.get_environment("TEST_SERVER_" + server)}, OS.get_environment("TEST_SESSION_" + str(index)))
	return str(result.get("ticket", ""))


static func join(parent: Node, client: Connection, index: int, server: String, endpoint: String = "") -> bool:
	var value := await ticket(parent, index, server)
	if value.is_empty():
		return false
	var address := endpoint if not endpoint.is_empty() else ("ws://127.0.0.1:8765" if server == "A" else "ws://127.0.0.1:8766")
	if client.connect_to_server(address) != OK:
		return false
	var deadline := Time.get_ticks_msec() + 5000
	while client.socket.get_ready_state() != WebSocketPeer.STATE_OPEN and Time.get_ticks_msec() < deadline:
		await parent.get_tree().process_frame
	# Allow Connection to publish its connected state.
	await parent.get_tree().process_frame
	return not client.send_request("session.join", {"ticket": value}).is_empty()
