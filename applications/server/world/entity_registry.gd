extends RefCounted

const Definition = preload("res://shared/entities/entity_definition.gd")
const Entity = preload("res://applications/server/world/runtime_entity.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Motion = preload("res://shared/character_motion.gd")

var _entities: Dictionary[String, Entity] = {}
var _next_id := 1
var _closed := false


# Heroes reserve a pending lifetime before the observer's bounded spawn
# search (streamed collisions may not exist yet). Static fixtures must
# already have known terrain and a physically supported landing.
func spawn(definition: Definition, world_id: String, position: Vector3, owner_account_id: String = "", store: Store = null) -> Entity:
	if _closed or definition == null or not definition.is_valid() or world_id.is_empty() or not position.is_finite():
		return null
	if position.x < 0.0 or position.y < 0.0 or position.z < 0.0:
		return null
	if store != null:
		var extent: Vector3i = store.terrain.extent()
		if position.x >= extent.x or position.z >= extent.z or position.y > extent.y + 2.0:
			return null
	if definition.kind == Definition.HERO:
		if owner_account_id.is_empty():
			return null
		# v0.0.14 exposes just one Hero per account.
		for existing: Entity in _entities.values():
			if existing.owner_account_id == owner_account_id:
				return null
	else:
		if not owner_account_id.is_empty() or store == null or not store.region_known(position):
			return null
		var probe := Motion.new()
		probe.attach(store.physics.space)
		var placed := probe.place(position)
		position = probe.position
		probe.close()
		if not placed:
			return null
	var identifier := "entity-%d" % _next_id
	_next_id += 1
	var entity := Entity.new(identifier, definition, world_id, position, owner_account_id)
	_entities[identifier] = entity
	return entity


func get_entity(id: String) -> Entity:
	return _entities.get(id)


func remove(id: String) -> void:
	var entity: Entity = _entities.get(id)
	if entity == null:
		return
	_entities.erase(id)
	entity.close()


func in_world(world_id: String) -> Array[Entity]:
	var result: Array[Entity] = []
	for entity: Entity in _entities.values():
		if entity.world_id == world_id:
			result.append(entity)
	return result


func size() -> int:
	return _entities.size()


func close() -> void:
	_closed = true
	for id: String in _entities.keys():
		remove(id)
