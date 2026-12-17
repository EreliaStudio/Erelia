extends RefCounted

const Store = preload("res://applications/server/world/chunk_store.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Motion = preload("res://shared/character_motion.gd")
const Entity = preload("res://applications/server/world/runtime_entity.gd")
const Movement = preload("res://shared/movement_input.gd")
const RADIUS := Vector3i(2, 1, 2)

var controlled: Entity
var world_id: String:
	get:
		return controlled.world_id
var motion: Motion:
	get:
		return controlled.motion
var position: Vector3:
	get:
		return controlled.position
var direction := Vector2.ZERO
var animation_speed: float:
	get:
		return controlled.animation_speed
	set(value):
		controlled.animation_speed = value
var jump := false
var last_input := 0
var epoch := ""
var acknowledged := 0
var _received := 0
var sequenced := false
var _pending: Array[Dictionary] = []
var ready: bool:
	get:
		return controlled.ready
	set(value):
		controlled.ready = value
var recover_after_edit: bool:
	get:
		return controlled.recover_after_edit
	set(value):
		controlled.recover_after_edit = value
var portal_pending := false
var wanted: Dictionary = {}
var sent: Dictionary = {}
var ordered_interest: Array = []
var _offsets: Array[Vector3i] = []
var retiring: Array[Vector3i] = []
var generation_cursor := 0
var delivery_cursor := 0
var last_snapshot: Dictionary = {}
var snapshot_at := 0
var _interest_center: Variant = null
var _interest_radius := Vector3i.ZERO
var _interest_limit := Vector3i.ZERO
var last_safe: Variant:
	get:
		return controlled.last_safe
	set(value):
		controlled.last_safe = value
var _spawn_position := Vector3.ZERO
var _restoring := false
var _spawn_columns: Array[Vector2i] = []
var _spawn_cursor := 0
const SPAWN_COLUMNS_PER_TICK := 3


func _init(entity: Entity) -> void:
	controlled = entity


# The owning stream must verify the target still belongs to the same live
# registry/squad before calling this. Unlike reset(), a control change
# preserves both entities' positions, body RIDs and physical state.
func bind_controlled(entity: Entity) -> String:
	if portal_pending or entity == null or not entity.ready or entity.motion == null \
			or entity.owner_account_id.is_empty() or entity.owner_account_id != controlled.owner_account_id \
			or entity.world_id != controlled.world_id:
		return "invalid_control_target"
	if entity == controlled:
		return ""
	controlled = entity
	reset_inputs()
	# Previous unsequenced movement must not bypass the new control epoch.
	sequenced = true
	last_snapshot.clear()
	snapshot_at = 0
	_interest_center = null
	return ""


func reset(id: String, spawn: Vector3, store: Store, saved: Variant = null) -> void:
	controlled.world_id = id
	reset_inputs()
	_spawn_position = spawn
	_reset_spawn_search()
	motion.attach(store.physics.space)
	motion.position = spawn
	_restoring = saved is Vector3 and saved.is_finite() and saved.x >= 0 and saved.z >= 0 and saved.x < store.terrain.extent().x and saved.z < store.terrain.extent().z and saved.y >= 0 and saved.y <= store.terrain.extent().y + 2
	if _restoring:
		motion.position = saved
	motion.vertical = 0.0
	motion.grounded = false
	direction = Vector2.ZERO
	jump = false
	ready = false
	recover_after_edit = false
	portal_pending = false
	last_safe = null
	wanted.clear()
	sent.clear()
	ordered_interest.clear()
	retiring.clear()
	generation_cursor = 0
	delivery_cursor = 0
	last_snapshot.clear()
	snapshot_at = 0
	_interest_center = null


func interest(store: Store, radius: Vector3i = RADIUS) -> void:
	var center := Chunk.coordinate(position)
	var limit := Chunk.coordinate(Vector3(store.terrain.extent() - Vector3i.ONE))
	center = center.clamp(Vector3i.ZERO, limit)
	if center == _interest_center and radius == _interest_radius and limit == _interest_limit:
		return
	# The offset order depends on the radius alone. Build distance buckets
	# once, then translate and clip without sorting every time a player moves.
	if _offsets.is_empty() or radius != _interest_radius:
		_offsets.clear()
		var buckets := {}
		for y in range(-radius.y, radius.y + 1):
			for z in range(-radius.z, radius.z + 1):
				for x in range(-radius.x, radius.x + 1):
					var distance := absi(x) + absi(y) + absi(z)
					if not buckets.has(distance):
						buckets[distance] = []
					buckets[distance].append(Vector3i(x, y, z))
		for distance in range(radius.x + radius.y + radius.z + 1):
			_offsets.append_array(buckets[distance])
	_interest_center = center
	_interest_radius = radius
	_interest_limit = limit
	wanted.clear()
	ordered_interest = []
	for offset in _offsets:
		var coordinate := center + offset
		if coordinate != coordinate.clamp(Vector3i.ZERO, limit):
			continue
		wanted[coordinate] = absi(offset.x) + absi(offset.y) + absi(offset.z)
		ordered_interest.append(coordinate)
	retiring.clear()
	for coordinate: Vector3i in sent:
		if not wanted.has(coordinate):
			retiring.append(coordinate)
	generation_cursor = 0
	delivery_cursor = 0


func _spawn(store: Store) -> void:
	if not store.region_known(position):
		return
	if _restoring:
		_restoring = false
		if motion.place(position + Vector3.UP * 0.04):
			ready = true
			last_safe = position
			return
		motion.position = _spawn_position
		_reset_spawn_search()
		return
	if _spawn_columns.is_empty():
		_reset_spawn_search()
	# A blocked or partially streamed spawn must not scan 81 columns and
	# hundreds of capsule sweeps in a single tick for every joining player.
	# Search the same deterministic order over bounded slices; retry unknown
	# columns on the next pass as streaming makes them available.
	for _attempt in range(SPAWN_COLUMNS_PER_TICK):
		var offset := _spawn_columns[_spawn_cursor]
		_spawn_cursor = (_spawn_cursor + 1) % _spawn_columns.size()
		var gx := floori(_spawn_position.x) + offset.x
		var gz := floori(_spawn_position.z) + offset.y
		if gx < 0 or gz < 0 or gx >= store.terrain.extent().x or gz >= store.terrain.extent().z:
			continue
		var height := store.surface_at(gx, gz)
		if height <= 0:
			continue
		for y in range(9):
			var candidate := Vector3(gx + 0.5, height + y + 0.04, gz + 0.5)
			if store.region_known(candidate) and motion.place(candidate):
				ready = true
				last_safe = position
				return


func _reset_spawn_search() -> void:
	_spawn_cursor = 0
	if not _spawn_columns.is_empty():
		return
	for radius in range(5):
		for z in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(z)) == radius:
					_spawn_columns.append(Vector2i(x, z))


