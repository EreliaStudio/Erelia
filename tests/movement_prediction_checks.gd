extends RefCounted

const Prediction = preload("res://applications/client/movement_prediction.gd")
const RemoteMotion = preload("res://applications/client/remote_motion.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
const Movement = preload("res://shared/movement_input.gd")
const Registry = preload("res://applications/server/world/entity_registry.gd")
const Definition = preload("res://shared/entities/entity_definition.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")


static func _snapshot(observer: Observer) -> Dictionary:
	return {"epoch": observer.epoch, "ack": observer.acknowledged, "vertical": observer.motion.vertical, "grounded": observer.motion.grounded, "ready": observer.ready}


static func _remote() -> bool:
	var motion := RemoteMotion.new()
	motion.push("first", 10, Vector3.ZERO, 1000000)
	motion.push("first", 12, Vector3.RIGHT, 1033333)
	motion.push("first", 11, Vector3(999, 0, 0), 1040000)
	var halfway := motion.sample(1050000, Movement.TICK)
	if halfway.x <= 0.0 or halfway.x >= 1.0 or motion.samples.size() != 2:
		return false
	for i in range(20):
		halfway = motion.sample(1500000 + i * 16667, Movement.TICK)
	if not halfway.is_equal_approx(Vector3.RIGHT):
		return false
	motion.push("second", 14, Vector3(50, 0, 0), 2000000)
	motion.push("first", 12, Vector3(999, 0, 0), 2000001)
	if motion.sample(2000001, Movement.TICK).x != 50:
		return false
	for i in range(30):
		motion.push("second", 16 + i * 2, Vector3(i, 0, 0), 2033333 + i * 33333)
	return motion.samples.size() <= RemoteMotion.MAX_SAMPLES


static func _queue() -> bool:
	var registry := Registry.new()
	var entity := registry.spawn(Definition.new("hero", Definition.HERO, "hero", "Hero"), "test", Vector3.ZERO, "test-account")
	var observer := Observer.new(entity)
	observer.reset_inputs()
	observer.ready = true
	var epoch := observer.epoch
	for sequence in range(1, 41):
		var input := {"epoch": epoch, "sequence": sequence, "x": 1.0, "z": 0.0, "jump": false}
		if not Movement.valid(input) or not observer.enqueue(input).is_empty():
			return false
		if observer.enqueue(input).is_empty():
			return false
	if observer._pending.size() != Movement.MAX_SERVER_QUEUE:
		return false
	observer._consume()
	if observer.acknowledged != 41 - Movement.MAX_SERVER_QUEUE:
		return false
	observer.reset_inputs()
	var stale := {"epoch": epoch, "sequence": 41, "x": 1.0, "z": 0.0, "jump": false}
	if observer.enqueue(stale).is_empty() or observer.acknowledged != 0 or not observer._pending.is_empty():
		return false
	stale["sequence"] = 1.5
	if Movement.valid(stale):
		return false
	stale["sequence"] = 1
	stale["position"] = [999, 999, 999]
	var rejected := not Movement.valid(stale)
	registry.close()
	return rejected


static func run(store: Store, at: Vector3) -> String:
	if not _queue():
		return "command validation, duplicate rejection, bounded queue or epoch invalidation"
	if not _remote():
		return "remote buffer interpolation, stale sample, freeze or epoch reset"
	var registry := Registry.new()
	var entity := registry.spawn(Definition.new("hero", Definition.HERO, "hero", "Hero"), "test", Vector3.ZERO, "test-account")
	var observer := Observer.new(entity)
	var prediction := Prediction.new()
	observer.reset_inputs()
	observer.motion.attach(store.physics.space)
	prediction.motion.attach(store.physics.space)
	var error := _convergence(store, at, observer, prediction)
	prediction.motion.close()
	registry.close()
	return error


static func _convergence(store: Store, at: Vector3, observer: Observer, prediction: Prediction) -> String:
	observer.ready = observer.motion.place(at)
	if not observer.ready:
		return "prediction fixture spawn"
	prediction.reset(observer.epoch, observer.position)
	prediction.reconcile(_snapshot(observer), observer.position, store.region_known)
	var start := observer.position
	# Simulate delayed delivery and delayed acknowledgements in fixed ticks,
	# exercising the production collision controller on real streamed data.
	var outbound: Array[Dictionary] = []
	var inbound: Array[Dictionary] = []
	for tick in range(45):
		if tick < 30:
			var command := prediction.command(Vector2.RIGHT if tick < 18 else Vector2.LEFT, tick == 6)
			if command.is_empty():
				return "unexpected input backpressure"
			prediction.record(command, store.region_known)
			# Exercise gaps in a sequenced stream: later acknowledgements must
			# retire inputs lost or rejected before the next accepted command.
			if tick not in [8, 9]:
				outbound.append({"due": tick + 3 + int(tick % 5 == 0), "input": command})
			if tick == 0 and (prediction.motion.position.distance_to(start) < 0.01 or observer.position != start):
				return "prediction did not respond before server delivery"
		while not outbound.is_empty() and int(outbound[0]["due"]) <= tick:
			if not observer.enqueue(outbound.pop_front()["input"]).is_empty():
				return "server rejected a fresh command"
		observer.step(store, Movement.TICK)
		if tick % 2 == 0:
			inbound.append({"due": tick + 3, "snapshot": _snapshot(observer), "position": observer.position})
		while not inbound.is_empty() and int(inbound[0]["due"]) <= tick:
			var delivered: Dictionary = inbound.pop_front()
			prediction.reconcile(delivered["snapshot"], delivered["position"], store.region_known)
	prediction.reconcile(_snapshot(observer), observer.position, store.region_known)
	if not prediction.pending.is_empty() or prediction.acknowledged != 30 or prediction.motion.position.distance_to(observer.position) > 0.001:
		return "prediction failed to converge to the authoritative state"
	var before := prediction.motion.position
	var command := prediction.command(Vector2.RIGHT, false)
	prediction.record(command, func(_position: Vector3) -> bool: return false)
	if prediction.motion.position != before:
		return "prediction crossed unknown geometry"
	observer.reset_inputs()
	prediction.reconcile(_snapshot(observer), observer.position, store.region_known)
	if not prediction.pending.is_empty() or prediction.sequence != 0 or prediction.epoch != observer.epoch:
		return "prediction failed to clear old commands on discontinuity"
	# An exact snapshot can retain a simulated suffix. A publication,
	# authority correction or vertical-only change must invalidate it.
	var snapshot := _snapshot(observer)
	command = prediction.command(Vector2.RIGHT, false)
	prediction.record(command, store.region_known, 10)
	if not Movement.valid(command):
		return "prediction metadata escaped into a movement command"
	var predicted := prediction.motion.position
	var initial := prediction.replayed
	prediction.reconcile(snapshot, observer.position, store.region_known, 10)
	if prediction.reused != 1 or prediction.replayed != initial or prediction.motion.position != predicted:
		return "identical authority replayed an unchanged suffix"
	prediction.reconcile(snapshot, observer.position, store.region_known, 11)
	if prediction.replayed != initial + 1 or prediction.motion.position != predicted:
		return "collision publication failed to invalidate prediction"
	snapshot["vertical"] = 1.0
	prediction.reconcile(snapshot, observer.position, store.region_known, 11)
	if prediction.replayed != initial + 2 or prediction.motion.vertical <= 0.0:
		return "velocity correction did not replay"
	prediction.reconcile(snapshot, observer.position + Vector3.RIGHT, store.region_known, 11)
	if prediction.replayed != initial + 3 or prediction.motion.position.x < predicted.x + 0.9:
		return "server position did not replace cached prediction"
	observer.reset_inputs()
	prediction.reconcile(_snapshot(observer), observer.position, store.region_known, 11)
	if not prediction._starts.is_empty():
		return "stale prediction metadata survived a reset"
	for i in range(Movement.MAX_PENDING):
		command = prediction.command(Vector2.ZERO, false)
		prediction.record(command, func(_position: Vector3) -> bool: return false)
	if not prediction.command(Vector2.ZERO, false).is_empty():
		return "client queue exceeded its bound"
	print("PREDICTION_CHECKS correction_max=", prediction.max_correction, " peak_pending=", prediction.peak_pending, " replayed=", prediction.replayed)
	return ""
