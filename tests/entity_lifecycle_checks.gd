extends RefCounted

const Registry = preload("res://applications/server/world/entity_registry.gd")
const Definition = preload("res://shared/entities/entity_definition.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Stream = preload("res://applications/server/world/exploration_stream.gd")
const Session = preload("res://applications/server/session.gd")
const Squad = preload("res://applications/server/world/hero_squad.gd")


static func run(store: Store, at: Vector3) -> String:
	var registry := Registry.new()
	var error := _check(registry, store, at)
	if error.is_empty():
		error = _squad_checks(registry, store, at)
	registry.close()
	if registry.size() != 0:
		return "registry shutdown left live entities"
	if error.is_empty():
		print("ENTITY_LIFECYCLE_CHECKS_PASSED")
	return error


static func _check(registry: Registry, store: Store, at: Vector3) -> String:
	var hero := Definition.new("hero", Definition.HERO, "hero", "Same label")
	var monster := Definition.new("goblin", Definition.MONSTER, "goblin", "Same label")
	var npc := Definition.new("merchant", Definition.NPC, "merchant", "Same label")
	var malformed := Definition.new("../invalid", "unknown", "", "Hero")
	if registry.spawn(malformed, "test", at, "account-a", store) != null or registry.spawn(hero, "test", Vector3(NAN, 1, 0), "account-a", store) != null:
		return "invalid definition or nonfinite position accepted"
	if registry.spawn(hero, "test", at, "", store) != null or registry.spawn(monster, "test", at, "account-a", store) != null:
		return "invalid ownership accepted"
	if registry.spawn(monster, "test", at) != null or registry.spawn(npc, "test", at + Vector3.UP * 4.0, "", store) != null:
		return "unsupported static spawn accepted"
	var first := registry.spawn(hero, "test", at, "account-a", store)
	var second := registry.spawn(hero, "test", at, "account-b", store)
	var wild := registry.spawn(monster, "test", at, "", store)
	var merchant := registry.spawn(npc, "test", at, "", store)
	if first == null or second == null or wild == null or merchant == null:
		return "valid entity spawn rejected"
	if registry.size() != 4 or registry.in_world("test").size() != 4 or first.id == second.id or wild.id == merchant.id or first.id == "account-a":
		return "runtime entity identity collision"
	if first.ready or second.ready or not wild.ready or wild.motion != null or merchant.motion != null:
		return "pending Hero or stationary fixture lifetime invalid"
	if registry.spawn(hero, "test", at, "account-a", store) != null:
		return "duplicate owned Hero accepted"
	var observer := Observer.new(first)
	observer.reset("test", at, store)
	if observer.motion != first.motion or not observer.motion.place(at):
		return "observer does not use authoritative entity motion"
	observer.ready = true
	if observer.position != first.position or not first.ready:
		return "observer state diverged from entity"
	var stream := Stream.new()
	# Exercise the exact server input guard without introducing a second physics body.
	stream._entities = registry
	var session := Session.new(WebSocketPeer.new())
	session.opened = true
	session.account_id = "account-b"
	stream._observers[session] = observer
	var command := {"x": 1.0, "z": 0.0, "jump": false}
	if stream.input(session, command) != "not_exploring":
		return "another account controlled the Hero"
	session.account_id = "account-a"
	if not stream.input(session, command).is_empty():
		return "owner input rejected"
	command["entity_id"] = second.id
	if stream.input(session, command) != "invalid_arguments":
		return "client-selected entity accepted"
	stream._observers.clear()
	var original_id := first.id
	var original_epoch := observer.epoch
	observer.reset("other-world", at, store)
	if first.id != original_id or first.world_id != "other-world" or observer.epoch == original_epoch or first.ready or registry.in_world("other-world").size() != 1:
		return "World transfer changed identity or retained old control epoch"
	registry.remove(original_id)
	registry.remove(original_id)
	if registry.get_entity(original_id) != null or first.ready or first.motion._body.is_valid():
		return "entity removal leaked its physics body"
	for i in range(24):
		var replacement := registry.spawn(hero, "test", at, "account-a", store)
		if replacement == null or replacement.id == original_id:
			return "reconnect reused identity or failed duplicate cleanup"
		original_id = replacement.id
		registry.remove(replacement.id)
	if registry.size() != 3:
		return "repeated lifetimes leaked registry records"
	return ""

# Exercise ownership, transactional reservation, stale control input and
# lifetime cleanup on the same real collision fixture as the old checks.
static func _squad_checks(registry: Registry, store: Store, at: Vector3) -> String:
	var hero := Definition.new("hero", Definition.HERO, "hero", "Same label")
	var monster := Definition.new("monster", Definition.MONSTER, "monster", "Monster")
	var owner := "squad-account"
	var before := registry.size()
	var positions: Array[Vector3] = [at, at + Vector3.RIGHT, at + Vector3.BACK]
	var invalid: Array[Vector3] = [positions[0], positions[1], Vector3(NAN, 1, 0)]
	if registry.reserve_squad(hero, "test", invalid, owner, store) != null or registry.size() != before:
		return "partial squad reservation leaked"
	for slot in range(Squad.SIZE):
		if registry.hero_at(owner, slot) != null:
			return "partial squad reservation leaked slot"
	if registry.reserve_squad(monster, "test", positions, owner, store) != null:
		return "non-Hero reserved as squad"
	var squad := registry.reserve_squad(hero, "test", positions, owner, store)
	if squad == null or registry.size() != before + 3 or registry.reserve_squad(hero, "test", positions, owner, store) != null:
		return "three-slot reservation or duplicate-squad guard failed"
	var seen := {}
	for slot in range(Squad.SIZE):
		var entity := registry.hero_at(owner, slot)
		if entity == null or entity.hero_slot != slot or entity.id != squad.hero_id(slot) or seen.has(entity.id) or entity.ready:
			return "squad identity, slot or pending state invalid"
		seen[entity.id] = true
		entity.motion.attach(store.physics.space)
		if not entity.motion.place(positions[slot]):
			return "test squad physical placement failed"
		entity.ready = true
		entity.last_safe = entity.position
	if registry.spawn(hero, "test", at, owner, store, 3) != null or registry.spawn(hero, "test", at, owner, store, 1) != null or registry.spawn(monster, "test", at, "", store, 0) != null:
		return "invalid, duplicate or static slot accepted"
	var first := registry.hero_at(owner, 0)
	var second := registry.hero_at(owner, 1)
	var third := registry.hero_at(owner, 2)
	var observer := Observer.new(first)
	observer.reset_inputs()
	var old_epoch := observer.epoch
	var movement := {"epoch": old_epoch, "sequence": 1, "x": 1.0, "z": 0.0, "jump": false}
	if not observer.enqueue(movement).is_empty() or observer.pending_count() != 1:
		return "pre-switch command did not enqueue"
	first.motion.vertical = 2.0
	first.motion.grounded = false
	first.facing = 0.75
	first.animation_speed = 3.0
	var first_at := first.position
	var second_at := second.position
	var first_body := first.motion._body
	var second_body := second.motion._body
	var old_revision := squad.revision
	if not squad.set_mode(0, Squad.Mode.STAY, old_revision).is_empty() or squad.select(1, old_revision) != "stale_squad":
		return "squad stale revision accepted"
	if not squad.select(1, squad.revision).is_empty() or squad.controlled_id() != second.id or not observer.bind_controlled(second).is_empty():
		return "owned control binding failed"
	if observer.controlled != second or observer.epoch == old_epoch or observer.pending_count() != 0 or observer.enqueue(movement) != "stale_movement":
		return "stale control input survived handoff"
	if first.position != first_at or second.position != second_at or first.motion._body != first_body or second.motion._body != second_body or first.motion.vertical != 2.0 or first.motion.grounded or first.facing != 0.75 or first.animation_speed != 3.0 or squad.mode(0) != Squad.Mode.STAY:
		return "control switch altered independent physical or preference state"
	var stream := Stream.new()
	stream._entities = registry
	var session := Session.new(WebSocketPeer.new())
	session.opened = true
	session.account_id = "account-b"
	stream._observers[session] = observer
	var next := {"epoch": observer.epoch, "sequence": 1, "x": 0.0, "z": 1.0, "jump": false}
	if stream.input(session, next) != "not_exploring":
		return "another account injected control after switch"
	session.account_id = owner
	if stream.input(session, {"x": 1.0, "z": 0.0, "jump": false}) != "sequenced_movement_required" or not stream.input(session, next).is_empty():
		return "switch did not enforce new sequenced control stream"
	stream._observers.clear()
	var alien := registry.hero_at("account-b", 0)
	alien.motion.attach(store.physics.space)
	if not alien.motion.place(at + Vector3(2, 0, 0)):
		return "alien test Hero could not be placed"
	alien.ready = true
	if observer.bind_controlled(alien) != "invalid_control_target":
		return "ready alien Hero control binding accepted"
	third.world_id = "other-world"
	if observer.bind_controlled(third) != "invalid_control_target":
		return "cross-world Hero control binding accepted"
	third.world_id = "test"
	third.ready = false
	if observer.bind_controlled(third) != "invalid_control_target":
		return "unready Hero control binding accepted"
	third.ready = true
	observer.portal_pending = true
	if observer.bind_controlled(third) != "invalid_control_target":
		return "control switch accepted during transfer"
	observer.portal_pending = false
	if not squad.select(2, squad.revision).is_empty() or not observer.bind_controlled(third).is_empty() or observer.controlled != third or observer.pending_count() != 0:
		return "third Hero switch failed"
	registry.release_squad(squad)
	registry.release_squad(squad)
	if registry.size() != before or first.motion._body.is_valid() or second.motion._body.is_valid() or third.motion._body.is_valid():
		return "squad cleanup leaked a lifetime or physics body"
	var replacement := registry.reserve_squad(hero, "test", positions, owner, store)
	if replacement == null:
		return "reconnect squad reservation failed"
	for slot in range(Squad.SIZE):
		if seen.has(replacement.hero_id(slot)):
			return "squad lifetime identity reused"
	registry.release_squad(squad)
	if registry.size() != before + 3:
		return "old squad removed replacement lifetimes"
	registry.release_squad(replacement)
	print("HERO_SQUAD_OWNERSHIP_CHECKS_PASSED")
	return ""
