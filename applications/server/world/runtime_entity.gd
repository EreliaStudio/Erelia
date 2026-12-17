extends RefCounted

const Definition = preload("res://shared/entities/entity_definition.gd")
const Motion = preload("res://shared/character_motion.gd")

# Identity/definition/ownership are immutable by contract. A runtime ID
# is never an account ID or a future persistent roster identifier.
var id: String
var definition: Definition
var owner_account_id: String
var hero_slot: int
var world_id: String
var facing := 0.0
var ready := false
# Physical state belongs to this lifetime, not to whichever session controls it.
var animation_speed := 0.0
var recover_after_edit := false
var last_safe: Variant
var motion: Motion
var _stationary_position: Vector3
var _closed := false

# There is no second authoritative position for a moving entity.
var position: Vector3:
	get:
		return motion.position if motion != null else _stationary_position


func _init(identifier: String, template: Definition, world: String, at: Vector3, owner: String, slot: int = -1, placed_motion: Motion = null) -> void:
	id = identifier
	definition = template
	world_id = world
	owner_account_id = owner
	hero_slot = slot
	if template.kind == Definition.HERO:
		motion = Motion.new()
		motion.position = at
	else:
		motion = placed_motion
		if motion != null:
			last_safe = at
		_stationary_position = at
		ready = true


func close() -> void:
	if _closed:
		return
	_closed = true
	ready = false
	if motion != null:
		motion.close()
