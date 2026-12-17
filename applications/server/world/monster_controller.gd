extends RefCounted

const Entity = preload("res://applications/server/world/runtime_entity.gd")
const Definition = preload("res://shared/entities/entity_definition.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
const Motor = preload("res://applications/server/world/navigation/locomotion_controller.gd")
const DECISION_TICKS := 12
enum State { IDLE, PATROL, ALERT, CHASE, SEARCH_LAST_SEEN, RETURN_HOME }

var state := State.IDLE
var target: Entity
var home: Vector3
var last_seen: Vector3
var los_checks := 0
var decisions := 0
var _actor: Entity
var _store: Store
var _motor: Motor
var _config: Dictionary
var _patrol: Array[Vector3] = []
var _index := 0
var _seen_tick := 0
var _state_tick := 0
var _next_decision := 0
var _blocked_since := -1
var _phase: int
var _failed_target := ""
var _failed_until := 0


func _init(actor: Entity, store: Store, navigation: Navigation, config: Dictionary) -> void:
	_actor = actor
	_store = store
	_motor = Motor.new(actor, store, navigation)
	_config = config.duplicate(true)
	_phase = posmod(hash(actor.id), DECISION_TICKS)
	home = actor.position
	for offset in config.patrol_offsets:
		_patrol.append(home + Vector3(float(offset[0]), float(offset[1]), float(offset[2])))


func close() -> void:
	target = null
	_motor.close()


func _eligible(hero: Entity) -> bool:
	return hero != null and hero.ready and hero.definition.kind == Definition.HERO and hero.world_id == _actor.world_id and hero.motion != null and hero.motion.is_attached()


# Conservative chunk coverage: sample at one voxel intervals and require
# the existing collision halo at each sample. Unknown is never transparent.
func can_see(hero: Entity) -> bool:
	if not _eligible(hero):
		return false
	var from := _actor.position + Vector3.UP * _actor.motion.capsule_height() * 0.85
	var to := hero.position + Vector3.UP * hero.motion.capsule_height() * 0.65
	var delta := to - from
	if delta.length_squared() > pow(float(_config.vision_distance), 2):
		return false
	var forward := Vector3(sin(_actor.facing), 0.0, cos(_actor.facing))
	if delta.length_squared() > 0.0001 and forward.dot(delta.normalized()) < cos(deg_to_rad(float(_config.vision_angle) * 0.5)):
		return false
	if hero.position.distance_to(home) > float(_config.leash_radius):
		return false
	var samples := maxi(1, ceili(delta.length()))
	for i in range(samples + 1):
		var point := from.lerp(to, float(i) / samples)
		var extent := Vector3(_store.terrain.extent())
		if point.x < 0 or point.y < 0 or point.z < 0 or point.x >= extent.x or point.y >= extent.y or point.z >= extent.z or not _store.region_known(point):
			return false
	los_checks += 1
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	return _store.physics.direct_space_state.intersect_ray(query).is_empty()


func _transition(next: State, tick: int) -> void:
	if next == state:
		return
	state = next
	_state_tick = tick
	_blocked_since = -1
	_motor.reset()


func _decide(heroes: Array[Entity], tick: int) -> void:
	decisions += 1
	if _actor.position.distance_to(home) > float(_config.leash_radius) or state == State.RETURN_HOME:
		target = null
		_transition(State.RETURN_HOME, tick)
		return
	if target != null:
		if can_see(target):
			last_seen = target.position
			_seen_tick = tick
			if state == State.ALERT and tick - _state_tick >= float(_config.alert_seconds) * 60:
				_transition(State.CHASE, tick)
			return
		if tick - _seen_tick < float(_config.loss_seconds) * 60:
			return
		target = null
		_transition(State.SEARCH_LAST_SEEN, tick)
	var best: Entity
	var distance := INF
	for hero in heroes:
		if hero.id == _failed_target and tick < _failed_until:
			continue
		var candidate := _actor.position.distance_squared_to(hero.position)
		if candidate > distance or not can_see(hero):
			continue
		if best == null or candidate < distance or hero.id < best.id:
			best = hero
			distance = candidate
	if best != null:
		target = best
		last_seen = best.position
		_seen_tick = tick
		_transition(State.ALERT, tick)
	elif state == State.SEARCH_LAST_SEEN:
		if tick - _state_tick >= float(_config.search_seconds) * 60:
			_transition(State.RETURN_HOME, tick)
	elif state in [State.IDLE, State.PATROL]:
		_transition(State.IDLE if _patrol.is_empty() else State.PATROL, tick)


func step(heroes: Array[Entity], tick: int, neighbors: Array[Entity] = []) -> void:
	if target != null and (not _eligible(target) or not heroes.has(target)):
		target = null
		_transition(State.RETURN_HOME, tick)
	var active := false
	for hero in heroes:
		if _eligible(hero) and hero.position.distance_squared_to(_actor.position) <= pow(float(_config.vision_distance) + 8.0, 2):
			active = true
			break
	if not active:
		target = null
		_transition(State.RETURN_HOME, tick)
		# Do not request navigation from inactive/unloaded regions.
		_motor.idle(tick)
		return
	if tick >= _next_decision and posmod(tick, DECISION_TICKS) == _phase:
		_next_decision = tick + DECISION_TICKS
		_decide(heroes, tick)
	_motor.neighbors = neighbors
	match state:
		State.ALERT, State.IDLE:
			_motor.idle(tick)
		State.PATROL:
			_motor.step(_patrol[_index], tick)
		State.CHASE:
			_motor.step(last_seen, tick, float(_config.engagement_distance))
		State.SEARCH_LAST_SEEN:
			_motor.step(last_seen, tick)
		State.RETURN_HOME:
			_motor.step(home, tick)
	if _motor.status == "blocked":
		if _blocked_since < 0:
			_blocked_since = tick
	elif _motor.status == "moving":
		_blocked_since = -1
	elif _motor.status == "arrived":
		_blocked_since = -1
		if state == State.RETURN_HOME:
			_transition(State.IDLE, tick)
		elif state == State.PATROL:
			_index = (_index + 1) % _patrol.size()
	else:
		# Waiting between bounded retries must not erase the blocked timer.
		pass
	if _blocked_since >= 0 and tick - _blocked_since > 180:
		if state == State.PATROL:
			_index = (_index + 1) % _patrol.size()
			_motor.reset()
			_blocked_since = -1
		elif state == State.CHASE:
			_failed_target = target.id if target != null else ""
			_failed_until = tick + 300
			target = null
			_transition(State.SEARCH_LAST_SEEN, tick)
