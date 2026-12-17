extends RefCounted

const Definition = preload("res://shared/entities/entity_definition.gd")
const Entity = preload("res://applications/server/world/runtime_entity.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Motion = preload("res://shared/character_motion.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
const Squad = preload("res://applications/server/world/hero_squad.gd")

var _entities: Dictionary[String, Entity] = {}
var _hero_slots: Dictionary = {} # account ID -> slot -> runtime ID
var _next_id := 1
var _closed := false


# Heroes reserve a pending lifetime before the observer's bounded spawn
# search (streamed collisions may not exist yet). NPCs and monsters must
# already have known terrain and a physically supported landing. An explicit
# profile opts a non-Hero into mobility; static fixtures remain unchanged.
func spawn(definition: Definition, world_id: String, position: Vector3, owner_account_id: String = "", store: Store = null, slot: int = -1, mobile_profile: Profile = null) -> Entity:
	if _closed or definition == null or not definition.is_valid() or world_id.is_empty() or not position.is_finite():
		return null
	if position.x < 0.0 or position.y < 0.0 or position.z < 0.0:
		return null
	if store != null:
		var extent: Vector3i = store.terrain.extent()
		if position.x >= extent.x or position.z >= extent.z or position.y > extent.y + 2.0:
			return null
	var placed_motion: Motion
	if definition.kind == Definition.HERO:
		if owner_account_id.is_empty() or mobile_profile != null:
			return null
		# Legacy single-Hero callers reserve slot zero until the squad
		# entry path is integrated. All slots are server-selected.
		if slot == -1:
			slot = 0
		if slot < 0 or slot >= Squad.SIZE or _hero_slots.get(owner_account_id, {}).has(slot):
			return null
	else:
		if slot != -1 or not owner_account_id.is_empty() or store == null or not store.region_known(position):
			return null
		if mobile_profile != null and not mobile_profile.valid():
			return null
		var probe := Motion.new()
		if mobile_profile != null:
			probe.configure_capsule(mobile_profile.radius, mobile_profile.height, mobile_profile.step_height, mobile_profile.floor_normal)
		probe.attach(store.physics.space)
		if not probe.place(position):
			probe.close()
			return null
		position = probe.position
		if mobile_profile == null:
			probe.close()
		else:
			placed_motion = probe
	var identifier := "entity-%d" % _next_id
	_next_id += 1
	var entity := Entity.new(identifier, definition, world_id, position, owner_account_id, slot, placed_motion)
	_entities[identifier] = entity
	if definition.kind == Definition.HERO:
		if not _hero_slots.has(owner_account_id):
			_hero_slots[owner_account_id] = {}
		_hero_slots[owner_account_id][slot] = identifier
	return entity


# Reserve exactly three independent pending lifetimes, or none. The caller
# must safely place all three before publishing readiness to clients.
func reserve_squad(definition: Definition, world_id: String, positions: Array[Vector3], owner: String, store: Store = null, active_mask: int = 7) -> Squad:
	if _closed or definition == null or definition.kind != Definition.HERO or owner.is_empty() or positions.size() != Squad.SIZE or _hero_slots.has(owner):
		return null
	var ids: Array[String] = []
	for slot in range(Squad.SIZE):
		var entity := spawn(definition, world_id, positions[slot], owner, store, slot)
		if entity == null:
			for id in ids:
				remove(id)
			return null
		ids.append(entity.id)
	return Squad.new(owner, ids, active_mask)


func hero_at(owner: String, slot: int) -> Entity:
	return get_entity(_hero_slots.get(owner, {}).get(slot, ""))


func release_squad(squad: Squad) -> void:
	if squad == null:
		return
	for slot in range(Squad.SIZE):
		var entity := hero_at(squad.account_id, slot)
		if entity != null and entity.id == squad.hero_id(slot):
			remove(entity.id)


func get_entity(id: String) -> Entity:
	return _entities.get(id)


func remove(id: String) -> void:
	var entity: Entity = _entities.get(id)
	if entity == null:
		return
	_entities.erase(id)
	if entity.definition.kind == Definition.HERO:
		var slots: Dictionary = _hero_slots.get(entity.owner_account_id, {})
		slots.erase(entity.hero_slot)
		if slots.is_empty():
			_hero_slots.erase(entity.owner_account_id)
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
