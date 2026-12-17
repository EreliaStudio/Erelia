extends SceneTree

const Decoration = preload("res://shared/voxel/dungeon_decoration.gd")
const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const Composer = preload("res://shared/voxel/site_composer.gd")
const Sites = preload("res://shared/voxel/world_sites.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")
const ROOT := "res://content"


func _initialize() -> void:
	var template := Room.load_file(ROOT, "rooms/composite-boss.json")
	if template.has("error"):
		_fail(str(template))
		return
	var sizes: Dictionary = {}
	for variant in template.composite_variants:
		sizes[variant.composite_selection.size()] = true
	if sizes.size() != 3:
		_fail("Expected zero, one and two elevated galleries")
		return
	var bad: Dictionary = JsonFile.read(ROOT.path_join("rooms/composite-boss.json")).data
	bad.composite.slots[0].optional = false
	bad.composite.slots[0].at = [0, 0, 0]
	if not Room.load_definition(ROOT, bad).has("error"):
		_fail("Overlapping mandatory part accepted")
		return
	var kit := Composer.new(ROOT).dungeon("dungeons/composite-demo.json")
	if kit.has("error"):
		_fail(str(kit))
		return
	var seen: Dictionary = {}
	var decorated := false
	var junction := false
	for i in range(24):
		var seed := "composite-" + str(i)
		var result := Sites.new().preview_dungeon(ROOT, kit, seed)
		if result.has("error"):
			_fail(str(result))
			return
		var final: Dictionary = result.plan.rooms.back()
		seen[final.room.composite_selection.size()] = true
		if result != Sites.new().preview_dungeon(ROOT, kit, seed):
			_fail("Same seed changed the exact geometry")
			return
		if final.slot != "end" or result.plan.rooms.front().slot != "entrance" or result.site.rooms != kit.count:
			_fail("Mandatory objective or room count missing")
			return
		decorated = decorated or not result.site.decorations.is_empty()
		junction = junction or not result.site.junctions.is_empty()
		var occupied: Dictionary = {}
		for placement in result.placements:
			for voxel in Prefab.placement(placement.prefab, placement.origin, placement.get("turns", 0)):
				var at := Prefab.coordinate(voxel.position)
				if occupied.has(at):
					_fail("Geometry overlap at " + str(at))
					return
				occupied[at] = true
	if seen.size() != 3 or not decorated or not junction or not _decoration_constraints():
		_fail("Seeded layouts lack structural or decorative variation: " + str(seen))
		return
	print("COMPOSITE_DUNGEON_TEST_PASSED")
	quit()


func _decoration_constraints() -> bool:
	var asset := Octotile.compose(Octotile.default_profile("room"), {}, "decoration", true)
	var profile := {"prefabs": ["prefabs/dungeon-crate.json"], "automatic": false,
		"points": [[3, 1, 3], [1, 1, 1], [5, 1, 5]], "excluded": [[5, 1, 5]], "count": 10, "probability": 1.0}
	var profiles := Decoration.load_profiles(ROOT, {"default": profile})
	if profiles.has("error"):
		return false
	var result := Decoration.apply(asset, profiles.default, "test", false)
	if result.placed.size() != 1 or result.placed[0].at != Vector3i(1, 1, 1) or result.rejected != 2:
		return false
	if not Decoration.apply(asset, profiles.default, "test", true).placed.is_empty():
		return false
	profile.surfaces = ["ceiling"]
	profiles = Decoration.load_profiles(ROOT, {"default": profile})
	if profiles.has("error") or not Decoration.apply(asset, profiles.default, "test", false).placed.is_empty():
		return false
	profile.probability = 1.5
	return Decoration.load_profiles(ROOT, {"default": profile}).has("error")


func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)
