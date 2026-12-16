extends RefCounted

const Store = preload("res://applications/server/world/chunk_store.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Motion = preload("res://applications/server/world/character_motion.gd")
const RADIUS := Vector3i(2, 1, 2)

var world_id := ""
var motion := Motion.new()
var position: Vector3:
	get:
		return motion.position
var direction := Vector2.ZERO
var jump := false
var last_input := 0
var ready := false
var recover_after_edit := false
var portal_pending := false
var wanted: Dictionary = {}
var sent: Dictionary = {}
var ordered_interest: Array = []
var last_snapshot: Dictionary = {}
var snapshot_at := 0
var _interest_center: Variant = null
var _interest_radius := Vector3i.ZERO
var _interest_limit := Vector3i.ZERO
var last_safe: Variant
var _spawn_position := Vector3.ZERO
var _restoring := false


func reset(id: String, spawn: Vector3, store: Store, saved: Variant = null) -> void:
	world_id = id
	_spawn_position = spawn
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
	last_snapshot.clear()
	snapshot_at = 0
	_interest_center = null


func close() -> void:
	motion.close()


func interest(store: Store, radius: Vector3i = RADIUS) -> void:
	var center := Chunk.coordinate(position)
	var limit := Chunk.coordinate(Vector3(store.terrain.extent() - Vector3i.ONE))
	center = center.clamp(Vector3i.ZERO, limit)
	if center == _interest_center and radius == _interest_radius and limit == _interest_limit:
		return
	_interest_center = center
	_interest_radius = radius
	_interest_limit = limit
	wanted.clear()
	for y in range(maxi(0, center.y - radius.y), mini(limit.y, center.y + radius.y) + 1):
		for z in range(maxi(0, center.z - radius.z), mini(limit.z, center.z + radius.z) + 1):
			for x in range(maxi(0, center.x - radius.x), mini(limit.x, center.x + radius.x) + 1):
				var coordinate := Vector3i(x, y, z)
				var offset := coordinate - center
				wanted[coordinate] = absi(offset.x) + absi(offset.y) + absi(offset.z)
	ordered_interest = wanted.keys()
	ordered_interest.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return wanted[a] < wanted[b])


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
		return
	var base := _spawn_position
	for radius in range(5):
		for z in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(z)) != radius:
					continue
				var gx := floori(base.x) + x
				var gz := floori(base.z) + z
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


func input(value: Vector2, jumping: bool) -> void:
	if portal_pending:
		return
	direction = value.limit_length(1.0)
	jump = jump or jumping
	last_input = Time.get_ticks_msec()


func step(store: Store, delta: float) -> void:
	if not ready:
		_spawn(store)
		return
	if not store.region_known(position):
		return
	if recover_after_edit:
		recover_after_edit = false
		if motion.cast(position + Vector3.UP * 0.04, Vector3.ZERO, true) != null:
			_spawn_position = store.spawn()
			motion.position = _spawn_position
			motion.vertical = 0.0
			motion.grounded = false
			ready = false
			_restoring = false
			last_safe = null
			direction = Vector2.ZERO
			jump = false
			return
	if Time.get_ticks_msec() - last_input > 350:
		direction = Vector2.ZERO
		jump = false
	motion.step(direction, jump, delta)
	jump = false
	if position.y < -6.0:
		motion.position = _spawn_position
		motion.vertical = 0.0
		motion.grounded = false
		direction = Vector2.ZERO
		ready = false
		last_safe = null
	elif motion.grounded and position.x >= 0 and position.z >= 0 and position.x < store.terrain.extent().x and position.z < store.terrain.extent().z:
		last_safe = position
