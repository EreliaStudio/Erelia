extends RefCounted

const Movement = preload("res://shared/movement_input.gd")
const MAX_SAMPLES := 16

var epoch := ""
var samples: Array[Dictionary] = []
var _arrival := 0
var _tick := 0
var _jitter := 0.0
var _cursor := 0.0


func push(next_epoch: String, tick: int, at: Vector3, now: int) -> void:
	if next_epoch != epoch:
		epoch = next_epoch
		samples.clear()
		_tick = 0
		_jitter = 0.0
	if not samples.is_empty() and tick <= _tick:
		return
	if samples.is_empty():
		_cursor = float(tick)
	else:
		var spacing := float(tick - _tick)
		var arrival_ticks := float(now - _arrival) / (Movement.TICK * 1000000.0)
		# A suppressed stationary snapshot is not in itself network jitter.
		if spacing <= 6.0:
			_jitter = lerpf(_jitter, absf(arrival_ticks - spacing), 0.15)
		if spacing > 15.0:
			samples.clear()
			_cursor = float(tick)
	_tick = tick
	_arrival = now
	samples.append({"tick": tick, "position": at})
	while samples.size() > MAX_SAMPLES:
		samples.pop_front()


func sample(now: int, delta: float) -> Vector3:
	if samples.is_empty():
		return Vector3.ZERO
	var delay := clampf(2.0 + 2.0 * _jitter, 2.0, 8.0)
	var estimate := float(_tick) + float(maxi(0, now - _arrival)) / (Movement.TICK * 1000000.0) - delay
	# A monotonic cursor never rewinds on jitter. Stop at the last known
	# sample instead of extrapolating through unknown terrain.
	_cursor = minf(float(_tick), maxf(_cursor, minf(estimate, _cursor + delta / Movement.TICK * 1.15)))
	while samples.size() > 2 and float(samples[1]["tick"]) <= _cursor:
		samples.pop_front()
	if samples.size() == 1:
		return samples[0]["position"]
	var a: Dictionary = samples[0]
	var b: Dictionary = samples[1]
	var fraction := clampf((_cursor - float(a["tick"])) / float(b["tick"] - a["tick"]), 0.0, 1.0)
	var from: Vector3 = a["position"]
	return from.lerp(b["position"], fraction)
