extends RefCounted

const CityState = preload("res://applications/server/world/city_state.gd")

var _path: String
var _unlocked: Array[String] = []
var _starting_world: String
var _fingerprints: Dictionary
var _plan: Dictionary
var _events: Dictionary = {}
var _cities: Dictionary = {}
var _position_tasks: Dictionary = {}
var _position_queue: Dictionary = {}
const MAX_POSITION_TASKS := 4


func initialize(path: String, server_id: String, seed: String, world_ids: Array[String], fingerprints: Dictionary, plan: Dictionary = {}) -> Error:
	_plan = plan.duplicate(true)
	_fingerprints = fingerprints.duplicate()
	_path = ProjectSettings.globalize_path(path)
	_starting_world = world_ids[0]
	var error := DirAccess.make_dir_recursive_absolute(_path.get_base_dir())
	if error != OK and error != ERR_ALREADY_EXISTS:
		return error
	var db := _open()
	if db == null:
		return ERR_CANT_OPEN
	var result := _initialize_database(db, server_id, seed, world_ids)
	db.close_db()
	return result


# Read persisted assignments before composing a new plan. No runtime writes
# occur here; initialization below verifies and commits the plan transactionally.
func existing_plan(path: String) -> Dictionary:
	_path = ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(_path):
		return {}
	var db := _open()
	if db == null:
		return {"error": "Cannot open existing server database."}
	var result := _read_plan(db)
	db.close_db()
	return result


func _read_plan(db: Object) -> Dictionary:
	if not db.query("SELECT name FROM sqlite_master WHERE type='table' AND name='floor_plan';"):
		return {"error": "Cannot inspect floor plan."}
	if not db.query_result.is_empty():
		if not db.query("SELECT data FROM floor_plan WHERE singleton=1;"):
			return {"error": "Cannot read floor plan."}
		if not db.query_result.is_empty():
			var plan: Variant = JSON.parse_string(db.query_result[0]["data"])
			if not plan is Dictionary:
				return {"error": "Invalid persisted floor plan."}
			return {"plan": plan}
	if not db.query("SELECT name FROM sqlite_master WHERE type='table' AND name='unlocked_worlds';"):
		return {"error": "Cannot inspect legacy progression."}
	if db.query_result.is_empty():
		return {}
	if not db.query("SELECT world_id FROM unlocked_worlds ORDER BY ordinal;"):
		return {"error": "Cannot read legacy progression."}
	var unlocked: Array = []
	for row in db.query_result:
		unlocked.append(row["world_id"])
	return {"unlocked": unlocked}


func _validate_plan(db: Object) -> bool:
	if not db.query("CREATE TABLE IF NOT EXISTS floor_plan (singleton INTEGER PRIMARY KEY CHECK(singleton=1), data TEXT NOT NULL);"):
		return false
	if not db.query("SELECT data FROM floor_plan WHERE singleton=1;"):
		return false
	if db.query_result.is_empty():
		return _plan.is_empty() or db.query_with_bindings("INSERT INTO floor_plan VALUES (1,?);", [JSON.stringify(_plan, "", true, true)])
	var saved: Variant = JSON.parse_string(db.query_result[0]["data"])
	return not _plan.is_empty() and saved == _plan


func _open() -> Object:
	if not ClassDB.class_exists("SQLite"):
		push_error("Missing Godot SQLite extension. Run tools/install_sqlite.py.")
		return null
	var db: Object = ClassDB.instantiate("SQLite")
	db.path = _path
	db.default_extension = ""
	db.foreign_keys = true
	db.verbosity_level = 0
	if not db.open_db():
		return null
	if not db.query("PRAGMA busy_timeout=1000;") or not db.query("PRAGMA synchronous=EXTRA;"):
		db.close_db()
		return null
	return db