# A discontinuity invalidates the entire previous command stream.
func reset_inputs() -> void:
	epoch = Crypto.new().generate_random_bytes(16).hex_encode()
	acknowledged = 0
	_received = 0
	_pending.clear()
	direction = Vector2.ZERO
	jump = false
	last_input = 0


func enqueue(params: Dictionary) -> String:
	if not ready or portal_pending or params["epoch"] != epoch:
		return "stale_movement"
	var sequence := int(params["sequence"])
	if sequence <= _received:
		return "stale_movement"
	sequenced = true
	_received = sequence
	# Under congestion discard oldest unsimulated commands. The next
	# authoritative acknowledgement retires those commands on the client.
	if _pending.size() >= Movement.MAX_SERVER_QUEUE:
		_pending.pop_front()
	_pending.append(params)
	return ""


func pending_count() -> int:
	return _pending.size()


func _consume() -> void:
	if not sequenced:
		return
	direction = Vector2.ZERO
	jump = false
	if _pending.is_empty():
		return
	var command: Dictionary = _pending.pop_front()
	acknowledged = int(command["sequence"])
	direction = Movement.direction(command)
	jump = command["jump"]
	last_input = Time.get_ticks_msec()


func input(value: Vector2, jumping: bool) -> void:
	if portal_pending or sequenced:
		return
	direction = value.limit_length(1.0)
	jump = jump or jumping
	last_input = Time.get_ticks_msec()


func step(store: Store, delta: float) -> void:
	animation_speed = 0.0
	if not ready:
		_spawn(store)
		return
	_consume()
	if not store.region_known(position):
		return
	if recover_after_edit:
		recover_after_edit = false
		if motion.blocked(position + Vector3.UP * 0.04, Vector3.ZERO, true):
			_spawn_position = store.spawn()
			_reset_spawn_search()
			motion.position = _spawn_position
			motion.vertical = 0.0
			motion.grounded = false
			ready = false
			_restoring = false
			last_safe = null
			reset_inputs()
			direction = Vector2.ZERO
			jump = false
			return
	if Time.get_ticks_msec() - last_input > 350:
		direction = Vector2.ZERO
		jump = false
	if direction.length_squared() > 0.000001:
		controlled.facing = atan2(direction.x, direction.y)
	var previous := position
	motion.step(direction, jump, delta)
	var displacement := position - previous
	animation_speed = snappedf(Vector2(displacement.x, displacement.z).length() / delta, 0.1)
	jump = false
	if position.y < -6.0:
		_reset_spawn_search()
		motion.position = _spawn_position
		motion.vertical = 0.0
		motion.grounded = false
		direction = Vector2.ZERO
		ready = false
		last_safe = null
		reset_inputs()
	elif motion.grounded and position.x >= 0 and position.z >= 0 and position.x < store.terrain.extent().x and position.z < store.terrain.extent().z:
		last_safe = position
