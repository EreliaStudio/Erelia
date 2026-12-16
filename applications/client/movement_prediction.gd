extends RefCounted

const Motion = preload("res://shared/character_motion.gd")
const Movement = preload("res://shared/movement_input.gd")

var motion := Motion.new()
var epoch := ""
var sequence := 0
var acknowledged := 0
var pending: Array[Dictionary] = []
# Keep simulation state separate from the protocol dictionaries.
var _starts: Array[Dictionary] = []
var reused := 0
var correction := Vector3.ZERO
var corrections := 0
var reconciliations := 0
var max_correction := 0.0
var peak_pending := 0
var replayed := 0


func reset(next_epoch: String, at: Vector3) -> void:
	epoch = next_epoch
	sequence = 0
	acknowledged = 0
	pending.clear()
	_starts.clear()
	motion.position = at
	motion.vertical = 0.0
	motion.grounded = false
	correction = Vector3.ZERO


func command(direction: Vector2, jumping: bool) -> Dictionary:
	if epoch.is_empty() or pending.size() >= Movement.MAX_PENDING or sequence >= Movement.MAX_SEQUENCE:
		return {}
	return {"epoch": epoch, "sequence": sequence + 1, "x": direction.x, "z": direction.y, "jump": jumping}


func _start(revision: int) -> Dictionary:
	return {"position": motion.position, "vertical": motion.vertical, "grounded": motion.grounded, "revision": revision}


func record(input: Dictionary, known: Callable, revision: int = -1) -> void:
	sequence = int(input["sequence"])
	pending.append(input)
	_starts.append(_start(revision))
	peak_pending = maxi(peak_pending, pending.size())
	_advance(input, known)
	if correction != Vector3.ZERO and (not known.call(motion.position + correction) or motion.blocked(motion.position, correction)):
		correction = Vector3.ZERO


func _advance(input: Dictionary, known: Callable) -> void:
	var start := motion.position
	if not known.call(start):
		return
	var vertical := motion.vertical
	var grounded := motion.grounded
	motion.step(Movement.direction(input), input["jump"], Movement.TICK)
	if not known.call(motion.position):
		motion.position = start
		motion.vertical = vertical
		motion.grounded = grounded


func reconcile(snapshot: Dictionary, at: Vector3, known: Callable, revision: int = -1) -> void:
	var changed: bool = snapshot["epoch"] != epoch
	if changed:
		reset(snapshot["epoch"], at)
	var ack := int(snapshot["ack"])
	if ack < acknowledged or ack > sequence:
		return
	var before := motion.position + correction
	acknowledged = ack
	while not pending.is_empty() and int(pending[0]["sequence"]) <= acknowledged:
		pending.pop_front()
		_starts.pop_front()
	# The remaining commands already ran from this exact state if neither
	# the collision space nor its known region has changed since that step.
	# Any difference, including an airborne velocity change, requires replay.
	var matches := false
	if revision >= 0 and not pending.is_empty() and snapshot["ready"]:
		var first := _starts[0]
		matches = first["revision"] == revision and first["position"] == at \
			and first["vertical"] == float(snapshot["vertical"]) and first["grounded"] == snapshot["grounded"]
	if matches:
		reused += pending.size()
	else:
		motion.position = at
		motion.vertical = float(snapshot["vertical"])
		motion.grounded = snapshot["grounded"]
		if not snapshot["ready"]:
			pending.clear()
			_starts.clear()
			correction = Vector3.ZERO
			return
		for i in range(pending.size()):
			_starts[i] = _start(revision)
			_advance(pending[i], known)
			replayed += 1
	var error := before - motion.position
	if not changed:
		reconciliations += 1
		if error.length() > 0.001:
			corrections += 1
		max_correction = maxf(max_correction, error.length())
	# Presentation-only smoothing must not place the capsule through a wall
	# or interpolate across a teleport / unknown terrain.
	correction = Vector3.ZERO
	if not changed and error != Vector3.ZERO and error.length() <= 0.25 and known.call(motion.position) and known.call(before):
		if not motion.blocked(motion.position, error):
			correction = error


func presentation(delta: float) -> Vector3:
	correction = correction.move_toward(Vector3.ZERO, delta * 3.0)
	return motion.position + correction