func _initialize_database(db: Object, server_id: String, seed: String, world_ids: Array[String]) -> Error:
	# SQLite 3.49.1 is affected by the WAL-reset bug. Use rollback journaling
	# until the bundled engine has a verified fix.
	if not db.query("PRAGMA journal_mode=DELETE;") or db.query_result.size() != 1 or db.query_result[0]["journal_mode"] != "delete":
		return ERR_CANT_CREATE
	if not db.query("BEGIN IMMEDIATE;"):
		return ERR_CANT_CREATE
	if not db.query("CREATE TABLE IF NOT EXISTS metadata (singleton INTEGER PRIMARY KEY CHECK(singleton=1), version INTEGER NOT NULL, server_id TEXT NOT NULL, seed TEXT NOT NULL);") or not db.query("CREATE TABLE IF NOT EXISTS unlocked_worlds (world_id TEXT PRIMARY KEY NOT NULL, ordinal INTEGER NOT NULL UNIQUE CHECK(ordinal>=0));") or not db.query("CREATE TABLE IF NOT EXISTS players (account_id TEXT PRIMARY KEY NOT NULL, world_id TEXT NOT NULL REFERENCES unlocked_worlds(world_id));"):
		db.query("ROLLBACK;")
		return ERR_CANT_CREATE
	if not db.query("SELECT version, server_id, seed FROM metadata WHERE singleton=1;"):
		db.query("ROLLBACK;")
		return ERR_INVALID_DATA
	var metadata: Array = db.query_result
	var migrating: bool = metadata.is_empty() or metadata[0]["version"] == 1
	if metadata.is_empty():
		if not db.query_with_bindings("INSERT INTO metadata VALUES (1,1,?,?);", [server_id, seed]) or not db.query_with_bindings("INSERT INTO unlocked_worlds VALUES (?,0);", [_starting_world]):
			db.query("ROLLBACK;")
			return ERR_CANT_CREATE
		# Earlier review builds used JSON. Never silently discard a legacy save.
		var legacy := _path.get_basename() + ".json"
		if FileAccess.file_exists(legacy) and not _import_legacy(db, legacy, server_id, seed, world_ids):
			db.query("ROLLBACK;")
			return ERR_INVALID_DATA
	elif metadata[0]["version"] not in [1, 2] or metadata[0]["server_id"] != server_id or metadata[0]["seed"] != seed:
		db.query("ROLLBACK;")
		return ERR_INVALID_DATA
	if not db.query("SELECT world_id, ordinal FROM unlocked_worlds ORDER BY ordinal;"):
		db.query("ROLLBACK;")
		return ERR_INVALID_DATA
	var rows: Array = db.query_result
	if rows.is_empty() or rows.size() > world_ids.size():
		db.query("ROLLBACK;")
		return ERR_INVALID_DATA
	var unlocked: Array[String] = []
	for index in range(rows.size()):
		if rows[index]["world_id"] != world_ids[index] or rows[index]["ordinal"] != index:
			db.query("ROLLBACK;")
			return ERR_INVALID_DATA
		unlocked.append(world_ids[index])
	if not db.query("CREATE TABLE IF NOT EXISTS player_positions (account_id TEXT PRIMARY KEY NOT NULL REFERENCES players(account_id), world_id TEXT NOT NULL REFERENCES unlocked_worlds(world_id), x REAL NOT NULL, y REAL NOT NULL, z REAL NOT NULL);"):
		db.query("ROLLBACK;")
		return ERR_CANT_CREATE
	if not db.query("CREATE TABLE IF NOT EXISTS player_squad_selection (account_id TEXT PRIMARY KEY NOT NULL REFERENCES players(account_id), active_mask INTEGER NOT NULL CHECK(active_mask BETWEEN 1 AND 7));"):
		db.query("ROLLBACK;")
		return ERR_CANT_CREATE
	if not db.query("CREATE TABLE IF NOT EXISTS site_events (world_id TEXT NOT NULL REFERENCES unlocked_worlds(world_id), site TEXT NOT NULL, PRIMARY KEY(world_id,site));") or not db.query("SELECT world_id,site FROM site_events ORDER BY rowid;"):
		db.query("ROLLBACK;")
		return ERR_INVALID_DATA
	_events.clear()
	for row in db.query_result:
		if not _events.has(row["world_id"]):
			_events[row["world_id"]] = {}
		_events[row["world_id"]][row["site"]] = true
	if not db.query("CREATE TABLE IF NOT EXISTS city_states (world_id TEXT PRIMARY KEY NOT NULL REFERENCES unlocked_worlds(world_id), data TEXT NOT NULL);") or not db.query("SELECT world_id,data FROM city_states;"):
		db.query("ROLLBACK;")
		return ERR_INVALID_DATA
	_cities.clear()
	var city_rows: Array = db.query_result.duplicate()
	for row in city_rows:
		var value: Variant = JSON.parse_string(row["data"])
		var state := CityState.restore(value)
		if state.is_empty():
			db.query("ROLLBACK;")
			return ERR_INVALID_DATA
		if value.get("version") != state["version"] and not db.query_with_bindings("UPDATE city_states SET data=? WHERE world_id=?;", [JSON.stringify(state), row["world_id"]]):
			db.query("ROLLBACK;")
			return ERR_CANT_CREATE
		CityState.freeze(state)
		_cities[row["world_id"]] = state
	if not _validate_plan(db) or not _validate_floor_configs(db, unlocked, migrating):
		db.query("ROLLBACK;")
		return ERR_INVALID_DATA
	if not db.query("PRAGMA foreign_key_check;") or not db.query_result.is_empty():
		db.query("ROLLBACK;")
		return ERR_INVALID_DATA
	if not db.query("COMMIT;"):
		db.query("ROLLBACK;")
		return ERR_CANT_CREATE
	_unlocked = unlocked
	return OK


