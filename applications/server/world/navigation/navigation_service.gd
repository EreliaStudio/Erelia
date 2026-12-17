extends RefCounted

# One globally bounded work lane. Geometry extraction/search worker owns
# immutable snapshots; physics certification is broken into small main-thread
# units. Consumer validates returned tokens before executing any segment.
const Chunk = preload("res://shared/voxel/chunk.gd")
const Tile = preload("res://applications/server/world/navigation/nav_tile.gd")
const Search = preload("res://applications/server/world/navigation/nav_search.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
const Probe = preload("res://shared/navigation/surface_probe.gd")
const MAX_REQUESTS := 64
const MAX_TILES := 48
const MAX_SCOPE := 24
const MAX_INTEREST := 512
const MAX_CACHE_BYTES := 32 * 1024 * 1024
const REQUEST_MS := 30000

var _regions: Dictionary = {}
var _requests: Dictionary = {}
var _owners: Dictionary = {}
var _results: Dictionary = {}
var _cache: Dictionary = {}
var _retain: Dictionary = {}
var _serial := 0
var _lifetime := 0
var _cursor := 0
var _worker := -1
var _output: Array = []
var _job: Dictionary = {}
var _builder: Tile
var _closed := false
var _bytes := 0
var interest_revision := 0
var _stale := 0
var _builds := 0
var _searches := 0
var _hits := 0
var _peak_requests := 0
var _peak_bytes := 0
var _peak_service_us := 0
var _peak_probe_us := 0
var _peak_snapshot_us := 0
var _service_samples := PackedInt32Array()
var _service_sample_cursor := 0
var _service_over_budget := 0

func attach_region(id: String, store: RefCounted) -> void:
	if _regions.has(id):
		detach_region(id)
	_lifetime += 1
	_regions[id] = {"store": store, "lifetime": _lifetime}

func detach_region(id: String) -> void:
	for request in _requests.keys():
		if _requests[request].region == id:
			cancel(request)
	for request in _results.keys():
		if _results[request].region == id:
			cancel(request)
	for key in _cache.keys():
		if key[0] == id:
			_evict(key)
	for key in _retain.keys():
		if key[0] == id:
			_retain.erase(key)
	_regions.erase(id)
	interest_revision += 1

func _key(region: String, profile: String, coordinate: Vector3i) -> Array:
	return [region, profile, coordinate]

func _evict(key: Array) -> void:
	_bytes -= _cache[key].tile.bytes
	_cache.erase(key)

func _valid(region: String, lifetime: int, stamps: Dictionary) -> bool:
	if not _regions.has(region) or _regions[region].lifetime != lifetime:
		return false
	var store = _regions[region].store
	for coordinate in stamps:
		if store.nav_stamp(coordinate) != stamps[coordinate]:
			return false
	return true

func _extent(region: String) -> Vector3i:
	return Chunk.coordinate(Vector3(_regions[region].store.terrain.extent() - Vector3i.ONE))

func _halo(region: String, coordinate: Vector3i) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	var limit := _extent(region)
	for y in range(-1, 2):
		for z in range(-1, 2):
			for x in range(-1, 2):
				var at := coordinate + Vector3i(x, y, z)
				if at == at.clamp(Vector3i.ZERO, limit):
					result.append(at)
	return result

func _scope(region: String, from: Vector3, to: Vector3) -> Array[Vector3i]:
	var limit := _extent(region)
	var a := Chunk.coordinate(from - Vector3(0, 0.05, 0)).clamp(Vector3i.ZERO, limit)
	var b := Chunk.coordinate(to - Vector3(0, 0.05, 0)).clamp(Vector3i.ZERO, limit)
	var low := (a.min(b) - Vector3i.ONE).max(Vector3i.ZERO)
	var high := (a.max(b) + Vector3i.ONE).min(limit)
	# Bound iteration even with a distant target. Grow a small box around
	# source toward the target; partial routes deliberately stop at frontier.
	low = low.max(a - Vector3i(2, 1, 2))
	high = high.min(a + Vector3i(2, 1, 2))
	var result: Array[Vector3i] = []
	for y in range(low.y, high.y + 1):
		for z in range(low.z, high.z + 1):
			for x in range(low.x, high.x + 1):
				result.append(Vector3i(x, y, z))
	var core_low := a.min(b)
	var core_high := a.max(b)
	result.sort_custom(func(c: Vector3i, d: Vector3i) -> bool:
		var c_core := c == c.clamp(core_low, core_high)
		var d_core := d == d.clamp(core_low, core_high)
		if c_core != d_core:
			return c_core
		var dc := (c - a).length_squared()
		var dd := (d - a).length_squared()
		return dc < dd or (dc == dd and c < d))
	if result.size() > MAX_SCOPE:
		result.resize(MAX_SCOPE)
	return result

func interests(region: String) -> Dictionary:
	var result: Dictionary = {}
	for key in _retain:
		if key[0] == region:
			for coordinate in _retain[key]:
				result[coordinate] = 0
	for request in _requests.values():
		if request.region == region:
			for coordinate in request.interest:
				result[coordinate] = 1 if not result.has(coordinate) else 0
	return result

func _interest_count() -> int:
	var total := 0
	for region in _regions:
		total += interests(region).size()
	return total

func retain_origin(region: String, owner: String, at: Vector3) -> bool:
	if _closed or not _regions.has(region) or not at.is_finite() or owner.is_empty():
		return false
	var key := [region, owner]
	var previous: Variant = _retain.get(key)
	var next := _halo(region, Chunk.coordinate(at).clamp(Vector3i.ZERO, _extent(region)))
	if previous == next:
		return true
	_retain[key] = next
	if _retain.size() > MAX_REQUESTS or _interest_count() > MAX_INTEREST:
		if previous == null:
			_retain.erase(key)
		else:
			_retain[key] = previous
		return false
	interest_revision += 1
	return true

func release_origin(region: String, owner: String) -> void:
	if _retain.erase([region, owner]):
		interest_revision += 1

func request_path(region: String, profile: Profile, from: Vector3, to: Vector3, entity: String, generation: int) -> int:
	if _closed or not _regions.has(region) or not profile.valid() or not from.is_finite() or not to.is_finite() or entity.is_empty():
		return -1
	# At most one outstanding request/result per owner. A displaced goal
	# cancels the previous generation; no per-tick path request required.
	if _owners.has(entity):
		var old: int = _owners[entity]
		var existing: Dictionary = _requests.get(old, {})
		if not existing.is_empty() and existing.region == region and existing.generation == generation and existing.profile.key() == profile.key() and existing.from.distance_to(from) <= 0.1 and existing.to.distance_to(to) <= 0.1:
			return old
		cancel(old)
	if _requests.size() + _results.size() >= MAX_REQUESTS:
		return -1
	var scope := _scope(region, from, to)
	var interest := {}
	for coordinate in scope:
		for neighbor in _halo(region, coordinate):
			interest[neighbor] = true
	_serial += 1
	var physical := Profile.new(profile.radius, profile.height, profile.step_height, profile.floor_normal)
	var request := {"id": _serial, "region": region, "life": _regions[region].lifetime, "profile": physical, "from": from, "to": to, "entity": entity, "generation": generation, "scope": scope, "interest": interest, "deadline": Time.get_ticks_msec() + REQUEST_MS, "searched_count": 0}
	_requests[_serial] = request
	_owners[entity] = _serial
	if _interest_count() > MAX_INTEREST:
		cancel(_serial)
		return -1
	interest_revision += 1
	_peak_requests = maxi(_peak_requests, _requests.size())
	return _serial

func cancel(id: int) -> void:
	var record: Dictionary = _requests.get(id, _results.get(id, {}))
	if not record.is_empty() and _owners.get(record.entity) == id:
		_owners.erase(record.entity)
	if _requests.erase(id):
		interest_revision += 1
	_results.erase(id)

func has_request(id: int) -> bool:
	return _requests.has(id) or _results.has(id)


func poll(id: int) -> Variant:
	if not _results.has(id):
		return null
	var result: Dictionary = _results[id]
	cancel(id)
	if not _valid(result.region, result.life, result.get("tokens", {})):
		result = result.duplicate()
		result.status = "stale"
		result.points = PackedVector3Array()
	return result

func valid_result(result: Dictionary) -> bool:
	return result.get("status") in ["ready", "partial"] and _valid(result.region, result.life, result.get("tokens", {}))


# Authoritative caller checks immediately before committing an intent. The
# route token covers every collision halo used by the search; actual motion
# must still use the real controller, not snap to this waypoint.
func validate_segment(result: Dictionary, profile: Profile, from: Vector3, to: Vector3) -> bool:
	if not valid_result(result) or not profile.valid() or result.get("profile") != profile.key():
		return false
	var store = _regions[result.region].store
	var probe := Probe.new(store.physics.space, profile, store.region_known)
	var valid := probe.walk(from, to)
	probe.close()
	return valid

func _finish(request: Dictionary, result: Dictionary) -> void:
	if not _requests.has(request.id):
		return
	result.merge({"id": request.id, "region": request.region, "life": request.life, "entity": request.entity, "generation": request.generation, "profile": request.profile.key()})
	_results[request.id] = result
	_requests.erase(request.id)
	interest_revision += 1

# Capture collision publications for a short physically certified segment.
# A graph tile requires a full chunk halo, but a local probe does not. Its
# bounded controller may travel up to 2.5 times the 1.5-voxel segment plus
# four ticks of motion; the envelope also includes capsule radius, step,
# support and recovery margins for every supported physical profile.
func local_guard(region: String, from: Vector3, to: Vector3) -> Dictionary:
	if not _regions.has(region) or not from.is_finite() or not to.is_finite():
		return {}
	if Vector2(to.x - from.x, to.z - from.z).length() > 1.5 or absf(to.y - from.y) > 1.15:
		return {}
	var limit := _extent(region)
	var low := Chunk.coordinate(from - Vector3(5.0, 3.0, 5.0)).clamp(Vector3i.ZERO, limit)
	var high := Chunk.coordinate(from + Vector3(5.0, 6.0, 5.0)).clamp(Vector3i.ZERO, limit)
	var store = _regions[region].store
	var tokens := {}
	for y in range(low.y, high.y + 1):
		for z in range(low.z, high.z + 1):
			for x in range(low.x, high.x + 1):
				var coordinate := Vector3i(x, y, z)
				var stamp: int = store.nav_stamp(coordinate)
				if stamp < 0:
					return {}
				tokens[coordinate] = stamp
	return {"status": "ready", "region": region, "life": _regions[region].lifetime, "tokens": tokens}


func _stamps(region: String, coordinate: Vector3i) -> Dictionary:
	var store = _regions[region].store
	var result := {}
	for neighbor in _halo(region, coordinate):
		var stamp: int = store.nav_stamp(neighbor)
		if stamp < 0:
			return {}
		result[neighbor] = stamp
	return result

func _dispatch_build(request: Dictionary, coordinate: Vector3i, stamps: Dictionary) -> bool:
	var started := Time.get_ticks_usec()
	var store = _regions[request.region].store
	var faces := {}
	var bytes := 0
	for neighbor in stamps:
		var points: PackedVector3Array = store.nav_faces(neighbor)
		bytes += points.size() * 12
		if bytes > Tile.MAX_FACE_BYTES:
			_finish(request, {"status": "waiting", "reason": "snapshot_cap", "points": PackedVector3Array()})
			return false
		faces[neighbor] = points
	faces.make_read_only()
	var out: Array = []
	_output = out
	var normal_y: float = request.profile.floor_normal
	_job = {"kind": "build", "request": request, "coordinate": coordinate, "stamps": stamps}
	_worker = WorkerThreadPool.add_task(func() -> void: out.append(Tile.extract(coordinate, faces, normal_y)), false, "Navigation surface candidates")
	_peak_snapshot_us = maxi(_peak_snapshot_us, Time.get_ticks_usec() - started)
	return true

func _publish_tile(request: Dictionary, tile: Dictionary) -> void:
	var size: int = tile.bytes
	if size > MAX_CACHE_BYTES:
		_finish(request, {"status": "waiting", "reason": "cache_cap", "points": PackedVector3Array()})
		return
	var key := _key(request.region, request.profile.key(), tile.coordinate)
	if _cache.has(key):
		_evict(key)
	while _cache.size() >= MAX_TILES or _bytes + size > MAX_CACHE_BYTES:
		var victim: Variant = null
		var oldest := 9223372036854775807
		for candidate in _cache:
			if _cache[candidate].used < oldest:
				oldest = _cache[candidate].used
				victim = candidate
		if victim == null:
			break
		_evict(victim)
	_cache[key] = {"tile": tile, "life": request.life, "used": Time.get_ticks_usec()}
	_bytes += size
	_peak_bytes = maxi(_peak_bytes, _bytes)
	_builds += 1

func _dispatch_search(request: Dictionary, tiles: Array, tokens: Dictionary) -> void:
	var out: Array = []
	_output = out
	var full := _extent(request.region) + Vector3i.ONE
	var complete: bool = tiles.size() == full.x * full.y * full.z
	var from: Vector3 = request.from
	var to: Vector3 = request.to
	var tile_tokens := {}
	for tile in tiles:
		tile_tokens[tile.coordinate] = tile.stamps
	_job = {"kind": "search", "request": request, "stamps": tokens, "tile_tokens": tile_tokens, "tile_count": tiles.size()}
	_worker = WorkerThreadPool.add_task(func() -> void: out.append(Search.run(tiles, from, to, complete)), false, "Navigation bounded path")
	_searches += 1

func _service(deadline: int) -> void:
	if _closed:
		return
	if _worker >= 0:
		if not WorkerThreadPool.is_task_completed(_worker):
			return
		WorkerThreadPool.wait_for_task_completion(_worker)
		_worker = -1
		var request: Dictionary = _job.request
		if not _requests.has(request.id) or not _valid(request.region, request.life, _job.stamps):
			_stale += 1
			if _requests.has(request.id):
				request.searched_count = 0
			_job.clear()
			_output.clear()
			return
		var data: Dictionary = _output[0]
		_output.clear()
		if _job.kind == "search":
			var tokens := {}
			for coordinate in data.get("used_tiles", []):
				tokens.merge(_job.tile_tokens[coordinate], true)
			data.tokens = tokens if not tokens.is_empty() else _job.stamps
			request.searched_count = _job.tile_count
			if data.status == "ready" or _job.tile_count == request.scope.size():
				_finish(request, data)
			else:
				request.last_partial = data
			_job.clear()
			return
		if data.has("error"):
			_finish(request, {"status": "waiting", "reason": data.error, "points": PackedVector3Array()})
			_job.clear()
			return
		var store = _regions[request.region].store
		_builder = Tile.new(_job.coordinate, _job.stamps, data, Probe.new(store.physics.space, request.profile, store.region_known))
	if _builder != null:
		var request: Dictionary = _job.request
		if not _requests.has(request.id) or not _valid(request.region, request.life, _job.stamps) or Time.get_ticks_msec() >= request.deadline:
			_stale += 1
			_builder.close()
			_builder = null
			_job.clear()
			return
		# Count bound complements the wall-clock soft limit (one probe may
		# exceed it, so no additional probes start after the deadline).
		for unit in range(128):
			if Time.get_ticks_usec() >= deadline or _builder.finished:
				break
			var started := Time.get_ticks_usec()
			_builder.advance()
			_peak_probe_us = maxi(_peak_probe_us, Time.get_ticks_usec() - started)
		if _builder.finished:
			_publish_tile(request, _builder.publish())
			_builder.close()
			_builder = null
			_job.clear()
		return
	var ids := _requests.keys()
	for offset in range(ids.size()):
		if Time.get_ticks_usec() >= deadline:
			return
		var id: int = ids[_cursor % ids.size()]
		_cursor = (_cursor + 1) % ids.size()
		var request: Dictionary = _requests[id]
		if Time.get_ticks_msec() >= request.deadline:
			var partial: Dictionary = request.get("last_partial", {})
			if partial.get("status") == "partial" and _valid(request.region, request.life, partial.get("tokens", {})):
				_finish(request, partial)
			else:
				_finish(request, {"status": "waiting", "reason": "deadline", "points": PackedVector3Array()})
			return
		var tiles: Array = []
		var tokens := {}
		var first_missing: Variant = null
		var missing_stamps := {}
		for coordinate in request.scope:
			if Time.get_ticks_usec() >= deadline:
				return
			var key := _key(request.region, request.profile.key(), coordinate)
			if _cache.has(key) and not _valid(request.region, request.life, _cache[key].tile.stamps):
				_evict(key)
				request.searched_count = 0
			if not _cache.has(key):
				if first_missing == null:
					var stamps := _stamps(request.region, coordinate)
					if not stamps.is_empty():
						first_missing = coordinate
						missing_stamps = stamps
				continue
			var cached: Dictionary = _cache[key]
			cached.used = Time.get_ticks_usec()
			tiles.append(cached.tile)
			tokens.merge(cached.tile.stamps, true)
			_hits += 1
		# Search as soon as both endpoint tiles are present. A failed
		# partial-scope query only retries after a new tile or invalidation.
		var from_tile := Chunk.coordinate(request.from - Vector3(0, 0.05, 0)).clamp(Vector3i.ZERO, _extent(request.region))
		var to_tile := Chunk.coordinate(request.to - Vector3(0, 0.05, 0)).clamp(Vector3i.ZERO, _extent(request.region))
		var endpoints := false
		var source_ready := false
		var target_ready := false
		for tile in tiles:
			source_ready = source_ready or tile.coordinate == from_tile
			target_ready = target_ready or tile.coordinate == to_tile
		endpoints = source_ready and target_ready
		if tiles.size() == request.scope.size() or (endpoints and tiles.size() > request.searched_count):
			_dispatch_search(request, tiles, tokens)
			return
		if first_missing != null and _dispatch_build(request, first_missing, missing_stamps):
			return

func service(deadline_usec: int) -> void:
	var started := Time.get_ticks_usec()
	_service(deadline_usec)
	var duration := Time.get_ticks_usec() - started
	_peak_service_us = maxi(_peak_service_us, duration)
	if duration > deadline_usec - started:
		_service_over_budget += 1
	if _service_samples.size() < 2048:
		_service_samples.append(duration)
	else:
		_service_samples[_service_sample_cursor] = duration
		_service_sample_cursor = (_service_sample_cursor + 1) % 2048

func stats() -> Dictionary:
	var samples := _service_samples.duplicate()
	samples.sort()
	return {"service_p95_us": samples[mini(samples.size() - 1, floori(samples.size() * 0.95))] if not samples.is_empty() else 0, "service_p99_us": samples[mini(samples.size() - 1, floori(samples.size() * 0.99))] if not samples.is_empty() else 0, "service_over_budget": _service_over_budget, "queued": _requests.size(), "results": _results.size(), "tiles": _cache.size(), "accounted_cache_bytes": _bytes, "peak_cache_bytes": _peak_bytes, "peak_requests": _peak_requests, "in_flight": int(_worker >= 0 or _builder != null), "stale": _stale, "builds": _builds, "searches": _searches, "hits": _hits, "peak_service_us": _peak_service_us, "peak_probe_us": _peak_probe_us, "peak_snapshot_us": _peak_snapshot_us}

func close() -> void:
	_closed = true
	if _worker >= 0:
		WorkerThreadPool.wait_for_task_completion(_worker)
		_worker = -1
	if _builder != null:
		_builder.close()
		_builder = null
	_output.clear()
	_job.clear()
	_requests.clear()
	_results.clear()
	_owners.clear()
	_retain.clear()
	_regions.clear()
	_cache.clear()
	_bytes = 0
	interest_revision += 1
