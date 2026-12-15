extends SceneTree

const Registry = preload("res://applications/server/world/world_registry.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var path := OS.get_environment("TEST_WORLD_UNIT_STATE")
	var registry := Registry.new()
	if registry.initialize("res://content/worlds.json", path, "unit", "frontier-fixture") != OK:
		_fail("initialize")
		return
	if registry.seed_for("world-1") != "420262a761e915e2aa76ce2020d9108476b0a89d54e78b83cbee9d542fd93c27":
		_fail("stable seed")
		return
	if registry.seed_for("world-1") == registry.seed_for("world-2"):
		_fail("different World IDs")
		return
	if await registry.join("account", "Player") != OK or registry.player("account").world_id != "world-1":
		_fail("initial membership")
		return
	if await registry.travel("account", "world-2", Vector3(100.5, 8.0, 100.5)) != "world_locked" or (await registry.complete_grand_dungeon("world-2")).get("error") != "world_locked":
		_fail("locked World")
		return
	if not await _rollback(registry, path):
		_fail("failed site event must roll back the floor unlock")
		return
	if (await registry.complete_grand_dungeon("world-1")).get("unlocked") != "world-2" or not (await registry.complete_grand_dungeon("world-1")).is_empty():
		_fail("unlock idempotence")
		return
	if await registry.travel("account", "world-2", Vector3(100.5, 8.0, 100.5)) != "" or registry.presence("world-1").size() != 0 or registry.presence("world-2") != ["Player"]:
		_fail("transfer membership")
		return
	registry.checkpoint("account", "world-2", Vector3(130.5, 9.0, 131.5))
	registry.leave("account")
	registry.flush_positions()
	var restored := Registry.new()
	if restored.initialize("res://content/worlds.json", path, "unit", "frontier-fixture") != OK or await restored.join("account", "Player") != OK or restored.player("account").world_id != "world-2":
		_fail("restore state")
		return
	if not restored.world("world-1").completed.has("grand") or not restored.world("world-1").exit_open:
		_fail("restore grand dungeon and unlocked portal together")
		return
	if restored.player("account").saved_position != Vector3(130.5, 9.0, 131.5):
		_fail("restore position checkpoint")
		return
	var new_checkpoint := Vector3(101.5, 8.0, 102.5)
	if await restored.travel("account", "world-1", Vector3(10.5, 8.0, 10.5)) != "" or await restored.travel("account", "world-2", new_checkpoint) != "":
		_fail("checkpoint travel fixture")
		return
	restored.leave("account")
	if await restored.join("account", "Player") != OK or restored.player("account").saved_position != new_checkpoint:
		_fail("travel replaces the old checkpoint with a required arrival")
		return
	var arrival := Vector3(12.5, 15.0, 27.5)
	if await restored.travel("account", "world-1", Vector3(INF, 0.0, 0.0)) != "invalid_arrival" or restored.player("account").world_id != "world-2":
		_fail("reject invalid arrival without changing membership")
		return
	if await restored.travel("account", "world-1", arrival) != "" or restored.player("account").saved_position != arrival:
		_fail("arrival updates live membership and position")
		return
	restored.leave("account")
	var arrival_restored := Registry.new()
	if arrival_restored.initialize("res://content/worlds.json", path, "unit", "frontier-fixture") != OK or await arrival_restored.join("account", "Player") != OK:
		_fail("restart after arrival")
		return
	if arrival_restored.player("account").world_id != "world-1" or arrival_restored.player("account").saved_position != arrival:
		_fail("restore destination and arrival together")
		return
	if await arrival_restored.travel("account", "world-3", Vector3(20.0, 8.0, 20.0)) != "world_locked" or arrival_restored.player("account").saved_position != arrival:
		_fail("locked arrival preserves checkpoint")
		return
	if (await arrival_restored.complete_grand_dungeon("world-2")).get("unlocked") != "world-3":
		_fail("unlock third World")
		return
	if await arrival_restored.travel("account", "world-3", Vector3(20.0, 8.0, 20.0)) != "invalid_transition" or arrival_restored.player("account").saved_position != arrival:
		_fail("non-adjacent arrival preserves checkpoint")
		return
	var return_arrival := Vector3(41.5, 8.0, 43.5)
	if await arrival_restored.travel("account", "world-2", return_arrival) != "":
		_fail("forward arrival after backward transfer")
		return
	arrival_restored.leave("account")
	if await arrival_restored.join("account", "Player") != OK or arrival_restored.player("account").world_id != "world-2" or arrival_restored.player("account").saved_position != return_arrival:
		_fail("forward arrival restored on reconnect")
		return
	arrival_restored.leave("account")
	var incompatible := Registry.new()
	if incompatible.initialize("res://content/worlds.json", path, "unit", "other-seed") == OK:
		_fail("reject changed seed")
		return
	var isolated := Registry.new()
	if isolated.initialize("res://content/worlds.json", path + ".other", "other", "other-seed") != OK or isolated.seed_for("world-1") == registry.seed_for("world-1") or isolated.catalog()[1]["unlocked"]:
		_fail("isolated server and seed")
		return
	var migration_path := path.get_base_dir().path_join("legacy.sqlite3")
	var legacy := FileAccess.open(migration_path.get_basename() + ".json", FileAccess.WRITE)
	if legacy == null:
		_fail("legacy fixture")
		return
	legacy.store_string(JSON.stringify({"version": 1, "server_id": "legacy", "seed": "frontier-fixture", "unlocked": ["world-1", "world-2"], "players": {"old": "world-2"}}))
	legacy.close()
	var migrated := Registry.new()
	if migrated.initialize("res://content/worlds.json", migration_path, "legacy", "frontier-fixture") != OK:
		_fail("legacy import")
		return
	if await migrated.join("old", "Old") != OK or migrated.player("old").world_id != "world-2" or not migrated.catalog()[1]["unlocked"]:
		_fail("migration data")
		return
	print("WORLD_UNIT_TESTS_PASSED")
	quit()


func _rollback(registry: Registry, path: String) -> bool:
	var db := registry._state._open()
	if db == null:
		return false
	var installed: bool = db.query("CREATE TRIGGER reject_event BEFORE INSERT ON site_events BEGIN SELECT RAISE(ABORT,'expected test failure'); END;")
	db.close_db()
	if not installed:
		return false
	var result := await registry.complete_grand_dungeon("world-1")
	if result.get("error") != "storage_unavailable" or registry.is_unlocked("world-2") or registry.world("world-1").completed.has("grand"):
		return false
	var restarted := Registry.new()
	if restarted.initialize("res://content/worlds.json", path, "unit", "frontier-fixture") != OK:
		return false
	db = restarted._state._open()
	if db == null:
		return false
	var removed: bool = db.query("DROP TRIGGER reject_event;")
	db.close_db()
	return removed and not restarted.is_unlocked("world-2") and not restarted.world("world-1").completed.has("grand")


func _fail(reason: String) -> void:
	push_error("World unit test: " + reason)
	quit(1)