func _validate_floor_configs(db: Object, unlocked: Array[String], migrating: bool) -> bool:
	if not db.query("CREATE TABLE IF NOT EXISTS floor_configs (world_id TEXT PRIMARY KEY NOT NULL REFERENCES unlocked_worlds(world_id), fingerprint TEXT NOT NULL);"):
		return false
	if migrating:
		for id in unlocked:
			if not db.query_with_bindings("INSERT INTO floor_configs VALUES (?,?);", [id, _fingerprints[id]]):
				return false
		return db.query("UPDATE metadata SET version=2 WHERE singleton=1;")
	if not db.query("SELECT world_id, fingerprint FROM floor_configs;"):
		return false
	var rows: Array = db.query_result
	if rows.size() != unlocked.size():
		return false
	for row in rows:
		if not row["world_id"] in unlocked or _fingerprints.get(row["world_id"]) != row["fingerprint"]:
			push_error("Unlocked floor configuration changed: " + str(row["world_id"]))
			return false
	return true


func _import_legacy(db: Object, path: String, server_id: String, seed: String, world_ids: Array[String]) -> bool:
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not value is Dictionary or value.get("version") != 1 or value.get("server_id") != server_id or value.get("seed") != seed:
		return false
	var unlocked: Variant = value.get("unlocked")
	var players: Variant = value.get("players")
	if not unlocked is Array or unlocked.is_empty() or unlocked.size() > world_ids.size() or not players is Dictionary:
		return false
	for index in range(unlocked.size()):
		if unlocked[index] != world_ids[index]:
			return false
		if index > 0 and not db.query_with_bindings("INSERT INTO unlocked_worlds VALUES (?,?);", [world_ids[index], index]):
			return false
	for account in players:
		if not account is String or not players[account] is String or not players[account] in unlocked:
			return false
		if not db.query_with_bindings("INSERT INTO players VALUES (?,?);", [account, players[account]]):
			return false
	return true


func is_unlocked(world_id: String) -> bool:
	return world_id in _unlocked


func restore_player(account_id: String) -> Dictionary:
	await _wait_positions(account_id)
	return await _run(_restore.bind(account_id))


func save_location(account_id: String, world_id: String, arrival: Vector3) -> Error:
	if not arrival.is_finite():
		return ERR_INVALID_PARAMETER
	await _wait_positions(account_id)
	var result := await _run(_save.bind(account_id, world_id, arrival))
	return result["error"]


func unlock_after_grand_dungeon(source: String, world_id: String) -> Error:
	if is_unlocked(world_id):
		return OK
	var result := await _run(_unlock.bind(source, world_id, _unlocked.size(), _fingerprints[world_id]))
	if result["error"] == OK:
		_unlocked.append(world_id)
		_remember_site(source, "grand")
	return result["error"]


# One result slot per task; only read after the worker has completed.
func _run(operation: Callable) -> Dictionary:
	var slot: Array[Dictionary] = [{}]
	# Small hosts can have a single low-priority worker. Never queue a
	# pending player join or travel behind a full procedural layout.
	var task := WorkerThreadPool.add_task(_execute.bind(operation, slot), true, "Player state")
	var tree := Engine.get_main_loop() as SceneTree
	while not WorkerThreadPool.is_task_completed(task):
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	return slot[0]


func _execute(operation: Callable, slot: Array[Dictionary]) -> void:
	var db := _open()
	if db == null:
		slot[0] = {"error": ERR_CANT_OPEN}
		return
	slot[0] = operation.call(db)
	db.close_db()


