extends SceneTree

const Connection = preload("res://applications/client/connection.gd")
const Fixtures = preload("res://tests/account_fixtures.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Movement = preload("res://shared/movement_input.gd")
const MAX_SAMPLE_COUNT := 4096
const MIN_ACTIVE_TRAVEL := 1.0
const MIN_DISPLACEMENT := 0.35
const MAX_SETTLED_DIVERGENCE := 0.25
const MAX_REMOTE_STEP := 0.55
const MAX_REMOTE_STEP_CHANGE_P95 := 0.15


class DrivenView extends "res://applications/client/exploration_view.gd":
	var test_direction := Vector2.ZERO
	var test_jump := false

	func _movement_jump() -> bool:
		var value := test_jump
		test_jump = false
		return value

	func _movement_direction() -> Vector2:
		return test_direction


var views: Array[DrivenView] = []
var clients: Array[Connection] = []
var peers: Array[Dictionary] = []
var failure := ""
var stopping := false
var rtt_samples: Array[float] = []
var rtt_timeouts := 0
var _write_indices: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _record(message: Dictionary, index: int) -> void:
	var peer := peers[index]
	var view := views[index]
	if message.get("type") == "response":
		if message.get("id") == peer["ping_id"]:
			_sample(rtt_samples, float(Time.get_ticks_usec() - int(peer["ping_at"])) / 1000.0)
			peer["ping_id"] = ""
		if not message.get("ok", false):
			failure = "peer %d: %s" % [index, str(message.get("error"))]
		return
	var data: Dictionary = message["data"]
	var event: String = message["event"]
	match event:
		"session.welcome":
			peer["joined"] = true
			peer["identity"] = data["name"]
		"world.changed":
			view.change_world(data["world_id"])
		"exploration.players":
			var previous_ready: bool = peer["ready"]
			peer["ready"] = data["ready"]
			var position := Vector3(data["position"][0], data["position"][1], data["position"][2])
			if peer["measuring"] and previous_ready and peer["ready"] and peer["epoch"] == data["epoch"]:
				if Chunk.coordinate(position) != Chunk.coordinate(peer["position"]):
					peer["chunk_crossings"] += 1
				if position.y > float(peer["last_height"]) + 0.03:
					peer["upward_samples"] += 1
				peer["travel"] += position.distance_to(peer["position"])
				peer["displacement"] = maxf(peer["displacement"], position.distance_to(peer["origin"]))
				peer["snapshots"] += 1
			peer["epoch"] = data["epoch"]
			peer["last_height"] = position.y
			peer["position"] = position
		"exploration.reset":
			peer["ready"] = false
			peer["chunks"].clear()
			var center := Chunk.coordinate(Vector3(data["position"][0], data["position"][1], data["position"][2]))
			var radius := Chunk.point(data["radius"])
			var limit := Chunk.coordinate(Vector3(Chunk.point(data["size"]) - Vector3i.ONE))
			var low := (center - radius).clamp(Vector3i.ZERO, limit)
			var high := (center + radius).clamp(Vector3i.ZERO, limit)
			var dimensions := high - low + Vector3i.ONE
			peer["expected_chunks"] = dimensions.x * dimensions.y * dimensions.z
		"exploration.chunk":
			peer["chunks"][Chunk.point(data["coordinate"])] = true
		"exploration.unload":
			peer["chunks"].erase(Chunk.point(data["coordinate"]))
		"exploration.error":
			failure = str(data)
	view.apply_event(event, data)


func _wait(condition: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not condition.call() and failure.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	return failure.is_empty() and condition.call()


func _peer_ready(i: int) -> bool:
	var peer := peers[i]
	var view := views[i]
	if OS.get_environment("TEST_PERF_SQUADS") == "1" and view._squad_slots.size() != 3:
		return false
	return peer["ready"] and peer["chunks"].size() >= peer["expected_chunks"] and view._dirty_chunks.is_empty() and view._ready_to_move and view._region_known(view._position)


func _ready_roster() -> bool:
	for i in range(peers.size()):
		if not _peer_ready(i):
			return false
	return true


# Long runs retain a bounded rolling sample without front-removal copies.
func _sample(samples: Array[float], value: float, key: String = "rtt") -> void:
	if samples.size() < MAX_SAMPLE_COUNT:
		samples.append(value)
	else:
		var cursor := int(_write_indices.get(key, 0))
		samples[cursor] = value
		_write_indices[key] = (cursor + 1) % MAX_SAMPLE_COUNT


func _reconnect(index: int, endpoint: String) -> void:
	var peer := peers[index]
	var view := views[index]
	var client := clients[index]
	peer["reconnecting"] = true
	peer["measuring"] = false
	view.test_direction = Vector2.ZERO
	view.change_world("")
	peer["joined"] = false
	peer["ready"] = false
	peer["ping_id"] = ""
	client.disconnect_from_server()
	if not await _wait(func() -> bool: return not client._active, 5000):
		failure = "peer %d disconnect did not finish" % index
		return
	await create_timer(0.25).timeout
	if not await Fixtures.join(root, client, index, "A", endpoint) or not await _wait(func() -> bool: return peer["joined"], 15000):
		failure = "peer %d reconnect authentication failed" % index
		return
	view.enter(peer["identity"])
	if not await _wait(func() -> bool: return _peer_ready(index), 45000):
		failure = "peer %d reconnect streaming failed" % index
		return
	peer["reconnects"] += 1
	peer["measuring"] = true
	peer["reconnecting"] = false
	peer["travel_at_reconnect"] = peer["travel"]


func _percentile(samples: Array[float], fraction: float) -> float:
	if samples.is_empty():
		return -1.0
	samples.sort()
	return samples[clampi(ceili(float(samples.size()) * fraction) - 1, 0, samples.size() - 1)]


func _run() -> void:
	var count := int(OS.get_environment("TEST_PERF_PLAYERS"))
	var duration := int(OS.get_environment("TEST_PERF_SECONDS"))
	var lifecycle := OS.get_environment("TEST_PERF_LIFECYCLE") == "1"
	var port := OS.get_environment("TEST_LATENCY_PORT")
	var endpoint := "ws://127.0.0.1:" + (port if not port.is_empty() else "8765")
	root.size = Vector2i(1280, 720)
	for i in range(count):
		var view := DrivenView.new()
		var client := Connection.new()
		views.append(view)
		clients.append(client)
		peers.append({"joined": false, "identity": "", "ready": false, "chunks": {}, "expected_chunks": 0, "position": Vector3.ZERO,
			"origin": Vector3.ZERO, "measuring": false, "travel": 0.0, "displacement": 0.0, "snapshots": 0,
			"first_motion_ms": -1.0, "first_ack_ms": -1.0, "ping_id": "", "ping_at": 0,
			"epoch": "", "chunk_crossings": 0, "upward_samples": 0, "last_height": 0.0,
			"reconnecting": false, "reconnects": 0, "travel_at_reconnect": 0.0})
		root.add_child(view)
		view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		if i != 0:
			# Every client uses the real view, independent collision space,
			# chunk publication and prediction; only the primary view renders.
			view.hide()
			view._viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		root.add_child(client)
		client.received.connect(_record.bind(i))
		client.status_changed.connect(func(status: String) -> void:
			if not stopping and status == "Disconnected" and not peers[i]["reconnecting"]:
				failure = "unexpected disconnect of peer %d" % i)
		view.configure(client)
		if not await Fixtures.join(root, client, i, "A", endpoint):
			_fail("join")
			return
	if not await _wait(func() -> bool:
		for peer in peers:
			if not peer["joined"]:
				return false
		return true, 15000):
		_fail("authenticate")
		return
	var ready_started := Time.get_ticks_msec()
	for i in range(count):
		views[i].enter(peers[i]["identity"])
	if not await _wait(_ready_roster, 150000):
		_fail("streamed and ready on every client")
		return
	await create_timer(0.5).timeout
	if not await _wait(_ready_roster, 15000):
		_fail("stable local collision before response measurement")
		return
	var directions: Array[Vector2] = []
	var dispersed := OS.get_environment("TEST_PERF_DISPERSED") == "1"
	if dispersed:
		for i in range(count):
			for j in range(i):
				if views[i]._position.distance_to(views[j]._position) < Chunk.SIDE * 2:
					_fail("dispersed players did not restore separated positions")
					return
	for i in range(count):
		var view := views[i]
		var origin := view._position
		var direction := Vector2.ZERO
		# Check both directions of the alternating path; do not make a
		# generated-world test succeed by pushing against a wall indefinitely.
		for n in range(8):
			var candidate := Vector2.from_angle(float(n + i) * TAU / 8.0)
			var offset := Vector3(candidate.x, 0, candidate.y) * 0.4
			if view._prediction.motion.cast(origin, offset) == null and view._prediction.motion.cast(origin, -offset) == null:
				direction = candidate
				break
		if direction == Vector2.ZERO:
			_fail("no clear initial input direction for peer %d" % i)
			return
		directions.append(direction)
		peers[i]["origin"] = origin
		peers[i]["measuring"] = true
	print("LOAD_READY_MS ", Time.get_ticks_msec() - ready_started)
	var primary := views[0]
	var triangles := primary.triangle_counts()
	var surfaces := 0
	var vertices := 0
	for node: Node3D in primary._chunks.values():
		var instance := node.get_node_or_null("VisualMesh") as MeshInstance3D
		if instance == null:
			continue
		var mesh := instance.mesh as ArrayMesh
		surfaces += mesh.get_surface_count()
		for surface in range(mesh.get_surface_count()):
			vertices += mesh.surface_get_array_len(surface)
	var scene := {"chunks": primary._chunk_bytes.size(), "surfaces": surfaces, "vertices": vertices,
		"visual_triangles": triangles.x, "collision_triangles": triangles.y}
	if DisplayServer.get_name() != "headless":
		var viewport := primary._viewport
		scene["draw_calls"] = viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
		scene["primitives"] = viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME)
		scene["adapter"] = RenderingServer.get_video_adapter_name()
		scene["viewport"] = str(viewport.size)
	print("LOAD_SCENE ", JSON.stringify(scene))
	print("LOAD_PHASE_START")
	var start := Time.get_ticks_usec()
	var remote_max_step := 0.0
	var remote_frames := 0
	var remote_moving_frames := 0
	var previous_remote: Dictionary = {}
	var previous_step: Dictionary = {}
	var step_changes: Array[float] = []
	var frame_ms: Array[float] = []
	var last_frame := start
	var next_probe := start
	var next_jump := start + 3000000
	var next_reconnect := start + 10000000
	var reconnect_index := 0
	var next_activity_check := start + 30000000
	var last_travel: Dictionary = {}
	while Time.get_ticks_usec() - start < duration * 1000000 and failure.is_empty():
		var now := Time.get_ticks_usec()
		var elapsed := now - start
		if now >= next_probe:
			next_probe = now + 1000000
			for i in range(count):
				if peers[i]["reconnecting"]:
					continue
				if not peers[i]["ping_id"].is_empty():
					rtt_timeouts += 1
				peers[i]["ping_at"] = now
				peers[i]["ping_id"] = clients[i].send_request("command.execute", {"text": "/ping"})
		if lifecycle and now >= next_reconnect and elapsed < (duration - 8) * 1000000:
			var busy := false
			for peer in peers:
				busy = busy or peer["reconnecting"]
			if not busy:
				_reconnect(reconnect_index % count, endpoint)
				reconnect_index += 1
				next_reconnect = now + 20000000
		if lifecycle and now >= next_jump:
			next_jump = now + 4000000
			for i in range(count):
				if not peers[i]["reconnecting"]:
					views[i].test_jump = true
		if lifecycle and now >= next_activity_check:
			next_activity_check = now + 30000000
			for i in range(count):
				if not peers[i]["reconnecting"] and float(peers[i]["travel"]) - float(last_travel.get(i, 0.0)) < MIN_ACTIVE_TRAVEL:
					failure = "peer %d stopped moving during endurance" % i
				last_travel[i] = peers[i]["travel"]
		for i in range(count):
			if peers[i]["reconnecting"]:
				continue
			var interval := 5000000 if lifecycle else 600000
			views[i].test_direction = directions[i] if int(elapsed / interval) % 2 == 0 else -directions[i]
		await process_frame
		now = Time.get_ticks_usec()
		_sample(frame_ms, float(now - last_frame) / 1000.0, "frame")
		last_frame = now
		var active_pairs: Dictionary = {}
		for i in range(count):
			var view := views[i]
			var peer := peers[i]
			if peer["reconnecting"]:
				continue
			if peer["first_motion_ms"] < 0 and view._position.distance_to(peer["origin"]) > 0.01:
				peer["first_motion_ms"] = float(now - start) / 1000.0
			if peer["first_ack_ms"] < 0 and view._prediction.acknowledged > 0:
				peer["first_ack_ms"] = float(now - start) / 1000.0
			# Measure actual displayed positions for every relevant remote pair.
			for name_key in view._remote_motion:
				if not view._avatars.has(name_key):
					continue
				var pair := "%d:%s:%s" % [i, name_key, view._remote_motion[name_key].epoch]
				active_pairs[pair] = true
				var at: Vector3 = view._avatars[name_key].position
				if previous_remote.has(pair):
					var step := at.distance_to(previous_remote[pair])
					remote_max_step = maxf(remote_max_step, step)
					if previous_step.has(pair):
						_sample(step_changes, absf(step - float(previous_step[pair])), "remote")
					previous_step[pair] = step
					remote_frames += 1
					remote_moving_frames += int(step > 0.001)
				previous_remote[pair] = at
		for pair in previous_remote.keys():
			if not active_pairs.has(pair):
				previous_remote.erase(pair)
				previous_step.erase(pair)
	for view in views:
		view.test_direction = Vector2.ZERO
	await create_timer(1.0).timeout
	var player_results: Array[Dictionary] = []
	var moved := 0
	for i in range(count):
		var peer := peers[i]
		var view := views[i]
		var prediction := view._prediction
		var divergence := view._position.distance_to(peer["position"])
		var active: bool = peer["travel"] >= MIN_ACTIVE_TRAVEL and peer["displacement"] >= MIN_DISPLACEMENT and peer["snapshots"] >= 3
		moved += int(active)
		player_results.append({"peer": i, "travel": peer["travel"], "displacement": peer["displacement"],
			"snapshots": peer["snapshots"], "input_to_prediction_ms": peer["first_motion_ms"], "input_to_ack_ms": peer["first_ack_ms"],
			"max_correction": prediction.max_correction, "corrections": prediction.corrections, "peak_pending": prediction.peak_pending,
			"replayed": prediction.get("replayed"), "reused": prediction.get("reused"),
			"ack": prediction.acknowledged, "sequence": prediction.sequence, "settled_divergence": divergence,
			"chunk_crossings": peer["chunk_crossings"], "upward_samples": peer["upward_samples"], "reconnects": peer["reconnects"]})
		if peer["reconnecting"] or (peer["reconnects"] > 0 and peer["travel"] - peer["travel_at_reconnect"] < MIN_ACTIVE_TRAVEL) or not active or peer["first_motion_ms"] < 0 or peer["first_ack_ms"] < 0 or peer["first_motion_ms"] >= peer["first_ack_ms"] or divergence > MAX_SETTLED_DIVERGENCE or not prediction.pending.is_empty() or prediction.peak_pending > Movement.MAX_PENDING:
			failure = "peer %d did not move, acknowledge, predict or converge" % i
	if lifecycle and reconnect_index == 0:
		failure = "lifecycle run did not reconnect any player"
	var step_jitter := _percentile(step_changes, 0.95)
	print("PREDICTION_NETWORK_RESULT ", JSON.stringify({"players": count, "moved": moved, "player_results": player_results,
		"rtt_p95_ms": _percentile(rtt_samples, 0.95), "rtt_samples": rtt_samples.size(), "rtt_probe_timeouts": rtt_timeouts,
		"remote_frames": remote_frames, "remote_moving_frames": remote_moving_frames, "remote_max_frame_step": remote_max_step, "lifecycle": lifecycle, "reconnects_started": reconnect_index,
		"remote_frame_step_change_p95": step_jitter, "frame_p50_ms": _percentile(frame_ms, 0.5), "frame_p95_ms": _percentile(frame_ms, 0.95),
		"frame_p99_ms": _percentile(frame_ms, 0.99), "frame_max_ms": frame_ms.max(),
		"duration_seconds": duration}))
	if not failure.is_empty() or moved != count or rtt_samples.is_empty() or rtt_timeouts > 0:
		_fail("all players must actively predict and converge")
		return
	if count > 1 and not dispersed and (remote_moving_frames == 0 or step_jitter < 0 or step_jitter > MAX_REMOTE_STEP_CHANGE_P95 or remote_max_step > MAX_REMOTE_STEP):
		_fail("remote interpolation motion or step variance threshold")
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
