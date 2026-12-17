extends RefCounted

# Server-side walking motor for any ready physical entity. Its caller owns
# the goal policy (formation, escort, pursuit, patrol, last seen or home).
# A controller has exactly one actor and region lifetime; recreate it after
# transfer. Never step the same actor through two controllers in one tick.
const Entity = preload("res://applications/server/world/runtime_entity.gd")
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
const Probe = preload("res://shared/navigation/surface_probe.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Motion = preload("res://shared/character_motion.gd")
const TICK := 1.0 / 60.0
const STEP_LENGTH := 1.20
const REPLAN_TICKS := 24
const RETRY_TICKS := 60
const GOAL_DRIFT := 2.5
const WAYPOINT_TOLERANCE := 0.10
const HEIGHT_TOLERANCE := 0.4

var status := "idle"
var neighbors: Array[Entity] = []
var _profile: Profile
var _probe: Probe
var _navigation: Navigation
var _entity: Entity
var _store: Store
var _world_id: String
var _request := -1
var _generation := 0
var _retry_at := 0
var _target := Vector3.ZERO
var _guard: Dictionary = {}
var _route: Dictionary = {}
var _route_index := 0
var _checking := false
var _candidate := Vector3.ZERO
var _candidate_guard: Dictionary = {}
var _use_alternate := false
var _planned_goal := Vector3.ZERO
var _stuck_ticks := 0
var _last_tick := -1
var _closed := false


func _init(entity: Entity, store: Store, navigation: Navigation) -> void:
	assert(entity.motion != null)
	_entity = entity
	_store = store
	_navigation = navigation
	_world_id = entity.world_id
	_profile = entity.motion.navigation_profile()
	_probe = Probe.new(store.physics.space, _profile, store.region_known)


func reset() -> void:
	if _request >= 0:
		_navigation.cancel(_request)
	_request = -1
	_route = {}
	_guard = {}
	_candidate_guard = {}
	_checking = false
	_retry_at = 0
	_stuck_ticks = 0
	_use_alternate = false
	status = "idle"


func close() -> void:
	if _closed:
		return
	reset()
	_probe.close()
	_closed = true


func _distance(to: Vector3) -> Vector2:
	return Vector2(to.x - _entity.position.x, to.z - _entity.position.z)


func _arrived(goal: Vector3, radius: float) -> bool:
	return _distance(goal).length() <= radius and absf(goal.y - _entity.position.y) <= HEIGHT_TOLERANCE


func _request_route(tick: int) -> void:
	if _request >= 0:
		return
	_generation += 1
	_request = _navigation.request_path(_world_id, _profile, _entity.position, _planned_goal, _entity.id, _generation)
	status = "waiting"
	_retry_at = tick + REPLAN_TICKS


func _failed_segment(tick: int, can_alternate: bool) -> void:
	var failed_route := not _route.is_empty()
	_route = {}
	_guard = {}
	if can_alternate and not _use_alternate:
		_use_alternate = true
		status = "waiting"
		_retry_at = tick + 3
	elif failed_route:
		status = "blocked"
		_retry_at = tick + RETRY_TICKS
	else:
		_request_route(tick)


func _advance_check(tick: int, can_alternate: bool) -> void:
	if not _navigation.valid_result(_candidate_guard):
		_checking = false
		_candidate_guard = {}
		_route = {}
		status = "waiting"
		return
	for unit in range(4):
		var result := _probe.advance_walk()
		if result == 0:
			continue
		_checking = false
		if result == 1:
			_target = _candidate
			_guard = _candidate_guard
			status = "moving"
		else:
			_failed_segment(tick, can_alternate)
		_candidate_guard = {}
		return


func _begin_check(candidate: Vector3, guard: Dictionary) -> bool:
	if guard.is_empty() or not _probe.begin_walk(_entity.position, candidate):
		return false
	_candidate = candidate
	_candidate_guard = guard
	_checking = true
	status = "waiting"
	return true


func _plan(goal: Vector3, tick: int, can_alternate: bool) -> void:
	if tick < _retry_at:
		return
	_planned_goal = goal
	_retry_at = tick + REPLAN_TICKS
	var advance := _distance(goal).limit_length(STEP_LENGTH)
	var sample := _entity.position + Vector3(advance.x, 0, advance.y)
	# Try a short, terrain-certified sidestep before the ordinary segment.
	# It uses the same probe and publication guard as every other goal.
	if advance.length() > WAYPOINT_TOLERANCE:
		var forward := advance.normalized()
		for other in neighbors:
			if other == _entity or not other.ready or other.world_id != _world_id or absf(other.position.y - _entity.position.y) >= _profile.height:
				continue
			var offset := _distance(other.position)
			if offset.length_squared() > 2.25 or offset.dot(forward) <= 0.0 or absf(offset.cross(forward)) > 0.65:
				continue
			var side := Vector2(-forward.y, forward.x)
			if offset.dot(side) > 0.0:
				side = -side
			var detour := _entity.position + Vector3(side.x, 0, side.y) * STEP_LENGTH
			var standing: Variant = _probe.stand(detour)
			if standing != null and _begin_check(standing, _navigation.local_guard(_world_id, _entity.position, standing)):
				return
			break
	if advance.length() > WAYPOINT_TOLERANCE:
		var candidate: Variant = _probe.stand(sample)
		if candidate == null:
			candidate = _probe.stand(sample + Vector3.UP * 0.5)
		if candidate == null:
			candidate = _probe.stand(sample + Vector3.DOWN * 0.5)
		if candidate != null and _begin_check(candidate, _navigation.local_guard(_world_id, _entity.position, candidate)):
			return
	_failed_segment(tick, can_alternate)


func _intent(goal: Vector3, alternate: Variant, radius: float, tick: int) -> Vector2:
	var can_alternate: bool = alternate is Vector3 and alternate.is_finite()
	if not can_alternate and _use_alternate:
		reset()
	var desired: Vector3 = alternate if _use_alternate else goal
	if _arrived(desired, radius):
		if status != "arrived":
			var had_alternate := _use_alternate
			reset()
			# Retry the preferred goal at a bounded cadence after reaching
			# the fallback rather than querying continuously in a corridor.
			_retry_at = tick + REPLAN_TICKS if had_alternate else tick
			status = "arrived"
		return Vector2.ZERO
	if status == "arrived":
		status = "waiting"
	if _request >= 0:
		var result: Variant = _navigation.poll(_request)
		if result != null:
			_request = -1
			if _navigation.valid_result(result) and result.points.size() > 0:
				_route = result
				_route_index = 0
			else:
				status = "blocked" if result.get("status") == "unreachable" else "waiting"
				_retry_at = tick + RETRY_TICKS
		elif not _navigation.has_request(_request):
			_request = -1
			_retry_at = tick + REPLAN_TICKS
	if not _route.is_empty() and not _navigation.valid_result(_route):
		_route = {}
		_guard = {}
		status = "waiting"
	if not _guard.is_empty() and not _navigation.valid_result(_guard):
		_guard = {}
		status = "waiting"
	if not _guard.is_empty():
		var difference := _distance(_target)
		if difference.length() > WAYPOINT_TOLERANCE:
			return difference.limit_length(Motion.SPEED * TICK) / (Motion.SPEED * TICK)
		_guard = {}
		if absf(_target.y - _entity.position.y) > HEIGHT_TOLERANCE:
			_failed_segment(tick, can_alternate)
			return Vector2.ZERO
		if not _route.is_empty():
			_route_index += 1
		_retry_at = tick
	if _checking:
		_advance_check(tick, can_alternate)
		return Vector2.ZERO
	if not _route.is_empty() and desired.distance_to(_planned_goal) > GOAL_DRIFT:
		# A moving target may have advanced while the bounded search was
		# running. Keep a useful certified detour; do not starve the worker
		# by cancelling every time the target moves. If its endpoint is no
		# longer closer to the new goal, reconsider at the next waypoint.
		var endpoint: Vector3 = _route.points[-1]
		if endpoint.distance_to(desired) >= _entity.position.distance_to(desired):
			_route = {}
			_retry_at = tick + REPLAN_TICKS
	if not _route.is_empty():
		# The nearest start node is not necessarily the actual actor
		# position. Certify the connector instead of skipping node zero.
		while _route_index < _route.points.size() and _arrived(_route.points[_route_index], WAYPOINT_TOLERANCE):
			_route_index += 1
		if _route_index < _route.points.size():
			if _begin_check(_route.points[_route_index], _route):
				return Vector2.ZERO
			_failed_segment(tick, can_alternate)
			return Vector2.ZERO
		_route = {}
		_retry_at = tick + REPLAN_TICKS
	if _request < 0:
		_plan(desired, tick, can_alternate)
	return Vector2.ZERO


func _prepare_tick(tick: int) -> bool:
	if _closed or tick <= _last_tick:
		return false
	_last_tick = tick
	if not _entity.ready or _entity.world_id != _world_id or not _entity.motion.is_attached():
		reset()
		return false
	if not _store.region_known(_entity.position):
		_entity.animation_speed = 0.0
		status = "waiting"
		return false
	return true


# Supply a destination in this actor's World and, optionally, a secondary
# destination. Radius modifies arrival, not the physical body or graph.
func step(goal: Vector3, tick: int, stopping_distance: float = 0.65, alternate_goal: Variant = null) -> void:
	if not goal.is_finite() or not is_finite(stopping_distance) or stopping_distance < WAYPOINT_TOLERANCE:
		idle(tick)
		return
	if not _prepare_tick(tick):
		return
	var intent := Vector2.ZERO
	if _entity.motion.grounded:
		intent = _intent(goal, alternate_goal, stopping_distance, tick)
	_move(intent, tick, alternate_goal is Vector3 and alternate_goal.is_finite())


# Stay, idle and loss of a target all cancel previous navigation; gravity
# still runs once, even when there is no horizontal movement.
func idle(tick: int) -> void:
	if status != "idle":
		reset()
	if _prepare_tick(tick):
		_move(Vector2.ZERO, tick)


# Soft yielding does not change the terrain-certified path or physical
# collision layers. Manual Heroes retain authority; NPC policies may reuse it.
func _avoid(intent: Vector2) -> Vector2:
	if intent.is_zero_approx():
		return intent
	var advance := Vector3(intent.x, 0, intent.y) * Motion.SPEED * TICK
	for other in neighbors:
		if other == _entity or not other.ready or other.world_id != _world_id:
			continue
		var delta := other.position - _entity.position
		if absf(delta.y) >= _profile.height:
			continue
		delta.y = 0
		if delta.length_squared() > 2.7:
			continue
		var radius := _profile.radius + (other.motion.navigation_profile().radius if other.motion != null else _profile.radius)
		if delta.length_squared() < pow(radius + 0.12, 2) and advance.dot(delta) > 0:
			# Allow actors already overlapping to separate rather than push.
			return Vector2.ZERO
	return intent


func _move(intent: Vector2, tick: int, can_alternate: bool = false) -> void:
	intent = _avoid(intent)
	var before := _entity.position
	var remaining := _distance(_target).length()
	_entity.motion.step(intent, false, TICK)
	var moved := _entity.position - before
	_entity.animation_speed = Vector2(moved.x, moved.z).length() / TICK
	if _entity.animation_speed > 0.05:
		_entity.facing = atan2(moved.x, moved.z)
	if _entity.motion.grounded:
		_entity.last_safe = _entity.position
	if intent.length() > 0.1 and remaining - _distance(_target).length() < 0.003:
		_stuck_ticks += 1
		if _stuck_ticks >= REPLAN_TICKS:
			reset()
			_use_alternate = can_alternate
			_retry_at = tick + 30
			status = "blocked"
	else:
		_stuck_ticks = 0
