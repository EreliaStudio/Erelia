extends SceneTree

const Connection = preload("res://applications/client/connection.gd")
const Fixtures = preload("res://tests/account_fixtures.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Movement = preload("res://shared/movement_input.gd")


class DrivenView extends "res://applications/client/exploration_view.gd":
	var test_direction := Vector2.ZERO

	func _movement_direction() -> Vector2:
		return test_direction


var view := DrivenView.new()
var clients: Array[Connection] = []
var peers: Array[Dictionary] = []
var failure := ""
var stopping := false
var identity := ""
var ping_id := ""
var ping_at := 0
var ping_ms := -1.0


func _initialize() -> void:
	call_deferred("_run")


func _record(message: Dictionary, index: int) -> void:
	var peer := peers[index]
	if message.get("type") == "response":
		if message.get("id") == ping_id and index == 0:
			ping_ms = float(Time.get_ticks_usec() - ping_at) / 1000.0
		if not message.get("ok", false):
			failure = str(message.get("error"))
		return
	var data: Dictionary = message["data"]
	var event: String = message["event"]
	match event:
		"session.welcome":
			peer["joined"] = true
			if index == 0:
				identity = data["name"]
		"world.changed":
			if index == 0:
				view.change_world(data["world_id"])
		"exploration.players":
			peer["ready"] = data["ready"]
			peer["position"] = Vector3(data["position"][0], data["position"][1], data["position"][2])
		"exploration.reset":
			peer["ready"] = false
			peer["chunks"].clear()
		"exploration.chunk":
			peer["chunks"][Chunk.point(data["coordinate"])] = true
		"exploration.unload":
			peer["chunks"].erase(Chunk.point(data["coordinate"]))
		"exploration.error":
			failure = str(data)
	if index == 0:
		view.apply_event(event, data)


func _wait(condition: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not condition.call() and failure.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	return failure.is_empty() and condition.call()


func _ready_roster() -> bool:
	for peer in peers:
		if not peer["ready"] or peer["chunks"].size() < 12:
			return false
	return view._ready_to_move and view._region_known(view._position)


func _run() -> void:
	var count := int(OS.get_environment("TEST_PERF_PLAYERS"))
	var duration := int(OS.get_environment("TEST_PERF_SECONDS"))
	var endpoint := "ws://127.0.0.1:" + OS.get_environment("TEST_LATENCY_PORT")
	root.size = Vector2i(1280, 720)
	root.add_child(view)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for i in range(count):
		var client := Connection.new()
		clients.append(client)
		peers.append({"joined": false, "ready": false, "chunks": {}, "position": Vector3.ZERO})
		root.add_child(client)
		client.received.connect(_record.bind(i))
		client.status_changed.connect(func(status: String) -> void:
			if not stopping and status == "Disconnected":
				failure = "unexpected disconnect")
		if i == 0:
			view.configure(client)
		if not await Fixtures.join(root, client, i, "A", endpoint):
			_fail("join")
			return
	var catalog := Chunk.catalog("res://content")
	if not await _wait(func() -> bool:
		for peer in peers:
			if not peer["joined"]:
				return false
		return true, 15000):
		_fail("authenticate")
		return
	view.enter(identity)
	for i in range(1, count):
		clients[i].send_request("exploration.enter", {"revision": catalog["revision"]})
	if not await _wait(_ready_roster, 150000):
		_fail("streamed and ready")
		return
	# Let the camera and interpolation buffer receive initial samples.
	await create_timer(0.5).timeout
	print("LOAD_PHASE_START")
	var origin := view._position
	var direction := Vector2.ZERO
	for candidate in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		if view._prediction.motion.cast(origin, Vector3(candidate.x, 0, candidate.y) * 0.4) == null:
			direction = candidate
			break
	if direction == Vector2.ZERO:
		_fail("no clear initial input direction")
		return
	var start := Time.get_ticks_usec()
	var first_motion_ms := -1.0
	var first_ack_ms := -1.0
	var remote_max_step := 0.0
	var remote_frames := 0
	var previous_remote: Dictionary = {}
	var step_changes: Array[float] = []
	var previous_step: Dictionary = {}
	var next_input := 0
	ping_at = start
	ping_id = clients[0].send_request("command.execute", {"text": "/ping"})
	while Time.get_ticks_usec() - start < duration * 1000000 and failure.is_empty():
		var elapsed := Time.get_ticks_usec() - start
		# Alternate direction on a known local patch so the test does not
		# deliberately traverse a progression portal.
		view.test_direction = direction if int(elapsed / 600000) % 2 == 0 else -direction
		if elapsed >= next_input:
			next_input = elapsed + 100000
			for i in range(1, count):
				var peer_direction := Vector2.from_angle(float(i) * TAU / float(count))
				if int(elapsed / 500000) % 2 != 0:
					peer_direction = -peer_direction
				clients[i].send_request("exploration.input", {"x": peer_direction.x, "z": peer_direction.y, "jump": false})
		await process_frame
		if first_motion_ms < 0 and view._position.distance_to(origin) > 0.01:
			first_motion_ms = float(Time.get_ticks_usec() - start) / 1000.0
		if first_ack_ms < 0 and view._prediction.acknowledged > 0:
			first_ack_ms = float(Time.get_ticks_usec() - start) / 1000.0
		for name_key in view._remote_motion:
			if not view._avatars.has(name_key):
				continue
			var at: Vector3 = view._avatars[name_key].position
			if previous_remote.has(name_key):
				var step := at.distance_to(previous_remote[name_key])
				remote_max_step = maxf(remote_max_step, step)
				if previous_step.has(name_key):
					if step_changes.size() >= 4096:
						step_changes.pop_front()
					step_changes.append(absf(step - float(previous_step[name_key])))
				previous_step[name_key] = step
				remote_frames += 1
			previous_remote[name_key] = at
	view.test_direction = Vector2.ZERO
	for i in range(1, count):
		clients[i].send_request("exploration.input", {"x": 0.0, "z": 0.0, "jump": false})
	await create_timer(1.0).timeout
	var authoritative: Vector3 = peers[0]["position"]
	var divergence := view._position.distance_to(authoritative)
	var prediction := view._prediction
	step_changes.sort()
	var step_jitter := step_changes[clampi(ceili(float(step_changes.size()) * 0.95) - 1, 0, step_changes.size() - 1)] if not step_changes.is_empty() else 0.0
	print("PREDICTION_NETWORK_RESULT ", JSON.stringify({"players": count,
		"input_to_prediction_ms": first_motion_ms, "input_to_ack_ms": first_ack_ms, "ping_ms": ping_ms,
		"max_correction": prediction.max_correction, "corrections": prediction.corrections,
		"peak_pending": prediction.peak_pending, "remote_frames": remote_frames, "remote_max_frame_step": remote_max_step,
		"remote_frame_step_change_p95": step_jitter, "settled_divergence": divergence, "duration_seconds": duration}))
	if not failure.is_empty() or first_motion_ms < 0 or first_ack_ms < 0 or first_motion_ms >= first_ack_ms or ping_ms < 0 or divergence > 0.25 or prediction.peak_pending > Movement.MAX_PENDING:
		_fail("prediction response, acknowledgement or convergence")
		return
	if count > 1 and remote_frames == 0:
		_fail("no interpolated remote player")
		return
	stopping = true
	for client in clients:
		client.disconnect_from_server()
	await create_timer(0.4).timeout
	print("PERFORMANCE_LOAD_PASSED")
	quit()


func _fail(label: String) -> void:
	push_error("Prediction network: " + label + " " + failure)
	quit(1)