func _restore(db: Object, account_id: String) -> Dictionary:
	if not db.query_with_bindings("SELECT p.world_id, c.x, c.y, c.z, s.active_mask FROM players p LEFT JOIN player_positions c ON c.account_id=p.account_id AND c.world_id=p.world_id LEFT JOIN player_squad_selection s ON s.account_id=p.account_id WHERE p.account_id=?;", [account_id]):
		return {"error": ERR_INVALID_DATA}
	if db.query_result.size() == 1:
		var row: Dictionary = db.query_result[0]
		var position: Variant = null if row["x"] == null else Vector3(row["x"], row["y"], row["z"])
		return {"error": OK, "world_id": row["world_id"], "position": position, "active_mask": int(row["active_mask"]) if row["active_mask"] != null else 7}
	if not db.query_with_bindings("INSERT INTO players VALUES (?,?);", [account_id, _starting_world]):
		return {"error": ERR_CANT_CREATE}
	return {"error": OK, "world_id": _starting_world}


func _save(db: Object, account_id: String, world_id: String, arrival: Vector3) -> Dictionary:
	if not db.query("BEGIN IMMEDIATE;"):
		return {"error": ERR_CANT_CREATE}
	if not db.query_with_bindings("UPDATE players SET world_id=? WHERE account_id=?;", [world_id, account_id]) or not db.query_with_bindings("DELETE FROM player_positions WHERE account_id=?;", [account_id]):
		db.query("ROLLBACK;")
		return {"error": ERR_CANT_CREATE}
	if _save_position(db, account_id, world_id, arrival)["error"] != OK:
		db.query("ROLLBACK;")
		return {"error": ERR_CANT_CREATE}
	if not db.query("COMMIT;"):
		db.query("ROLLBACK;")
		return {"error": ERR_CANT_CREATE}
	return {"error": OK}


func _unlock(db: Object, source: String, world_id: String, ordinal: int, fingerprint: String) -> Dictionary:
	if not db.query("BEGIN IMMEDIATE;"):
		return {"error": ERR_CANT_CREATE}
	# A crash must never open the portal without its completion event.
	if (not db.query_with_bindings("INSERT INTO unlocked_worlds VALUES (?,?);", [world_id, ordinal])
			or not db.query_with_bindings("INSERT INTO floor_configs VALUES (?,?);", [world_id, fingerprint])
			or _insert_site(db, source, "grand")["error"] != OK
			or not db.query("COMMIT;")):
		db.query("ROLLBACK;")
		return {"error": ERR_CANT_CREATE}
	return {"error": OK}


# Coalesce checkpoints per account. Workers never touch live observers.
func queue_position(account_id: String, world_id: String, position: Vector3, active_mask: int = -1) -> void:
	if position.is_finite():
		if active_mask == -1:
			active_mask = int(_position_queue.get(account_id, {}).get("active_mask", -1))
		_position_queue[account_id] = {"world_id": world_id, "position": position, "active_mask": active_mask}


# A merge may trim the reserved roster of a disconnected member. Use
# the same per-account queue/barrier, without overwriting its saved position.
func queue_squad_selection(account_id: String, mask: int) -> void:
	if mask < 1 or mask > 7:
		return
	if _position_queue.has(account_id):
		_position_queue[account_id]["active_mask"] = mask
	else:
		_position_queue[account_id] = {"world_id": "", "position": null, "active_mask": mask}


func collect_positions() -> void:
	for account_id in _position_tasks.keys():
		var entry: Dictionary = _position_tasks[account_id]
		if not WorkerThreadPool.is_task_completed(entry["task"]):
			continue
		WorkerThreadPool.wait_for_task_completion(entry["task"])
		if entry["slot"][0].get("error") != OK:
			push_warning("Position checkpoint failed; will save a later checkpoint.")
		_position_tasks.erase(account_id)
	for account_id in _position_queue.keys():
		if _position_tasks.size() >= MAX_POSITION_TASKS:
			break
		if _position_tasks.has(account_id):
			continue
		var value: Dictionary = _position_queue[account_id]
		_position_queue.erase(account_id)
		var slot: Array[Dictionary] = [{}]
		var task := WorkerThreadPool.add_task(_execute.bind(_save_checkpoint.bind(account_id, value["world_id"], value["position"], value["active_mask"]), slot), true, "Position checkpoint")
		_position_tasks[account_id] = {"task": task, "slot": slot}


