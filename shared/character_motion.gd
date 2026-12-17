extends RefCounted

const Body = preload("res://shared/character_geometry.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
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
var _center := Body.CENTER
var _step_height := STEP_HEIGHT
var _floor_normal := FLOOR_NORMAL
var _query := PhysicsTestMotionParameters3D.new()
# Reuse per-controller result objects. The horizontal hit must survive the
# nested step-up probes, so those use separate scratch storage.
var _scratch := PhysicsTestMotionResult3D.new()
var _horizontal := PhysicsTestMotionResult3D.new()


# Defaults remain exactly the existing Hero controller; non-Hero navigation
# probes can use a validated profile without introducing another controller.
func configure_capsule(radius: float, height: float, step_height: float, floor_normal: float) -> void:
	assert(not _body.is_valid())
	_shape = CapsuleShape3D.new()
	_shape.radius = radius
	_shape.height = height
	_center = Vector3(0, height * 0.5, 0)
	_step_height = step_height
	_floor_normal = floor_normal


# Navigation must certify the same capsule and limits as the actual body.
func capsule_radius() -> float:
	return _shape.radius


func capsule_height() -> float:
	return _shape.height


func navigation_profile() -> Profile:
	return Profile.new(_shape.radius, _shape.height, _step_height, _floor_normal)


func is_attached() -> bool:
	return _body.is_valid()


func attach(space: RID) -> void:
	close()
	_body = PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(_body, PhysicsServer3D.BODY_MODE_KINEMATIC)
	PhysicsServer3D.body_set_collision_layer(_body, 0)
	PhysicsServer3D.body_set_collision_mask(_body, 1)
	PhysicsServer3D.body_add_shape(_body, _shape.get_rid(), Transform3D(Basis.IDENTITY, _center))
	PhysicsServer3D.body_set_space(_body, space)


func close() -> void:
	if _body.is_valid():
		PhysicsServer3D.free_rid(_body)
		_body = RID()


func cast(at: Vector3, motion: Vector3, recovery: bool = false) -> PhysicsTestMotionResult3D:
	# External consumers may retain a result, so preserve independent ownership.
	return _cast(at, motion, recovery, PhysicsTestMotionResult3D.new())


func blocked(at: Vector3, motion: Vector3, recovery: bool = false) -> bool:
	return _cast(at, motion, recovery, _scratch) != null


func _cast(at: Vector3, motion: Vector3, recovery: bool, result: PhysicsTestMotionResult3D) -> PhysicsTestMotionResult3D:
	var params := _query
	params.from = Transform3D(Basis.IDENTITY, at)
	params.motion = motion
	params.margin = 0.003
	params.recovery_as_collision = recovery
	params.max_collisions = 4
	return result if PhysicsServer3D.body_test_motion(_body, params, result) else null


func _floor(result: PhysicsTestMotionResult3D) -> bool:
	if result == null:
		return false
	for i in range(result.get_collision_count()):
		if result.get_collision_normal(i).y >= _floor_normal:
			return true
	return false


func place(at: Vector3) -> bool:
	# Spawn is sampled above the terrain; reject overlaps and require actual
	# support. Trimeshes are surfaces, not volumetric occupancy queries.
	if blocked(at, Vector3.ZERO, true):
		return false
	var floor_hit := _cast(at, Vector3.DOWN * 1.1, false, _scratch)
	if not _floor(floor_hit):
		return false
	position = at + floor_hit.get_travel()
	vertical = 0.0
	grounded = true
	return true


func _step(start: Vector3, motion: Vector3) -> bool:
	var raised := start + Vector3.UP * _step_height
	if blocked(start, Vector3.UP * (_step_height + 0.02)):
		return false
	raised.y += 0.02
	if blocked(raised, motion):
		return false
	var advanced := raised + motion
	var floor_hit := _cast(advanced, Vector3.DOWN * (_step_height + SNAP), false, _scratch)
	if not _floor(floor_hit):
		return false
	var landing := advanced + floor_hit.get_travel()
	if landing.y - start.y > _step_height + 0.01:
		return false
	position = landing
	return true


func step(direction: Vector2, jumping: bool, delta: float) -> void:
	var supported := _floor(_cast(position, Vector3.DOWN * 0.06, true, _scratch))
	grounded = supported and vertical <= 0.0
	if jumping and grounded:
		vertical = JUMP_SPEED
		grounded = false
	var motion := Vector3(direction.x, 0, direction.y) * SPEED * delta
	var start := position
	for i in range(4):
		if motion.length_squared() < 0.00000001:
			break
		var hit := _cast(position, motion, false, _horizontal)
		if hit == null:
			position += motion
			break
		var normal := hit.get_collision_normal()
		if grounded and i == 0 and normal.y < _floor_normal and _step(start, motion):
			break
		position += hit.get_travel()
		motion = hit.get_remainder().slide(normal)
		if normal.y < _floor_normal:
			motion.y = minf(motion.y, 0.0)
	# Gravity uses an independent sweep, then snaps down to a walkable surface.
	if grounded and vertical <= 0:
		vertical = 0.0
		var snap := _cast(position, Vector3.DOWN * SNAP, false, _scratch)
		if _floor(snap):
			position += snap.get_travel()
			return
		grounded = false
	vertical = maxf(-16.0, vertical - GRAVITY * delta)
	var down := Vector3.UP * vertical * delta
	var hit := _cast(position, down, false, _scratch)
	if hit == null:
		position += down
	else:
		position += hit.get_travel()
		grounded = vertical <= 0.0 and _floor(hit)
		vertical = 0.0
