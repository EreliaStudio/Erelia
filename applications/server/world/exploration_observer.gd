extends RefCounted

const Store = preload("res://applications/server/world/chunk_store.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const RADIUS := Vector3i(2, 1, 2)
const SPEED := 4.0
const BODY_RADIUS := 0.26
const BODY_HEIGHT := 1.8

var world_id := ""
var position := Vector3.ZERO
var direction := Vector2.ZERO
var vertical := 0.0
var jump := false
var last_input := 0
var ready := false
var wanted: Dictionary = {}
var sent: Dictionary = {}


func reset(id: String, spawn: Vector3) -> void:
	world_id = id
	position = spawn
	direction = Vector2.ZERO
	vertical = 0.0
	jump = false
	ready = false
	wanted.clear()
	sent.clear()


func interest(store: Store) -> void:
	var center := Chunk.coordinate(position)
	var limit := Chunk.coordinate(Vector3(store.terrain.dimensions - Vector3i.ONE))
	center = center.clamp(Vector3i.ZERO, limit)
	wanted.clear()
	for y in range(maxi(0, center.y - RADIUS.y), mini(limit.y, center.y + RADIUS.y) + 1):
		for z in range(maxi(0, center.z - RADIUS.z), mini(limit.z, center.z + RADIUS.z) + 1):
			for x in range(maxi(0, center.x - RADIUS.x), mini(limit.x, center.x + RADIUS.x) + 1):
				var coordinate := Vector3i(x, y, z)
				var offset := coordinate - center
				wanted[coordinate] = absi(offset.x) + absi(offset.y) + absi(offset.z)


func _clear(store: Store, at: Vector3) -> bool:
	var low := Vector3i(floori(at.x - BODY_RADIUS), floori(at.y + 0.001), floori(at.z - BODY_RADIUS))
	var high := Vector3i(floori(at.x + BODY_RADIUS), floori(at.y + BODY_HEIGHT - 0.001), floori(at.z + BODY_RADIUS))
	for y in range(low.y, high.y + 1):
		for z in range(low.z, high.z + 1):
			for x in range(low.x, high.x + 1):
				if store.solid(Vector3i(x, y, z)):
					return false
	return true


func _grounded(store: Store, at: Vector3) -> bool:
	return not _clear(store, at - Vector3(0, 0.04, 0))


func _spawn(store: Store) -> void:
	# The sampled terrain altitude may be occupied by a prefab. Find a
	# supported clear cell near the spawn, without assuming unloaded is air.
	var base := position
	for radius in range(5):
		for z in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(z)) != radius:
					continue
				for y in range(-2, 9):
					var candidate := base + Vector3(x, y, z)
					if not store.known(Vector3i(candidate - Vector3(0, 0.1, 0))):
						continue
					if not store.known(Vector3i(candidate + Vector3(0, BODY_HEIGHT, 0))):
						continue
					if _clear(store, candidate) and _grounded(store, candidate):
						position = candidate
						ready = true
						return


func input(value: Vector2, jumping: bool) -> void:
	direction = value.limit_length(1.0)
	jump = jump or jumping
	last_input = Time.get_ticks_msec()


func step(store: Store, delta: float) -> void:
	if not ready:
		_spawn(store)
		return
	if Time.get_ticks_msec() - last_input > 350:
		direction = Vector2.ZERO
		jump = false
	var grounded := _grounded(store, position)
	if jump and grounded:
		vertical = 6.5
	jump = false
	for axis in [0, 2]:
		var next := position
		next[axis] += (direction.x if axis == 0 else direction.y) * SPEED * delta
		if _clear(store, next):
			position = next
		elif grounded and vertical <= 0.0:
			next.y += 1.0
			if _clear(store, position + Vector3.UP) and _clear(store, next) and _grounded(store, next):
				position = next
	grounded = _grounded(store, position)
	if grounded and vertical <= 0:
		vertical = 0.0
	else:
		vertical = maxf(-16.0, vertical - 18.0 * delta)
	var distance := vertical * delta
	var steps := maxi(1, ceili(absf(distance) / 0.1))
	for index in range(steps):
		var next := position + Vector3(0, distance / steps, 0)
		if _clear(store, next):
			position = next
		else:
			# Approach the contact rather than accumulating vertical error.
			var fraction := 0.0
			var upper := 1.0
			for i in range(8):
				var middle := (fraction + upper) * 0.5
				if _clear(store, position.lerp(next, middle)):
					fraction = middle
				else:
					upper = middle
			position = position.lerp(next, fraction)
			vertical = 0.0
			break
