extends RefCounted

# Opt-in bounded diagnostic window. Report actual callbacks per wall-clock
# second, rather than confusing the configured tick interval with throughput.
const WINDOW_USEC := 3000000
var enabled := OS.get_environment("ERELIA_PERF_METRICS") == "1"
var received_bytes := 0
var sent_bytes := 0
var _started := 0
var _samples: Array[int] = []
var _overruns := 0
var _last_tick := 0
var _max_gap := 0
var _late_gaps := 0
var _gap_debt_usec := 0
var _min_ready := 2147483647
var _max_ready := 0


func record(started: int, stream: RefCounted, sessions: Array) -> void:
	if not enabled:
		return
	if _started == 0:
		_started = started
	if _last_tick != 0:
		var gap := started - _last_tick
		_max_gap = maxi(_max_gap, gap)
		if gap > 25000:
			_late_gaps += 1
			_gap_debt_usec += gap - 16667
	_last_tick = started
	var elapsed := Time.get_ticks_usec() - started
	_samples.append(elapsed)
	var ready: int = stream.ready_count()
	_min_ready = mini(_min_ready, ready)
	_max_ready = maxi(_max_ready, ready)
	if elapsed > 16667:
		_overruns += 1
	var window := Time.get_ticks_usec() - _started
	if window < WINDOW_USEC:
		return
	_samples.sort()
	var result: Dictionary = stream.runtime_stats()
	var peer_traffic: Array[Dictionary] = []
	for session in sessions:
		if session.opened:
			peer_traffic.append({"rx_bytes": session.metrics_rx, "tx_bytes": session.metrics_tx,
				"rx_messages": session.metrics_rx_messages, "tx_messages": session.metrics_tx_messages})
		session.metrics_rx = 0
		session.metrics_tx = 0
		session.metrics_rx_messages = 0
		session.metrics_tx_messages = 0
	result.merge({
		"window_ms": float(window) / 1000.0,
		"window_end_unix_ms": int(Time.get_unix_time_from_system() * 1000.0),
		"peer_traffic": peer_traffic,
		"ticks": _samples.size(),
		"actual_hz": float(_samples.size()) * 1000000.0 / float(window),
		# Wall-clock deficit is an indicator, not an engine dropped-tick counter.
		"wall_tick_deficit": maxi(0, roundi(float(window) * 60.0 / 1000000.0) - _samples.size()),
		"work_p50_ms": _percentile(0.5),
		"work_p95_ms": _percentile(0.95),
		"work_p99_ms": _percentile(0.99),
		"work_max_ms": float(_samples.back()) / 1000.0,
		"overruns": _overruns,
		"tick_gap_max_ms": float(_max_gap) / 1000.0,
		"late_tick_gaps": _late_gaps,
		"late_tick_gap_debt_ms": float(_gap_debt_usec) / 1000.0,
		"min_ready": _min_ready,
		"max_ready": _max_ready,
		"memory_static_bytes": int(Performance.get_monitor(Performance.MEMORY_STATIC)),
		"rx_bytes": received_bytes,
		"tx_bytes": sent_bytes
	})
	print("PERF_METRICS ", JSON.stringify(result))
	_started = Time.get_ticks_usec()
	_samples.clear()
	_overruns = 0
	_max_gap = 0
	_late_gaps = 0
	_gap_debt_usec = 0
	_min_ready = 2147483647
	_max_ready = 0
	received_bytes = 0
	sent_bytes = 0


func _percentile(fraction: float) -> float:
	return float(_samples[clampi(ceili(float(_samples.size()) * fraction) - 1, 0, _samples.size() - 1)]) / 1000.0
