extends SceneTree

const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Composer = preload("res://shared/voxel/site_composer.gd")
const Dungeon = preload("res://shared/voxel/dungeon_layout.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const JsonFile = preload("res://shared/content_json.gd")
const ROOT := "res://content"


func _initialize() -> void:
	var pools := Octotile.load_pools(ROOT, {})
	if pools.has("error") or not _masks(pools) or not _catalogs(pools) or not _plans():
		push_error("Octotile masks, catalogs or dungeon quotas failed.")
		quit(1)
		return
	print("OCTOTILE_TEST_PASSED")
	quit()


func _masks(pools: Dictionary) -> bool:
	for kind in ["corridor", "room"]:
		for profile in pools[kind]:
			for volume in [false, true]:
				if not volume and kind == "room":
					continue
				for pattern in range(81 if volume else 16):
					for vertical in range(4 if volume else 1):
						var faces := {}
						var code := pattern
						for direction in Octotile.SIDES:
							var modes := Octotile.MODES if volume else ["closed", "door"]
							faces[direction] = modes[code % modes.size()]
							code /= modes.size()
						faces[Vector3i.UP] = "open" if vertical & 1 else "closed"
						faces[Vector3i.DOWN] = "open" if vertical & 2 else "closed"
						var prefab := Octotile.compose(profile, faces, "mask", volume)
						var seen := {}
						for cell in prefab.cells:
							var p := Prefab.coordinate(cell.position)
							if seen.has(p) or (Octotile._material(p, faces, profile, false).is_empty() and not (p.y == 1 and p.x in [1, 5] and p.z in [1, 5] and faces.get(Vector3i.DOWN, "closed") == "closed")):
								return false
							seen[p] = true
						for x in range(7):
							for y in range(7):
								for z in range(7):
									var p := Vector3i(x, y, z)
									if not seen.has(p) and not Octotile._material(p, faces, profile, false).is_empty():
										return false
	return true


func _catalogs(pools: Dictionary) -> bool:
	if not Octotile.load_pools(ROOT, {"octotiles": {"rooms": ["octotiles/corridor-stone.json"]}}).has("error"):
		return false
	for kind in ["corridor", "room"]:
		var ids := {}
		for i in range(32):
			var profile := Octotile.choose(pools, kind, str(i))
			if profile.type != kind or profile != Octotile.choose(pools, kind, str(i)):
				return false
			ids[profile.id] = true
		if ids.size() != 2:
			return false
		var geometries: Dictionary = {}
		for seed in range(32):
			var profile: Dictionary = pools[kind][0]
			var composed := Octotile.compose(profile, {}, str(seed), kind == "room")
			geometries[composed.cells.size()] = true
		if geometries.size() < 2:
			return false
	var bad: Dictionary = JsonFile.read(ROOT.path_join("octotiles/corridor-stone.json")).data
	bad.quadrants["door-door"] = bad.quadrants["closed-closed"]
	return Octotile.validate_definition(ROOT, bad).has("error")


func _plans() -> bool:
	var kit := Composer.new(ROOT).dungeon("dungeons/octotile-demo.json")
	if kit.has("error"):
		print(kit)
		return false
	var template := Room.load_file(ROOT, "rooms/octotile-random.json")
	var shapes := {}
	for i in range(32):
		var room := Room.generate(template, str(i))
		if room.has("error") or room.occupied.size() < 2 or room.occupied.size() > 6:
			print(room)
			return false
		shapes[str(room.occupied)] = true
	if shapes.size() < 2:
		return false
	for i in range(8):
		var seed := "octotile-" + str(i)
		var plan := Dungeon.new().plan(kit, seed)
		if plan.has("error"):
			print(plan)
			return false
		if plan != Dungeon.new().plan(kit, seed):
			return false
		var slots := {}
		for entry in plan.rooms:
			slots[entry.slot] = slots.get(entry.slot, 0) + 1
			if entry.slot == "procedural-room" and not entry.room.get("procedural_instance", false):
				return false
		if slots != {"treasure-a": 1, "treasure-b": 1, "procedural-room": 1, "filler": 4, "end": 1} or plan.rooms.back().slot != "end":
			return false
	return true
