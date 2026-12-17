extends RefCounted

const Entity = preload("res://applications/server/world/runtime_entity.gd")
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
const Probe = preload("res://shared/navigation/surface_probe.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const TICK := 1.0 / 60.0
const DEADZONE := 0.65
const STEP_LENGTH := 1.20
const REPLAN_TICKS := 24

var status := "following"
var _profile := Profile.new()
var _probe: Probe
var _navigation: Navigation
var _entity: Entity
var _store: Store
var _request := -1
var _generation := 0
var _retry_at := 0
var _target := Vector3.ZERO
var _has_target := false
var _guard: Dictionary = {}
var _route: Dictionary = {}
var _route_index := 0
var _checking := false
var _candidate := Vector3.ZERO
var _candidate_guard: Dictionary = {}
var _alternative := false
var _goal := Vector3.ZERO
var _last_position := Vector3.ZERO
var _stuck_ticks := 0

func _init(entity: Entity, store: Store, navigation: Navigation) -> void:
	_entity = entity
	_store = store
	_navigation = navigation
	_probe = Probe.new(store.physics.space, _profile, store.region_known)
	_last_position = entity.position

func reset() -> void:
	if _request >= 0:
		_navigation.cancel(_request)
	_request = -1
	_generation += 1
	_route.clear()
	_guard.clear()
	_candidate_guard.clear()
	_checking = false
	_has_target = false
	_retry_at = 0
	_stuck_ticks = 0
	_alternative = false

func close() -> void:
	reset()
	_probe.close()

func _desired(leader: Entity, rank: int) -> Vector3:
	var forward := Vector3(sin(leader.facing), 0.0, cos(leader.facing))
	var right := Vector3(forward.z, 0.0, -forward.x)
	if _alternative:
		return leader.position - forward * (1.3 + rank * 1.3)
	return leader.position - forward * 1.6 + right * (-1.0 if rank == 0 else 1.0)

func _advance_check(tick: int) -> void:
	if not _navigation.valid_result(_candidate_guard):
		_checking = false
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
			_has_target = true
			status = "following"
		else:
			if not _alternative:
				_alternative = true
				_retry_at = tick + 3
			else:
				_retry_at = tick + REPLAN_TICKS
				_request_route()
		return

func _request_route() -> void:
	if _request >= 0:
		return
	_generation += 1
	_request = _navigation.request_path(_entity.world_id, _profile, _entity.position, _goal, _entity.id, _generation)
	status = "waiting" if _request >= 0 else "blocked"

func _plan(goal: Vector3, tick: int) -> void:
	var direction := Vector2(goal.x - _entity.position.x, goal.z - _entity.position.z)
	var distance := direction.length()
	if distance <= DEADZONE and absf(goal.y - _entity.position.y) < 0.6:
		status = "following"
		_alternative = false
		return
	if tick < _retry_at:
		return
	_goal = goal
	_retry_at = tick + REPLAN_TICKS
	var advance := direction.limit_length(STEP_LENGTH)
	var sample := _entity.position + Vector3(advance.x, 0, advance.y)
	var candidate: Variant = _probe.stand(sample)
	if candidate == null:
		candidate = _probe.stand(sample + Vector3.UP * 0.5)
	if candidate == null:
		candidate = _probe.stand(sample + Vector3.DOWN * 0.5)
	if candidate != null:
		var guard := _navigation.local_guard(_entity.world_id, _entity.position, candidate)
		if not guard.is_empty() and _probe.begin_walk(_entity.position, candidate):
			_candidate = candidate
			_candidate_guard = guard
			_checking = true
			status = "waiting"
			return
	if not _alternative:
		_alternative = true
		_retry_at = tick + 3
	else:
		_request_route()

func _intent(leader: Entity, rank: int, tick: int) -> Vector2:
	var goal := _desired(leader, rank)
	if _request >= 0:
		var result: Variant = _navigation.poll(_request)
		if result != null:
			_request = -1
			if _navigation.valid_result(result) and result.points.size() > 1:
				_route = result
				_route_index = 1
			else:
				status = "blocked"
				_retry_at = tick + 60
	if not _route.is_empty() and not _navigation.valid_result(_route):
		_route.clear()
		_has_target = false
		status = "waiting"
	if _has_target and not _navigation.valid_result(_guard):
		_has_target = false
		status = "waiting"
	if _has_target:
		var difference := Vector2(_target.x - _entity.position.x, _target.z - _entity.position.z)
		if difference.length() > 0.10:
			return difference.limit_length(4.0 * TICK) / (4.0 * TICK)
		_has_target = false
		if not _route.is_empty():
			_route_index += 1
		_retry_at = tick
	if _checking:
		_advance_check(tick)
		return Vector2.ZERO
	if not _route.is_empty():
		if _route_index >= _route.points.size() or goal.distance_to(_goal) > 2.5:
			_route.clear()
		else:
			_candidate = _route.points[_route_index]
			_candidate_guard = _route
			if _probe.begin_walk(_entity.position, _candidate):
				_checking = true
				return Vector2.ZERO
			_route.clear()
	if _request < 0:
		_plan(goal, tick)
	return Vector2.ZERO

func step(leader: Entity, rank: int, following: bool, tick: int) -> void:
	if not _store.region_known(_entity.position):
		status = "waiting"
		return
	var intent := Vector2.ZERO
	if not following:
		if status != "stay":
			reset()
		status = "stay"
	elif _entity.motion.grounded:
		intent = _intent(leader, rank, tick)
	var before := _entity.position
	_entity.motion.step(intent, false, TICK)
	var moved := _entity.position - before
	_entity.animation_speed = Vector2(moved.x, moved.z).length() / TICK
	if _entity.animation_speed > 0.05:
		_entity.facing = atan2(moved.x, moved.z)
	if _entity.motion.grounded:
		_entity.last_safe = _entity.position
	if intent.length() > 0.1 and _entity.animation_speed < 0.05:
		_stuck_ticks += 1
		if _stuck_ticks >= 24:
			reset()
			_alternative = true
			_retry_at = tick + 30
			status = "blocked"
	else:
		_stuck_ticks = 0