func _wait_positions(account_id: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	while _position_tasks.has(account_id) or _position_queue.has(account_id):
		collect_positions()
		if _position_tasks.has(account_id) or _position_queue.has(account_id):
			await tree.process_frame


func flush_positions() -> void:
	while not _position_tasks.is_empty() or not _position_queue.is_empty():
		collect_positions()
		for entry in _position_tasks.values():
			WorkerThreadPool.wait_for_task_completion(entry["task"])
		# Collecting must not wait on completed task IDs a second time.
		for account_id in _position_tasks.keys():
			if _position_tasks[account_id]["slot"][0].get("error") != OK:
				push_warning("Position checkpoint failed during shutdown.")
			_position_tasks.erase(account_id)


# Persist the selected live roster with the existing position checkpoint.
# A legacy single-Hero checkpoint does not overwrite the saved squad mask.
func _save_checkpoint(db: Object, account_id: String, world_id: String, position: Variant, active_mask: int) -> Dictionary:
	if position == null:
		var success: bool = db.query_with_bindings("INSERT INTO player_squad_selection(account_id,active_mask) SELECT account_id,? FROM players WHERE account_id=? ON CONFLICT(account_id) DO UPDATE SET active_mask=excluded.active_mask;", [active_mask, account_id])
		return {"error": OK if success else ERR_CANT_CREATE}
	if active_mask == -1:
		return _save_position(db, account_id, world_id, position)
	if active_mask < 1 or active_mask > 7 or not db.query("BEGIN IMMEDIATE;"):
		return {"error": ERR_CANT_CREATE}
	if _save_position(db, account_id, world_id, position)["error"] != OK or not db.query_with_bindings("INSERT INTO player_squad_selection(account_id,active_mask) SELECT account_id,? FROM players WHERE account_id=? AND world_id=? ON CONFLICT(account_id) DO UPDATE SET active_mask=excluded.active_mask;", [active_mask, account_id, world_id]) or not db.query("COMMIT;"):
		db.query("ROLLBACK;")
		return {"error": ERR_CANT_CREATE}
	return {"error": OK}


func _save_position(db: Object, account_id: String, world_id: String, position: Vector3) -> Dictionary:
	var success: bool = db.query_with_bindings("INSERT INTO player_positions(account_id,world_id,x,y,z) SELECT account_id,world_id,?,?,? FROM players WHERE account_id=? AND world_id=? ON CONFLICT(account_id) DO UPDATE SET world_id=excluded.world_id,x=excluded.x,y=excluded.y,z=excluded.z;", [position.x, position.y, position.z, account_id, world_id])
	return {"error": OK if success else ERR_CANT_CREATE}


func city_state(world_id: String) -> Dictionary:
	return _cities.get(world_id, {})


func save_city(world_id: String, candidate: Dictionary) -> Error:
	# Capture mutable fields before yielding. Serialize the immutable snapshot
	# on the existing database worker, and only publish after a successful write.
	var snapshot := CityState.snapshot(candidate)
	var result := await _run(_save_city.bind(world_id, snapshot))
	if result["error"] == OK:
		_cities[world_id] = snapshot
	return result["error"]


func _save_city(db: Object, world_id: String, snapshot: Dictionary) -> Dictionary:
	var encoded := JSON.stringify(snapshot)
	var success: bool = db.query_with_bindings("INSERT INTO city_states(world_id,data) VALUES (?,?) ON CONFLICT(world_id) DO UPDATE SET data=excluded.data;", [world_id, encoded])
	return {"error": OK if success else ERR_CANT_CREATE}


func events(world_id: String) -> Dictionary:
	return _events.get(world_id, {}).duplicate()


func record_site(world_id: String, site: String) -> Error:
	var result := await _run(_insert_site.bind(world_id, site))
	if result["error"] == OK:
		_remember_site(world_id, site)
	return result["error"]


func _remember_site(world_id: String, site: String) -> void:
	if not _events.has(world_id):
		_events[world_id] = {}
	_events[world_id][site] = true


func _insert_site(db: Object, world_id: String, site: String) -> Dictionary:
	var success: bool = db.query_with_bindings("INSERT OR IGNORE INTO site_events(world_id,site) VALUES (?,?)", [world_id, site])
	return {"error": OK if success else ERR_CANT_CREATE}
