extends SceneTree

const ChatView = preload("res://applications/client/chat_view.gd")
const Probe = preload("res://tests/world_probe.gd")
const Accounts = preload("res://tests/account_fixtures.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const ContentRoot = preload("res://shared/content_root.gd")
# Procedural world and reciprocal portal preparation is not a network RTT.
const PREPARATION_TIMEOUT_MS := 120000

var _chunks: Dictionary = {}
var _remote: Dictionary = {}
var _unloaded: Dictionary = {}
var _catalog: Dictionary


func _initialize() -> void:
	call_deferred("_run")


func _record(message: Dictionary) -> void:
	if message.get("type") != "notification":
		return
	var data: Dictionary = message["data"]
	match message.get("event"):
		"exploration.reset":
			_chunks.clear()
			_unloaded.clear()
		"exploration.chunk":
			var decoded := Chunk.decode(data["cells"], _catalog["references"].size())
			if decoded.size() != Chunk.BYTE_COUNT:
				_fail("chunk payload")
				return
			_chunks[Chunk.point(data["coordinate"])] = decoded
		"exploration.unload":
			var coordinate := Chunk.point(data["coordinate"])
			_chunks.erase(coordinate)
			_unloaded[coordinate] = true
		"exploration.players":
			_remote = data


func _run() -> void:
	_catalog = Chunk.catalog(ContentRoot.installed())
	if _catalog.has("error"):
		_fail("content catalog")
		return
	if DisplayServer.get_name() != "headless":
		root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
		root.size = Vector2i(1280, 800)
	var ticket := await Accounts.ticket(root, 0, "A")
	if ticket.is_empty():
		_fail("first authenticated ticket")
		return
	var view := ChatView.new()
	view.left.connect(func(reason: String) -> void: print("EXPLORATION_LEFT ", reason))
	view.configure("ws://127.0.0.1:8765", ticket)
	root.add_child(view)
	# Exercise late authentication while procedural layout jobs are queued.
	# Two simultaneous joins can otherwise both finish before any generation.
	if not await _wait(func() -> bool: return not view._identity.is_empty() and not view._exploration_id.is_empty(), "first welcome and exploration request"):
		return
	var join_started := Time.get_ticks_msec()
	var peer := Probe.new(root)
	peer.client.received.connect(_record)
	if not await peer.join(root, 1, "A"):
		_fail("second authenticated client")
		return
	if not await _wait(func() -> bool: return not peer.identity.is_empty(), "welcome during layout preparation"):
		print("EXPLORATION_WELCOME view=%s peer=%s peer_status=%s error=%s" % [
			not view._identity.is_empty(), not peer.identity.is_empty(), peer.status,
			peer.replies.get("1", {}).get("error", {}).get("code", "")])
		return
	print("JOIN_DURING_LAYOUT_MS ", Time.get_ticks_msec() - join_started)
	var bad := peer.request("exploration.enter", {"revision": "0".repeat(64)})
	if not await _wait(func() -> bool: return peer.answered(bad, "content_mismatch"), "reject incompatible assets"):
		return
	var preparation_started := Time.get_ticks_msec()
	var start := peer.request("exploration.enter", {"revision": _catalog["revision"]})
	var ping := peer.request("command.execute", {"text": "/ping"})
	if not await _wait(func() -> bool: return peer.answered(ping, ""), "ping during exploration preparation"):
		return
	if not await _wait(func() -> bool: return peer.replies.has(start), "start exploration", PREPARATION_TIMEOUT_MS):
		return
	print("EXPLORATION_PREPARATION_A_MS ", Time.get_ticks_msec() - preparation_started)
	if not peer.answered(start, ""):
		_fail("start exploration: %s" % str(peer.replies[start]))
		return
	if not await _wait(func() -> bool: return _remote.get("ready", false) and view._exploration._ready_to_move and _chunks.size() >= 20 and view._exploration._chunks.size() >= 20 and view._exploration._avatars.has(_remote.get("entity_id", "")), "terrain and two visible players", 30000):
		return
	var common := 0
	var nonempty := false
	for coordinate in _chunks:
		if view._exploration._chunks.has(coordinate):
			common += 1
			if view._exploration._chunk_bytes[coordinate] != _chunks[coordinate]:
				_fail("different chunk bytes for overlapping observers")
				return
			for i in range(0, Chunk.BYTE_COUNT, 2):
				if _chunks[coordinate].decode_u16(i) != 0:
					nonempty = true
					break
	if common < 10 or not nonempty:
		_fail("common streamed terrain")
		return
	if not await _wait(func() -> bool: return _remote.get("players", []).any(func(entity: Dictionary) -> bool: return entity.get("model") == "hero"), "reciprocal entity visibility"):
		return
	var entity_id: String = _remote.get("entity_id", "")
	var other_hero: Dictionary = {}
	for entity in _remote["players"]:
		if entity.get("model") == "hero":
			other_hero = entity
			break
	if entity_id.is_empty() or _remote["players"].is_empty() or other_hero.get("entity_id", "") in ["", entity_id]:
		_fail("distinct server-generated entity identities")
		return
	if not await _wait(func() -> bool: return _matching_fixtures(view._exploration), "same NPC and monster on both authenticated clients", 30000):
		return
	var initial := _vec(_remote["position"])
	var invalid := peer.request("exploration.input", {"x": 2, "z": 0, "jump": false})
	if not await _wait(func() -> bool: return peer.answered(invalid, "invalid_arguments"), "reject oversized input"):
		return
	var spoof := peer.request("exploration.input", {"x": 0, "z": 0, "jump": false, "position": [999, 999, 999]})
	if not await _wait(func() -> bool: return peer.answered(spoof, "invalid_arguments"), "reject position injection"):
		return
	var control_spoof := peer.request("exploration.input", {"x": 0, "z": 0, "jump": false, "entity_id": other_hero["entity_id"]})
	if not await _wait(func() -> bool: return peer.answered(control_spoof, "invalid_arguments"), "reject foreign entity control"):
		return
	var isolated := Probe.new(root)
	if not await isolated.join(root, 2, "B"):
		_fail("isolated server join")
		return
	if not await _wait(func() -> bool: return not isolated.identity.is_empty(), "isolated welcome"):
		return
	preparation_started = Time.get_ticks_msec()
	var other_start := isolated.request("exploration.enter", {"revision": _catalog["revision"]})
	var isolated_ping := isolated.request("command.execute", {"text": "/ping"})
	if not await _wait(func() -> bool: return isolated.answered(isolated_ping, ""), "isolated ping during preparation"):
		return
	if not await _wait(func() -> bool: return isolated.replies.has(other_start), "isolated exploration", PREPARATION_TIMEOUT_MS):
		return
	print("EXPLORATION_PREPARATION_B_MS ", Time.get_ticks_msec() - preparation_started)
	if not isolated.answered(other_start, ""):
		_fail("isolated exploration: %s" % str(isolated.replies[other_start]))
		return
	if not await _wait(func() -> bool: return view._exploration._avatars.has(_remote.get("entity_id", "")), "visible peer"):
		return
	if view._exploration._avatars.values().any(func(node: Node3D) -> bool: return node.get_children().any(func(child: Node) -> bool: return child is Label3D and child.text == isolated.identity)):
		_fail("cross-server visibility")
		return
	# Require real native animated models, not the diagnostic capsule fallback.
	var remote_view: Node3D = view._exploration._avatars[entity_id]
	var remote_creature: Node3D = remote_view.get_node_or_null("Creature")
	var local_view: Node3D = view._exploration._avatars[view._exploration._local_entity_id]
	if remote_creature == null or local_view.get_node_or_null("Creature") == null:
		_fail("native creature views on authenticated clients")
		return
	var counts := view._exploration.triangle_counts()
	if counts.x <= 0 or counts.y <= 0:
		_fail("loaded terrain triangle counts")
		return
	print("IN_GAME_TRIANGLES visual=%d collision=%d chunks=%d" % [counts.x, counts.y, view._exploration._chunks.size()])
	if DisplayServer.get_name() != "headless":
		if not await _capture("exploration-two-players"):
			return
	var key := InputEventKey.new()
	key.keycode = KEY_F7
	key.pressed = true
	view._exploration._unhandled_key_input(key)
	if view._exploration._camera.cull_mask != 2 or not view._exploration._colliders_only:
		_fail("F7 collider-only mode")
		return
	# Diagnostic meshes are generated on demand within the frame budget.
	if not await _wait(func() -> bool: return view._exploration._debug_chunks.is_empty(), "debug mesh queue"):
		return
	var found := false
	for node in view._exploration._chunks.values():
		var collider := node.get_node_or_null("ColliderMesh") as MeshInstance3D
		if collider != null:
			found = true
			if collider.layers != 2 or collider.mesh.get_faces() != node.get_node("Collider").get_child(0).shape.get_faces():
				_fail("debug geometry differs from collision geometry")
				return
	if not found:
		_fail("no rendered colliders")
		return
	if DisplayServer.get_name() != "headless":
		if not await _capture("exploration-colliders-only"):
			return
	view._exploration._unhandled_key_input(key)
	if view._exploration._camera.cull_mask != 1:
		_fail("F7 normal rendering")
		return
	for node in view._exploration._chunks.values():
		if node.has_node("ColliderMesh"):
			_fail("debug mesh retained in normal mode")
			return
	key.keycode = KEY_F5
	view._exploration._unhandled_key_input(key)
	if not view._exploration._first_person or view._exploration._avatars[view._exploration._local_entity_id].visible:
		_fail("first-person camera")
		return
	if DisplayServer.get_name() != "headless":
		if not await _capture("exploration-first-person"):
			return
	view._exploration._unhandled_key_input(key)
	# Drive the actual request path. Keep the second player near enough to
	# remain visible while proving authoritative displacement and jump.
	var moved := false
	var capture_index := 0
	var animated := false
	for direction in [Vector2(-1, 0), Vector2(0, -1), Vector2(1, 0), Vector2(0, 1)]:
		for i in range(12):
			peer.request("exploration.input", {"x": direction.x, "z": direction.y, "jump": i == 0})
			await create_timer(0.11).timeout
			animated = animated or remote_creature.player.current_animation in ["Walk", "Run", "Jump", "Fall", "Land"]
			if DisplayServer.get_name() != "headless":
				await RenderingServer.frame_post_draw
				var frame := root.get_texture().get_image()
				if frame == null or frame.save_png("res://build/evidence/creature-motion-%03d.png" % capture_index) != OK:
					_fail("Capture animated player frame")
					return
				capture_index += 1
		var current := _vec(_remote["position"])
		if Vector2(current.x - initial.x, current.z - initial.z).length() > 0.75:
			moved = true
			break
	if not moved or not animated:
		_fail("server-authoritative movement and remote native animation")
		return
	peer.request("exploration.input", {"x": 0, "z": 0, "jump": false})
	if not await _wait(func() -> bool:
		return view._exploration._targets.has(_remote.get("entity_id", "")) and view._exploration._targets[_remote["entity_id"]].distance_to(_vec(_remote["position"])) < 0.3 and view._exploration._avatars.has(_remote.get("entity_id", "")) and view._exploration._avatars[_remote["entity_id"]].position.distance_to(_vec(_remote["position"])) < 0.3,
		"replicated movement"):
		return
	if DisplayServer.get_name() != "headless":
		if not await _capture("exploration-movement"):
			return
	if _remote.get("entity_id") != entity_id:
		_fail("entity identity changed during ordinary movement")
		return
	peer.client.disconnect_from_server()
	if not await _wait(func() -> bool: return not view._exploration._avatars.has(_remote.get("entity_id", "")), "remote despawn"):
		return
	_remote.clear()
	var reconnect := Probe.new(root)
	reconnect.client.received.connect(_record)
	if not await reconnect.join(root, 1, "A") or not await _wait(func() -> bool: return not reconnect.identity.is_empty(), "reconnect welcome"):
		_fail("reconnect authentication")
		return
	var resume := reconnect.request("exploration.enter", {"revision": _catalog["revision"]})
	if not await _wait(func() -> bool: return reconnect.answered(resume, "") and _remote.get("ready", false), "reconnected entity ready", PREPARATION_TIMEOUT_MS):
		return
	if _remote.get("entity_id", "") in ["", entity_id]:
		_fail("reconnect reused runtime lifetime")
		return
	reconnect.client.disconnect_from_server()
	print("EXPLORATION_TEST_PASSED")
	quit()


func _matching_fixtures(view: Control) -> bool:
	var found: Dictionary = {}
	for entity: Dictionary in _remote.get("players", []):
		var model_id: String = entity.get("model", "")
		if model_id not in ["npc", "monster"]:
			continue
		var id: String = entity["entity_id"]
		if found.has(model_id) or not view._avatars.has(id) or not view._targets.has(id):
			return false
		if view._targets[id].distance_to(_vec(entity["position"])) > 0.001:
			return false
		found[model_id] = id
	return found.size() == 2


func _vec(value: Array) -> Vector3:
	return Vector3(value[0], value[1], value[2])


func _wait(condition: Callable, label: String, timeout: int = 10000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not condition.call():
		_fail(label)
		return false
	return true


func _capture(name: String) -> bool:
	await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw
	await create_timer(0.35).timeout
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png("res://build/evidence/" + name + ".png") != OK:
		_fail("capture " + name)
		return false
	return true


func _fail(label: String) -> void:
	push_error("Exploration test: " + label)
	quit(1)
