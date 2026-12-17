extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
const Monster = preload("res://applications/server/world/monster_controller.gd")
const Behavior = preload("res://shared/entities/monster_behavior.gd")
const Motor = preload("res://applications/server/world/navigation/locomotion_controller.gd")
const Follower = preload("res://applications/server/world/follower_controller.gd")
const Registry = preload("res://applications/server/world/entity_registry.gd")
const Definition = preload("res://shared/entities/entity_definition.gd")
const Motion = preload("res://shared/character_motion.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
const Entity = preload("res://applications/server/world/runtime_entity.gd")

var store := Store.new()
var nav := Navigation.new()
var registry := Registry.new()
var motors: Array[Motor] = []
var follower: Follower
var controller: Monster
var tick := 0
var bytes: PackedByteArray
var stone: int


func _initialize() -> void:
	call_deferred("_run")


func _finish(reason: String = "") -> void:
	if controller != null:
		controller.close()
	for motor in motors:
		motor.close()
	if follower != null:
		follower.close()
	registry.close()
	nav.close()
	store.shutdown()
	if not reason.is_empty():
		push_error("MONSTER_BEHAVIOR: " + reason)
		quit(1)
	else:
		print("MONSTER_BEHAVIOR_PASSED")
		quit()


func _put(x: int, y: int, z: int) -> void:
	bytes.encode_u16(Chunk.index(Vector3i(x, y, z)) * 2, stone)


func _publish() -> void:
	store._publish(Vector3i.ZERO, bytes, Chunk.wire(bytes), store.geometry.faces(bytes))


func _spawn(kind: String, at: Vector3, profile: Profile = null) -> Entity:
	return registry.spawn(Definition.new(kind, kind, kind, kind.capitalize()), "world", at, "", store, -1, profile)


func _hero(owner: String, at: Vector3, slot: int = 0) -> Entity:
	var hero := registry.spawn(Definition.new("hero", Definition.HERO, "hero", "Hero"), "world", at, owner, store, slot)
	if hero == null:
		return null
	hero.motion.attach(store.physics.space)
	if not hero.motion.place(at):
		registry.remove(hero.id)
		return null
	hero.ready = true
	return hero


func _motor(entity: Entity) -> Motor:
	var motor := Motor.new(entity, store, nav)
	motors.append(motor)
	return motor


func _next() -> void:
	tick += 1
	nav.service(Time.get_ticks_usec() + 3000)
	await physics_frame


func _run() -> void:
	var catalog := Chunk.catalog("res://content")
	stone = catalog.codes["voxels/stone-block.json"]
	store.geometry = Geometry.new()
	if not store.geometry.configure("res://content", catalog.references).is_empty():
		_finish("catalog")
		return
	store.terrain.dimensions = Vector3i(16, 16, 16)
	bytes = Chunk.empty()
	for x in range(16):
		for z in range(16):
			_put(x, 0, z)
	# Three-block-high wall, with a walkable opening at its far end.
	for z in range(11):
		for y in range(1, 4):
			_put(8, y, z)
	# A second physical floor above the origin, with ample head clearance.
	for x in range(4, 7):
		for z in range(4, 7):
			_put(x, 4, z)
	_publish()
	await physics_frame
	await physics_frame
	nav.attach_region("world", store)
	var monster := _spawn(Definition.MONSTER, Vector3(5.5, 1.04, 5.5), Profile.new())
	var hero := _hero("visible", Vector3(5.5, 1.04, 9.5))
	var rear := _hero("rear", Vector3(5.5, 1.04, 3.5))
	var hidden := _hero("hidden", Vector3(11.5, 1.04, 5.5))
	var config := Behavior.defaults()
	config.patrol_offsets = []
	config.alert_seconds = 0.0
	config.loss_seconds = 0.2
	config.search_seconds = 0.5
	config.vision_angle = 180.0
	if not Behavior.validate(config).is_empty() or monster == null or hero == null or rear == null or hidden == null:
		_finish("fixture or config")
		return
	controller = Monster.new(monster, store, nav, config)
	if not controller.can_see(hero) or controller.can_see(rear) or controller.can_see(hidden):
		_finish("FOV or authoritative wall LOS")
		return
	store._dirty[Vector3i.ZERO] = true
	if controller.can_see(hero):
		_finish("dirty/unknown collision must occlude")
		return
	store._dirty.erase(Vector3i.ZERO)
	hero.world_id = "other-world"
	if controller.can_see(hero):
		_finish("wrong World visible")
		return
	hero.world_id = "world"
	var heroes: Array[Entity] = [rear, hidden, hero]
	var home := monster.position
	for i in range(240):
		await _next()
		var previous := monster.position
		controller.step(heroes, tick)
		if previous.distance_to(monster.position) > 0.10:
			_finish("nonphysical chase")
			return
		if controller.target == hero and monster.position.distance_to(hero.position) < 1.6:
			break
	if controller.target != hero or monster.position.distance_to(hero.position) > 1.6 or monster.position.distance_to(home) < 1.0:
		_finish("chase failed %s state %s" % [monster.position, controller.state])
		return
	# A second visible Hero may be closer, but must not steal a retained target.
	var rival := _hero("visible", monster.position + Vector3(0.1, 0.04, 0.75), 1)
	if rival == null:
		_finish("rival placement")
		return
	heroes.append(rival)
	for i in range(24):
		await _next()
		controller.step(heroes, tick)
		if controller.target != hero:
			_finish("target thrashing")
			return
	registry.remove(rival.id)
	heroes.erase(rival)
	# A target outside the current World cannot be retained even between decisions.
	hero.world_id = "other-world"
	for i in range(240):
		await _next()
		controller.step(heroes, tick)
		if controller.target == hero:
			_finish("cross-world target retained")
			return
		if monster.position.distance_to(home) < 0.7:
			break
	if monster.position.distance_to(home) > 0.7 or controller.decisions > 45:
		_finish("home return or decision budget")
		return
	# Fresh state at supported home: a target on an upper floor must be
	# rejected by collision even with a full spherical field of view.
	controller.close()
	config.vision_angle = 360.0
	controller = Monster.new(monster, store, nav, config)
	var upper := _hero("upper", Vector3(5.5, 5.04, 5.5))
	if upper == null or controller.can_see(upper):
		_finish("stacked floor visibility")
		return
	controller.close()
	config.vision_angle = 120.0
	controller = Monster.new(monster, store, nav, config)
	monster.facing = 0.0
	hero.world_id = "world"
	hero.motion.place(Vector3(5.5, 1.04, 9.5))
	heroes = [hero]
	for i in range(48):
		await _next()
		controller.step(heroes, tick)
		if controller.state == Monster.State.CHASE:
			break
	if controller.state != Monster.State.CHASE:
		_finish("second acquisition")
		return
	var remembered := controller.last_seen
	# Fixture relocation represents the target leaving the cone; the
	# monster itself is never repositioned by the test.
	if not hero.motion.place(Vector3(5.5, 1.04, 2.5)):
		_finish("loss fixture placement")
		return
	var searched := false
	var returned := false
	for i in range(180):
		await _next()
		controller.step(heroes, tick)
		if controller.last_seen != remembered:
			_finish("hidden target leaked live coordinates")
			return
		searched = searched or controller.state == Monster.State.SEARCH_LAST_SEEN
		returned = returned or controller.state == Monster.State.RETURN_HOME
		if searched and returned:
			break
	if not searched or not returned:
		_finish("last-seen expiry transition")
		return
	controller.close()
	# Patrol on a fresh controller with a nearby Hero outside its vision.
	config.vision_distance = 1.0
	config.patrol_offsets = [[2, 0, 0]]
	controller = Monster.new(monster, store, nav, config)
	var patrol_origin := monster.position
	var blocker := _spawn(Definition.NPC, patrol_origin + Vector3(0.9, 0.04, 0))
	if blocker == null:
		_finish("avoidance fixture")
		return
	var neighbors: Array[Entity] = [blocker]
	var lateral := 0.0
	for i in range(240):
		await _next()
		controller.step(heroes, tick, neighbors)
		lateral = maxf(lateral, absf(monster.position.z - patrol_origin.z))
		if monster.position.distance_to(blocker.position) < 0.45:
			_finish("soft avoidance allowed overlap")
			return
		if monster.position.x - patrol_origin.x > 1.3:
			break
	if controller.state != Monster.State.PATROL or monster.position.x - patrol_origin.x <= 1.3 or lateral < 0.35:
		_finish("patrol did not walk")
		return
	_finish()
