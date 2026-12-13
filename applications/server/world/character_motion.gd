extends RefCounted

const Body = preload("res://shared/character_geometry.gd")
const STEP_HEIGHT := 1.0
const FLOOR_NORMAL := 0.6427876 # cos(50 degrees)
const SNAP := 0.27
const SPEED := 4.0
const GRAVITY := 18.0
const JUMP_SPEED := 6.5

var position := Vector3.ZERO
var vertical := 0.0
var grounded := false

var _body := RID()
var _shape := Body.capsule()


func attach(space: RID) -> void:
	close()
	_body = PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(_body, PhysicsServer3D.BODY_MODE_KINEMATIC)
	PhysicsServer3D.body_set_collision_layer(_body, 0)
	PhysicsServer3D.body_set_collision_mask(_body, 1)
	PhysicsServer3D.body_add_shape(_body, _shape.get_rid(), Transform3D(Basis.IDENTITY, Body.CENTER))
	PhysicsServer3D.body_set_space(_body, space)


func close() -> void:
	if _body.is_valid():
		PhysicsServer3D.free_rid(_body)
		_body = RID()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		close()


func cast(at: Vector3, motion: Vector3, recovery: bool = false) -> PhysicsTestMotionResult3D:
	var params := PhysicsTestMotionParameters3D.new()
	params.from = Transform3D(Basis.IDENTITY, at)
	params.motion = motion
	params.margin = 0.003
	params.recovery_as_collision = recovery
	params.max_collisions = 4
	var result := PhysicsTestMotionResult3D.new()
	return result if PhysicsServer3D.body_test_motion(_body, params, result) else null


func _floor(result: PhysicsTestMotionResult3D) -> bool:
	if result == null:
		return false
	for i in range(result.get_collision_count()):
		if result.get_collision_normal(i).y >= FLOOR_NORMAL:
			return true
	return false


func place(at: Vector3) -> bool:
	# Spawn is sampled above the terrain; reject overlaps and require actual
	# support. Trimeshes are surfaces, not volumetric occupancy queries.
	if cast(at, Vector3.ZERO, true) != null:
		return false
	var floor_hit := cast(at, Vector3.DOWN * 1.1)
	if not _floor(floor_hit):
		return false
	position = at + floor_hit.get_travel()
	vertical = 0.0
	grounded = true
	return true


func _step(start: Vector3, motion: Vector3) -> bool:
	var raised := start + Vector3.UP * STEP_HEIGHT
	if cast(start, Vector3.UP * (STEP_HEIGHT + 0.02)) != null:
		return false
	raised.y += 0.02
	if cast(raised, motion) != null:
		return false
	var advanced := raised + motion
	var floor_hit := cast(advanced, Vector3.DOWN * (STEP_HEIGHT + SNAP))
	if not _floor(floor_hit):
		return false
	var landing := advanced + floor_hit.get_travel()
	if landing.y - start.y > STEP_HEIGHT + 0.01:
		return false
	position = landing
	return true


func step(direction: Vector2, jumping: bool, delta: float) -> void:
	var supported := _floor(cast(position, Vector3.DOWN * 0.06, true))
	grounded = supported and vertical <= 0.0
	if jumping and grounded:
		vertical = JUMP_SPEED
		grounded = false
	var motion := Vector3(direction.x, 0, direction.y) * SPEED * delta
	var start := position
	for i in range(4):
		if motion.length_squared() < 0.00000001:
			break
		var hit := cast(position, motion)
		if hit == null:
			position += motion
			break
		var normal := hit.get_collision_normal()
		if grounded and i == 0 and normal.y < FLOOR_NORMAL and _step(start, motion):
			break
		position += hit.get_travel()
		motion = hit.get_remainder().slide(normal)
		if normal.y < FLOOR_NORMAL:
			motion.y = minf(motion.y, 0.0)
	# Gravity uses an independent sweep, then snaps down to a walkable surface.
	if grounded and vertical <= 0:
		vertical = 0.0
		var snap := cast(position, Vector3.DOWN * SNAP)
		if _floor(snap):
			position += snap.get_travel()
			return
		grounded = false
	vertical = maxf(-16.0, vertical - GRAVITY * delta)
	var down := Vector3.UP * vertical * delta
	var hit := cast(position, down)
	if hit == null:
		position += down
	else:
		position += hit.get_travel()
		grounded = vertical <= 0.0 and _floor(hit)
		vertical = 0.0
