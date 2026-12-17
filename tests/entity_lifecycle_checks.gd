extends RefCounted

const Registry = preload("res://applications/server/world/entity_registry.gd")
const Definition = preload("res://shared/entities/entity_definition.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Stream = preload("res://applications/server/world/exploration_stream.gd")
const Session = preload("res://applications/server/session.gd")


static func run(store: Store, at: Vector3) -> String:
	var registry := Registry.new()
	var error := _check(registry, store, at)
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
