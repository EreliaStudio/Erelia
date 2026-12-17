extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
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
var tick := 0
var bytes: PackedByteArray
var stone: int


func _initialize() -> void:
	call_deferred("_run")


func _finish(reason: String = "") -> void:
	for motor in motors:
		motor.close()
	if follower != null:
		follower.close()
	registry.close()
	nav.close()
	store.shutdown()
	if not reason.is_empty():
		push_error("SHARED_LOCOMOTION: " + reason)
		quit(1)
	else:
		print("SHARED_LOCOMOTION_PASSED")
		quit()


func _put(x: int, y: int, z: int) -> void:
	bytes.encode_u16(Chunk.index(Vector3i(x, y, z)) * 2, stone)


func _publish() -> void:
	store._publish(Vector3i.ZERO, bytes, Chunk.wire(bytes), store.geometry.faces(bytes))


func _spawn(kind: String, at: Vector3, profile: Profile = null) -> Entity:
	return registry.spawn(Definition.new(kind, kind, kind, kind.capitalize()), "world", at, "", store, -1, profile)


func _hero(owner: String, at: Vector3) -> Entity:
	var hero := registry.spawn(Definition.new("hero", Definition.HERO, "hero", "Hero"), "world", at, owner, store)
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
	_publish()
	await physics_frame
	await physics_frame
	nav.attach_region("world", store)
	var small_profile := Profile.new(0.20, 1.4, 0.6)
	var npc := _spawn(Definition.NPC, Vector3(3.5, 1.04, 4.5), small_profile)
	var monster := _spawn(Definition.MONSTER, Vector3(5.5, 1.04, 5.5), Profile.new())
	var static_npc := _spawn(Definition.NPC, Vector3(4.5, 1.04, 6.5))
	if npc == null or monster == null or static_npc == null or static_npc.motion != null:
		_finish("mobile and stationary creation")
		return
	var actual_profile := npc.motion.navigation_profile()
	if not is_equal_approx(actual_profile.radius, small_profile.radius) or not is_equal_approx(actual_profile.height, small_profile.height) or actual_profile.step_height != small_profile.step_height or _spawn(Definition.MONSTER, Vector3(4.5, 1.04, 7.5), Profile.new(0.9)) != null:
		_finish("physical profile validation")
		return
	var npc_motor := _motor(npc)
	var monster_motor := _motor(monster)
	# A companion uses the same motor as an escort/pursuer. The policy
	# supplies its own formation and the entity's normal physical body.
	var hero := _hero("owner", Vector3(4.5, 1.04, 2.5))
	if hero == null:
		_finish("Hero placement")
		return
	follower = Follower.new(hero, store, nav)
	npc.facing = 0.0
	for i in range(180):
		await _next()
		npc_motor.step(Vector3(6.5, 1.003, 5.5), tick, 0.25)
		follower.step(npc, 0, true, tick)
		if npc_motor.status == "arrived" and hero.position.distance_to(npc.position) < 2.7:
			break
	if npc_motor.status != "arrived" or hero.position.distance_to(npc.position) > 2.7:
		_finish("same motor escort and companion arrival")
		return
	var held := hero.position
	follower.step(npc, 0, false, tick + 1)
	if follower.status != "stay" or hero.position.distance_to(held) > 0.03:
		_finish("Stay cancels and holds")
		return
	# Pursue a changing target. The target moves to the opposite side of the
	# wall; the monster must use a certified detour through the opening.
	var target := _hero("target-owner", Vector3(11.5, 1.04, 5.5))
	if target == null:
		_finish("pursuit target placement")
		return
	var destination := target.position
	var farthest_z := monster.position.z
	var searches_before: int = nav.stats().searches
	var moved_during_search := false
	var moved_target := false
	for i in range(1800):
		await _next()
		if not moved_during_search and nav.stats().queued > 0:
			destination = Vector3(12.5, 1.003, 8.5)
			moved_during_search = true
		if not moved_target and monster.position.z > 10.5:
			destination = Vector3(12.5, 1.003, 7.5)
			moved_target = true
		var target_direction := Vector2(destination.x - target.position.x, destination.z - target.position.z)
		target.motion.step(target_direction.limit_length(Motion.SPEED * Motor.TICK) / (Motion.SPEED * Motor.TICK), false, Motor.TICK)
		var previous := monster.position
		monster_motor.step(target.position, tick, 0.35)
		var after := monster.position
		monster_motor.step(target.position, tick, 0.35)
		if monster.position != after or previous.distance_to(after) > 0.10:
			_finish("duplicate motion tick or nonphysical step")
			return
		farthest_z = maxf(farthest_z, after.z)
		if after.x >= 8.0 and after.x < 9.0 and after.z < 10.95:
			_finish("monster crossed solid wall")
			return
		if moved_target and monster_motor.status == "arrived":
			break
	if not moved_during_search or not moved_target or monster_motor.status != "arrived" or farthest_z < 11.0 or nav.stats().searches <= searches_before or nav.stats().searches - searches_before > 3:
		_finish("detour failed: %s %s searches=%s" % [monster.position, monster_motor.status, nav.stats().searches])
		return
	# Same XZ at a different floor is not arrival. Unreachable goals have a
	# bounded search rather than a query every fixed tick.
	var unreachable := monster.position + Vector3.UP * 5.0
	var search_count: int = nav.stats().searches
	for i in range(150):
		await _next()
		monster_motor.step(unreachable, tick, 0.35)
		if monster_motor.status == "arrived":
			_finish("false arrival on another floor")
			return
	if nav.stats().searches - search_count > 8:
		_finish("unbounded retry")
		return
	# Stop cancels pending path, no stored target can drive an idle actor.
	await _next()
	held = monster.position
	monster_motor.idle(tick)
	for i in range(15):
		await _next()
		monster_motor.idle(tick)
	if monster.position.distance_to(held) > 0.03 or nav.stats().queued != 0 or nav.stats().results != 0:
		_finish("target cancellation or idle movement")
		return
	# Cancel an in-flight request after target loss. The actual service
	# must release the owner's queue and never publish an obsolete route.
	var queued := false
	for i in range(120):
		await _next()
		monster_motor.step(monster.position + Vector3.UP * 5.0, tick, 0.35)
		if nav.stats().queued > 0:
			queued = true
			break
	if not queued:
		_finish("pending request fixture")
		return
	tick += 1
	monster_motor.idle(tick)
	if nav.stats().queued != 0 or nav.stats().results != 0:
		_finish("target loss did not cancel pending request")
		return
	# A dirty/unloaded chunk invalidates a certified segment immediately.
	var before_segment := monster.position
	await _next()
	monster_motor.step(Vector3(13.5, 1.003, 7.5), tick, 0.15)
	for i in range(12):
		await _next()
		monster_motor.step(Vector3(13.5, 1.003, 7.5), tick, 0.15)
	if monster.position.distance_to(before_segment) <= 0.02:
		_finish("invalidation fixture did not start a walk")
		return
	held = monster.position
	store._unload(Vector3i.ZERO)
	await _next()
	monster_motor.step(Vector3(13.5, 1.003, 7.5), tick, 0.15)
	if monster.position != held or monster_motor.status != "waiting":
		_finish("unknown terrain did not stop movement")
		return
	monster_motor.close()
	registry.remove(monster.id)
	if monster.motion.is_attached():
		_finish("physical body leaked")
		return
	print("SHARED_LOCOMOTION_METRICS ", JSON.stringify({"detour_z": farthest_z, "navigation": nav.stats()}))
	_finish()
