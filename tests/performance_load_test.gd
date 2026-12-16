extends SceneTree

const Connection = preload("res://applications/client/connection.gd")
const Fixtures = preload("res://tests/account_fixtures.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")

var clients: Array[Connection] = []
var peers: Array[Dictionary] = []
var failure := ""
var count := 0
var stopping := false
var rtt_samples: Array[float] = []
var rtt_timeouts := 0


func _initialize() -> void:
	call_deferred("_run")


func _record(message: Dictionary, index: int) -> void:
	var peer := peers[index]
	if message.get("type") == "response":
		if not peer["probe_id"].is_empty() and message.get("id") == peer["probe_id"]:
			# Keep at most the latest 4096 samples for long opt-in runs.
			if rtt_samples.size() >= 4096:
				rtt_samples.pop_front()
			rtt_samples.append(float(Time.get_ticks_usec() - int(peer["probe_at"])) / 1000.0)
			peer["probe_id"] = ""
		if not message.get("ok", false):
			failure = str(message.get("error"))
		return
	var data: Dictionary = message["data"]
	match message.get("event"):
		"session.welcome":
			peer["joined"] = true
		"exploration.players":
			peer["ready"] = data["ready"]
			peer["position"] = Vector3(data["position"][0], data["position"][1], data["position"][2])
			peer["snapshots"] += 1
		"exploration.reset":
			peer["ready"] = false
			peer["chunks"].clear()
		"exploration.chunk":
			peer["chunks"][Chunk.point(data["coordinate"])] = true
		"exploration.unload":
			peer["chunks"].erase(Chunk.point(data["coordinate"]))
		"exploration.error":
			failure = str(data)


func _wait(condition: Callable, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not condition.call() and failure.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	return failure.is_empty() and condition.call()


func _all_ready() -> bool:
	for peer in peers:
		if not peer["ready"] or peer["chunks"].size() < 12:
			return false
	return true


func _all_joined() -> bool:
	for peer in peers:
		if not peer["joined"]:
			return false
	return true


func _run() -> void:
	count = int(OS.get_environment("TEST_PERF_PLAYERS"))
	var duration := int(OS.get_environment("TEST_PERF_SECONDS"))
	var root_catalog := Chunk.catalog("res://content")
	for i in range(count):
		var client := Connection.new()
		clients.append(client)
		peers.append({"joined": false, "ready": false, "chunks": {}, "position": Vector3.ZERO, "snapshots": 0, "probe_id": "", "probe_at": 0})
		root.add_child(client)
		client.received.connect(_record.bind(i))
		client.status_changed.connect(func(status: String) -> void:
			if not stopping and status == "Disconnected":
				failure = "unexpected disconnect")
		if not await Fixtures.join(root, client, i, "A"):
			_fail("join")
			return
	if not await _wait(_all_joined, 15000):
		_fail("authenticated roster")
		return
	for client in clients:
		client.send_request("exploration.enter", {"revision": root_catalog["revision"]})
	var started := Time.get_ticks_msec()
	if not await _wait(_all_ready, 150000):
		_fail("streamed and ready")
		return
	var origins: Array[Vector3] = []
	for peer in peers:
		origins.append(peer["position"])
		peer["snapshots"] = 0
	print("LOAD_READY_MS ", Time.get_ticks_msec() - started)
	print("LOAD_PHASE_START")
	started = Time.get_ticks_msec()
	var next := started
	var requests := 0
	var next_probe := started
	while Time.get_ticks_msec() - started < duration * 1000 and failure.is_empty():
		var now := Time.get_ticks_msec()
		if now >= next_probe:
			next_probe = now + 1000
			for i in range(count):
				var peer := peers[i]
				if not peer["probe_id"].is_empty():
					rtt_timeouts += 1
				peer["probe_at"] = Time.get_ticks_usec()
				peer["probe_id"] = clients[i].send_request("command.execute", {"text": "/ping"})
				if peer["probe_id"].is_empty():
					failure = "probe send"
		if now >= next:
			next = now + 16
			for i in range(count):
				# Divergent directions on the flat fixture; exercise all input
				# channels and shared/independent chunk interests.
				var direction := Vector2.from_angle(float(i) * TAU / float(count))
				if clients[i].send_request("exploration.input", {"x": direction.x, "z": direction.y, "jump": false}).is_empty():
					failure = "input send"
				requests += 1
		await process_frame
	var moved := 0
	var snapshots := 0
	for i in range(count):
		if (peers[i]["position"] as Vector3).distance_to(origins[i]) > 1.0:
			moved += 1
		snapshots += int(peers[i]["snapshots"])
		clients[i].send_request("exploration.input", {"x": 0, "z": 0, "jump": false})
	if not failure.is_empty() or moved < 1 or snapshots < count:
		_fail("active movement")
		return
	if OS.get_environment("TEST_PERF_FLAT") == "1" and moved != count:
		_fail("all flat-world players must move")
		return
	rtt_samples.sort()
	var rtt_p95 := rtt_samples[clampi(ceili(float(rtt_samples.size()) * 0.95) - 1, 0, rtt_samples.size() - 1)] if not rtt_samples.is_empty() else -1.0
	print("LOAD_RESULT ", JSON.stringify({"players": count, "moved": moved, "inputs": requests, "snapshots": snapshots, "duration_ms": Time.get_ticks_msec() - started, "rtt_samples": rtt_samples.size(), "rtt_p95_ms": rtt_p95, "rtt_probe_timeouts": rtt_timeouts}))
	# Disconnect intentionally and give the server time to release chunks and
	# complete position persistence before the runner samples post-load state.
	stopping = true
	for client in clients:
		client.disconnect_from_server()
	await create_timer(0.4).timeout
	print("PERFORMANCE_LOAD_PASSED")
	quit()


func _fail(label: String) -> void:
	push_error("Performance load: " + label + " " + failure)
	quit(1)
