extends SceneTree

# Source-only fixture, run against a temporary benchmark database before
# starting the real server. Never inject coordinates into live gameplay.
const Registry = preload("res://applications/server/world/world_registry.gd")
const Stream = preload("res://applications/server/world/exploration_stream.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Commands = preload("res://applications/server/city_commands.gd")
const CityState = preload("res://applications/server/world/city_state.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var accounts: Array = JSON.parse_string(OS.get_environment("TEST_PERF_ACCOUNT_IDS"))
	var worlds := Registry.new()
	if accounts.is_empty() or worlds.initialize(OS.get_environment("ERELIA_SERVER_CONFIG"), OS.get_environment("ERELIA_WORLD_STATE"), OS.get_environment("ERELIA_SERVER_ID"), OS.get_environment("ERELIA_SERVER_SEED")) != OK:
		_fail("fixture database")
		return
	var world := worlds.world("world-1")
	if Chunk.point(world.definition.generation["size"]) != Vector3i(2400, 256, 2400) or not world.definition.features["city"] or not world.definition.features["grand_dungeon"]:
		_fail("reference seed must select the 150 x 150 chunk city world")
		return
	if OS.get_environment("TEST_PERF_BUILT_CITY") == "1":
		# Use the actual administrative construction command, including parcel
		# validation, persistence and existing road/city generation rules.
		var account_id: String = accounts[0]
		if await worlds.join(account_id, "Fixture builder") != OK:
			_fail("fixture builder")
			return
		var commands := Commands.new(worlds, "res://content", account_id)
		for building in ["guild-hall", "forge", "workshop", "mage-tower"]:
			var result := await commands.execute(account_id, "fixture", "setLevel %s 2 world-1" % building)
			if not result.get("ok", false) or CityState.level(world.city_state, building) != 2:
				_fail("construction %s: %s" % [building, result])
				return
		worlds.leave(account_id)
	if OS.get_environment("TEST_PERF_DISPERSED") == "1":
		var stream := Stream.new()
		if not stream.configure("res://content").is_empty():
			_fail("fixture content")
			return
		var reason := await stream.prepare(world, worlds, self)
		if not reason.is_empty():
			_fail(reason)
			return
		var store: Store = stream._stores["world-1"]
		var candidates: Array[Vector2i] = []
		for point: Vector2i in store.city.exterior_roads:
			candidates.append(point)
		candidates.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x < b.x or (a.x == b.x and a.y < b.y))
		var chosen: Array[Vector2i] = []
		var positions: Array[Array] = []
		for point in candidates:
			# Pick real generated road columns, separated by at least five
			# chunks. Exclude discontinuities and non-flat neighboring profiles.
			var profile: Dictionary = store.city.exterior_roads[point]
			var height := int(profile["height"])
			var flat := height > 0
			for offset in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
				var neighbor: Dictionary = store.city.exterior_roads.get(point + offset, {})
				if int(neighbor.get("height", -1)) != height:
					flat = false
			if not flat:
				continue
			var separated := true
			for existing in chosen:
				if point.distance_to(existing) < Chunk.SIDE * 5:
					separated = false
					break
			if not separated:
				continue
			chosen.append(point)
			positions.append([point.x + 0.5, height, point.y + 0.5])
			if chosen.size() == accounts.size():
				break
		if chosen.size() != accounts.size():
			stream.shutdown(worlds)
			_fail("not enough separated road locations")
			return
		for i in range(accounts.size()):
			var id: String = accounts[i]
			if await worlds.join(id, "Fixture player") != OK:
				_fail("fixture player")
				return
			var at := Vector3(positions[i][0], positions[i][1], positions[i][2])
			if not (await worlds.travel(id, "world-1", at, true)).is_empty():
				_fail("fixture saved position")
				return
			worlds.leave(id)
		stream.shutdown(worlds)
		print("REFERENCE_DISPERSED_POSITIONS ", JSON.stringify(positions))
	worlds.flush_positions()
	print("REFERENCE_FIXTURE_PASSED")
	quit()


func _fail(reason: String) -> void:
	push_error("Reference fixture: " + reason)
	quit(1)
